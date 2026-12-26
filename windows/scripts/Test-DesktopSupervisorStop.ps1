[CmdletBinding()]
param([int]$LaneCount = 0, [switch]$HeadlessOnly, [switch]$LivenessOnly)
# Each lane pumps a watchdog and a GUI, and can launch IPC clients on a tick.
# Leave two cores for their child processes and the runner on small machines.
if ($LaneCount -le 0) { $LaneCount = [Math]::Min(7, [Math]::Max(2, [Environment]::ProcessorCount - 2)) }
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Caelestia-InstallCommon.ps1')
. "$PSScriptRoot\Test-Common.ps1"
$children = [Collections.Generic.List[Diagnostics.Process]]::new()
$watchdogs = [Collections.Generic.List[Diagnostics.Process]]::new()
$token = [guid]::NewGuid().ToString('N')
$mutexName = 'Local\CaelestiaDesktopTakeover-Test-' + $token
$fixtureAppBarKey = 'Software\Quickshell\AppBars-Fixture-' + $token

function Replace-Exactly([string]$Text, [string]$Old, [string]$New) {
    $normalizedText = $Text.Replace("`r`n", "`n")
    $normalizedOld = $Old.Replace("`r`n", "`n")
    $normalizedNew = $New.Replace("`r`n", "`n")
    Assert ([regex]::Matches($normalizedText, [regex]::Escape($normalizedOld)).Count -eq 1) ("Fixture injection boundary changed; refusing to run: " + $Old)
    return $normalizedText.Replace($normalizedOld, $normalizedNew)
}
function Add-ExplorerCallRegression([string]$Source) {
    # Pause the region caller after its successful wait, before it reads the
    # outcome. A reentrant Boolean call must finish before the caller resumes.
    $boundary = [regex]::Match($Source, 'if \(!\w+\.Wait(?:One)?\(milliseconds\)\) return false;').Value
    Assert $boundary 'Explorer call lost its 100 ms wait or changed the fixture injection point.'
    $Source = Replace-Exactly $Source $boundary ($boundary + "`n            ExplorerCallFixture.AfterWait<T>(this);")
    return $Source + @'

namespace Caelestia.Takeover {
    public static class ExplorerCallFixture {
        static BoundedExplorerCall interleave;
        public static void AfterWait<T>(BoundedExplorerCall call) {
            if (call != interleave || typeof(T) != typeof(SavedRegion)) return;
            bool result;
            if (!call.Try(delegate { return true; }, out result) || !result)
                throw new Exception("The completed region call still occupied the worker slot.");
        }
        public static void Verify() {
            var call = new BoundedExplorerCall();
            VerifyTimeout(call);

            var region = new SavedRegion();
            interleave = call;
            try {
                SavedRegion result;
                if (!call.Try(delegate { return region; }, out result) || !Object.ReferenceEquals(region, result))
                    throw new Exception("The region caller did not receive its own result.");
            } finally { interleave = null; }

            var failure = new InvalidOperationException("Worker failure");
            try {
                bool ignored;
                call.Try<bool>(delegate { throw failure; }, out ignored);
                throw new Exception("The worker failure did not reach its caller.");
            } catch (InvalidOperationException error) {
                if (!Object.ReferenceEquals(error, failure)) throw;
            }
        }
        static void VerifyTimeout(BoundedExplorerCall call) {
            using (var entered = new ManualResetEvent(false))
            using (var release = new ManualResetEvent(false)) {
                int workerId = 0, rejectedRuns = 0, result;
                try {
                    if (call.Try(delegate {
                        workerId = Thread.CurrentThread.ManagedThreadId;
                        entered.Set();
                        if (!release.WaitOne(5000)) throw new Exception("Caller did not time out.");
                        throw new InvalidOperationException("Late worker failure");
                    }, out result) || result != 0)
                        throw new Exception("Blocked Explorer call did not time out with a default result.");
                    if (!entered.WaitOne(5000)) throw new Exception("Worker did not start.");
                    if (call.Try(delegate { Interlocked.Increment(ref rejectedRuns); return 1; }, out result) || result != 0)
                        throw new Exception("Busy work was not rejected.");
                } finally { release.Set(); }

                var clock = Stopwatch.StartNew();
                while (!call.Try(delegate { return Thread.CurrentThread.ManagedThreadId; }, out result)) {
                    if (clock.ElapsedMilliseconds > 5000) throw new Exception("Timed-out work did not release the slot.");
                    Thread.Sleep(1);
                }
                if (result != workerId || rejectedRuns != 0)
                    throw new Exception("Recovery changed worker threads or ran rejected work.");
            }
        }
    }
}
'@
}
function Start-FixtureProcess([string]$Executable, [string]$Arguments, [string]$Directory, [string]$Log) {
    $process = Start-Process -FilePath $Executable -ArgumentList $Arguments -WorkingDirectory $Directory `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput ($Log + '.out') -RedirectStandardError ($Log + '.err')
    $null = $process.Handle
    $children.Add($process)
    return $process
}
function Wait-Until([scriptblock]$Condition, [string]$Message, [int]$Milliseconds = 15000) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (-not (& $Condition)) {
        if ($clock.ElapsedMilliseconds -ge $Milliseconds) { throw $Message }
        Start-Sleep -Milliseconds 25
    }
}
function Request-FixtureStall([string]$Case, [Diagnostics.Process]$Owned, [string]$Mode) {
    $stall = Join-Path $Case "stall-$($Owned.Id)"
    $seen = Join-Path $Case "stall-seen-$($Owned.Id)"
    [IO.File]::WriteAllText($stall, '')
    Wait-Until {
        if ($Owned.HasExited) { throw "$Mode`: fake GUI $($Owned.Id) exited before acknowledging the stall." }
        Test-Path -LiteralPath $seen
    } "$Mode`: fake GUI $($Owned.Id) did not acknowledge $stall."
    return $stall
}
function Wait-FixtureProbe([string]$Case, [string]$Marker, [string]$Executable) {
    $notice = @{ Path = $null }
    Wait-Until {
        $notice.Path = [IO.Directory]::GetFiles($Case, "$Marker-*") | Select-Object -First 1
        $null -ne $notice.Path
    } "Supervisor did not retain a live probe for $Marker."
    $probeId = [int]([IO.Path]::GetFileName($notice.Path).Substring($Marker.Length + 1))
    $pending = [Diagnostics.Process]::GetProcessById($probeId)
    try {
        $null = $pending.Handle
        Assert (-not $pending.HasExited -and $pending.Path -eq $Executable) "Supervisor reported the wrong probe for $Marker."
    } catch {
        $pending.Dispose()
        throw
    }
    $children.Add($pending)
    return $pending
}
$lanes = @()
$case = $null
$statusPath = $null
    function Get-PipeEvents([string]$Directory, [string]$Kind) {
        $path = Join-Path $Directory 'pipe-events.jsonl'
        if (Test-Path -LiteralPath $path) {
            foreach ($line in (Get-Content -LiteralPath $path)) {
                # The fixture may be appending the last frame.
                try { $message = ConvertFrom-Json -InputObject $line -ErrorAction Stop } catch { continue }
                if ($message.type -ceq $Kind) { $message }
            }
        }
    }
# Every lane gets a fresh token, so the mutex, recovery event, install-lock key,
# AppBar journal and the baked Explorer path check stay disjoint while lanes run
# their supervisors in parallel. The chain still asserts each production
# constant before shortening it in the disposable copy.
function New-PatchedSupervisorSource([string]$Token, [string]$CaseRoot) {
    $mutexName = 'Local\CaelestiaDesktopTakeover-Test-' + $Token
    $fixtureAppBarKey = 'Software\Quickshell\AppBars-Fixture-' + $Token
    $source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'DesktopTakeover.cs')).Replace("`r`n", "`n")
    Assert ($source.Contains('public const int ReadyTimeoutMs = 20000;')) 'Production first-frame budget changed.'
    $source = Replace-Exactly $source 'public const int ReadyTimeoutMs = 20000;' 'public const int ReadyTimeoutMs = 2500;'
    Assert ($source.Contains('HelloTimeoutMs = 30000;')) 'Production supervisor control pipe hello budget changed.'
    # Assert production thresholds before shortening only time in the fixture.
    foreach ($pair in @(
        @('ProbeIntervalMs = 60000', 'ProbeIntervalMs = 300'),
        @('RetryIntervalMs = 15000', 'RetryIntervalMs = 300'),
        @('ProbeTimeoutMs = 5000', 'ProbeTimeoutMs = 400'),
        @('FreezeWindowMs = 120000', 'FreezeWindowMs = 2000'),
        @('public const int ChildExitGraceMs = 5000;', 'public const int ChildExitGraceMs = 1200;'),
        @('public const int RestartTakeoverGraceMs = 2000;', 'public const int RestartTakeoverGraceMs = 1200;'),
        @('public const int HealthyRunMs = 300000;', 'public const int HealthyRunMs = 400;')
    )) {
        $source = Replace-Exactly $source $pair[0] $pair[1]
    }
    $source = Replace-Exactly $source 'public bool Try<T>(Func<T> action, out T result) {' @'
        public bool Try<T>(Func<T> action, out T result) {
            return Try(action, 100, out result);
        }
        public bool Try<T>(Func<T> action, int milliseconds, out T result) {
'@
    $source = Replace-Exactly $source 'if (!call.Wait(100)) return false;' 'if (!call.Wait(milliseconds)) return false;'
    # Fail the supervisor itself on demand, from its own tick.
    $source = Replace-Exactly $source 'if (!recovering && recovery.WaitOne(0)) {' @'
string fault = Path.Combine(launch.WorkingDirectory, "fail-supervisor");
                if (File.Exists(fault)) { File.Delete(fault); throw new InvalidOperationException("Injected supervisor failure."); }
                if (!recovering && recovery.WaitOne(0)) {
'@
    Assert ($source.Contains('RequiredMisses = 6') -and $source.Contains('MaxTickGapMs = 5000')) 'Production freeze safeguards changed.'
    $source = Replace-Exactly $source 'void MaintainLiveness() {' @'
        long fixtureLivenessOffset;
        string FixtureLivenessPath(string marker) {
            return Path.Combine(launch.WorkingDirectory, marker + "-" + child.Id);
        }
        void MarkFixtureLiveness(string marker) {
            string path = FixtureLivenessPath(marker);
            if (!File.Exists(path)) File.WriteAllText(path, "");
        }
        void MaintainLiveness() {
'@
    $source = Replace-Exactly $source @'
            if (!liveness.Advance(now, eligible)) {
                CancelProbe();
'@ @'
// Inject the gap on the tick after a real miss, without waiting for
            // the next status heartbeat or racing the remaining miss window.
            bool simulateSuspend = eligible && fixtureLivenessOffset == 0 && liveness.Misses > 0
                && File.Exists(Path.Combine(launch.WorkingDirectory, "simulate-suspend"))
                && File.Exists(FixtureLivenessPath("stall-seen"));
            if (simulateSuspend) fixtureLivenessOffset = ShellLiveness.MaxTickGapMs + 1;
            now += fixtureLivenessOffset;
            if (!liveness.Advance(now, eligible)) {
                CancelProbe();
                if (readiness.Paused) MarkFixtureLiveness("pause-seen");
                if (simulateSuspend && liveness.Misses == 0 && liveness.Nonce == null && !liveness.Frozen)
                    MarkFixtureLiveness("gap-seen");
'@
    $source = Replace-Exactly $source 'liveness.Accept(probeOutput.Result.Trim());' @'
                    if (liveness.Accept(probeOutput.Result.Trim()) && File.Exists(FixtureLivenessPath("observe-resume")))
                        MarkFixtureLiveness("resume-seen");
'@
    $source = Replace-Exactly $source 'liveness.Expire(now);' @'
            // Keep a real job-owned probe pending until the Quit test drives
            // recovery. Tick still handles the recovery event and cancellation.
            if (probe != null && !probeExpired && !probe.HasExited && liveness.Nonce != null
                && File.Exists(FixtureLivenessPath("observe-quit-probe")) && File.Exists(FixtureLivenessPath("stall-seen"))) {
                string path = Path.Combine(launch.WorkingDirectory, "quit-probe-" + probe.Id);
                if (!File.Exists(path)) File.WriteAllText(path, "");
                return;
            }
            liveness.Expire(now);
'@
    $source = Replace-Exactly $source @'
            if (liveness.Frozen && SupervisorSession.Updating(launch.InstallLockKey)) {
                liveness.Reset(now);
                CancelProbe();
'@ @'
            if (liveness.Frozen && SupervisorSession.Updating(launch.InstallLockKey)) {
                liveness.Reset(now);
                CancelProbe();
                MarkFixtureLiveness("update-veto-seen");
'@
    $source = Replace-Exactly $source 'if (!control.Send(new { v = 1, type = "ping", nonce })) liveness.Reset(now);' @'
                if (!control.Send(new { v = 1, type = "ping", nonce })) liveness.Reset(now);
                else File.WriteAllText(Path.Combine(launch.WorkingDirectory, "pipe-ping-" + nonce), "");
'@
    # Never broadcast to the desktop, even on the worker. Send to exactly the
    # three hidden fixture recipients instead, preserving serial timeout cost.
    $source = Replace-Exactly $source `
        'SendMessageTimeout(new IntPtr(0xFFFF), 0x001A, UIntPtr.Zero, "TraySettings", 0x0002, 3000, out ignored);' @'
foreach (var path in Directory.GetFiles(Environment.CurrentDirectory, "slow-ready-*")) {
                    SendMessageTimeout(new IntPtr(Int64.Parse(File.ReadAllText(path))), 0x001A, UIntPtr.Zero, "TraySettings", 0x0002, 3000, out ignored);
                }
'@
    # Exercise the real hide/region paths against our owner-filtered fake
    # taskbars. Replace registry suppression and restoration, never touch the
    # real taskbar, Explorer settings or session AppBars.
    $source = Replace-Exactly $source `
        'return RunCore(specPath, false, true, false, name, name + "-Recovery", true, logDelayMs);' `
        'return RunCore(specPath, true, true, true, name, name + "-Recovery", true, logDelayMs);'
    $source = Replace-Exactly $source `
        'bool ready = explorerCalls.Try(delegate { return SHAppBarMessage(message, ref data).ToUInt64(); }, out result);' @'
            bool ready = explorerCalls.Try(delegate {
                const string flags = "fixture-taskbar-flags";
                if (message == AbmGetState)
                    return File.Exists(flags) ? UInt64.Parse(File.ReadAllText(flags)) : AbsAutoHide;
                if (message != AbmSetState) throw new Exception("Unexpected fixture AppBar message: " + message);
                string value = data.Parameter.ToInt64().ToString(CultureInfo.InvariantCulture);
                File.WriteAllText(flags, value);
                File.AppendAllText("fixture-taskbar-writes", value + "\n");
                return 1UL;
            }, 2000, out result);
'@
    # The fake AppBar state also works without a fixture HWND, as in manual
    # recovery after a hard kill. Keep the real bounded worker and bit handling;
    # local file I/O only needs more worker scheduling slack than Explorer's 100 ms budget.
    $source = Replace-Exactly $source 'data = AppBar(ExplorerTaskbar());' 'data = AppBar(new IntPtr(1));'
    $source = Replace-Exactly $source @'
            using (var key = Registry.CurrentUser.OpenSubKey(TaskbarAutoHideKey))
                return key != null && Object.Equals(key.GetValue(TaskbarAutoHideOwner()), 1);
'@ 'return File.Exists("fixture-auto-hide-owned");'
    $source = Replace-Exactly $source @'
            using (var key = owned ? Registry.CurrentUser.CreateSubKey(TaskbarAutoHideKey)
                : Registry.CurrentUser.OpenSubKey(TaskbarAutoHideKey, true)) {
                if (owned) key.SetValue(TaskbarAutoHideOwner(), 1, RegistryValueKind.DWord);
                else if (key != null) key.DeleteValue(TaskbarAutoHideOwner(), false);
            }
'@ @'
            if (owned) File.WriteAllText("fixture-auto-hide-owned", "");
            else File.Delete("fixture-auto-hide-owned");
'@
    $source = Replace-Exactly $source 'saved = isolatedTest ? new Snapshot() : Native.Capture();' 'saved = Native.Capture();'
    $source = Replace-Exactly $source 'string adoptedBaseline = isolatedTest ? null : AdoptUncleanBaseline(saved);' `
        'string adoptedBaseline = AdoptUncleanBaseline(saved);'
    $source = Replace-Exactly $source @'
            if (!isolatedTest) {
                PersistMissingTaskbarFlags();
                if (saved.TaskbarFlagsSaved) Native.EnableTaskbarAutoHide();
            }
'@ @'
            PersistMissingTaskbarFlags();
            if (saved.TaskbarFlagsSaved) {
                var durable = Native.LoadSnapshot(Path.Combine(launch.StateDirectory, "desktop-before.json"));
                if (!durable.TaskbarFlagsSaved || durable.TaskbarFlags != saved.TaskbarFlags)
                    throw new Exception("Auto-hide enabled before the original flags were saved.");
                Native.EnableTaskbarAutoHide();
            }
'@
    $source = Replace-Exactly $source '                process.Start();' @'
                string flags = Path.Combine(launch.WorkingDirectory, "fixture-taskbar-flags");
                File.AppendAllText(Path.Combine(launch.StateDirectory, "flags-at-launch.txt"),
                    (File.Exists(flags) ? File.ReadAllText(flags) : "1") + "\n");
                process.Start();
'@
    $source = Replace-Exactly $source 'RestoreDesktop(saved, owner, true, true);' `
        'ExplorerWorkDeferred = false; RestoreTaskbarAutoHide(saved);'
    $source = Replace-Exactly $source 'RestoreDesktop(saved, owner, workAreas, taskbars, autoHideIfOwned);' @'
            ExplorerWorkDeferred = false;
            if (taskbars || (autoHideIfOwned && OwnsTaskbarAutoHide())) RestoreTaskbarAutoHide(saved);
            if (taskbars) {
                RestoreSecondaryTaskbars(saved);
                TaskbarEventFixture.Restore(Environment.CurrentDirectory, saved);
            }
'@
    $source = Replace-Exactly $source @'
            using (var key = Registry.CurrentUser.OpenSubKey(ExplorerAdvanced)) {
                var value = key == null ? null : key.GetValue("MMTaskbarEnabled");
                return value is int ? (int?)(int)value : null;
            }
'@ @'
            string path = Path.Combine(Environment.CurrentDirectory, "fixture-mm-taskbar");
            return File.Exists(path) ? Int32.Parse(File.ReadAllText(path)) : 1;
'@
    $source = Replace-Exactly $source @'
            using (var key = Registry.CurrentUser.CreateSubKey(ExplorerAdvanced)) {
                if (value.HasValue) key.SetValue("MMTaskbarEnabled", value.Value, RegistryValueKind.DWord);
                else key.DeleteValue("MMTaskbarEnabled", false);
            }
            // Preserve Settings' notification semantics, outside the message pump.
            NotifyTraySettings();
'@ @'
            string path = Path.Combine(Environment.CurrentDirectory, "fixture-mm-taskbar");
            if (value.HasValue) File.WriteAllText(path, value.Value.ToString());
            else File.Delete(path);
'@
    $source = Replace-Exactly $source `
        'const string TaskbarCoordinationKey = @"Software\Caelestia\Windows\TaskbarSuppression";' `
        ('const string TaskbarCoordinationKey = @"Software\CaelestiaTest-' + $Token + '\TaskbarSuppression";')
    $source = Replace-Exactly $source 'Native.SuppressSecondaryTaskbars(saved, SaveSnapshot);' `
        'Native.SuppressSecondaryTaskbars(saved, SaveSnapshot); File.AppendAllText(Path.Combine(launch.StateDirectory, "takeover-actions.txt"), "secondary\n");'
    $source = Replace-Exactly $source 'Native.Hide(recordUnchanged);' `
        'File.AppendAllText(Path.Combine(launch.StateDirectory, "takeover-actions.txt"), "hide\n"); Native.Hide(recordUnchanged);'
    $source = Replace-Exactly $source 'if (!isolatedTest) Native.RestoreOwned(saved, -1, false, taskbarsChanged, preparingTaskbar);' `
        'Native.RestoreOwned(saved, -1, false, taskbarsChanged, preparingTaskbar);'
    $source = Replace-Exactly $source @'
            RestoreTaskbarState();
            if (!taskbarRestorePending) taskbarsChanged = preparingTaskbar = false;
'@ @'
            RestoreTaskbarState();
            if (taskbarsChanged) File.AppendAllText(Path.Combine(launch.StateDirectory, "takeover-actions.txt"), "release\n");
            if (!taskbarRestorePending) taskbarsChanged = preparingTaskbar = false;
'@
    $source = Replace-Exactly $source '                RestoreTaskbarState();' @'
                RestoreTaskbarState();
                if (taskbarsChanged) File.AppendAllText(Path.Combine(launch.StateDirectory, "takeover-actions.txt"), "session-end\n");
'@
    # Deliver the test through the message pump without depending on Windows
    # allowing one application to send another app's system session messages.
    $source = Replace-Exactly $source 'if (message.Msg == 0x02B1) { // WM_WTSSESSION_CHANGE' @'
            if (message.Msg == 0x8204) message.Msg = message.LParam.ToInt32();
            if (message.Msg == 0x02B1) { // WM_WTSSESSION_CHANGE
'@
    $source = Replace-Exactly $source `
        'return @"Local\CaelestiaDesktopTakeover-" + Process.GetCurrentProcess().SessionId;' `
        ('return @"' + $mutexName + '";')
    # Accept only qs.exe inside this disposable root, never the live shell
    # which also owns a Shell_TrayWnd and has the same process name.
    $source = Replace-Exactly $source `
        'return String.Equals(process.ProcessName, "explorer", StringComparison.OrdinalIgnoreCase);' `
        ('return String.Equals(process.ProcessName, "qs", StringComparison.OrdinalIgnoreCase) && process.MainModule.FileName.StartsWith(@"' + $CaseRoot + '\", StringComparison.OrdinalIgnoreCase);')
    $source = Replace-Exactly $source `
        '(name == "Shell_TrayWnd" || name == "Shell_SecondaryTrayWnd");' `
        'Explorer(owner);'
    # Keep the production cleanup order, replacing only the desktop mutation.
    # The real owner-filtered parked-window rescue still follows this marker.
    $source = Replace-Exactly $source @'
                if (!isolatedTest)
                    Native.RestoreOwned(saved, ownedPid, launch.RestoreWorkAreas, tookOver || adoptedUncleanBaseline, preparingTaskbar);
'@ @'
                Native.RestoreOwned(saved, ownedPid, launch.RestoreWorkAreas, tookOver || adoptedUncleanBaseline, preparingTaskbar);
                File.AppendAllText(Path.Combine(launch.StateDirectory, "restore-order.txt"), "desktop\n");
'@
    # A crash that restarts releases only the dead shell's AppBars: no full
    # desktop restore and no parked-window rescue before the new shell.
    $source = Replace-Exactly $source `
        'else if (!isolatedTest) Native.RestoreOwned(saved, ownedPid, launch.RestoreWorkAreas, false);' `
        'else File.AppendAllText(Path.Combine(launch.StateDirectory, "restore-order.txt"), "appbars\n");'
    $source = Replace-Exactly $source `
        'finally { Native.RescueParkedWindows(tilerMutex, rescueFilter); }' `
        'finally { Native.RescueParkedWindows(tilerMutex, rescueFilter); File.AppendAllText(Path.Combine(launch.StateDirectory, "restore-order.txt"), "rescue\n"); }'
    # Exercise a real cross-process blocked call through the production bound.
    # The HWND comes only from this test's hidden fake, never window discovery.
    $source = Replace-Exactly $source 'public sealed class Supervisor : NativeWindow, IDisposable {' @'
public static class HungExplorerFixture {
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr window, out uint owner);
    static readonly BoundedExplorerCall call = new BoundedExplorerCall();
    public static void Reconcile(string directory) {
        if (File.Exists(Path.Combine(directory, "notification-request")) &&
            Directory.GetFiles(directory, "slow-ready-*").Length == 3 &&
            !File.Exists(Path.Combine(directory, "notification-started"))) {
            Native.NotifyTraySettings();
            File.WriteAllText(Path.Combine(directory, "notification-started"), "started");
        }
        string path = Path.Combine(directory, "fake-window.txt");
        if (!File.Exists(path)) return;
        IntPtr window = new IntPtr(Int64.Parse(File.ReadAllText(path)));
        uint owner;
        GetWindowThreadProcessId(window, out owner);
        var region = Native.CaptureRegion(new Bar { Handle = window.ToInt64(), Owner = owner });
        if (region != null) Native.ApplyEmptyRegion(region);
        IntPtr result;
        if (call.Try(delegate { return SendMessage(window, 0x8001, IntPtr.Zero, IntPtr.Zero); }, out result)
            && result.ToInt64() == 42) File.WriteAllText(Path.Combine(directory, "fake-retried"), "ok");
    }
    public static void BlockWithProbe(string directory, int probePid) {
        if (!File.Exists(Path.Combine(directory, "block-supervisor"))) return;
        var window = new IntPtr(Int64.Parse(File.ReadAllText(Path.Combine(directory, "fake-window.txt"))));
        // Enter the synchronous call only after the watchdog owns a probe.
        File.WriteAllText(Path.Combine(directory, "blocked-probe-" + probePid), "");
        SendMessage(window, 0x8001, IntPtr.Zero, IntPtr.Zero);
    }
}
public sealed class Supervisor : NativeWindow, IDisposable {
'@
    $source = Replace-Exactly $source 'probeOutput = candidate.StandardOutput.ReadToEndAsync();' @'
                probeOutput = candidate.StandardOutput.ReadToEndAsync();
                HungExplorerFixture.BlockWithProbe(launch.WorkingDirectory, candidate.Id);
'@
    # Exercise the real dead-HWND selection, but intercept the native remove.
    # This test never queries the real AppBar journal or sends ABM_REMOVE.
    $source = Replace-Exactly $source '@"Software\Quickshell\AppBars"' ('@"' + $fixtureAppBarKey + '"')
    $source = Replace-Exactly $source 'if (!TryAppBar(1, AppBar(window), out ignored)) {' @'
                    ignored = 0;
                    File.AppendAllText("pipe-dead-appbars", window.ToInt64().ToString() + "\n");
                    if (ignored != 0) {
'@
    $source = Replace-Exactly $source 'void RestoreDesktop() {' @'
        void RestoreDesktop() {
            if (isolatedTest) Native.CleanupDeadAppBars(ownedPid);
'@
    $source += @'

namespace Caelestia.Takeover {
    public static class TaskbarEventFixture {
        public static void VerifyLiveness() {
            var policy = new ShellLiveness();
            long now = 100;
            policy.Reset(now);
            // A shell that never supported the probe cannot freeze.
            for (int i = 0; i < 20; i++) {
                now += ShellLiveness.ProbeIntervalMs;
                policy.Advance(now, true); policy.Issue(now);
                now += ShellLiveness.ProbeTimeoutMs;
                policy.Advance(now, true); policy.Expire(now);
            }
            if (policy.Armed || policy.Frozen || policy.Misses != 0) throw new Exception("Legacy shell armed detection.");
            string nonce = policy.Issue(now);
            if (policy.Accept("wrong") || !policy.Accept(nonce)) throw new Exception("Nonce matching failed.");
            policy.Issue(now);
            now += ShellLiveness.ProbeTimeoutMs;
            policy.Advance(now, true); policy.Expire(now);
            if (policy.Misses != 1) throw new Exception("Armed timeout was not counted.");
            // A paused session, no readiness or shutdown must clear all misses.
            policy.Advance(++now, false);
            if (policy.Misses != 0 || policy.Frozen || policy.Nonce != null) throw new Exception("Pause carried a miss.");
            nonce = policy.Issue(now);
            now += ShellLiveness.MaxTickGapMs + 1;
            if (policy.Advance(now, true) || policy.Misses != 0 || policy.Accept(nonce))
                throw new Exception("Suspend retained a probe or accepted a stale reply.");
            for (int i = 0; i < 5; i++) {
                now += ShellLiveness.ProbeIntervalMs;
                policy.Advance(now, true); policy.Issue(now);
                now += ShellLiveness.ProbeTimeoutMs;
                policy.Advance(now, true); policy.Expire(now);
            }
            if (policy.Frozen) throw new Exception("Fewer than six misses froze a child.");
            nonce = policy.Issue(now);
            if (!policy.Accept(nonce) || policy.Misses != 0 || policy.Frozen) throw new Exception("Recovering shell did not reset misses.");

            long window = ShellLiveness.FreezeWindowMs;
            policy.Accept(policy.Issue(now), 0, now, true);
            now += window - 1;
            policy.Accept(policy.Issue(now), 0, now, true);
            if (policy.Frozen) throw new Exception("Render freeze declared early.");
            now++;
            nonce = policy.Issue(now);
            if (policy.Accept("stale", 1, now, true)) throw new Exception("Stale frame accepted.");
            policy.Accept(nonce, 0, now, true);
            if (!policy.Frozen || !policy.RenderFrozen || policy.Misses != 0)
                throw new Exception("Healthy GUI pongs masked a stalled renderer.");
            policy.Accept(policy.Issue(now), 1, now, true);
            if (policy.Frozen || policy.RenderFrozen) throw new Exception("Swap did not clear freeze.");
            now += window;
            policy.Accept(policy.Issue(now), null, now, true);
            if (policy.Frozen || policy.Frame.HasValue) throw new Exception("Missing frame retained a deadline.");
            policy.Accept(policy.Issue(now), 1, now, true);
            if (policy.Frozen) throw new Exception("Hidden time counted against renderer.");
            now += window;
            policy.Accept(policy.Issue(now), 1, now, false);
            if (policy.Frozen || policy.Frame.HasValue) throw new Exception("Display-off armed detection.");
            policy.Accept(policy.Issue(now), 1, now, true);
            policy.Advance(++now, false);
            now += window;
            policy.Accept(policy.Issue(now), 1, now, true);
            if (policy.Frozen) throw new Exception("Locked time counted against renderer.");

            var diagnostics = new System.Collections.Generic.List<string>();
            policy.Diagnostic = diagnostics.Add;
            for (int minute = 1; minute <= 6; minute++) {
                now += ShellLiveness.ProbeIntervalMs;
                nonce = policy.Issue(now);
                policy.Accept("stale", null, now, true, "minimized");
                policy.Accept(nonce, null, now, true, minute < 3 ? "hidden" : "not-exposed");
                if (policy.Frozen || policy.RenderUnsampledMinutes != minute || policy.Frame.HasValue)
                    throw new Exception("Unsampled pongs must be diagnostic only.");
            }
            if (diagnostics.Count != 3 || !diagnostics[0].Contains("hidden") ||
                !diagnostics[1].Contains("not-exposed") || !diagnostics[2].Contains("minutes=4"))
                throw new Exception("Expected reason transitions and one threshold message.");
            policy.Accept(policy.Issue(now), 2, now, true);
            if (policy.RenderUnsampledMinutes != 0 || policy.RenderUnsampledReason != null)
                throw new Exception("Frame did not clear unsampled streak.");
            policy.Accept(policy.Issue(now), null, now, false, "hidden");
            policy.Accept(policy.Issue(now), null, now, true);
            if (policy.RenderUnsampledMinutes != 0 || diagnostics.Count != 3)
                throw new Exception("Display-off or legacy pong counted as unsampled.");
            policy.Accept(policy.Issue(now), null, now, true, "not-exposed");
            policy.Advance(++now, false);
            if (policy.RenderUnsampledMinutes != 0 || diagnostics.Count != 4)
                throw new Exception("Session pause did not end a fresh unsampled streak.");
        }
        public static void VerifyNotification() {
            var notification = new BoundedNotification();
            using (var entered = new ManualResetEvent(false))
            using (var release = new ManualResetEvent(false))
            using (var restored = new ManualResetEvent(false)) {
                var clock = Stopwatch.StartNew();
                notification.Request(delegate { entered.Set(); release.WaitOne(); });
                if (!entered.WaitOne(1000)) throw new Exception("Notification did not start.");
                notification.Request(delegate { restored.Set(); });
                if (clock.ElapsedMilliseconds > 500) throw new Exception("Notification caller exceeded its budget.");
                release.Set();
                if (!restored.WaitOne(1000)) throw new Exception("In-flight notification lost restore.");
            }
        }
        [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr window, int command);
        delegate bool EnumWindowsCallback(IntPtr window, IntPtr lparam);
        [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsCallback callback, IntPtr lparam);
        [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        static extern int GetWindowText(IntPtr window, System.Text.StringBuilder text, int count);
        [System.Runtime.InteropServices.DllImport("user32.dll")]
        static extern IntPtr SendMessageTimeout(IntPtr window, uint message, IntPtr w, IntPtr l, uint flags, uint milliseconds, out IntPtr result);
        public static bool SendSessionMessage(uint ownerPid, uint message, bool active) {
            IntPtr found = IntPtr.Zero;
            EnumWindowsCallback callback = delegate(IntPtr window, IntPtr lparam) {
                uint pid; GetWindowThreadProcessId(window, out pid);
                if (pid != ownerPid) return true;
                var text = new System.Text.StringBuilder(128);
                GetWindowText(window, text, text.Capacity);
                if (text.ToString() != "Caelestia desktop watchdog") return true;
                found = window;
                return false;
            };
            EnumWindows(callback, IntPtr.Zero);
            GC.KeepAlive(callback);
            if (found == IntPtr.Zero) return false;
            IntPtr result;
            return SendMessageTimeout(found, 0x8204, active ? new IntPtr(1) : IntPtr.Zero,
                new IntPtr(message), 2, 3000, out result) != IntPtr.Zero;
        }
        static IntPtr ReadHandle(string directory, string marker) {
            string path = Path.Combine(directory, marker);
            if (!File.Exists(path)) return IntPtr.Zero;
            // The ready name may already be visible while File.Move still
            // holds its delete handle.
            using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
            using (var reader = new StreamReader(file))
                return new IntPtr(Int64.Parse(reader.ReadToEnd()));
        }
        static Bar Observe(string directory, uint owner) {
            // Use the PID retained by the test instead of a second desktop-wide
            // search while the watchdog is changing window visibility and order.
            return Native.EventTaskbar(ReadHandle(directory, "taskbar-ready"), owner);
        }
        public static bool VisibilityIs(string directory, uint owner, bool visible) {
            var bar = Observe(directory, owner);
            // Missing or unowned is neither visible nor hidden.
            return bar != null && bar.Visible == visible;
        }
        public static bool HasRegion(string directory, uint owner) {
            var bar = Observe(directory, owner);
            var region = bar == null ? null : Native.CaptureRegion(bar);
            if (region == null) throw new Exception("Fake taskbar region could not be captured.");
            return region.RegionData != null;
        }
        static Bar Read(string directory) {
            var window = ReadHandle(directory, "taskbar-ready");
            if (window == IntPtr.Zero) return null;
            uint owner; GetWindowThreadProcessId(window, out owner);
            // Native.ExplorerTaskbarOwner uses the disposable-path identity
            // check injected above. Refuse any HWND outside this fixture.
            if (owner == 0 || Native.ExplorerTaskbarOwner() != owner) throw new Exception("Unowned fake taskbar.");
            return new Bar { Handle = window.ToInt64(), Owner = owner };
        }
        public static void Restore(string directory, Snapshot saved) {
            var bar = Read(directory);
            if (bar == null) return;
            foreach (var region in saved.Regions) Native.RestoreRegion(region);
            ShowWindowAsync(new IntPtr(bar.Handle), 8);
        }
        [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string name, string title);
        [System.Runtime.InteropServices.DllImport("user32.dll")]
        static extern uint GetWindowThreadProcessId(IntPtr window, out uint owner);
        [System.Runtime.InteropServices.DllImport("user32.dll")]
        static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
        public static void Verify(string directory, uint owner, uint decoyOwner) {
            var fake = ReadHandle(directory, "taskbar-ready");
            var decoy = ReadHandle(directory, "decoy-ready");
            uint fakePid, decoyPid;
            GetWindowThreadProcessId(fake, out fakePid);
            GetWindowThreadProcessId(decoy, out decoyPid);
            if (fakePid != owner || decoyPid != decoyOwner
                || !SetWindowPos(fake, decoy, 0, 0, 0, 0, 0x13))
                throw new Exception("Could not order the two verified fixture windows.");
            // Do not reorder any live windows. Among our two fixtures, require
            // the decoy before the accepted owner in the actual class lookup.
            uint firstOwner = 0;
            var candidate = IntPtr.Zero;
            while ((candidate = FindWindowEx(IntPtr.Zero, candidate, "Shell_TrayWnd", null)) != IntPtr.Zero) {
                uint pid; GetWindowThreadProcessId(candidate, out pid);
                if (pid == owner || pid == decoyOwner) { firstOwner = pid; break; }
            }
            if (firstOwner != decoyOwner) throw new Exception("Decoy did not precede the fake Explorer taskbar.");
            var real = Native.ExplorerTaskbar();
            uint actual;
            GetWindowThreadProcessId(real, out actual);
            if (actual != owner || Native.ExplorerTaskbarOwner() != owner)
                throw new Exception("Explorer lookup selected the decoy.");
            var actions = new List<TaskbarAction>();
            var policy = new TaskbarShowPolicy(Stopwatch.Frequency);
            var handler = new TaskbarShowHandler(policy, Native.EventTaskbar, Native.HideObserved, actions.Add);
            Native.WinEventCallback callback = delegate(IntPtr hook, uint type, IntPtr window, int obj, int child, uint thread, uint time) {
                handler.Handle(owner, window, obj, child, Stopwatch.GetTimestamp());
            };
            var binding = new TaskbarHookBinding(delegate(uint pid) { return Native.HookShows(pid, callback); }, Native.UnhookShows);
            using (binding) {
                binding.Refresh(owner, false);
                if (binding.Owner != owner) throw new Exception("Fake taskbar show hook failed.");
                // No timer or audit runs here. Both shows must reach the real
                // WinEvent callback and the production show-to-hide handler.
                for (int pass = 0; pass < 2; pass++) {
                    actions.Clear();
                    File.WriteAllText(Path.Combine(directory, "taskbar-show-" + pass), "show");
                    var clock = Stopwatch.StartNew();
                    while (!actions.Exists(a => a.Operation == "hide") && clock.ElapsedMilliseconds < 2000) {
                        Application.DoEvents(); Thread.Sleep(5);
                    }
                    var hidden = actions.Find(a => a.Operation == "hide");
                    if (hidden == null || hidden.Source != "event" || !hidden.ShowToHideMilliseconds.HasValue
                        || hidden.ShowToHideMilliseconds >= 2000)
                        throw new Exception("Taskbar re-show was not re-hidden by the event before the audit.");
                    while (Native.EventTaskbar(real, owner).Visible && clock.ElapsedMilliseconds < 2000) {
                        Application.DoEvents(); Thread.Sleep(5);
                    }
                    if (Native.EventTaskbar(real, owner).Visible) throw new Exception("Posted hide did not take effect.");
                }
            }
            GC.KeepAlive(callback);
            var bar = new Bar { Handle = real.ToInt64(), Owner = owner, Visible = true };
            policy.Reset();
            policy.RememberHide(bar, 0);
            bool entered;
            for (int i = 1; i <= 12; i++) {
                long now = i * Stopwatch.Frequency / 100;
                if (policy.AllowImmediate(bar, now, out entered)) policy.RememberHide(bar, now);
            }
            if (!policy.PollingRequired(Stopwatch.Frequency) || policy.PollingRequired(6 * Stopwatch.Frequency))
                throw new Exception("Fight-loop polling fallback changed.");
        }
    }
}
'@
    $boundary = [regex]::Match($source, '(?m)^                if \(!child.HasExited\) \{\r?$').Value
    $source = Replace-Exactly $source ($boundary + "`n") ("                if (isolatedTest) HungExplorerFixture.Reconcile(launch.WorkingDirectory);`n" + $boundary + "`n")
    return (Add-ExplorerCallRegression $source)
}
# Disposable copies isolate synchronization, Explorer identities and native
# restoration. Launcher IPC, Tick/Dispose and process discovery stay real.
# Fail closed before executing a copy if any injection no longer matches. Each
# lane owns a separate scripts directory so a case that rewrites the shared
# helper can never affect a sibling lane.
function Write-FixtureScripts([string]$Directory, [string]$Token, [string]$CaseRoot) {
    [IO.Directory]::CreateDirectory($Directory) | Out-Null
    foreach ($name in @('Start-Caelestia.ps1', 'Caelestia-InstallCommon.ps1', 'Caelestia-Versions.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $Directory
    }
    [IO.File]::WriteAllText((Join-Path $Directory 'DesktopTakeover.cs'), (New-PatchedSupervisorSource $Token $CaseRoot))
    $watch = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Watch-DesktopShell.ps1'))
    $watch = Replace-Exactly $watch `
        '[Caelestia.Takeover.Supervisor]::Run([IO.Path]::GetFullPath($LaunchSpec), $hideTaskbar, $restartOnCrash, ($suppression -ceq ''invisible''), $restartFrozenShell)' `
        ('[Caelestia.Takeover.Supervisor]::RunIsolatedTest([IO.Path]::GetFullPath($LaunchSpec), "' + $Token + '")')
    # Record the notice instead of opening a message box.
    $watch = Replace-Exactly $watch 'Start-CaelestiaFailureNotice $spec.StateDirectory' `
        '[IO.File]::AppendAllText((Join-Path $spec.StateDirectory "notice.txt"), "shown`n")'
    [IO.File]::WriteAllText((Join-Path $Directory 'Watch-DesktopShell.ps1'), $watch)
    $restore = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Restore-Desktop.ps1'))
    $restore = Replace-Exactly $restore '[Caelestia.Takeover.Native]::Restore($snapshot, 0)' `
        ('[Caelestia.Takeover.Native]::Restore($snapshot, 0)' + "`n" +
        '    [IO.File]::WriteAllText((Join-Path $PSScriptRoot "fixture-restored"), "restored")')
    $restore = Replace-Exactly $restore 'if ($RestartExplorer) {' 'if ($RestartExplorer) { throw "Explorer restart is forbidden in the fixture."'
    [IO.File]::WriteAllText((Join-Path $Directory 'Restore-Desktop.ps1'), $restore)
}
function Invoke-TaskbarsCase {
    $taskbars = Join-Path $root 'taskbars'
    [IO.Directory]::CreateDirectory($taskbars) | Out-Null
    $script:case = $taskbars
    $decoyExe = Join-Path $root 'decoy.exe'
    Copy-Item -LiteralPath $fake -Destination $decoyExe
    $decoy = Start-FixtureProcess $decoyExe '--decoy' $taskbars (Join-Path $taskbars 'decoy')
    Wait-Until { Test-Path -LiteralPath (Join-Path $taskbars 'decoy-ready') } 'Decoy taskbar did not start.'
    $taskbar = Start-FixtureProcess $fake '--taskbar' $taskbars (Join-Path $taskbars 'taskbar')
    Wait-Until {
        if ($taskbar.HasExited) { throw ('Fake taskbar exited: ' + [IO.File]::ReadAllText((Join-Path $taskbars 'taskbar.err'))) }
        Test-Path -LiteralPath (Join-Path $taskbars 'taskbar-ready')
    } 'Fake taskbar did not start.'
    [Caelestia.Takeover.TaskbarEventFixture]::Verify($taskbars, $taskbar.Id, $decoy.Id)
    [IO.File]::WriteAllText((Join-Path $taskbars 'taskbars-stop'), 'stop')
    Assert ($taskbar.WaitForExit(2000) -and $decoy.WaitForExit(2000)) 'Fake taskbars did not stop.'
    Write-Output 'PASS taskbar events: owner-checked lookup skips a first-in-order decoy; real show events re-hide twice without an audit; fight-loop fallback remains bounded.'
}
function Invoke-AutoHideRecoveryCase {
    $case = Join-Path $root 'auto-hide-recovery'
    $profile = Join-Path $case 'profile'
    $flags = Join-Path $case 'fixture-taskbar-flags'
    $writes = Join-Path $case 'fixture-taskbar-writes'
    $marker = Join-Path $case 'fixture-auto-hide-owned'
    $script:case = $case
    $latest = $null
    $time = [DateTime]::UtcNow.AddMinutes(-1)
    foreach ($entry in @('older', 'latest', 'live', 'clean')) {
        $state = Join-Path $profile "runtime\supervisor-$entry"
        [IO.Directory]::CreateDirectory($state) | Out-Null
        $file = Join-Path $state 'desktop-before.json'
        $value = if ($entry -eq 'latest') { 1 } else { 0 }
        [IO.File]::WriteAllText($file, '{"TaskbarFlags":' + $value + ',"TaskbarFlagsSaved":true}')
        [IO.File]::SetLastWriteTimeUtc($file, $time)
        $time = $time.AddSeconds(1)
        if ($entry -eq 'latest') { $latest = $file }
        if ($entry -in @('live', 'clean')) {
            @{ phase = $(if ($entry -eq 'live') { 'running' } else { 'clean-exit' }); watchdogPid = $PID } |
                ConvertTo-Json | Set-Content -LiteralPath (Join-Path $state 'watchdog.json')
        }
    }
    $runtime = Join-Path $profile 'runtime'
    $status = Join-Path $runtime 'supervisor-latest\watchdog.json'
    foreach ($invalid in @('null', '[]', '{"watchdogPid":{}}', '{"watchdogPid":2147483648}', '{"phase":')) {
        [IO.File]::WriteAllText($status, $invalid)
        Assert ([Caelestia.Takeover.Supervisor]::FindUnrestoredSnapshot($runtime) -eq $latest) `
            "Malformed status blocked recovery of the newest inactive snapshot: $invalid"
    }
    $restoreArgs = '-NoProfile -File "' + $scripts + '\Restore-Desktop.ps1"'
    [IO.File]::WriteAllText($flags, '0')
    $restore = Start-FixtureProcess $powershell ($restoreArgs + ' -ProfileRoot "' + $profile + '"') $case (Join-Path $case 'latest')
    Assert ($restore.WaitForExit(10000) -and $restore.ExitCode -eq 0) ('Snapshot recovery failed: ' + (Get-Content -LiteralPath (Join-Path $case 'latest.err') -Raw))
    Assert ([IO.File]::ReadAllText($flags) -eq '1' -and (Test-Path -LiteralPath ($latest + '.restored'))) `
        'No-path recovery did not restore and retire the newest inactive snapshot.'
    $profileArgs = $restoreArgs + ' -ProfileRoot "' + $profile + '"'
    [IO.File]::WriteAllText($flags, '5')
    $restore = Start-FixtureProcess $powershell $profileArgs $case (Join-Path $case 'user-owned')
    Assert ($restore.WaitForExit(10000) -and $restore.ExitCode -eq 0) 'Emergency recovery failed without a snapshot.'
    Assert ([IO.File]::ReadAllText($flags) -eq '5' -and @(Get-Content -LiteralPath $writes).Count -eq 1) `
        'Emergency recovery wrote to user-owned auto-hide.'
    [IO.File]::WriteAllText($marker, '')
    $restore = Start-FixtureProcess $powershell $profileArgs $case (Join-Path $case 'caelestia-owned')
    Assert ($restore.WaitForExit(10000) -and $restore.ExitCode -eq 0) 'Owned emergency recovery failed.'
    Assert ([IO.File]::ReadAllText($flags) -eq '4' -and -not (Test-Path -LiteralPath $marker)) `
        'Emergency recovery failed to clear only the owned auto-hide bit and marker.'
    Write-Output 'PASS auto-hide recovery: newest inactive snapshot wins; emergency recovery preserves user-owned auto-hide.'
}
function Invoke-PipeCase([string]$Mode) {
        $case = Join-Path $root $mode
        $script:case = $case
        $prefix = Join-Path $case 'prefix'
        $state = Join-Path $case 'state'
        [IO.Directory]::CreateDirectory($prefix) | Out-Null
        [IO.Directory]::CreateDirectory($state) | Out-Null
        Copy-Item -LiteralPath $fake -Destination (Join-Path $prefix 'qs.exe')
        [IO.File]::WriteAllText((Join-Path $prefix 'mode.txt'), $mode)
        $spec = Join-Path $state 'launch.json'
        $statusPath = Join-Path $state 'watchdog.json'
        $script:statusPath = $statusPath
        @{
            Executable = (Join-Path $prefix 'qs.exe'); Arguments = '--child'; WorkingDirectory = $case
            StateDirectory = $state; Environment = @{}; StdoutPath = (Join-Path $state 'shell.out')
            StderrPath = (Join-Path $state 'shell.err')
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $spec -Encoding UTF8
        if ($mode -eq 'pipe-valid') {
            $flags = Join-Path $case 'fixture-taskbar-flags'
            $writes = Join-Path $case 'fixture-taskbar-writes'
            $marker = Join-Path $case 'fixture-auto-hide-owned'
            [IO.File]::WriteAllText($flags, '4')
            $taskbar = Start-FixtureProcess $fake '--taskbar' $case (Join-Path $case 'taskbar')
            Wait-Until { Test-Path -LiteralPath (Join-Path $case 'taskbar-ready') } 'Pipe taskbar did not start.'
            [IO.File]::WriteAllText((Join-Path $case 'taskbar-show-0'), 'show')
            Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $true) } 'Pipe taskbar did not show.'
        }
        $watchdog = Start-FixtureProcess $powershell `
            ('-NoProfile -Sta -File "' + $scripts + '\Watch-DesktopShell.ps1" -LaunchSpec "' + $spec + '"') `
            $case (Join-Path $case 'watchdog')
        $watchdogs.Add($watchdog)
        if ($mode -eq 'pipe-valid') {
            Wait-Until { @(Get-PipeEvents $case 'welcome').Count -eq 1 } 'Pipe hello did not receive v1 welcome.'
            $welcome = Get-PipeEvents $case 'welcome'
            Assert ($welcome.v -eq 1 -and $welcome.hideTaskbar -and -not $welcome.taskbarTakenOver -and
                $welcome.explorerPid -eq $taskbar.Id -and $welcome.explorerEpoch -gt 0 -and
                $welcome.explorerHwnd -eq [long](Get-Content -LiteralPath (Join-Path $case 'taskbar-ready') -Raw)) 'Welcome had incorrect takeover or Explorer identity.'
            $s = Read-CaelestiaSupervisorStatus $statusPath
            Assert ($s.phase -in @('starting', 'waiting-ready') -and -not $s.shellReady) 'The handshake alone made the child ready.'
            [IO.File]::WriteAllText((Join-Path $case 'pipe-ready'), 'ready')
            Wait-Until {
                $s = Read-CaelestiaSupervisorStatus $statusPath
                $s.phase -eq 'running' -and $s.shellReady -and $s.livenessSupported
            } 'Pipe lifecycle ready or GUI pong was ignored.'
            $owner = [int](Read-CaelestiaSupervisorStatus $statusPath).shellPid
            $journal = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($fixtureAppBarKey)
            try {
                foreach ($entry in @('pipe-journal-only', 'pipe-journal-and-pipe')) {
                    $handle = [long](Get-Content -LiteralPath (Join-Path $case $entry) -Raw)
                    $journal.SetValue($handle.ToString('x'), $owner, [Microsoft.Win32.RegistryValueKind]::DWord)
                }
            } finally { $journal.Dispose() }
            Wait-Until { @(Get-PipeEvents $case 'explorer_settled').Count -eq 1 } 'Initial Explorer settlement was not sent.'
            $settled = Get-PipeEvents $case 'explorer_settled'
            Assert ($settled.taskbarSuppressed -and $settled.explorerEpoch -eq $welcome.explorerEpoch -and
                [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $false)) 'Explorer settled before taskbar suppression.'
            Assert (@(Get-PipeEvents $case 'takeover' | Where-Object takenOver).Count -ge 1) 'Takeover transition was not sent.'
            Assert ([IO.File]::ReadAllText($flags) -eq '5' -and (Test-Path -LiteralPath $marker) -and
                (Get-Content -LiteralPath $writes -Raw).Trim() -eq '5') 'Takeover did not set only the auto-hide bit once.'
            $taskbarCreated = [Caelestia.Takeover.Native]::RegisterWindowMessage('TaskbarCreated')
            [IO.File]::WriteAllText($flags, '4')
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::SendSessionMessage($watchdog.Id, $taskbarCreated, $false)) 'Could not send same-owner TaskbarCreated.'

            [IO.File]::WriteAllText((Join-Path $case 'pipe-pause'), 'pause')
            Wait-Until { Test-Path -LiteralPath (Join-Path $case "pause-seen-$owner") } 'Supervisor did not apply pipe pause.'
            $sent = [IO.Directory]::GetFiles($case, 'pipe-ping-*').Length
            Start-Sleep -Milliseconds 1000
            Assert ([IO.Directory]::GetFiles($case, 'pipe-ping-*').Length -eq $sent) 'Probes continued while paused over the pipe.'
            $before = [IO.Directory]::GetFiles($case, 'pipe-pong-*').Length
            [IO.File]::WriteAllText((Join-Path $case 'pipe-resume'), 'active')
            Wait-Until {
                [IO.Directory]::GetFiles($case, 'pipe-ping-*').Length -gt $sent -and
                [IO.Directory]::GetFiles($case, 'pipe-pong-*').Length -gt $before
            } 'Pipe active did not resume GUI probes.'
            [IO.File]::WriteAllText((Join-Path $case 'stall'), 'stall')
            Wait-Until { Test-Path -LiteralPath (Join-Path $case 'pipe-stall-seen') } 'Pipe fixture did not acknowledge the stall.'
            Wait-Until { (Read-CaelestiaSupervisorStatus $statusPath).livenessMisses -gt 0 } 'The unpumped fixture still answered pipe pings.'
            $before = [IO.Directory]::GetFiles($case, 'pipe-pong-*').Length
            Remove-Item -LiteralPath (Join-Path $case 'stall')
            Wait-Until {
                [IO.Directory]::GetFiles($case, 'pipe-pong-*').Length -gt $before -and
                (Read-CaelestiaSupervisorStatus $statusPath).livenessMisses -eq 0
            } 'A resumed GUI did not clear pipe misses.'

            [IO.File]::WriteAllText((Join-Path $case 'taskbars-stop'), 'stop')
            Assert ($taskbar.WaitForExit(2000)) 'Original pipe taskbar did not stop.'
            Remove-Item -LiteralPath @((Join-Path $case 'taskbars-stop'), (Join-Path $case 'taskbar-ready'))
            $taskbar = Start-FixtureProcess $fake '--taskbar' $case (Join-Path $case 'taskbar-restarted')
            Wait-Until { @(Get-PipeEvents $case 'explorer_settled').Count -ge 2 } 'Replacement Explorer never settled.'
            Assert ([IO.File]::ReadAllText($flags) -eq '4' -and @(Get-Content -LiteralPath $writes).Count -eq 1) `
                'Audit, Explorer polling or a same-owner broadcast reasserted auto-hide.'
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::SendSessionMessage($watchdog.Id, $taskbarCreated, $false)) 'Could not send replacement TaskbarCreated.'
            Wait-Until { @(Get-Content -LiteralPath $writes).Count -eq 2 } 'New Explorer broadcast did not reapply auto-hide.'
            Assert ([IO.File]::ReadAllText($flags) -eq '5') 'Explorer restart did not preserve the other state bits.'
            $replacement = @(Get-PipeEvents $case 'explorer_settled')[-1]
            Assert ($replacement.explorerEpoch -eq $settled.explorerEpoch + 1 -and $replacement.explorerPid -eq $taskbar.Id -and
                $replacement.taskbarSuppressed -and [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $false)) 'Explorer restart did not reconcile once before settling.'
            Assert (-not (Test-Path -LiteralPath (Join-Path $prefix 'legacy-probes.txt'))) 'Authenticated liveness spawned a legacy probe.'
            Assert (-not (Test-Path -LiteralPath (Join-Path $case 'pipe-dead-appbars'))) 'The supervisor attempted cleanup while the pipe child was alive.'

            # Session-end messages are sent only to this watchdog's hidden
            # window. Querying shutdown restores the fixture taskbar at once;
            # a cancelled session re-applies suppression so the rest of the
            # lifecycle test continues under the same desktop state.
            $preference = Join-Path $case 'fixture-mm-taskbar'
            Assert ([IO.File]::ReadAllText($preference) -eq '0') 'Takeover did not suppress the secondary taskbar preference.'
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::SendSessionMessage($watchdog.Id, 0x0011, $true)) 'Could not target the supervisor session-end window.'
            Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $true) } 'WM_QUERYENDSESSION did not restore the taskbar immediately.'
            Assert ([IO.File]::ReadAllText($flags) -eq '4' -and -not (Test-Path -LiteralPath $marker)) 'WM_QUERYENDSESSION did not restore auto-hide.'
            Assert ([IO.File]::ReadAllText($preference) -eq '1') 'WM_QUERYENDSESSION did not restore MMTaskbarEnabled.'
            Wait-Until { (Test-Path -LiteralPath (Join-Path $state 'takeover-actions.txt')) -and ((Get-Content -LiteralPath (Join-Path $state 'takeover-actions.txt') -Raw) -match 'session-end') } 'Session-end restore did not use the durable snapshot path.'
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::SendSessionMessage($watchdog.Id, 0x0016, $false)) 'Could not target the supervisor session-cancel window.'
            Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $false) } 'A cancelled session did not re-suppress the taskbar.'
            Assert ([IO.File]::ReadAllText($flags) -eq '5' -and (Test-Path -LiteralPath $marker)) 'A cancelled session did not retake auto-hide.'
            Assert ([IO.File]::ReadAllText($preference) -eq '0') 'A cancelled session did not re-suppress MMTaskbarEnabled.'
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::SendSessionMessage($watchdog.Id, 0x0016, $true)) 'Could not target the supervisor for confirmed session end.'
            Assert ([IO.File]::ReadAllText($preference) -eq '1') 'WM_ENDSESSION did not restore MMTaskbarEnabled.'
            Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $true) } 'WM_ENDSESSION did not leave the taskbar visible.'
            Assert ([IO.File]::ReadAllText($flags) -eq '4' -and -not (Test-Path -LiteralPath $marker)) 'WM_ENDSESSION did not restore auto-hide.'
            Write-Output 'PASS taskbar takeover: auto-hide changes only on entry, new-Explorer broadcast and session-end transitions.'
        } else {
            Wait-Until { Test-Path -LiteralPath (Join-Path $case 'pipe-rejected') } 'Invalid pipe hello was not disconnected.'
            Wait-Until {
                $s = Read-CaelestiaSupervisorStatus $statusPath
                $s.phase -eq 'running' -and $s.shellReady -and $s.livenessSupported
            } 'Rejected hello did not fall back to stdout readiness and GUI IPC.'
            Assert (Test-Path -LiteralPath (Join-Path $prefix 'legacy-probes.txt')) 'Rejected hello did not launch a legacy probe.'
        }
        [IO.File]::WriteAllText((Join-Path $case 'pipe-exit'), 'exit')
        Assert ($watchdog.WaitForExit(10000) -and $watchdog.ExitCode -eq 0) 'Pipe child did not shut down cleanly.'
        if ($mode -eq 'pipe-valid') {
            $dead = @(Get-Content -LiteralPath (Join-Path $case 'pipe-dead-appbars'))
            $expected = foreach ($entry in @('pipe-lease-kept', 'pipe-journal-only', 'pipe-journal-and-pipe')) {
                Get-Content -LiteralPath (Join-Path $case $entry) -Raw
            }
            Assert ($dead.Count -eq 3 -and -not (Compare-Object $expected $dead)) 'Dead AppBar cleanup did not merge the registry and leases exactly once or removed a released lease.'
            $journal = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($fixtureAppBarKey)
            try { Assert ($journal.ValueCount -eq 0) 'AppBar cleanup left stale entries in the disposable journal.' }
            finally { $journal.Dispose() }
            [IO.File]::WriteAllText((Join-Path $case 'taskbars-stop'), 'stop')
            Assert ($taskbar.WaitForExit(2000)) 'Replacement pipe taskbar did not stop.'
        } else {
            Assert (-not (Test-Path -LiteralPath (Join-Path $case 'fixture-taskbar-writes')) -and
                -not (Test-Path -LiteralPath (Join-Path $case 'fixture-auto-hide-owned'))) `
                'Startup or takeover wrote to an already-enabled user setting.'
        }
        Write-Output "PASS $mode`: v1 pipe lifecycle, liveness and cleanup or clean legacy fallback."
}
function Invoke-ReadinessCase([string]$Mode) {
        $case = Join-Path $root ('readiness-' + $mode)
        $script:case = $case
        $prefix = Join-Path $case 'prefix'
        $profile = Join-Path $case 'profile'
        $state = Join-Path $profile 'runtime\supervisor-fixture'
        [IO.Directory]::CreateDirectory($prefix) | Out-Null
        [IO.Directory]::CreateDirectory($state) | Out-Null
        $flags = Join-Path $case 'fixture-taskbar-flags'
        $marker = Join-Path $case 'fixture-auto-hide-owned'
        $writes = Join-Path $case 'fixture-taskbar-writes'
        $flagsAtLaunch = Join-Path $state 'flags-at-launch.txt'
        [IO.File]::WriteAllText($flags, '4')
        if ($mode -eq 'controlled') {
            $prior = Join-Path $profile 'runtime\supervisor-prior'
            [IO.Directory]::CreateDirectory($prior) | Out-Null
            [IO.File]::WriteAllText((Join-Path $prior 'desktop-before.json'), '{"TaskbarFlags":2,"TaskbarFlagsSaved":true}')
            # Reproduce the zero-filled heartbeat left after an unexpected shutdown.
            [IO.File]::WriteAllBytes((Join-Path $prior 'watchdog.json'), [byte[]]::new(515))
        }
        if ($mode -ne 'launch-error') {
            Copy-Item -LiteralPath $fake -Destination (Join-Path $prefix 'qs.exe')
        }
        $childMode = if ($mode -eq 'stop-before-ready') { 'never-ready' } else { $mode }
        [IO.File]::WriteAllText((Join-Path $prefix 'mode.txt'), $childMode)
        $taskbar = Start-FixtureProcess $fake '--taskbar' $case (Join-Path $case 'taskbar')
        Wait-Until { Test-Path -LiteralPath (Join-Path $case 'taskbar-ready') } 'Readiness taskbar did not start.'
        [IO.File]::WriteAllText((Join-Path $case 'taskbar-show-0'), 'show')
        Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $true) } 'Readiness taskbar did not show.'
        $spec = Join-Path $state 'launch.json'
        @{
            Executable = (Join-Path $prefix 'qs.exe'); Arguments = '--child'; WorkingDirectory = $case
            StateDirectory = $state; Environment = @{}
            # No stdout destination proves readiness still drains when logging
            # is disabled. Other cases exercise the normal persisted log path.
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $spec -Encoding UTF8
        $statusPath = Join-Path $state 'watchdog.json'
        $script:statusPath = $statusPath
        $actions = Join-Path $state 'takeover-actions.txt'
        $watchdog = Start-FixtureProcess $powershell `
            ('-NoProfile -Sta -File "' + $scripts + '\Watch-DesktopShell.ps1" -LaunchSpec "' + $spec + '"') `
            $case (Join-Path $case 'watchdog')
        $watchdogs.Add($watchdog)
        if ($mode -eq 'controlled') {
            Wait-Until {
                try {
                    $s = Read-CaelestiaSupervisorStatus $statusPath
                    $s.phase -eq 'starting' -and $s.shellPid -gt 0
                } catch { $false }
            } 'Cold child did not publish starting.'
            $owned = [Diagnostics.Process]::GetProcessById((Read-CaelestiaSupervisorStatus $statusPath).shellPid)
            $null = $owned.Handle
            $children.Add($owned)
            Assert ((Get-Content -LiteralPath $flagsAtLaunch) -eq '5' -and (Test-Path -LiteralPath $marker)) `
                'Auto-hide was not enabled before Process.Start.'
            Assert (-not (Test-Path -LiteralPath $actions)) 'Taskbar suppression ran before readiness.'
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $true)) 'Taskbar hidden before readiness.'
            Assert (-not [Caelestia.Takeover.TaskbarEventFixture]::HasRegion($case, $taskbar.Id)) 'Invisible region applied before readiness.'
            # A slow first frame is not a fixed startup sleep.
            Start-Sleep -Milliseconds 1200
            Assert ((Read-CaelestiaSupervisorStatus $statusPath).phase -eq 'starting') 'Slow start reported running.'
            [IO.File]::WriteAllText((Join-Path $case 'ready-1'), 'draw')
            Wait-Until { (Read-CaelestiaSupervisorStatus $statusPath).phase -eq 'running' } 'First frame did not publish running.'
            Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $false) } 'Ready taskbar not hidden.'
            Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::HasRegion($case, $taskbar.Id) } 'Ready taskbar did not get its invisible region.'
            $s = Read-CaelestiaSupervisorStatus $statusPath
            Assert ($s.shellReady -and $s.taskbarTakenOver) 'Running status lacks readiness/takeover.'
            $baseline = Get-Content -LiteralPath (Join-Path $state 'desktop-before.json') -Raw | ConvertFrom-Json
            Assert ($baseline.TaskbarFlags -eq 2 -and [IO.File]::ReadAllText($flags) -eq '5') `
                'Takeover did not preserve both the adopted baseline and the live non-auto-hide bits.'
            [IO.File]::WriteAllText((Join-Path $case 'reload-dip'), 'dip')
            Wait-Until { Test-Path -LiteralPath (Join-Path $case 'dip-seen') } 'Reload dip not emitted.'
            Start-Sleep -Milliseconds 2300
            Assert ((Read-CaelestiaSupervisorStatus $statusPath).phase -eq 'running') 'Reload dropped the process readiness latch.'
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $false)) 'Reload flashed the taskbar.'
            Assert ((Get-Content -LiteralPath $actions -Raw) -notmatch 'release') 'Reload released takeover.'
            $restartClock = [Diagnostics.Stopwatch]::StartNew()
            [IO.File]::WriteAllText((Join-Path $case 'exit-1'), 'crash')
            Wait-Until {
                $s = Read-CaelestiaSupervisorStatus $statusPath
                $s.phase -eq 'starting' -and $s.quickCrashes -eq 1 -and $s.shellPid -gt 0
            } 'Immediate restart did not wait for its own first frame.'
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $false)) 'Immediate restart flashed Explorer.'
            Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $true) } 'Slow restart did not return Explorer after grace.'
            Assert ([IO.File]::ReadAllText($flags) -eq '2' -and -not (Test-Path -LiteralPath $marker)) 'Release did not restore the adopted auto-hide baseline.'
            Assert (-not [Caelestia.Takeover.TaskbarEventFixture]::HasRegion($case, $taskbar.Id)) 'Restart grace returned a taskbar with its invisible region still applied.'
            Assert ($restartClock.ElapsedMilliseconds -ge 1200 -and $restartClock.ElapsedMilliseconds -lt 2700) 'Restart takeover grace was not the fixture grace plus a pump tick/cleanup allowance.'
            $s = Read-CaelestiaSupervisorStatus $statusPath
            Assert ($s.phase -eq 'starting' -and -not $s.taskbarTakenOver -and -not $s.shellReady) 'Slow restart status is not starting/visible.'
            [IO.File]::WriteAllText((Join-Path $case 'ready-2'), 'draw')
            Wait-Until { (Read-CaelestiaSupervisorStatus $statusPath).phase -eq 'running' } 'Replacement did not become ready.'
            Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $false) } 'Ready replacement did not retake Explorer.'
            Assert ([IO.File]::ReadAllText($flags) -eq '3') 'Re-entering takeover did not set auto-hide.'
            [IO.File]::WriteAllText((Join-Path $case 'exit-2'), 'crash')
            Wait-Until { (Read-CaelestiaSupervisorStatus $statusPath).phase -eq 'restart-backoff' } 'Second quick crash did not back off.'
            Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $true) } 'Backoff did not return Explorer.'
            Wait-Until {
                $s = Read-CaelestiaSupervisorStatus $statusPath
                $s.phase -eq 'starting' -and $s.quickCrashes -eq 2
            } 'Backoff replacement did not publish starting.'
            Assert (((Get-Content -LiteralPath $flagsAtLaunch) -join ',') -eq '5,5,3') `
                'A restart did not enable auto-hide before Process.Start.'
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $true)) 'Backoff replacement hid Explorer before ready.'
            [IO.File]::WriteAllText((Join-Path $case 'ready-3'), 'draw')
            Wait-Until { (Read-CaelestiaSupervisorStatus $statusPath).phase -eq 'running' } 'Backoff replacement did not report running.'
            $event = [Threading.EventWaitHandle]::OpenExisting($mutexName + '-Recovery')
            try { $null = $event.Set() } finally { $event.Dispose() }
            Assert ($watchdog.WaitForExit(12000)) 'Controlled child did not stop within bounded recovery.'
            Assert ([IO.File]::ReadAllText($flags) -eq '2' -and -not (Test-Path -LiteralPath $marker)) 'Recovered stop did not restore the adopted auto-hide baseline.'
        } elseif ($mode -eq 'never-ready') {
            Wait-Until {
                try { (Read-CaelestiaSupervisorStatus $statusPath).phase -eq 'waiting-ready' } catch { $false }
            } 'Live never-ready child did not report waiting-ready.'
            $s = Read-CaelestiaSupervisorStatus $statusPath
            $owned = [Diagnostics.Process]::GetProcessById($s.shellPid)
            $null = $owned.Handle
            $children.Add($owned)
            Assert ((Get-Content -LiteralPath $flagsAtLaunch) -eq '5' -and
                ((Get-Content -LiteralPath $writes) -join ',') -eq '5,4' -and
                -not (Test-Path -LiteralPath $marker)) 'Readiness timeout did not restore the flags without taking over.'
            Assert (@(Get-CaelestiaSupervisors $profile).Count -eq 1) 'Discovery lost a waiting-ready owner.'
            $heartbeat = $s.utc
            Wait-Until { (Read-CaelestiaSupervisorStatus $statusPath).utc -ne $heartbeat } 'Waiting-ready stopped heartbeating.'
            Repair-CaelestiaStaleSupervisors $profile
            # Longer than the 2.5 s fixture readiness budget, so the deadline
            # has fully elapsed. No replacement may appear, even while strict
            # first-frame readiness stays absent.
            Start-Sleep -Milliseconds 3500
            $s = Read-CaelestiaSupervisorStatus $statusPath
            Assert (-not $owned.HasExited -and -not $watchdog.HasExited -and $s.shellPid -eq $owned.Id) 'Readiness deadline or healthy-owner repair stopped/replaced a live child.'
            Assert ($s.phase -eq 'waiting-ready' -and $s.quickCrashes -eq 0 -and -not $s.forcedChildTermination) 'Missing readiness counted as a crash.'
            # ConvertFrom-Json already yields a DateTime under PowerShell 7;
            # parsing its string form reinterprets UTC ticks as local time.
            $heartbeatAge = ([DateTime]::UtcNow - (ConvertTo-CaelestiaStatusUtc $s.utc).UtcDateTime).TotalSeconds
            Assert ($heartbeatAge -ge -2 -and $heartbeatAge -lt 3) "Waiting-ready heartbeat age out of range: $heartbeatAge"
            Assert (-not (Test-Path -LiteralPath $actions) -and
                [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $true) -and
                -not [Caelestia.Takeover.TaskbarEventFixture]::HasRegion($case, $taskbar.Id)) 'Waiting-ready touched Explorer.'
            Assert (@(Get-Content -LiteralPath (Join-Path $prefix 'child-starts.txt')).Count -eq 1) 'Missing readiness restarted its live child.'
            [IO.File]::WriteAllText((Join-Path $case 'ready-1'), 'very late draw')
            Wait-Until { (Read-CaelestiaSupervisorStatus $statusPath).phase -eq 'running' } 'Very late readiness was ignored.'
            Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $false) } 'Very late readiness did not take over.'
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::HasRegion($case, $taskbar.Id)) 'Very late readiness did not apply invisible suppression.'
            Assert ((Read-CaelestiaSupervisorStatus $statusPath).shellPid -eq $owned.Id) 'Very late readiness used a replacement child.'
            $event = [Threading.EventWaitHandle]::OpenExisting($mutexName + '-Recovery')
            try { $null = $event.Set() } finally { $event.Dispose() }
            Assert ($watchdog.WaitForExit(12000)) 'Explicit stop of a late-ready child did not finish.'
            Assert (((Get-Content -LiteralPath $writes) -join ',') -eq '5,4,5,4' -and
                -not (Test-Path -LiteralPath $marker)) 'Late readiness or clean stop did not reconcile auto-hide.'
        } elseif ($mode -eq 'stop-before-ready') {
            Wait-Until {
                try { (Read-CaelestiaSupervisorStatus $statusPath).shellPid -gt 0 } catch { $false }
            } 'Cold child did not start for pre-readiness session test.'
            $owned = [Diagnostics.Process]::GetProcessById((Read-CaelestiaSupervisorStatus $statusPath).shellPid)
            $null = $owned.Handle
            $children.Add($owned)
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::SendSessionMessage($watchdog.Id, 0x0011, $true)) `
                'Could not send pre-readiness session query.'
            Wait-Until { ([IO.File]::ReadAllText($flags) -eq '4') -and -not (Test-Path -LiteralPath $marker) } `
                'Session query did not restore flags before readiness.'
            Assert ([Caelestia.Takeover.TaskbarEventFixture]::SendSessionMessage($watchdog.Id, 0x0016, $false)) `
                'Could not cancel pre-readiness session end.'
            Wait-Until { ([IO.File]::ReadAllText($flags) -eq '5') -and (Test-Path -LiteralPath $marker) } `
                'Cancelled session end did not re-enable auto-hide for the starting child.'
            $event = [Threading.EventWaitHandle]::OpenExisting($mutexName + '-Recovery')
            try { $null = $event.Set() } finally { $event.Dispose() }
            Assert ($watchdog.WaitForExit(12000) -and (Read-CaelestiaSupervisorStatus $statusPath).phase -eq 'recovered') `
                'Explicit stop before readiness did not finish.'
            Assert (((Get-Content -LiteralPath $writes) -join ',') -eq '5,4,5,4' -and
                -not (Test-Path -LiteralPath $marker) -and -not (Test-Path -LiteralPath $actions)) `
                'Stop before readiness did not restore only the owned preference.'
        } elseif ($mode -eq 'launch-error') {
            Assert ($watchdog.WaitForExit(25000)) 'Process.Start exception did not stop the supervisor.'
            $s = Read-CaelestiaSupervisorStatus $statusPath
            Assert ($s.phase -eq 'watchdog-error' -and -not $s.shellReady -and -not $s.taskbarTakenOver -and $watchdog.ExitCode -ne 0) `
                'Process.Start exception did not report failed startup.'
            Assert ((Get-Content -LiteralPath $flagsAtLaunch) -eq '5' -and ((Get-Content -LiteralPath $writes) -join ',') -eq '5,4' -and
                -not (Test-Path -LiteralPath $marker) -and -not (Test-Path -LiteralPath $actions)) `
                'Process.Start exception did not restore only the owned preference.'
        } else {
            Assert ($watchdog.WaitForExit(25000)) 'Exited unready child did not exhaust the failed-start policy.'
            $s = Read-CaelestiaSupervisorStatus $statusPath
            Assert ($s.phase -eq 'crash-give-up' -and $s.quickCrashes -eq 3 -and $watchdog.ExitCode -ne 0) 'Unready start was accepted or skipped crash policy.'
            Assert (-not (Test-Path -LiteralPath $actions)) 'Never-ready child changed taskbars.'
            Assert (-not $s.shellReady -and -not $s.taskbarTakenOver) 'Failed start status claims readiness/takeover.'
            Assert (@(Get-Content -LiteralPath (Join-Path $prefix 'child-starts.txt')).Count -eq 3) 'Failed start did not use existing retry count.'
            Assert (((Get-Content -LiteralPath $flagsAtLaunch) -join ',') -eq '5,5,5' -and
                ((Get-Content -LiteralPath $writes) -join ',') -eq '5,4,5,4,5,4' -and
                -not (Test-Path -LiteralPath $marker)) 'Early crashes did not restore the flags on retry and give-up.'
        }
        Wait-Until { [Caelestia.Takeover.TaskbarEventFixture]::VisibilityIs($case, $taskbar.Id, $true) } 'Terminal stop failed to restore the original taskbar.'
        Assert (-not [Caelestia.Takeover.TaskbarEventFixture]::HasRegion($case, $taskbar.Id)) 'Terminal stop changed the original taskbar region.'
        [IO.File]::WriteAllText((Join-Path $case 'taskbars-stop'), 'stop')
        Assert ($taskbar.WaitForExit(2000)) 'Readiness taskbar did not stop.'
        Write-Output "PASS readiness $mode`: first-frame/status gate, taskbar visibility and bounded failure/recovery."
}
function Invoke-ModeCase([string]$Mode) {
        $case = Join-Path $root $mode
        $script:case = $case
        $prefix = Join-Path $case 'prefix'
        $profile = Join-Path $case 'profile'
        $state = Join-Path $profile 'runtime\supervisor-fixture'
        [IO.Directory]::CreateDirectory((Join-Path $prefix 'shell')) | Out-Null
        [IO.Directory]::CreateDirectory($state) | Out-Null
        Copy-Item -LiteralPath $fake -Destination (Join-Path $prefix 'qs.exe')
        [IO.File]::WriteAllText((Join-Path $prefix 'mode.txt'), $mode)
        # A disposable recovery helper proves lookup follows the executable,
        # not cwd. It does not load the real banner or desktop implementation.
        @'
param($StateDirectory, $Command)
$order = Join-Path $StateDirectory 'restore-order.txt'
if (Test-Path -LiteralPath $order) {
    $lines = @(Get-Content -LiteralPath $order)
    $restart = $lines.Count -ge 1 -and $lines[-1] -eq 'appbars'
    $terminal = $lines.Count -ge 2 -and $lines[-2] -eq 'desktop' -and $lines[-1] -eq 'rescue'
    if (-not $restart -and -not $terminal) {
        throw 'Banner work started before desktop and parked-window restoration.'
    }
    Add-Content -LiteralPath $order -Value 'banner'
    # Deliberately slow work begins only after the desktop has returned.
    Start-Sleep -Milliseconds 300
} elseif ((Get-Content -LiteralPath (Join-Path $StateDirectory 'watchdog.json') -Raw | ConvertFrom-Json).phase -eq 'restoring') {
    throw 'Banner work started without desktop restoration.'
}
[IO.File]::WriteAllText((Join-Path $StateDirectory 'banner-recovered.txt'), [Environment]::CurrentDirectory)
'@ | Set-Content -LiteralPath (Join-Path $prefix 'Banner-Suppression.ps1') -Encoding UTF8
        '{}' | Set-Content -LiteralPath (Join-Path $state 'banner-suppression.json') -Encoding UTF8
        @{ product = 'caelestia-windows'; version = 1; prefix = $prefix; profile = $profile } |
            ConvertTo-Json | Set-Content -LiteralPath (Join-Path $prefix 'install.json') -Encoding UTF8
        $bystander = Start-FixtureProcess $fake '--bystander' $case (Join-Path $case 'bystander')
        $witness = Start-FixtureProcess $fake '--witness' $case (Join-Path $case 'witness')
        Wait-Until { Test-Path -LiteralPath (Join-Path $case 'witness-ready') } 'Hidden restore witness did not start.'
        $explorer = $null
        $slowRecipients = @()
        if ($mode -like 'notification-*') {
            foreach ($number in 1..3) {
                $slowRecipients += Start-FixtureProcess $fake ("--slow " + $number) $case (Join-Path $case ("slow-" + $number))
            }
            Wait-Until { @(Get-ChildItem -LiteralPath $case -Filter 'slow-ready-*').Count -eq 3 } 'Slow notification recipients did not start.'
        }
        if ($mode -like 'explorer-*' -or $mode -like 'stuck-*') {
            $explorer = Start-FixtureProcess $fake '--explorer' $case (Join-Path $case 'fake-explorer')
            Wait-Until { Test-Path -LiteralPath (Join-Path $case 'fake-window.txt') } 'Fake Explorer did not create its hidden window.'
        }
        $spec = Join-Path $state 'launch.json'
        @{
            Executable = (Join-Path $prefix 'qs.exe'); Arguments = '--child'; WorkingDirectory = $case
            StateDirectory = $state; Environment = @{ CAELESTIA_STATE_DIR = $state }; TestWindowOwners = @($witness.Id)
            RestartFrozenShell = ($mode -ne 'liveness-disabled')
            InstallLockKey = $token
            NotifyFailure = $true; QuietStartup = ($mode -like 'supervisor-failure*')
            StdoutPath = (Join-Path $state 'shell.out'); StderrPath = (Join-Path $state 'shell.err')
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $spec -Encoding UTF8
        $statusPath = Join-Path $state 'watchdog.json'
        $script:statusPath = $statusPath
        $watchdog = Start-FixtureProcess $powershell `
            ('-NoProfile -Sta -File "' + $scripts + '\Watch-DesktopShell.ps1" -LaunchSpec "' + $spec + '"') `
            $case (Join-Path $case 'watchdog')
        $watchdogs.Add($watchdog)
        if ($mode -eq 'clean') {
            Assert ($watchdog.WaitForExit(15000) -and $watchdog.ExitCode -eq 0) 'Unrequested clean exit did not finish.'
            $status = Read-CaelestiaSupervisorStatus $statusPath
            Assert ($status.phase -eq 'clean-exit' -and $status.quickCrashes -eq 0) 'Clean exit changed the restart policy.'
            Assert (@(Get-Content -LiteralPath (Join-Path $prefix 'child-starts.txt')).Count -eq 1) 'Clean exit restarted the child.'
        } elseif ($mode -eq 'crash') {
            Assert ($watchdog.WaitForExit(15000)) 'Unrequested crash recovery did not finish.'
            $status = Read-CaelestiaSupervisorStatus $statusPath
            Assert ($status.phase -eq 'crash-give-up' -and $status.quickCrashes -eq 3 -and $watchdog.ExitCode -eq 7) 'Crash restart policy changed.'
            Assert (@(Get-Content -LiteralPath (Join-Path $prefix 'child-starts.txt')).Count -eq 3) 'Crash path did not restart its child twice.'
            Assert (-not $status.forcedChildTermination) 'An unrequested exit was force-terminated.'
            $incidents = @(Get-Content -LiteralPath (Join-Path (Split-Path -Parent $state) 'incidents.jsonl') | ConvertFrom-Json)
            Assert ($incidents.Count -eq 3 -and -not ($incidents | Where-Object { $_.reason -ne 'crash' -or $_.exitCode -ne '0x00000007' })) `
                'Incident history lost a crash or its exit code.'
            Assert (($incidents.action -join ',') -eq 'restart-in-0s,restart-in-1s,give-up') 'Incident history recorded the wrong recovery actions.'
        } elseif ($mode -like 'supervisor-failure*') {
            $healthyRun = $mode -ne 'supervisor-failure-early'
            Wait-Until {
                try {
                    $s = Read-CaelestiaSupervisorStatus $statusPath
                    $s.phase -eq $(if ($healthyRun) { 'running' } else { 'starting' }) -and $s.shellPid -gt 0
                } catch { $false }
            } 'Supervisor did not launch its fake child.'
            $first = Read-CaelestiaSupervisorStatus $statusPath
            $owned = [Diagnostics.Process]::GetProcessById($first.shellPid)
            $null = $owned.Handle
            $children.Add($owned)
            # The fake helper never consumes its journal, unlike the real one.
            Remove-Item -LiteralPath (Join-Path $state 'banner-suppression.json')
            if ($healthyRun) { Start-Sleep -Milliseconds 1000 }
            $history = Join-Path (Split-Path -Parent $state) 'incidents.jsonl'
            [IO.File]::WriteAllText((Join-Path $case 'fail-supervisor'), 'fail')
            Wait-Until { Test-Path -LiteralPath $history } 'Supervisor failure was not recorded.'
            Assert ($owned.WaitForExit(2000)) 'A failed supervisor left its shell unsupervised.'
            if ($mode -eq 'supervisor-failure-quit') {
                # Between the two supervisors only the held event can see Quit.
                Assert (@(Get-CaelestiaSupervisors $profile).Count -eq 1) 'A relaunching supervisor is invisible to Quit.'
                [Caelestia.Takeover.Supervisor]::RecoverActive()
            } elseif ($healthyRun) {
                Wait-Until {
                    $s = Read-CaelestiaSupervisorStatus $statusPath
                    $s.phase -eq 'running' -and $s.shellPid -ne $first.shellPid
                } 'Supervisor did not restart after a healthy run.'
                $second = Read-CaelestiaSupervisorStatus $statusPath
                Assert ($second.watchdogPid -eq $first.watchdogPid) 'The restarted supervisor changed process identity.'
                $replacementChild = [Diagnostics.Process]::GetProcessById($second.shellPid)
                $null = $replacementChild.Handle
                $children.Add($replacementChild)
                Assert (-not (Test-Path -LiteralPath (Join-Path $state 'notice.txt'))) 'A recovered failure still alarmed the user.'
                Start-Sleep -Milliseconds 1000
                [IO.File]::WriteAllText((Join-Path $case 'fail-supervisor'), 'fail')
            }
            Assert ($watchdog.WaitForExit(10000)) 'Failed supervisor did not stop.'
            if ($mode -eq 'supervisor-failure') { Assert ($replacementChild.WaitForExit(2000)) 'The second failure left its shell running.' }
            $status = Read-CaelestiaSupervisorStatus $statusPath
            $expected = switch ($mode) {
                'supervisor-failure' { 'watchdog-error', 2, 'restart-supervisor,give-up' }
                'supervisor-failure-quit' { 'recovered', 1, 'restart-supervisor' }
                'supervisor-failure-early' { 'watchdog-error', 1, 'give-up' }
            }
            Assert ($status.phase -eq $expected[0] -and ($watchdog.ExitCode -eq 0) -eq ($expected[0] -eq 'recovered')) `
                "Supervisor failure ended as $($status.phase), exit $($watchdog.ExitCode)."
            Assert (@(Get-Content -LiteralPath (Join-Path $prefix 'child-starts.txt')).Count -eq $expected[1]) 'Supervisor failure started the wrong number of shells.'
            $incidents = @(Get-Content -LiteralPath $history | ConvertFrom-Json)
            Assert (($incidents.action -join ',') -eq $expected[2] -and -not ($incidents | Where-Object reason -ne 'supervisor-error')) `
                'Incident history recorded the wrong supervisor failures.'
        } else {
            Wait-Until {
                try { (Read-CaelestiaSupervisorStatus $statusPath).phase -eq 'running' } catch { $false }
            } 'Supervisor did not launch its fake child.'
            $status = Read-CaelestiaSupervisorStatus $statusPath
            $owned = [Diagnostics.Process]::GetProcessById($status.shellPid)
            $null = $owned.Handle
            $children.Add($owned)
            $pendingQuitProbe = $null
            if ($mode -like 'liveness-*') {
                if ($mode -eq 'liveness-legacy') {
                    # Past the six-miss fixture detection window: a wrongful
                    # freeze judgment would already have restarted the child.
                    Start-Sleep -Milliseconds 3500
                    $s = Read-CaelestiaSupervisorStatus $statusPath
                    Assert (-not $s.livenessSupported -and -not $s.shellFrozen -and $s.shellPid -eq $owned.Id) 'Legacy shell was judged frozen.'
                } else {
                    Wait-Until {
                        $s = Read-CaelestiaSupervisorStatus $statusPath
                        $s.shellPid -eq $owned.Id -and $s.livenessSupported
                    } "$mode`: GUI probe never armed for $($owned.Id)."
                    if ($mode -eq 'liveness-suspend') {
                        [IO.File]::WriteAllText((Join-Path $case 'simulate-suspend'), 'gap after first miss')
                    }
                    if ($mode -eq 'liveness-pause') {
                        [IO.File]::WriteAllText((Join-Path $case 'pause-shell'), 'pause')
                        Wait-Until { Test-Path -LiteralPath (Join-Path $case "pause-seen-$($owned.Id)") } 'Supervisor did not apply the GUI pause.'
                    }
                    if ($mode -eq 'liveness-quit') {
                        [IO.File]::WriteAllText((Join-Path $case "observe-quit-probe-$($owned.Id)"), '')
                    }
                    if ($mode -ne 'liveness-update') { $stall = Request-FixtureStall $case $owned $mode }
                    $freezeClock = [Diagnostics.Stopwatch]::StartNew()
                    if ($mode -in @('liveness-frozen', 'liveness-disabled')) {
                        if ($mode -eq 'liveness-frozen') {
                            Wait-Until {
                                $s = Read-CaelestiaSupervisorStatus $statusPath
                                $s.phase -eq 'running' -and $s.shellPid -ne $owned.Id
                            } 'Frozen GUI child was not recovered.' 6500
                            $s = Read-CaelestiaSupervisorStatus $statusPath
                            Assert ($owned.HasExited -and $freezeClock.ElapsedMilliseconds -lt 6500) 'Frozen recovery exceeded the fixture bound.'
                            Assert ($s.lastUnhealthyReason -eq 'gui-unresponsive' -and $s.quickCrashes -eq 1) 'Frozen recovery bypassed status or restart accounting.'
                            $owned = [Diagnostics.Process]::GetProcessById($s.shellPid)
                            $null = $owned.Handle
                            $children.Add($owned)
                            Wait-Until {
                                $s = Read-CaelestiaSupervisorStatus $statusPath
                                $s.shellPid -eq $owned.Id -and $s.livenessSupported -and $s.livenessMisses -eq 0
                            } 'The replacement GUI did not respond to its own probe.'
                        } else {
                            Wait-Until { (Read-CaelestiaSupervisorStatus $statusPath).shellFrozen } 'Disabled automatic restart disabled detection too.' 6500
                            $s = Read-CaelestiaSupervisorStatus $statusPath
                            Assert ($s.phase -eq 'frozen' -and -not $owned.HasExited -and $s.shellPid -eq $owned.Id) 'Disabled frozen restart killed the child.'
                        }
                    } elseif ($mode -ne 'liveness-quit') {
                        $updateLock = $null
                        try {
                            if ($mode -eq 'liveness-update') {
                                $updateLock = [Threading.Mutex]::new($true, ('Local\CaelestiaInstall-' + $token))
                                $stall = Request-FixtureStall $case $owned $mode
                                Wait-Until { Test-Path -LiteralPath (Join-Path $case "update-veto-seen-$($owned.Id)") } 'The held install lock did not veto a freeze.'
                            } elseif ($mode -eq 'liveness-pause') {
                                # Observe the ineligible GUI for a complete freeze window.
                                Start-Sleep -Milliseconds 2500
                                $s = Read-CaelestiaSupervisorStatus $statusPath
                                Assert ($s.livenessMisses -eq 0 -and -not $s.shellFrozen) 'The paused GUI accumulated misses.'
                            } elseif ($mode -eq 'liveness-suspend') {
                                Wait-Until { Test-Path -LiteralPath (Join-Path $case "gap-seen-$($owned.Id)") } 'Suspend gap did not clear the stalled GUI miss and probe.'
                            } else {
                                Wait-Until {
                                    (Read-CaelestiaSupervisorStatus $statusPath).livenessMisses -gt 0
                                } 'The stalled GUI did not miss a probe.'
                            }
                            Assert (-not $owned.HasExited -and (Read-CaelestiaSupervisorStatus $statusPath).shellPid -eq $owned.Id) 'Recoverable or excluded stall restarted the child.'
                            [IO.File]::WriteAllText((Join-Path $case "observe-resume-$($owned.Id)"), '')
                            Remove-Item -LiteralPath $stall
                            if ($mode -eq 'liveness-pause') { [IO.File]::WriteAllText((Join-Path $case 'resume-shell'), 'resume') }
                        } finally {
                            if ($updateLock) { $updateLock.ReleaseMutex(); $updateLock.Dispose() }
                        }
                        Wait-Until {
                            $s = Read-CaelestiaSupervisorStatus $statusPath
                            $s.livenessMisses -eq 0 -and $s.phase -eq 'running' -and $s.shellPid -eq $owned.Id -and
                                (Test-Path -LiteralPath (Join-Path $case "resume-seen-$($owned.Id)"))
                        } 'Recovered GUI did not clear the miss window.'
                        # A wrongful restart needs six fresh misses; the wait
                        # covers that window with margin.
                        Start-Sleep -Milliseconds 3500
                        Assert (-not $owned.HasExited) 'Recovered GUI restarted after its reply.'
                    } else {
                        $pendingQuitProbe = Wait-FixtureProbe $case 'quit-probe' (Join-Path $prefix 'qs.exe')
                    }
                }
                Write-Output "PASS $mode`: GUI-thread probe, conservative recovery or exclusion."
            }
            if ($slowRecipients.Count) {
                $requestClock = [Diagnostics.Stopwatch]::StartNew()
                [IO.File]::WriteAllText((Join-Path $case 'notification-request'), 'notify')
                Wait-Until { Test-Path -LiteralPath (Join-Path $case 'notification-started') } 'Settings notification blocked its initiating tick.' 1000
                Assert ($requestClock.ElapsedMilliseconds -lt 1000) 'Settings notification exceeded its initiating-tick budget.'
                $heartbeat = (Read-CaelestiaSupervisorStatus $statusPath).utc
                $responsive = [Diagnostics.Stopwatch]::StartNew()
                Wait-Until { (Read-CaelestiaSupervisorStatus $statusPath).utc -ne $heartbeat } 'Settings recipients blocked the heartbeat.' 1800
                Assert ($responsive.ElapsedMilliseconds -lt 1800) 'Settings notification exceeded the heartbeat budget.'
                if ($mode -eq 'notification-recovery') {
                    $clock = [Diagnostics.Stopwatch]::StartNew()
                    [Caelestia.Takeover.Supervisor]::RecoverActive()
                    Assert ($watchdog.WaitForExit(1000) -and $clock.ElapsedMilliseconds -lt ($grace + 2500) -and $owned.HasExited) 'Settings recipients blocked recovery.'
                    Wait-Until { @(Get-ChildItem -LiteralPath $case -Filter 'slow-returned-*').Count -eq 3 } 'Multiple settings recipients did not finish.'
                    [IO.File]::WriteAllText((Join-Path $case 'slow-stop'), 'stop')
                    foreach ($recipient in $slowRecipients) { Assert ($recipient.WaitForExit(2000)) 'Settings recipient did not stop.' }
                    [IO.File]::WriteAllText((Join-Path $case 'witness-stop'), 'stop')
                    Assert ($witness.WaitForExit(2000)) 'Witness did not stop.'
                    $bystander.Kill()
                    Write-Output 'PASS settings notification: three slow recipients, advancing heartbeat and bounded recovery.'
                    return
                }
            }
            if ($explorer) {
                Wait-Until { Test-Path -LiteralPath (Join-Path $case 'fake-entered') } 'Supervisor did not call the fake window.'
                $heartbeat = $status.utc
                Wait-Until {
                    (Read-CaelestiaSupervisorStatus $statusPath).utc -ne $heartbeat
                } 'Fake Explorer blocked the supervisor heartbeat.'
                if ($mode -eq 'explorer-retry') {
                    $restoreAttempt = Start-FixtureProcess $powershell `
                        ('-NoProfile -File "' + $scripts + '\Restore-Desktop.ps1" -InactiveOnly') `
                        $case (Join-Path $case 'inactive-restore')
                    Assert ($restoreAttempt.WaitForExit(10000) -and $restoreAttempt.ExitCode -ne 0) 'Inactive recovery did not refuse a live session owner.'
                    Assert ((Get-Content -LiteralPath (Join-Path $case 'inactive-restore.err') -Raw) -match 'Another desktop supervisor owns this session') 'Inactive recovery reached desktop operations or signaled the live supervisor.'
                    Assert (-not $watchdog.HasExited) 'Inactive recovery stopped the live supervisor.'
                    [IO.File]::WriteAllText((Join-Path $case 'fake-release'), 'release')
                    Wait-Until { Test-Path -LiteralPath (Join-Path $case 'fake-retried') } 'Explorer work did not retry after responsiveness returned.'
                }
                if ($mode -eq 'explorer-hung') {
                    Repair-CaelestiaStaleSupervisors $profile
                    Assert (-not $watchdog.HasExited -and -not $owned.HasExited) 'Start recovery stopped a supervisor with a healthy heartbeat.'
                    $owned.Kill()
                    Assert ($owned.WaitForExit(2000)) 'Fake child did not stop.'
                    Wait-Until {
                        $s = Read-CaelestiaSupervisorStatus $statusPath
                        $s.phase -eq 'running' -and $s.shellPid -ne $owned.Id
                    } 'Blocked fake Explorer prevented child restart.'
                    $owned = [Diagnostics.Process]::GetProcessById((Read-CaelestiaSupervisorStatus $statusPath).shellPid)
                    $null = $owned.Handle
                    $children.Add($owned)
                }
                if ($mode -like 'stuck-*') {
                    # Retain an owned IPC client before freezing the owner.
                    # Closing the owner's probe job must reap it even though
                    # forced recovery cannot execute Supervisor.Dispose.
                    [IO.File]::WriteAllText((Join-Path $case 'block-supervisor'), 'block')
                    $pendingProbe = Wait-FixtureProbe $case 'blocked-probe' (Join-Path $prefix 'qs.exe')
                    $supervisor = @(Get-CaelestiaSupervisors $profile)[0]
                    # Verify ownership rejection before exercising forced stop.
                    $wrong = [pscustomobject]@{ Process = $bystander; StatusPath = $statusPath }
                    $rejected = $false
                    try { Stop-CaelestiaSupervisor $wrong 0 } catch { $rejected = $true }
                    Assert ($rejected -and -not $bystander.HasExited) 'Forced recovery accepted an unrelated process.'
                    $wrongProfile = [pscustomobject]@{
                        Process = $watchdog
                        StatusPath = (Join-Path $case 'other-profile\runtime\supervisor-fixture\watchdog.json')
                    }
                    $rejected = $false
                    try { Stop-CaelestiaSupervisor $wrongProfile 0 } catch { $rejected = $true }
                    Assert ($rejected -and -not $watchdog.HasExited) 'Forced recovery accepted another profile.'
                    $wrongSession = [pscustomobject]@{
                        Process = [pscustomobject]@{ Id = $watchdog.Id; HasExited = $false; SessionId = ([Diagnostics.Process]::GetCurrentProcess().SessionId + 1) }
                        StatusPath = $statusPath
                    }
                    $rejected = $false
                    try { Stop-CaelestiaSupervisor $wrongSession 0 } catch { $rejected = $true }
                    Assert ($rejected -and -not $watchdog.HasExited) 'Forced recovery accepted another session.'
                    & {
                        function Invoke-CimMethod { return [pscustomobject]@{ ReturnValue = 0; Sid = 'S-1-0-0' } }
                        $rejected = $false
                        try { Stop-CaelestiaSupervisor $supervisor 0 } catch { $rejected = $true }
                        Assert ($rejected -and -not $watchdog.HasExited) 'Forced recovery accepted another user SID.'
                    }
                    $clock = [Diagnostics.Stopwatch]::StartNew()
                    if ($mode -eq 'stuck-start') {
                        # The Start entrypoint uses this exact profile-scoped helper.
                        # Shorten only the recovery wait in the disposable copy.
                        $definition = ${function:Stop-CaelestiaSupervisor}.ToString().Replace('[int]$RecoveryTimeoutMs = 60000', '[int]$RecoveryTimeoutMs = 1000')
                        $definition = $definition.Replace('-ScriptRoot $PSScriptRoot', '-ScriptRoot $scripts')
                        Set-Item Function:Stop-CaelestiaSupervisor ([scriptblock]::Create($definition))
                        Repair-CaelestiaStaleSupervisors $profile
                    } else {
                        $commonPath = Join-Path $scripts 'Caelestia-InstallCommon.ps1'
                        $common = Replace-Exactly ([IO.File]::ReadAllText($commonPath)) `
                            '[int]$RecoveryTimeoutMs = 60000' '[int]$RecoveryTimeoutMs = 1000'
                        [IO.File]::WriteAllText($commonPath, $common)
                        $quit = Start-FixtureProcess $powershell `
                            ('-NoProfile -File "' + $scripts + '\Start-Caelestia.ps1" -Prefix "' + $prefix + '" -Command Quit') `
                            $case (Join-Path $case 'stuck-quit')
                        Assert ($quit.WaitForExit(10000) -and $quit.ExitCode -eq 0) ("Stuck Quit failed: " + (Get-Content -LiteralPath (Join-Path $case 'stuck-quit.err') -Raw))
                        Assert (Test-Path -LiteralPath (Join-Path $scripts 'fixture-restored')) 'Forced Quit skipped emergency snapshot restoration.'
                    }
                    Assert ($clock.ElapsedMilliseconds -lt 12000 -and $watchdog.HasExited -and $owned.HasExited) 'Stuck supervisor recovery exceeded its bound or left its child.'
                    Assert ($pendingProbe.WaitForExit(2000)) 'Forced supervisor stop orphaned its IPC probe.'
                    Assert (-not $bystander.HasExited -and -not $witness.HasExited) 'Forced recovery killed a bystander.'
                    Assert (@(Get-CaelestiaSupervisors $profile).Count -eq 0) 'Forced recovery left profile ownership.'
                    [IO.File]::WriteAllText((Join-Path $case 'fake-release'), 'release')
                    Remove-Item -LiteralPath (Join-Path $case 'block-supervisor')
                    $replacement = Start-FixtureProcess $powershell `
                        ('-NoProfile -Sta -File "' + $scripts + '\Watch-DesktopShell.ps1" -LaunchSpec "' + $spec + '"') `
                        $case (Join-Path $case 'replacement')
                    $watchdogs.Add($replacement)
                    Wait-Until {
                        $s = Read-CaelestiaSupervisorStatus $statusPath
                        $s.phase -eq 'running' -and $s.watchdogPid -eq $replacement.Id
                    } 'A fresh supervisor could not acquire ownership after forced recovery.'
                    $replacementChild = [Diagnostics.Process]::GetProcessById((Read-CaelestiaSupervisorStatus $statusPath).shellPid)
                    $null = $replacementChild.Handle
                    $children.Add($replacementChild)
                    [Caelestia.Takeover.Supervisor]::RecoverActive()
                    Assert ($replacement.WaitForExit(2000) -and $replacement.ExitCode -eq 0 -and $replacementChild.HasExited) 'Replacement supervisor did not shut down.'
                    Wait-Until { Test-Path -LiteralPath (Join-Path $case 'witness-restored') } 'Replacement supervisor did not restore the journal witness.'
                    [IO.File]::WriteAllText((Join-Path $case 'fake-stop'), 'stop')
                    Assert ($explorer.WaitForExit(2000)) 'Fake Explorer did not stop.'
                    [IO.File]::WriteAllText((Join-Path $case 'witness-stop'), 'stop')
                    Assert ($witness.WaitForExit(2000)) 'Witness did not stop.'
                    $bystander.Kill()
                    Write-Output "PASS supervisor $mode`: bounded profile recovery, owned-child stop and bystander safety."
                    return
                }
            }
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $quit = Start-FixtureProcess $powershell `
                ('-NoProfile -File "' + $scripts + '\Start-Caelestia.ps1" -Prefix "' + $prefix + '" -Command Quit') `
                $case (Join-Path $case 'quit')
            Assert ($quit.WaitForExit(20000)) 'Quit did not finish within the isolated stop bound.'
            Assert ($quit.ExitCode -eq 0) ("Quit failed: " + (Get-Content -LiteralPath (Join-Path $case 'quit.err') -Raw))
            Assert ($watchdog.WaitForExit(1000) -and $watchdog.ExitCode -eq 0) ("Supervisor did not exit successfully after Quit: " + $watchdog.ExitCode + ' ' + (Get-Content -LiteralPath (Join-Path $case 'watchdog.err') -Raw))
            Assert ($owned.HasExited) 'The owned child survived Quit.'
            if ($pendingQuitProbe) { Assert ($pendingQuitProbe.WaitForExit(2000)) 'Quit orphaned its live IPC probe.' }
            Assert ($clock.ElapsedMilliseconds -lt $grace + 12000) 'Stop exceeded grace plus test startup/cleanup allowance.'
            $status = Read-CaelestiaSupervisorStatus $statusPath
            Assert ($status.phase -in @('recovered', 'clean-exit')) 'Quit skipped the normal restore/exit path.'
            Assert (Test-Path -LiteralPath (Join-Path $prefix 'quit-called.txt')) 'Quit did not attempt IPC.'
            $forceLog = Join-Path $state 'watchdog-error.log'
            if ($mode -eq 'normal') {
                Assert ($owned.ExitCode -eq 0 -and (Test-Path -LiteralPath (Join-Path $prefix 'normal-exit.txt'))) 'Normal child did not exit on its own.'
                Assert (-not $status.forcedChildTermination -and -not (Test-Path -LiteralPath $forceLog)) 'Normal child was force-terminated.'
            } else {
                Assert ($owned.ExitCode -ne 0 -and $status.forcedChildTermination) 'Hung child was not force-terminated.'
                Assert ((Get-Content -LiteralPath $forceLog -Raw).Trim() -ceq 'forced child termination after requested stop grace expired') 'Forced termination diagnostic was missing or contained unexpected data.'
                Assert ($clock.ElapsedMilliseconds -ge $grace) 'Hung child was killed before its exit grace.'
            }
            $expectedStarts = if ($mode -in @('explorer-hung', 'liveness-frozen')) { 2 } else { 1 }
            Assert (@(Get-Content -LiteralPath (Join-Path $prefix 'child-starts.txt')).Count -eq $expectedStarts) 'Intentional stop restarted the child.'
        }
        Wait-Until { Test-Path -LiteralPath (Join-Path $case 'witness-restored') } 'Supervisor did not restore its hidden parked-window fixture.'
        Assert (-not $bystander.HasExited -and -not $witness.HasExited) 'Supervisor terminated an unowned same-name process.'
        Assert (Test-Path -LiteralPath (Join-Path $state 'desktop-before.json')) 'Supervisor did not persist its restore snapshot.'
        Assert (Test-CaelestiaSamePath (Get-Content -LiteralPath (Join-Path $state 'banner-recovered.txt') -Raw) $case) 'Banner recovery did not find the helper beside qs.exe or use the launch cwd.'
        Assert (-not (Test-Path -LiteralPath (Join-Path $state 'banner-recovery.log'))) 'Banner recovery failed with cwd outside the payload.'
        $order = @(Get-Content -LiteralPath (Join-Path $state 'restore-order.txt'))
        $expectedOrder = if ($mode -eq 'supervisor-failure-early') { '^desktop,rescue$' }
            elseif ($mode -like 'supervisor-failure*') { '^desktop,rescue,desktop,rescue$' }
            else { '^(appbars,banner,)*desktop,rescue,banner$' }
        Assert (($order -join ',') -match $expectedOrder) 'Desktop, parked-window and banner recovery order changed.'
        Assert ((Test-Path -LiteralPath (Join-Path $state 'notice.txt')) -eq ($mode -in @('crash', 'supervisor-failure'))) `
            'The failure notice did not match an unexpected, unreported stop.'
        Assert (@(Get-CaelestiaSupervisors $profile).Count -eq 0) 'Exited supervisor still owns the disposable profile.'
        $mutex = [Threading.Mutex]::new($false, $mutexName)
        try {
            $acquired = $false
            try { $acquired = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { throw 'Supervisor abandoned session ownership instead of releasing it.' }
            Assert $acquired 'Supervisor did not release isolated session ownership.'
            $mutex.ReleaseMutex()
        } finally { $mutex.Dispose() }
        [IO.File]::WriteAllText((Join-Path $case 'witness-stop'), 'stop')
        Assert ($witness.WaitForExit(2000)) 'Restore witness did not finish.'
        $bystander.Kill()
        $null = $bystander.WaitForExit(2000)
        if ($explorer) {
            [IO.File]::WriteAllText((Join-Path $case 'fake-release'), 'release')
            [IO.File]::WriteAllText((Join-Path $case 'fake-stop'), 'stop')
            Assert ($explorer.WaitForExit(2000)) 'Fake Explorer did not stop.'
        }
        if ($slowRecipients.Count) {
            Assert ($clock.ElapsedMilliseconds -lt ($grace + 6000)) 'Settings recipients blocked Quit.'
            Wait-Until { @(Get-ChildItem -LiteralPath $case -Filter 'slow-returned-*').Count -eq 3 } 'Multiple settings recipients did not finish.'
            [IO.File]::WriteAllText((Join-Path $case 'slow-stop'), 'stop')
            foreach ($recipient in $slowRecipients) { Assert ($recipient.WaitForExit(2000)) 'Settings recipient did not stop.' }
        }
        Write-Output "PASS supervisor $mode`: owned-child shutdown, restore, unrelated-process safety and session release."
}
# Each lane runs in its own pwsh process because the patched payload bakes the
# token into the assembly: one process cannot hold two differently named
# session mutexes for the same type. The runner reuses this file's function
# bodies verbatim through AST extraction so cases never drift between the
# sequential and parallel paths.
$laneRunnerSource = @'
[CmdletBinding()]
param([Parameter(Mandatory)][string]$LaneSpec)
$ErrorActionPreference = 'Stop'
$lane = Get-Content -LiteralPath $LaneSpec -Raw | ConvertFrom-Json
$root = $lane.LaneRoot
$scripts = $lane.Scripts
$token = $lane.Token
$mutexName = 'Local\CaelestiaDesktopTakeover-Test-' + $token
$fixtureAppBarKey = 'Software\Quickshell\AppBars-Fixture-' + $token
$powershell = $lane.PowerShell
. (Join-Path $scripts 'Caelestia-InstallCommon.ps1')
. (Join-Path (Split-Path -Parent $lane.TestFile) 'Test-Common.ps1')
$children = [Collections.Generic.List[Diagnostics.Process]]::new()
$watchdogs = [Collections.Generic.List[Diagnostics.Process]]::new()
$case = $null
$statusPath = $null
# Fixture executables must run under this lane's root: the baked Explorer
# identity check accepts only qs.exe beneath it.
$fake = Join-Path $root 'qs.exe'
Copy-Item -LiteralPath $lane.FakeSource -Destination $fake
$grace = 0
$exitCode = 1
try {
    # Compile the lane payload once so every watchdog, Quit and restore child
    # takes the validated DLL path instead of recompiling the patched source.
    $takeoverSource = Join-Path $scripts 'DesktopTakeover.cs'
    $takeoverDll = Join-Path $scripts 'DesktopTakeover.dll'
    Add-Type -Path $takeoverSource -OutputAssembly $takeoverDll `
        -ReferencedAssemblies (Get-CaelestiaDesktopTakeoverReferences) -ErrorAction Stop
    [ordered]@{
        sourceSha256 = (Get-FileHash -LiteralPath $takeoverSource).Hash
        assemblySha256 = (Get-FileHash -LiteralPath $takeoverDll).Hash
        clrVersion = [Environment]::Version.ToString()
        psEdition = [string]$PSVersionTable.PSEdition
        psVersion = [string]$PSVersionTable.PSVersion
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $scripts 'DesktopTakeover.build.json') -Encoding UTF8
    Import-CaelestiaDesktopTakeover -ScriptRoot $scripts
    $grace = [Caelestia.Takeover.Supervisor]::ChildExitGraceMs
    $tokensAst = $null
    $errorsAst = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput(
        [IO.File]::ReadAllText($lane.TestFile), [ref]$tokensAst, [ref]$errorsAst)
    if ($errorsAst.Count) { throw 'Lane could not parse the fixture file.' }
    $wanted = @('Replace-Exactly', 'Start-FixtureProcess', 'Wait-Until', 'Request-FixtureStall', 'Wait-FixtureProbe', 'Get-PipeEvents',
        'Invoke-TaskbarsCase', 'Invoke-AutoHideRecoveryCase', 'Invoke-PipeCase', 'Invoke-ReadinessCase', 'Invoke-ModeCase')
    foreach ($fn in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
        if ($wanted -contains $fn.Name) { Invoke-Expression $fn.Extent.Text }
    }
    foreach ($step in @($lane.Cases)) {
        $kind, $mode = ([string]$step) -split ':', 2
        switch ($kind) {
            'taskbars'  { Invoke-TaskbarsCase }
            'auto-hide' { Invoke-AutoHideRecoveryCase }
            'pipe'      { Invoke-PipeCase $mode }
            'readiness' { Invoke-ReadinessCase $mode }
            'mode'      { Invoke-ModeCase $mode }
            default     { throw "Unknown lane case: $step" }
        }
    }
    $exitCode = 0
} catch {
    Write-Output ("FAIL supervisor fixture ($step): " + $_.Exception.Message + " [line " + $_.InvocationInfo.ScriptLineNumber + ": " + $_.InvocationInfo.Line.Trim() + "]")
    if ($statusPath -and (Test-Path -LiteralPath $statusPath)) { Get-Content -LiteralPath $statusPath }
    if ($statusPath) {
        $shellError = Join-Path (Split-Path -Parent $statusPath) 'shell.err'
        if (Test-Path -LiteralPath $shellError) { Get-Content -LiteralPath $shellError }
    }
    if ($case) {
        Get-ChildItem -LiteralPath $case -File |
            Where-Object Name -Match '^(stall-|gui-pump-|observe-|probe-|reply-)' |
            Sort-Object LastWriteTimeUtc |
            Select-Object -Last 16 Name, LastWriteTimeUtc |
            Format-Table -AutoSize | Out-String | Write-Output
        foreach ($log in @('watchdog.out', 'watchdog.err', 'quit.err')) {
            $path = Join-Path $case $log
            if (Test-Path -LiteralPath $path) { Get-Content -LiteralPath $path }
        }
    }
} finally {
    # Mirror the fixture cleanup: signal this lane's recovery event, let a live
    # watchdog finish its restore, then reap only the processes this lane
    # launched or captured by handle.
    try {
        $recovery = [Threading.EventWaitHandle]::OpenExisting($mutexName + '-Recovery')
        try { $null = $recovery.Set() } finally { $recovery.Dispose() }
    } catch [Threading.WaitHandleCannotBeOpenedException] { }
    foreach ($watchdog in $watchdogs) {
        if (-not $watchdog.HasExited) { $null = $watchdog.WaitForExit(10000) }
    }
    foreach ($process in $children) {
        try { if (-not $process.HasExited) { $process.Kill(); $null = $process.WaitForExit(2000) } } finally { $process.Dispose() }
    }
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($fixtureAppBarKey, $false)
}
exit $exitCode
'@
function Invoke-ManagedSupervisorChecks {
    [Caelestia.Takeover.ExplorerCallFixture]::Verify()
    Write-Output 'PASS Explorer worker: timeout, busy rejection, recovery on the same worker, mixed-type result ownership and exception propagation.'
    [Caelestia.Takeover.TaskbarEventFixture]::VerifyNotification()
    [Caelestia.Takeover.TaskbarEventFixture]::VerifyLiveness()
    Write-Output 'PASS liveness policy: unsupported shell, exact nonce, six-miss floor, pause, suspend gap, stale reply and recovery reset.'
    # The supervisor's own JSON serializer replaced JavaScriptSerializer. These
    # checks pin the on-disk schema and both directions of compatibility so a
    # 5.1-written journal still reads and writes identically on PowerShell 7.
    $snapshot = [Caelestia.Takeover.Snapshot]::new()
    $snapshot.TaskbarFlags = 5
    $snapshot.MultiMonitorTaskbar = 1
    $display = [Caelestia.Takeover.Display]::new()
    $display.Device = '\\.\DISPLAY1'
    $display.Bounds = [Caelestia.Takeover.Rect]@{ Left = 0; Top = 0; Right = 1920; Bottom = 1080 }
    $display.Work = [Caelestia.Takeover.Rect]@{ Left = 0; Top = 0; Right = 1920; Bottom = 1040 }
    $snapshot.Displays.Add($display)
    $snapshot.Bars.Add([Caelestia.Takeover.Bar]@{ Handle = 42; Owner = 7; Device = '\\.\DISPLAY1'; Visible = $true; Bounds = $display.Bounds })
    $snapshot.Regions.Add([Caelestia.Takeover.SavedRegion]@{ Handle = 9; Owner = 3; ProcessStartTicks = 11; RegionData = 'IAAAAA==' })
    $snapshotJson = [Caelestia.Takeover.Native]::SerializeSnapshot($snapshot)
    Assert ($snapshotJson -match '"RegionData":"IAAAAA=="' -and $snapshotJson -match '"TaskbarFlags":5') 'Snapshot JSON schema changed.'
    $roundTrip = [Caelestia.Takeover.Native]::DeserializeSnapshot($snapshotJson)
    Assert ($roundTrip.TaskbarFlags -eq 5 -and $roundTrip.MultiMonitorTaskbar -eq 1 -and
        $roundTrip.Displays.Count -eq 1 -and $roundTrip.Bars.Count -eq 1 -and $roundTrip.Regions.Count -eq 1 -and
        $roundTrip.Regions[0].RegionData -eq 'IAAAAA==') 'Snapshot JSON round-trip lost data.'
    # RGNDATA also arrives as a JSON byte array from older journals and as null.
    foreach ($case in @(@('{"Handle":1,"ProcessStartTicks":2,"Owner":3,"RegionData":[32,0,0,0]}', 'IAAAAA=='),
        @('{"Handle":1,"RegionData":null}', $null))) {
        $region = [Caelestia.Takeover.TakeoverJson]::DeserializeObject($case[0])
        Assert ($region.Count -ge 1) 'SavedRegion JSON rejected its payload.'
        $deserialized = [Caelestia.Takeover.Native]::DeserializeSnapshot(
            '{"TaskbarFlags":0,"TaskbarFlagsSaved":true,"Regions":[' + $case[0] + ']}')
        Assert ($deserialized.Regions[0].RegionData -eq $case[1]) 'SavedRegion RegionData compat failed.'
    }
    # launch.json reads with missing PowerShellPath, mixed casing and extra fields.
    $launch = [Caelestia.Takeover.Native]::DeserializeLaunch(
        '{"executable":"C:\\qs.exe","EXTRA":9,"Arguments":null,"Environment":{"k":"v"},"RestoreWorkAreas":true}')
    Assert ($launch.Executable -eq 'C:\qs.exe' -and $null -eq $launch.PowerShellPath -and
        $launch.RestoreWorkAreas -and $launch.Environment['k'] -eq 'v') 'Legacy launch.json did not deserialize.'
    $launch = [Caelestia.Takeover.Native]::DeserializeLaunch(
        '{"Executable":"C:\\qs.exe","PowerShellPath":"C:\\pf\\pwsh.exe","Environment":{}}')
    Assert ($launch.PowerShellPath -eq 'C:\pf\pwsh.exe') 'PowerShellPath was not read from launch.json.'
    # watchdog.json and taskbar-actions.jsonl keep their exact compact keys.
    $action = [Caelestia.Takeover.TaskbarAction]@{ Operation = 'hide'; Source = 'event'; Handle = 1; Owner = 2; ShowToHideMilliseconds = 5.5 }
    $actionJson = [Caelestia.Takeover.Native]::SerializeTaskbarAction($action)
    Assert ($actionJson -match '"Operation":"hide"' -and $actionJson -match '"ShowToHideMilliseconds":5\.5' -and
        $actionJson -notmatch ' ') 'Taskbar action JSON is not compact or changed its keys.'
    $statusJson = '{"phase":"running","shellPid":1,"watchdogPid":2,"heartbeat":true,"utc":"2026-01-01T00:00:00.0000000Z","quickCrashes":0,"forcedChildTermination":false,"shellReady":true,"taskbarTakenOver":true,"livenessSupported":true,"shellFrozen":false,"livenessMisses":0,"restartFrozenShell":true,"lastUnhealthyReason":null,"hideTaskbar":true,"restartOnCrash":true,"exitCode":0}'
    $status = [Caelestia.Takeover.TakeoverJson]::DeserializeObject($statusJson)
    Assert ($status['phase'] -eq 'running' -and $status['shellPid'] -eq 1 -and $status['heartbeat'] -eq $true -and
        $status['watchdogPid'] -eq 2) 'watchdog.json status keys changed.'
    $statusDir = New-TestTempDirectory 'caelestia-watchdog-status-'
    $statusFile = Join-Path $statusDir 'watchdog.json'
    try {
        [IO.File]::WriteAllText($statusFile, $statusJson)
        # Simulate the replacement file's still-open write handle after
        # publication. It allows readers and never changes the published bytes.
        $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
        $publisher = [IO.File]::Open($statusFile, [IO.FileMode]::Open, [IO.FileAccess]::Write, $share)
        try {
            Assert ((Read-CaelestiaSupervisorStatus $statusFile).phase -eq 'running') 'Could not read the published status during replacement.'
        } finally { $publisher.Dispose() }
    } finally {
        [IO.File]::Delete($statusFile)
        [IO.Directory]::Delete($statusDir)
    }
    # Non-object JSON must fail loudly instead of producing a default Snapshot
    # that falsely claims TaskbarFlagsSaved. Deep nesting and oversized input
    # hit the JavaScriptSerializer-compatible depth/byte limits.
    foreach ($bad in @('[]', '42', '"hello"', 'true')) {
        $rejected = $false
        try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot($bad) } catch { $rejected = $true }
        Assert $rejected ("DeserializeSnapshot accepted non-object JSON: " + $bad)
    }
    $deep = ('{"a":' * 120) + '1' + ('}' * 120)
    $rejected = $false
    try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot($deep) } catch { $rejected = $true }
    Assert $rejected 'DeserializeSnapshot accepted 120-level nested JSON.'
    $deep = ('[' * 120) + '1' + (']' * 120)
    $rejected = $false
    try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot($deep) } catch { $rejected = $true }
    Assert $rejected 'DeserializeSnapshot accepted 120-level nested array JSON.'
    $huge = '{"TaskbarFlags":0,"pad":"' + ('x' * 2097153) + '"}'
    $rejected = $false
    try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot($huge) } catch { $rejected = $true }
    Assert $rejected 'DeserializeSnapshot accepted JSON over the 2 MiB limit.'
    # Field-level negative controls: strict token types, no coercions.
    # Boolean fields accept only true/false tokens.
    foreach ($bad in @('"false"', '0', 'null')) {
        $rejected = $false
        try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot('{"TaskbarFlagsSaved":' + $bad + '}') } catch { $rejected = $true }
        Assert $rejected ("DeserializeSnapshot accepted non-boolean TaskbarFlagsSaved: " + $bad)
    }
    # Integral fields accept only integral numbers in range.
    foreach ($bad in @('"42"', 'true', 'null', '1.5')) {
        $rejected = $false
        try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot('{"TaskbarFlags":' + $bad + '}') } catch { $rejected = $true }
        Assert $rejected ("DeserializeSnapshot accepted non-integral TaskbarFlags: " + $bad)
        $rejected = $false
        try { $null = [Caelestia.Takeover.Native]::DeserializeLaunch('{"Environment":{},"TestWindowOwners":[' + $bad + ']}') } catch { $rejected = $true }
        Assert $rejected ("DeserializeLaunch accepted non-integral TestWindowOwners element: " + $bad)
    }
    # Unsigned fields reject negatives that would silently wrap, and keep the
    # full UInt64 range instead of rounding it through double.
    $rejected = $false
    try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot('{"TaskbarFlags":-1,"TaskbarFlagsSaved":true}') } catch { $rejected = $true }
    Assert $rejected 'DeserializeSnapshot accepted negative TaskbarFlags.'
    $rejected = $false
    try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot('{"Bars":[{"Owner":-1}]}') } catch { $rejected = $true }
    Assert $rejected 'DeserializeSnapshot accepted negative Bar.Owner.'
    $deserialized = [Caelestia.Takeover.Native]::DeserializeSnapshot('{"TaskbarFlags":18446744073709551615,"TaskbarFlagsSaved":true}')
    Assert ($deserialized.TaskbarFlags -eq [uint64]::MaxValue) 'DeserializeSnapshot lost UInt64.MaxValue precision.'
    Assert ([Caelestia.Takeover.Native]::SerializeSnapshot($deserialized) -match '"TaskbarFlags":18446744073709551615') 'SerializeSnapshot rounded UInt64.MaxValue.'
    # Required collections reject an explicit null and null elements; optional
    # fields keep their nulls.
    foreach ($bad in @('{"Bars":null}', '{"Bars":[null]}', '{"Displays":null}', '{"Displays":[null]}',
        '{"Regions":null}', '{"Regions":[null]}')) {
        $rejected = $false
        try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot($bad) } catch { $rejected = $true }
        Assert $rejected ("DeserializeSnapshot accepted a null required collection or element: " + $bad)
    }
    $deserialized = [Caelestia.Takeover.Native]::DeserializeSnapshot('{"Regions":[{"Handle":1,"RegionData":null}]}')
    Assert ($deserialized.Regions.Count -eq 1 -and $null -eq $deserialized.Regions[0].RegionData) 'SavedRegion RegionData null was rejected.'
    $rejected = $false
    try { $null = [Caelestia.Takeover.Native]::DeserializeLaunch('{"Environment":null}') } catch { $rejected = $true }
    Assert $rejected 'DeserializeLaunch accepted null Environment.'
    # Ordinary string fields accept only JSON strings (or null); never a byte
    # array, number or boolean.
    foreach ($bad in @('[65]', '42', 'true')) {
        $rejected = $false
        try { $null = [Caelestia.Takeover.Native]::DeserializeLaunch('{"Executable":' + $bad + '}') } catch { $rejected = $true }
        Assert $rejected ("DeserializeLaunch accepted non-string Executable: " + $bad)
        $rejected = $false
        try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot('{"Bars":[{"Device":' + $bad + '}]}') } catch { $rejected = $true }
        Assert $rejected ("DeserializeSnapshot accepted non-string Bar.Device: " + $bad)
    }
    # A launch spec is a JSON object, never null.
    $rejected = $false
    try { $null = [Caelestia.Takeover.Native]::DeserializeLaunch('null') } catch { $rejected = $true }
    Assert $rejected 'DeserializeLaunch accepted a null root.'
    # SavedRegion.RegionData keeps both historical encodings only on that one
    # field: a base64 string, an integer byte array in [0,255], and null.
    foreach ($case in @(@('"IAAAAA=="', 'IAAAAA=='), @('[1, 2, 3, 4]', 'AQIDBA=='), @('null', $null))) {
        $deserialized = [Caelestia.Takeover.Native]::DeserializeSnapshot(
            '{"Regions":[{"Handle":1,"RegionData":' + $case[0] + '}]}')
        Assert ($deserialized.Regions[0].RegionData -eq $case[1]) ('SavedRegion RegionData compat failed for ' + $case[0])
    }
    foreach ($bad in @('[true]', '["1"]', '[300]', '[1.5]', '{}')) {
        $rejected = $false
        try { $null = [Caelestia.Takeover.Native]::DeserializeSnapshot('{"Regions":[{"Handle":1,"RegionData":' + $bad + '}]}') } catch { $rejected = $true }
        Assert $rejected ("DeserializeSnapshot accepted malformed RegionData: " + $bad)
    }
    Write-Output 'PASS JSON compat: snapshot, legacy launch, watchdog status, taskbar action, RegionData coercions and strict field types.'
    # The supervisor owns both switches. The shell filters Explorer's taskbar
    # shortcuts only while this supervisor hides the taskbar, and only the
    # shell's own crash relaunch is off. An inherited value never applies.
    foreach ($hide in @($false, $true)) {
        $variables = New-Object Collections.Specialized.StringDictionary
        $variables['QS_WINDOWS_TASKBAR_SHORTCUT_FILTER'] = '1'
        $variables['QS_DISABLE_CRASH_HANDLER'] = '1'
        [Caelestia.Takeover.LaunchEnvironment]::Apply($variables, $hide)
        Assert ($variables['QS_DISABLE_CRASH_RELAUNCH'] -eq '1') 'Supervised launch no longer disables the shell crash relaunch.'
        Assert ($null -eq $variables['QS_DISABLE_CRASH_HANDLER']) 'Supervised launch still disables the whole crash handler.'
        Assert ((($variables['QS_WINDOWS_TASKBAR_SHORTCUT_FILTER'] -eq '1')) -eq $hide) 'Taskbar shortcut filter does not follow the hidden taskbar.'
    }
    Write-Output 'PASS launch environment: taskbar shortcut filter only while the taskbar is hidden; only the shell crash relaunch is disabled.'
    # The injection pins the production value; check the restore budget
    # against it, not the shortened fixture constant.
    Assert (5000 + 45000 + 2000 + 1000 -lt [Caelestia.Takeover.Supervisor]::RecoveryBoundMs) 'Child grace consumes the restore budget.'
}
function New-SupervisorStopFixtureExecutable([string]$Path) {
    # PowerShell 7 Add-Type cannot emit a console executable, so the fixture
    # uses the shared inbox csc.exe wrapper to produce a runnable fake.
    New-CaelestiaTestExecutable -OutputPath $Path -ReferencedAssemblies @('System.Windows.Forms.dll') -Source @'
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
public sealed class StopFixtureWindow : NativeWindow, IDisposable {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern ushort GlobalAddAtom(string name);
    [DllImport("kernel32.dll")] static extern ushort GlobalDeleteAtom(ushort atom);
    [DllImport("user32.dll")] static extern bool SetProp(IntPtr window, IntPtr name, IntPtr value);
    [DllImport("user32.dll")] static extern IntPtr GetProp(IntPtr window, IntPtr name);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out Rect rect);
    struct Rect { public int Left, Top, Right, Bottom; }
    readonly ushort atom;
    public StopFixtureWindow() {
        CreateHandle(new CreateParams { Caption = "isolated stop fixture", Style = unchecked((int)0x80000000), ExStyle = 0x08000080 });
        atom = GlobalAddAtom("QuickshellTilingParked");
        ulong packed = 100UL | (100UL << 16) | (100UL << 32) | (100UL << 48);
        if (atom == 0 || !SetProp(Handle, new IntPtr(atom), new IntPtr(unchecked((long)packed)))
            || !SetWindowPos(Handle, IntPtr.Zero, -30000, -30000, 100, 100, 0x14))
            throw new InvalidOperationException("Could not prepare hidden fixture window.");
    }
    public bool Restored {
        get { Rect r; return GetProp(Handle, new IntPtr(atom)) == IntPtr.Zero
            && GetWindowRect(Handle, out r) && r.Left > -10000 && r.Top > -10000; }
    }
    public void Dispose() { DestroyHandle(); GlobalDeleteAtom(atom); }
}
public sealed class HungExplorerWindow : NativeWindow, IDisposable {
    public HungExplorerWindow() {
        CreateHandle(new CreateParams { Caption = "hidden fake Explorer", Style = unchecked((int)0x80000000), ExStyle = 0x08000080 });
        File.WriteAllText("fake-window.txt", Handle.ToInt64().ToString());
    }
    protected override void WndProc(ref Message message) {
        if (message.Msg == 0x8001) {
            File.WriteAllText("fake-entered", "blocked");
            while (!File.Exists("fake-release")) Thread.Sleep(25);
            message.Result = new IntPtr(42);
            return;
        }
        base.WndProc(ref message);
    }
    public void Dispose() { DestroyHandle(); }
}
public sealed class SlowSettingsWindow : NativeWindow, IDisposable {
    readonly string number;
    public SlowSettingsWindow(string number) {
        this.number = number;
        CreateHandle(new CreateParams { Caption = "hidden settings fixture", Style = unchecked((int)0x80000000), ExStyle = 0x08000080 });
        File.WriteAllText("slow-ready-" + number, Handle.ToInt64().ToString());
    }
    protected override void WndProc(ref Message message) {
        if (message.Msg == 0x001A) {
            if (Marshal.PtrToStringUni(message.LParam) != "TraySettings") throw new Exception("Notification payload lifetime lost.");
            File.WriteAllText("slow-entered-" + number, "entered");
            // Longer than the 300 ms fixture probe interval, so the send is
            // genuinely slow, yet three serial recipients still finish inside
            // the shortened fixture recovery window.
            Thread.Sleep(400);
            File.WriteAllText("slow-returned-" + number, "returned");
        }
        base.WndProc(ref message);
    }
    public void Dispose() { DestroyHandle(); }
}
public sealed class FakeTaskbarWindow : IDisposable {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandle(string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern ushort RegisterClass(ref WindowClass value);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr DefWindowProc(IntPtr window, uint message, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr window, int command);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateWindowEx(uint extended, string name, string title, uint style,
        int x, int y, int width, int height, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr parameter);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr window);
    delegate IntPtr WindowProc(IntPtr window, uint message, IntPtr w, IntPtr l);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WindowClass {
        public uint Style; public WindowProc Proc; public int ClassExtra, WindowExtra;
        public IntPtr Instance, Icon, Cursor, Background;
        public string Menu, Name;
    }
    readonly WindowProc proc = DefWindowProc;
    readonly IntPtr window;
    public FakeTaskbarWindow(string ready) {
        var wc = new WindowClass { Proc = proc, Name = "Shell_TrayWnd", Instance = GetModuleHandle(null) };
        if (RegisterClass(ref wc) == 0) throw new Exception("Fake taskbar class registration failed.");
        window = CreateWindowEx(0x08000080, "Shell_TrayWnd", ready, 0x80000000,
            -30000, -30000, 100, 20, IntPtr.Zero, IntPtr.Zero, wc.Instance, IntPtr.Zero);
        if (window == IntPtr.Zero) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        SupervisorStopFixture.PublishFile(ready, window.ToInt64().ToString());
    }
    public void Show() { ShowWindowAsync(window, 8); }
    public void Dispose() { DestroyWindow(window); GC.KeepAlive(proc); }
}
public static class SupervisorStopFixture {
    [StructLayout(LayoutKind.Sequential)]
    struct NativeMessage {
        public IntPtr Window;
        public uint Message;
        public UIntPtr WParam;
        public IntPtr LParam;
        public uint Time;
        public int X, Y;
        public uint Private;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool PeekMessage(out NativeMessage message, IntPtr window, uint first, uint last, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr DispatchMessage(ref NativeMessage message);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool PostThreadMessage(uint threadId, uint message, UIntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", SetLastError = true)]
    static extern UIntPtr SetTimer(IntPtr window, UIntPtr id, uint interval, IntPtr callback);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    const uint RemoveMessage = 1;
    const uint TimerMessage = 0x0113;

    static bool PumpOneMessage(UIntPtr probeTimer) {
        NativeMessage message;
        if (!PeekMessage(out message, IntPtr.Zero, 0, 0, RemoveMessage)) return false;
        // The windowless timer delivers WM_TIMER on this STA queue. Run the
        // handler here so WinForms cannot open a modal ThreadException dialog
        // and reenter the GUI pump while the fixture is trying to stall it.
        if (probeTimer != UIntPtr.Zero && message.Window == IntPtr.Zero &&
            message.Message == TimerMessage && message.WParam == probeTimer)
            EchoProbes();
        else DispatchMessage(ref message);
        return true;
    }
    static bool PumpUnlessStalled(string stall, string acknowledgement, UIntPtr probeTimer) {
        // DoEvents drains the queue, so a busy timer can keep it from returning
        // to the control loop. Recheck the stall before each message instead.
        if (!File.Exists(stall)) return PumpOneMessage(probeTimer);
        if (!File.Exists(acknowledgement)) File.WriteAllText(acknowledgement, "stalled");
        return false;
    }
    static void VerifyPumpControl() {
        const uint testMessage = 0x8000;
        NativeMessage message;
        PeekMessage(out message, IntPtr.Zero, testMessage, testMessage, 0); // Create a thread queue, no window.
        for (int i = 0; i < 2; i++)
            if (!PostThreadMessage(GetCurrentThreadId(), testMessage, UIntPtr.Zero, IntPtr.Zero))
                throw new Exception("Could not enqueue the fixture pump check.");
        if (!PumpUnlessStalled("pump-check-stall", "pump-check-seen", UIntPtr.Zero))
            throw new Exception("The fixture did not pump the first message.");
        File.WriteAllText("pump-check-stall", "stall");
        if (PumpUnlessStalled("pump-check-stall", "pump-check-seen", UIntPtr.Zero) || !File.Exists("pump-check-seen")
            || !PeekMessage(out message, IntPtr.Zero, testMessage, testMessage, 0))
            throw new Exception("The fixture drained a busy queue or pumped while stalled.");
        File.Delete("pump-check-stall");
        if (!PumpUnlessStalled("pump-check-stall", "pump-check-seen", UIntPtr.Zero) ||
            PeekMessage(out message, IntPtr.Zero, testMessage, testMessage, 0))
            throw new Exception("The fixture did not resume pumping.");
    }
    internal static void PublishFile(string path, string text) {
        // Readers poll by name. Publish only after closing the writer, so
        // they never see an empty or write-locked request/reply/ready file.
        string staged = "." + path + ".tmp";
        File.WriteAllText(staged, text);
        File.Move(staged, path);
    }
    static void EchoProbes() {
        foreach (string request in Directory.GetFiles(".", "probe-*")) {
            // The nonce is in the filename, not the contents. Neither side
            // opens the other's marker or races a rename or delete handle.
            string nonce = Path.GetFileName(request).Substring("probe-".Length);
            if (!Regex.IsMatch(nonce, "^[0-9a-f]{32}$")) continue;
            string reply = "reply-" + nonce;
            if (!File.Exists(reply)) File.WriteAllText(reply, "");
        }
    }
    sealed class LeaseWindow : NativeWindow, IDisposable {
        public LeaseWindow() {
            CreateHandle(new CreateParams { Caption = "hidden lease fixture", Style = unchecked((int)0x80000000), ExStyle = 0x08000080 });
        }
        public void Dispose() { DestroyHandle(); }
    }
    static void AppBar(StreamWriter output, string op, IntPtr hwnd) {
        output.WriteLine("{\"v\":1,\"type\":\"appbar\",\"op\":\"" + op
            + "\",\"hwnd\":" + hwnd.ToInt64() + ",\"edge\":1,\"rect\":[0,0,100,24]}");
    }
    static void Lifecycle(StreamWriter output, string state) {
        output.WriteLine("{\"v\":1,\"type\":\"lifecycle\",\"state\":\"" + state + "\"}");
    }
    static int PipeChild(string mode) {
        int pid = System.Diagnostics.Process.GetCurrentProcess().Id;
        string path = Environment.GetEnvironmentVariable("CAELESTIA_SUPERVISOR_PIPE") ?? "";
        string token = Environment.GetEnvironmentVariable("CAELESTIA_SUPERVISOR_TOKEN") ?? "";
        if (!Regex.IsMatch(path, @"^\\\\\.\\pipe\\CaelestiaSupervisor-\d+-[0-9a-f]{16}$")
            || !Regex.IsMatch(token, "^[0-9a-f]{32}$")) return 81;
        using (var pipe = new NamedPipeClientStream(".", path.Substring(@"\\.\pipe\".Length), PipeDirection.InOut, PipeOptions.Asynchronous)) {
            pipe.Connect(3000);
            var input = new StreamReader(pipe, new UTF8Encoding(false, true));
            var output = new StreamWriter(pipe, new UTF8Encoding(false)) { AutoFlush = true, NewLine = "\n" };
            if (mode == "pipe-bad-token") token = (token[0] == '0' ? '1' : '0') + token.Substring(1);
            output.WriteLine("{\"v\":1,\"type\":\"hello\",\"token\":\"" + token + "\",\"pid\":"
                + (mode == "pipe-wrong-pid" ? pid + 1 : pid)
                + ",\"capabilities\":[\"liveness\",\"explorer-epoch\",\"appbar-lease\",\"lifecycle\"]}");
            if (mode != "pipe-valid") {
                bool rejected;
                try { rejected = input.ReadLine() == null; } catch (IOException) { rejected = true; }
                if (!rejected) return 82;
                File.WriteAllText("pipe-rejected", "closed");
                Console.WriteLine("  INFO qml: CAELESTIA_SHELL_READY");
                Console.Out.Flush();
                while (!File.Exists("pipe-exit")) {
                    Application.DoEvents();
                    EchoProbes();
                    Thread.Sleep(10);
                }
                return 0;
            }

            var queue = new Queue<string>();
            var reader = new Thread(delegate() {
                try {
                    string frame;
                    while ((frame = input.ReadLine()) != null) lock (queue) queue.Enqueue(frame);
                } catch (IOException) {} catch (ObjectDisposedException) {}
            }) { IsBackground = true };
            reader.Start();
            using (var kept = new LeaseWindow())
            using (var removed = new LeaseWindow())
            using (var journalOnly = new LeaseWindow())
            using (var journalAndPipe = new LeaseWindow()) {
                var seenWelcome = false;
                while (!File.Exists("pipe-exit")) {
                    Application.DoEvents();
                    string frame = null;
                    if (!File.Exists("stall")) {
                        lock (queue) { if (queue.Count != 0) frame = queue.Dequeue(); }
                    } else if (!File.Exists("pipe-stall-seen")) File.WriteAllText("pipe-stall-seen", "");
                    if (frame != null) {
                        var kind = Regex.Match(frame, "\"type\":\"([a-z_]+)\"").Groups[1].Value;
                        if (!seenWelcome && kind != "welcome") return 83;
                        seenWelcome = true;
                        if (kind == "ping") {
                            string nonce = Regex.Match(frame, "\"nonce\":\"([0-9a-f]+)\"").Groups[1].Value;
                            if (nonce.Length == 0) return 84;
                            output.WriteLine("{\"v\":1,\"type\":\"pong\",\"nonce\":\"" + nonce + "\"}");
                            File.WriteAllText("pipe-pong-" + nonce, "");
                        } else File.AppendAllText("pipe-events.jsonl", frame + "\n");
                    }
                    if (seenWelcome && File.Exists("pipe-ready")) {
                        AppBar(output, "register", kept.Handle);
                        AppBar(output, "update", kept.Handle);
                        AppBar(output, "register", removed.Handle);
                        AppBar(output, "remove", removed.Handle);
                        AppBar(output, "register", journalAndPipe.Handle);
                        File.WriteAllText("pipe-lease-kept", kept.Handle.ToInt64().ToString());
                        File.WriteAllText("pipe-journal-only", journalOnly.Handle.ToInt64().ToString());
                        File.WriteAllText("pipe-journal-and-pipe", journalAndPipe.Handle.ToInt64().ToString());
                        Lifecycle(output, "ready");
                        File.Delete("pipe-ready");
                    }
                    if (seenWelcome && File.Exists("pipe-pause")) {
                        Lifecycle(output, "paused");
                        File.Delete("pipe-pause");
                    }
                    if (seenWelcome && File.Exists("pipe-resume")) {
                        Lifecycle(output, "active");
                        File.Delete("pipe-resume");
                    }
                    Thread.Sleep(10);
                }
            }
        }
        return 0;
    }
    [STAThread] public static int Main(string[] args) {
        try { return Run(args); }
        catch (Exception error) { Console.Error.WriteLine(error); return 98; }
    }
    static int Run(string[] args) {
        if (args[0] == "--check-pump") { VerifyPumpControl(); return 0; }
        if (args[0] == "--slow") {
            using (var window = new SlowSettingsWindow(args[1])) {
                while (!File.Exists("slow-stop")) { Application.DoEvents(); Thread.Sleep(5); }
            }
            return 0;
        }
        if (args[0] == "--bystander") { Thread.Sleep(60000); return 0; }
        if (args[0] == "--taskbar" || args[0] == "--decoy") {
            using (var window = new FakeTaskbarWindow(args[0].Substring(2) + "-ready")) {
                int pass = 0;
                while (!File.Exists("taskbars-stop")) {
                    if (args[0] == "--taskbar" && File.Exists("taskbar-show-" + pass)) { window.Show(); pass++; }
                    Application.DoEvents(); Thread.Sleep(5);
                }
            }
            return 0;
        }
        if (args[0] == "--explorer") {
            using (var window = new HungExplorerWindow()) {
                while (!File.Exists("fake-stop")) { Application.DoEvents(); Thread.Sleep(25); }
            }
            return 0;
        }
        if (args[0] == "--witness") {
            using (var window = new StopFixtureWindow()) {
                File.WriteAllText("witness-ready", "ready");
                while (!File.Exists("witness-stop")) {
                    Application.DoEvents();
                    if (window.Restored) File.WriteAllText("witness-restored", "restored");
                    Thread.Sleep(25);
                }
            }
            return 0;
        }
        string prefix = Path.GetDirectoryName(System.Diagnostics.Process.GetCurrentProcess().MainModule.FileName);
        string mode = File.ReadAllText(Path.Combine(prefix, "mode.txt"));
        if (args[0] == "--child") {
            File.AppendAllText(Path.Combine(prefix, "child-starts.txt"), "start\n");
            if (mode.StartsWith("pipe-")) return PipeChild(mode);
            int attempt = File.ReadAllLines(Path.Combine(prefix, "child-starts.txt")).Length;
            bool reported = false;
            if (mode != "controlled" && mode != "never-ready" && mode != "early-clean" && mode != "supervisor-failure-early") {
                Console.WriteLine("  INFO qml: CAELESTIA_SHELL_READY");
                Console.Out.Flush();
                reported = true;
            }
            if (mode == "crash") return 7;
            if (mode == "clean" || mode == "early-clean") return 0;
            // Only this STA message-pump timer may echo a probe. SetTimer
            // targets the thread queue, so the liveness fake has no windows.
            bool liveness = mode.StartsWith("liveness-");
            int pid = System.Diagnostics.Process.GetCurrentProcess().Id;
            string stall = "stall-" + pid, stallSeen = "stall-seen-" + pid;
            UIntPtr probeTimer = UIntPtr.Zero;
            if (liveness && mode != "liveness-legacy") {
                probeTimer = SetTimer(IntPtr.Zero, UIntPtr.Zero, 10, IntPtr.Zero);
                if (probeTimer == UIntPtr.Zero) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
                File.WriteAllText("gui-pump-ready-" + pid, Environment.CurrentDirectory);
            }
            while (true) {
                bool dispatched = liveness && PumpUnlessStalled(stall, stallSeen, probeTimer);
                if (!liveness) Application.DoEvents();
                if (File.Exists("pause-shell")) {
                    Console.WriteLine("  INFO qml: CAELESTIA_SHELL_PAUSED");
                    Console.Out.Flush();
                    File.Delete("pause-shell");
                }
                if (File.Exists("resume-shell")) {
                    Console.WriteLine("  INFO qml: CAELESTIA_SHELL_ACTIVE");
                    Console.Out.Flush();
                    File.Delete("resume-shell");
                }
                if (!reported && File.Exists("ready-" + attempt)) {
                    Console.WriteLine("2026-11-11 12:00:00.000  INFO qml: CAELESTIA_SHELL_READY");
                    Console.Out.Flush();
                    reported = true;
                }
                if (File.Exists("exit-" + attempt)) return 7;
                if (File.Exists("reload-dip")) {
                    Console.WriteLine("  INFO qml: CAELESTIA_SHELL_NOT_READY");
                    Console.Out.Flush();
                    File.Delete("reload-dip");
                    File.WriteAllText("dip-seen", "dip");
                }
                if (mode == "normal" && File.Exists(Path.Combine(prefix, "quit-called.txt"))) {
                    Thread.Sleep(700);
                    File.WriteAllText(Path.Combine(prefix, "normal-exit.txt"), "clean");
                    return 0;
                }
                if (!dispatched) Thread.Sleep(liveness ? 5 : 25);
            }
        }
        if (args.Length >= 2 && args[args.Length - 2] == "supervisorProbe") {
            if (mode.StartsWith("pipe-")) File.AppendAllText(Path.Combine(prefix, "legacy-probes.txt"), "probe\n");
            string nonce = args[args.Length - 1];
            if (!Regex.IsMatch(nonce, "^[0-9a-f]{32}$")) return 97;
            File.WriteAllText("probe-" + nonce, "");
            while (!File.Exists("reply-" + nonce)) Thread.Sleep(10);
            Console.WriteLine(nonce);
            return 0;
        }
        if (args[args.Length - 1] != "quit") return 9;
        File.WriteAllText(Path.Combine(prefix, "quit-called.txt"), "accepted");
        return mode == "ipc-failure" ? 3 : 0;
    }
}
'@
}
if ($LivenessOnly) {
    Add-Type -TypeDefinition (New-PatchedSupervisorSource $token $PSScriptRoot) `
        -ReferencedAssemblies (Get-CaelestiaDesktopTakeoverReferences) -ErrorAction Stop
    [Caelestia.Takeover.TaskbarEventFixture]::VerifyLiveness()
    Write-Output 'PASS GUI and render liveness policy.'
    return
}
if ($HeadlessOnly) {
    # Compile and check the fixture without starting a supervisor or fake windows.
    Add-Type -TypeDefinition (New-PatchedSupervisorSource $token $PSScriptRoot) `
        -ReferencedAssemblies (Get-CaelestiaDesktopTakeoverReferences) -ErrorAction Stop
    Invoke-ManagedSupervisorChecks
    $pumpRoot = New-TestTempDirectory 'caelestia-supervisor-pump-'
    try {
        $fake = Join-Path $pumpRoot 'qs.exe'
        New-SupervisorStopFixtureExecutable $fake
        $pumpCheck = Start-FixtureProcess $fake '--check-pump' $pumpRoot (Join-Path $pumpRoot 'pump')
        Assert ($pumpCheck.WaitForExit(5000) -and $pumpCheck.ExitCode -eq 0) `
            ("Fixture pump check failed: " + (Get-Content -LiteralPath (Join-Path $pumpRoot 'pump.err') -Raw))
        Write-Output 'PASS fixture pump control: a pending message remains queued until the stall is released.'
        [IO.File]::WriteAllText((Join-Path $pumpRoot 'mode.txt'), 'liveness-quit')
        $gui = Start-FixtureProcess $fake '--child' $pumpRoot (Join-Path $pumpRoot 'child')
        Wait-Until { Test-Path -LiteralPath (Join-Path $pumpRoot "gui-pump-ready-$($gui.Id)") } 'Windowless timer did not start.' 5000
        $stall = Request-FixtureStall $pumpRoot $gui 'headless pump check'
        $nonce = [guid]::NewGuid().ToString('N')
        $reply = Join-Path $pumpRoot "reply-$nonce"
        # The old reader tried to open and delete requests during the tick.
        # Hold the producer's file open to verify that only its name matters.
        $request = [IO.File]::Open((Join-Path $pumpRoot "probe-$nonce"), 'CreateNew', 'Write', 'None')
        try {
            Assert (-not (Test-Path -LiteralPath $reply)) 'The windowless timer answered while stalled.'
            Remove-Item -LiteralPath $stall
            Wait-Until { Test-Path -LiteralPath $reply } 'The resumed timer did not reply to a locked request.' 5000
        } finally { $request.Dispose() }
        Write-Output 'PASS windowless liveness: the real fake stalled, then answered a probe without opening its locked marker.'
    } finally {
        foreach ($process in $children) {
            if (-not $process.HasExited) { $process.Kill(); $null = $process.WaitForExit(5000) }
            $process.Dispose()
        }
        foreach ($path in [IO.Directory]::GetFiles($pumpRoot)) { [IO.File]::Delete($path) }
        [IO.Directory]::Delete($pumpRoot)
    }
    return
}

$powershell = Get-CaelestiaPowerShellPath
$root = New-TestTempDirectory 'caelestia-supervisor-stop-'
try {
    $scripts = Join-Path $root 'scripts'
    Write-FixtureScripts $scripts $token $root
    Import-CaelestiaDesktopTakeover -ScriptRoot $scripts -SourceOnly
    Invoke-ManagedSupervisorChecks
    $grace = [Caelestia.Takeover.Supervisor]::ChildExitGraceMs
    $fake = Join-Path $root 'qs.exe'
    New-SupervisorStopFixtureExecutable $fake
    if ($LaneCount -lt 2) {
        # One process, one token: the original fully sequential coverage.
        Invoke-TaskbarsCase
        Invoke-AutoHideRecoveryCase
        foreach ($mode in @('pipe-valid', 'pipe-bad-token', 'pipe-wrong-pid')) { Invoke-PipeCase $mode }
        foreach ($mode in @('controlled', 'never-ready', 'early-clean', 'stop-before-ready', 'launch-error')) { Invoke-ReadinessCase $mode }
        foreach ($mode in @('hung', 'normal', 'ipc-failure', 'clean', 'crash', 'explorer-hung', 'explorer-retry',
            'notification-quit', 'notification-recovery', 'liveness-frozen', 'liveness-stall', 'liveness-legacy',
            'liveness-suspend', 'liveness-quit', 'liveness-disabled', 'liveness-pause', 'liveness-update',
            'stuck-quit', 'stuck-start', 'supervisor-failure', 'supervisor-failure-quit',
            'supervisor-failure-early')) { Invoke-ModeCase $mode }
    } else {
        # Lane roots, tokens and scripts copies are disjoint, so the cases keep
        # their in-lane order while supervisor lifetimes overlap across lanes.
        $runnerPath = Join-Path $root 'lane-runner.ps1'
        [IO.File]::WriteAllText($runnerPath, $laneRunnerSource)
        $laneCases = [ordered]@{
            'fixture'   = @('taskbars', 'auto-hide', 'pipe:pipe-valid', 'pipe:pipe-bad-token', 'pipe:pipe-wrong-pid')
            'readiness' = @('readiness:controlled', 'readiness:never-ready', 'readiness:early-clean',
                'readiness:stop-before-ready', 'readiness:launch-error')
            'modes-1'   = @('mode:hung', 'mode:normal', 'mode:ipc-failure', 'mode:clean', 'mode:crash')
            'modes-2'   = @('mode:explorer-hung', 'mode:explorer-retry', 'mode:notification-quit', 'mode:notification-recovery')
            'modes-3'   = @('mode:liveness-legacy', 'mode:liveness-frozen', 'mode:liveness-stall', 'mode:liveness-suspend')
            'modes-4'   = @('mode:liveness-quit', 'mode:liveness-disabled', 'mode:liveness-pause', 'mode:liveness-update')
            'modes-5'   = @('mode:stuck-quit', 'mode:stuck-start')
            'modes-6'   = @('mode:supervisor-failure', 'mode:supervisor-failure-quit', 'mode:supervisor-failure-early')
        }
        foreach ($name in $laneCases.Keys) {
            while (@($lanes | Where-Object { -not $_.Process.HasExited }).Count -ge $LaneCount) {
                Start-Sleep -Milliseconds 50
            }
            $laneRoot = Join-Path $root ('lane-' + $name)
            [IO.Directory]::CreateDirectory($laneRoot) | Out-Null
            $laneScripts = Join-Path $laneRoot 'scripts'
            $laneToken = [guid]::NewGuid().ToString('N')
            Write-FixtureScripts $laneScripts $laneToken $laneRoot
            $specPath = Join-Path $laneRoot 'lane.json'
            [ordered]@{
                LaneRoot = $laneRoot; Scripts = $laneScripts; Token = $laneToken
                PowerShell = $powershell; FakeSource = $fake; TestFile = $PSCommandPath
                Cases = @($laneCases[$name])
            } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $specPath -Encoding UTF8
            $laneProcess = Start-FixtureProcess $powershell `
                ('-NoProfile -Sta -File "' + $runnerPath + '" -LaneSpec "' + $specPath + '"') `
                $laneRoot (Join-Path $laneRoot 'lane')
            $lanes += [pscustomobject]@{
                Name = $name; Root = $laneRoot; Token = $laneToken
                Process = $laneProcess; Log = (Join-Path $laneRoot 'lane') }
        }
        foreach ($lane in $lanes) { $null = $lane.Process.WaitForExit() }
        # Replaying in declaration order keeps the PASS sequence deterministic.
        foreach ($lane in $lanes) {
            $outPath = $lane.Log + '.out'
            if (Test-Path -LiteralPath $outPath) {
                foreach ($line in [IO.File]::ReadAllLines($outPath)) { Write-Output $line }
            }
        }
        foreach ($lane in $lanes) {
            Assert ($lane.Process.ExitCode -eq 0) ("Supervisor lane '" + $lane.Name + "' exited " + $lane.Process.ExitCode +
                ': ' + $(if (Test-Path -LiteralPath ($lane.Log + '.err')) { [IO.File]::ReadAllText($lane.Log + '.err').Trim() }))
        }
    }
} catch {
    Write-Output ("FAIL supervisor fixture: " + $_.Exception.Message + " [line " + $_.InvocationInfo.ScriptLineNumber + ": " + $_.InvocationInfo.Line.Trim() + "]")
    if ($statusPath -and (Test-Path -LiteralPath $statusPath)) { Get-Content -LiteralPath $statusPath }
    if ($case) {
        foreach ($log in @('watchdog.out', 'watchdog.err', 'quit.err')) {
            $path = Join-Path $case $log
            if (Test-Path -LiteralPath $path) { Get-Content -LiteralPath $path }
        }
    }
    throw
} finally {
    # Release every lane recovery event so an isolated owner can reap its own
    # child even when the failure happened before a handle was captured.
    foreach ($lane in $lanes) {
        try {
            $recovery = [Threading.EventWaitHandle]::OpenExisting(
                'Local\CaelestiaDesktopTakeover-Test-' + $lane.Token + '-Recovery')
            try { $null = $recovery.Set() } finally { $recovery.Dispose() }
        } catch [Threading.WaitHandleCannotBeOpenedException] { }
    }
    try {
        $recovery = [Threading.EventWaitHandle]::OpenExisting($mutexName + '-Recovery')
        try { $null = $recovery.Set() } finally { $recovery.Dispose() }
    } catch [Threading.WaitHandleCannotBeOpenedException] { }
    foreach ($watchdog in $watchdogs) {
        if (-not $watchdog.HasExited) { $null = $watchdog.WaitForExit(10000) }
    }
    # Every handle here belongs to a process this fixture started or the
    # supervisor's recorded child. Lane roots are killed by tree so no
    # watchdog, fake taskbar or probe survives a failed assertion. Never
    # discover or terminate by process name.
    foreach ($process in $children) {
        try {
            if (-not $process.HasExited) {
                $null = & taskkill /PID $process.Id /T /F 2>$null
                $null = $process.WaitForExit(5000)
            }
        } finally { $process.Dispose() }
    }
    foreach ($lane in $lanes) {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey(
            'Software\Quickshell\AppBars-Fixture-' + $lane.Token, $false)
    }
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($fixtureAppBarKey, $false)
    $safeRoot = Resolve-CaelestiaDirectory $root
    Assert ((Split-Path -Parent $safeRoot) -eq [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') -and
        (Split-Path -Leaf $safeRoot) -like 'caelestia-supervisor-stop-*') 'Unsafe supervisor fixture cleanup path.'
    Assert-CaelestiaNoReparsePoints $safeRoot
    Remove-Item -LiteralPath $safeRoot -Recurse -Force
}
