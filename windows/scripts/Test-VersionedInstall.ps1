[CmdletBinding()]
param(
    [ValidateSet('core', 'migration', 'scheme-basic', 'scheme-ordering', 'scheme-recovery', 'scheme-generations', 'tail', 'edge-cases')][string]$Section,
    [switch]$Sequential,
    [ValidateRange(1, 4)][int]$SectionJobs = 4
)
$ErrorActionPreference = 'Stop'
$versionedSectionOrder = @('core', 'migration', 'scheme-basic', 'scheme-ordering', 'scheme-recovery', 'scheme-generations', 'tail', 'edge-cases')
function Test-VersionedInstallSection([string]$Name) { return -not $Section -or $Section -eq $Name }
if (-not $Section -and -not $Sequential) {
    # The sections own disjoint GUID prefixes, registry roots, mutex names and
    # temporary trees. Replay fixed inventory order so scheduler races never
    # change output while the sections overlap.
    function ConvertTo-VersionedArgument([string]$Value) {
        $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
        return '"' + [regex]::Replace($escaped, '(\\+)$', '$1$1') + '"'
    }
    $parallelRoot = Join-Path $env:TEMP ('caelestia-version-sections-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($parallelRoot) | Out-Null
    $startOrder = @('scheme-recovery', 'scheme-ordering', 'scheme-basic', 'scheme-generations', 'core', 'tail', 'migration', 'edge-cases')
    $running = New-Object 'System.Collections.Generic.List[object]'
    $finished = @{}
    $next = 0
    $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    try {
        while ($next -lt $startOrder.Count -or $running.Count) {
            while ($next -lt $startOrder.Count -and $running.Count -lt $SectionJobs) {
                $name = $startOrder[$next]
                $isolated = Join-Path $parallelRoot $name
                $temporary = Join-Path $isolated 'temp'
                [IO.Directory]::CreateDirectory($temporary) | Out-Null
                $scriptPath = if ($name -eq 'edge-cases') { Join-Path $PSScriptRoot 'Test-InstallerUpdateEdgeCases.ps1' } else { $PSCommandPath }
                $arguments = @('-NoProfile', '-NonInteractive', '-File', $scriptPath)
                if ($name -ne 'edge-cases') { $arguments += @('-Section', $name) }
                $info = New-Object Diagnostics.ProcessStartInfo
                $info.FileName = $pwsh
                $info.Arguments = ($arguments | ForEach-Object { ConvertTo-VersionedArgument $_ }) -join ' '
                $info.WorkingDirectory = $PSScriptRoot
                $info.UseShellExecute = $false
                $info.CreateNoWindow = $true
                $info.RedirectStandardOutput = $true
                $info.RedirectStandardError = $true
                $info.EnvironmentVariables['CAELESTIA_TEST_OUTPUT_ROOT'] = $isolated
                $clock = [Diagnostics.Stopwatch]::StartNew()
                $process = [Diagnostics.Process]::Start($info)
                $running.Add([pscustomobject]@{
                    name = $name; process = $process; clock = $clock
                    stdout = $process.StandardOutput.ReadToEndAsync()
                    stderr = $process.StandardError.ReadToEndAsync()
                })
                $next++
            }
            foreach ($item in @($running | Where-Object { $_.process.HasExited })) {
                $item.process.WaitForExit()
                $finished[$item.name] = [pscustomobject]@{
                    exitCode = $item.process.ExitCode
                    seconds = [Math]::Round($item.clock.Elapsed.TotalSeconds, 2)
                    output = $item.stdout.GetAwaiter().GetResult() + $item.stderr.GetAwaiter().GetResult()
                }
                $item.process.Dispose()
                $null = $running.Remove($item)
            }
            if ($running.Count) { Start-Sleep -Milliseconds 50 }
        }
    } finally {
        foreach ($item in $running) {
            try {
                if (-not $item.process.HasExited) { & "$env:SystemRoot\System32\taskkill.exe" /PID $item.process.Id /T /F | Out-Null }
            } finally { $item.process.Dispose() }
        }
    }
    if ($finished.Count -ne $versionedSectionOrder.Count) { throw 'Not every versioned-install section completed.' }
    $failed = $false
    foreach ($name in $versionedSectionOrder) {
        Write-Output ("--- versioned-install section {0} ({1:N2}s) ---" -f $name, $finished[$name].seconds)
        Write-Output $finished[$name].output
        if ($finished[$name].exitCode -ne 0) { $failed = $true }
    }
    if ((Split-Path -Leaf $parallelRoot) -like 'caelestia-version-sections-*') {
        Remove-Item -LiteralPath $parallelRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($failed) { throw 'Versioned-install parallel sections failed.' }
    return
}
. (Join-Path $PSScriptRoot 'Caelestia-InstallCommon.ps1')
. "$PSScriptRoot\Test-Common.ps1"
$root = Resolve-CaelestiaDirectory (Join-Path $env:TEMP ('caelestia-version-test-' + [guid]::NewGuid().ToString('N')))
[IO.Directory]::CreateDirectory($root) | Out-Null
# Integration fixtures that do not exercise the 260-character Run limit use a
# short root directly under TEMP. A prefix under $root is already long enough
# that its Run command needs 8.3 shortening, and a volume may create no short
# names (for example a non-system volume with 8.3 disabled).
$shortRoot = Join-Path $env:TEMP ('cvt-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[IO.Directory]::CreateDirectory($shortRoot) | Out-Null
$shortRoot = Resolve-CaelestiaDirectory $shortRoot
$script:registryTestId = [guid]::NewGuid().ToString('N')
$script:registryTestRoot = 'HKCU:\Software\CaelestiaWindowsTests\' + $script:registryTestId
# Exercise the real registry operations, but never Windows' live startup key or
# Apps & features root.
function Get-CaelestiaAutostartKey { return $script:registryTestRoot + '\Run' }
function Get-CaelestiaUninstallKeyRoot { return $script:registryTestRoot + '\Uninstall' }
$pinnedMsiHost = 'C:\Program Files\PowerShell\7\pwsh.exe'
$pinnedStoreHost = 'C:\Users\TwentyCharUserNameXX\AppData\Local\Microsoft\WindowsApps\Microsoft.PowerShell_8wekyb3d8bbwe\pwsh.exe'
# Keep the production naming helper for its naming assertions, then route every
# write to disposable paths owned by this test. The process is a test, not the
# user's live installation.
$script:realGetIntegration = ${function:Get-CaelestiaIntegration}
function Get-CaelestiaIntegration([string]$Prefix) {
    $key = (Get-CaelestiaInstallLockKey $Prefix).Substring(0, 16)
    $directory = Join-Path $root ('integration\' + $key)
    return @{
        RunName = 'CaelestiaTestRun-' + $key.Substring(0, 8)
        UninstallKey = 'CaelestiaTest-' + $key
        Shortcut = Join-Path $directory 'Caelestia Windows.lnk'
        SwitchBackShortcut = Join-Path $directory 'Switch back to Windows.lnk'
        DesktopShortcut = Join-Path $directory 'Desktop.lnk'
        Launcher = Join-Path $Prefix 'Caelestia-Launcher.ps1'
    }
}
function Assert-IntegrationNaming {
    $defaultPrefix = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Programs\caelestia-windows')).TrimEnd('\')
    $default = & $script:realGetIntegration $defaultPrefix
    Assert ($default.RunName -eq 'CaelestiaWindows' -and $default.UninstallKey -eq 'CaelestiaWindows') 'The default prefix lost its unsuffixed integration names.'
    Assert ((Split-Path -Leaf $default.Shortcut) -eq 'Caelestia Windows.lnk') 'The default Start-menu shortcut name changed.'
    $customA = & $script:realGetIntegration (Join-Path $root 'custom-a')
    $customB = & $script:realGetIntegration (Join-Path $root 'custom-b')
    $pattern = '^CaelestiaWindows-[a-f0-9]{12}$'
    Assert ($customA.RunName -match $pattern -and $customA.UninstallKey -match $pattern) 'A non-default prefix does not use the hash-suffixed Apps & features name.'
    Assert ($customA.UninstallKey -eq $customA.RunName) 'Run and Apps & features names must share the prefix-derived suffix.'
    Assert ((Split-Path -Leaf $customA.Shortcut) -match '^Caelestia Windows-[a-f0-9]{12}\.lnk$') 'The Start-menu shortcut does not carry the prefix suffix.'
    Assert ((Split-Path -Leaf $customA.SwitchBackShortcut) -match '^Caelestia - Switch back to Windows-[a-f0-9]{12}\.lnk$') 'The switch-back shortcut does not carry the prefix suffix.'
    Assert ($customA.RunName -ne $customB.RunName -and $customA.UninstallKey -ne $customB.UninstallKey) 'Two non-default prefixes collide.'
}
$script:started = 0
$script:failStart = $false
$script:runningPaths = @()
$script:runLauncher = $false
function Get-CaelestiaProcesses([string]$Prefix) {
    foreach ($path in $script:runningPaths) { [pscustomobject]@{ Path = $path } }
}
function Get-CaelestiaSupervisors { return @() }
# The production task builder runs under recording stubs so tests can assert
# the exact -Execute host each activation schedules. The scheduled-task
# cmdlets resolve inside the production script's scope, so the stubs live at
# script scope; only the Execute path is captured.
$script:taskExecutes = [Collections.Generic.List[string]]::new()
$global:caelestiaTestTaskExecutes = $script:taskExecutes
function New-ScheduledTaskAction {
    param($Execute, $WorkingDirectory, $Argument)
    # Called from Manage-Caelestia.ps1 too, where $script: binds to that file's
    # scope; the list is kept on a global name so both callers record.
    if ($null -ne $global:caelestiaTestTaskExecutes) { $global:caelestiaTestTaskExecutes.Add([string]$Execute) }
    [pscustomobject]@{ Execute = $Execute; WorkingDirectory = $WorkingDirectory; Argument = $Argument }
}
function New-ScheduledTaskPrincipal { param($UserId, $LogonType, $RunLevel) return $null }
function New-ScheduledTaskSettingsSet {
    param([switch]$AllowStartIfOnBatteries, [switch]$DontStopIfGoingOnBatteries, [switch]$StartWhenAvailable, $ExecutionTimeLimit)
    [pscustomobject]@{ ExecutionTimeLimit = $ExecutionTimeLimit }
}
function Register-ScheduledTask { param($TaskName, $Action, $Trigger, $Principal, $Settings, $ErrorAction) }
function Start-ScheduledTask { param($TaskName, $ErrorAction) }
function Stop-ScheduledTask { param($TaskName, $TaskPath, $ErrorAction) }
function Get-ScheduledTask { param($TaskName, $TaskPath, $ErrorAction) }
function Get-ScheduledTaskInfo { param($TaskName, $TaskPath, $ErrorAction) }
function Unregister-ScheduledTask { param($TaskName, $TaskPath, [switch]$Confirm, $ErrorAction) }
function Start-CaelestiaDetached {
    param([string]$Prefix, [switch]$LegacyReady, [string]$TaskName = '', [switch]$PreparedSchemeRuntime)
    $script:started++
    if ($env:CAELESTIA_TEST_PROVISION_LOG) {
        Add-Content -LiteralPath $env:CAELESTIA_TEST_PROVISION_LOG -Value ('{0},0,launch' -f [DateTime]::UtcNow.Ticks)
    }
    if (-not $PreparedSchemeRuntime) { throw 'Activation did not request the prepared scheme runtime.' }
    if ($script:failStart) {
        $script:failStart = $false
        # Optionally break the fallback payload at the moment its activation is
        # needed, so the catch must reselect instead of launching it.
        if ($script:breakFallbackPayload) {
            'broken payload' | Set-Content -LiteralPath (Join-Path $script:breakFallbackPayload 'install.json') -Encoding UTF8
            $script:breakFallbackPayload = $null
        }
        throw 'Injected startup failure.'
    }
    if (-not $script:runLauncher) { return }
    # Reproduce the scheduled-task handoff: the launcher runs asynchronously,
    # and the installer only waits 20 s for the shell to become ready. A cold
    # provisioner inside that launch would consume the budget and fail here.
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Get-CaelestiaPowerShellPath
    $info.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' +
        (Join-Path $Prefix 'Start-Caelestia.ps1') + '" -Prefix "' + $Prefix + '" -PreparedSchemeRuntime'
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $process = [Diagnostics.Process]::Start($info)
    try { Wait-CaelestiaReady $Prefix } finally {
        if (-not $process.WaitForExit(5000)) { $process.Kill(); $process.WaitForExit() }
    }
}
function Read-Shortcut([string]$Path) {
    $wsh = New-Object -ComObject WScript.Shell
    $shortcut = $null
    try {
        $shortcut = $wsh.CreateShortcut($Path)
        return [pscustomobject]@{
            TargetPath = [string]$shortcut.TargetPath
            Arguments = [string]$shortcut.Arguments
            WorkingDirectory = [string]$shortcut.WorkingDirectory
            IconLocation = [string]$shortcut.IconLocation
        }
    } finally {
        if ($shortcut) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut) }
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($wsh)
    }
}
if (Test-VersionedInstallSection 'core') {
Assert-IntegrationNaming

# The resolver is the destructive-path guard used before any prefix or profile
# is published, switched or purged. A volume root in any spelling must be
# refused, and the profile, home and Windows-directory refusals must survive.
# This only reads: no root, user directory or missing drive is created or
# touched, and the resolver returns before I/O for a root.
$systemDrive = $env:SystemDrive.TrimEnd('\')
foreach ($unsafe in @(
    $systemDrive, $systemDrive + '\', $systemDrive + '/', $systemDrive.ToLowerInvariant() + '\',
    '\\?\' + $systemDrive + '\',
    'D:', 'D:\', 'D:/', 'd:\', '\\?\D:\',
    '\\server\share', '\\server\share\', '\\?\UNC\server\share', '\\?\UNC\server\share\'
)) {
    $refused = $false
    try { $null = Resolve-CaelestiaDirectory $unsafe } catch { $refused = $true }
    Assert $refused ("Resolve-CaelestiaDirectory accepted the unsafe root '{0}'." -f $unsafe)
}
foreach ($protected in @($env:USERPROFILE, $env:WINDIR, (Split-Path -Parent $env:USERPROFILE))) {
    $refused = $false
    try { $null = Resolve-CaelestiaDirectory $protected } catch { $refused = $true }
    Assert $refused ("Resolve-CaelestiaDirectory accepted the protected location '{0}'." -f $protected)
}
Assert ((Resolve-CaelestiaDirectory $root) -eq $root) 'The resolver refused its own resolved test root.'
Write-Output 'PASS resolver refusals: every volume-root and UNC spelling, the profile, home and Windows directory are refused read-only.'
}

function New-Payload([string]$Prefix, [string]$Label, [string]$AppVersion = '') {
    $path = Join-Path $root ('payload-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($path) | Out-Null
    [IO.File]::WriteAllText((Join-Path $path 'qs.exe'), $Label)
    [IO.File]::WriteAllText((Join-Path $path 'Start-Caelestia.ps1'), 'param($Prefix,$Command = "Start") if ($Command -eq "State") { "fixture" } elseif ($Command -eq "Start") { "fixture-start" }')
    foreach ($name in @('Start-CaelestiaEntry.ps1', 'Switch-CaelestiaToWindows.ps1', 'Caelestia-Launcher.ps1',
        'Caelestia-InstallCommon.ps1', 'Caelestia-Versions.ps1', 'Manage-Caelestia.ps1', 'Uninstall-Caelestia.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $path
    }
    foreach ($name in @('Caelestia-SemVer.ps1', 'Caelestia-UpdateTrust.ps1', 'Caelestia-Update.ps1', 'Caelestia-UpdateSecurity.cs')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $path
    }
    $record = @{
        product = 'caelestia-windows'; version = 1; prefix = $Prefix
        profile = (Join-Path $root 'profile'); installId = 'version-test'
        sourceRevision = $Label; executableSha256 = (Get-FileHash (Join-Path $path 'qs.exe')).Hash
    }
    if ($AppVersion) { $record['appVersion'] = $AppVersion }
    $record | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $path 'install.json') -Encoding UTF8
    return $path
}
function Get-SchemeQsFixture {
    if (-not $script:schemeQs) {
        $script:schemeQs = Join-Path $root 'scheme-qs.exe'
        New-CaelestiaTestExecutable $script:schemeQs @'
using System;
using System.IO;
public static class SchemeProvisioningFixture {
    public static int Main(string[] args) {
        string command = args.Length > 0 ? args[args.Length - 1] : "";
        string payload = Path.GetDirectoryName(System.Diagnostics.Process.GetCurrentProcess().MainModule.FileName);
        string ready = Path.Combine(payload, "shell-ready.txt");
        if (command == "state") {
            // A real shell answers only after it has rendered. The provisioner
            // must delay this marker, not the IPC probe itself.
            bool rendered = File.Exists(ready);
            Console.WriteLine("{\"lifecycle\":{\"generation\":\"scheme\",\"ready\":" +
                (rendered ? "true" : "false") + "},\"screens\":1,\"windows\":[" +
                (rendered ? "{}" : "") + "]}");
            return 0;
        }
        if (command == "quit") {
            if (File.Exists(ready)) File.Delete(ready);
            return 0;
        }
        if (command == "restart" || command == "settings") return 0;
        File.WriteAllText(Path.Combine(payload, "shell-cwd.txt"), Environment.CurrentDirectory);
        File.AppendAllText(Path.Combine(payload, "shell-started.txt"), "started\n");
        File.WriteAllText(Path.Combine(payload, "shell-scheme.txt"),
            (Environment.GetEnvironmentVariable("CAELESTIA_SCHEME_PYTHON") ?? "") + "\n" +
            (Environment.GetEnvironmentVariable("CAELESTIA_SCHEME_HELPER") ?? "") + "\n" +
            (Environment.GetEnvironmentVariable("CAELESTIA_WE_PYTHON") ?? ""));
        File.WriteAllText(ready, "ready");
        return 0;
    }
}
'@
    }
    return $script:schemeQs
}
function Get-FakePythonFixture {
    if (-not $script:fakePython) {
        $directory = Join-Path $root 'fake-python'
        [IO.Directory]::CreateDirectory($directory) | Out-Null
        $script:fakePython = Join-Path $directory 'py.exe'
        New-CaelestiaTestExecutable $script:fakePython @'
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
[assembly: System.Reflection.AssemblyTitle("Python Launcher")]
public static class FakeSchemePython {
    static void Log(string ev) {
        string path = Environment.GetEnvironmentVariable("CAELESTIA_TEST_PROVISION_LOG");
        if (String.IsNullOrEmpty(path)) return;
        try { File.AppendAllText(path, DateTime.UtcNow.Ticks + "," + Process.GetCurrentProcess().Id + "," + ev + "\n"); } catch {}
    }
    public static int Main(string[] args) {
        string exe = Process.GetCurrentProcess().MainModule.FileName;
        if (Path.GetFileName(exe).Equals("py.exe", StringComparison.OrdinalIgnoreCase)) {
            // Any start of the launcher is logged; the stall models a slow or
            // hung interpreter discovery.
            Log("py-launcher");
            int launcherSeconds = 0;
            Int32.TryParse(Environment.GetEnvironmentVariable("CAELESTIA_TEST_PY_LAUNCHER_SECONDS"), out launcherSeconds);
            if (launcherSeconds > 0) Thread.Sleep(launcherSeconds * 1000);
        }
        for (int i = 0; i + 2 < args.Length; i++) {
            if (args[i] == "-m" && args[i + 1] == "venv") {
                string venv = args[i + 2];
                Directory.CreateDirectory(Path.Combine(venv, "Scripts"));
                Directory.CreateDirectory(Path.Combine(venv, "Lib", "site-packages"));
                File.Copy(exe, Path.Combine(venv, "Scripts", "python.exe"), true);
                File.WriteAllText(Path.Combine(venv, "pyvenv.cfg"), "home = " + Path.GetDirectoryName(exe) + "\r\n");
                Log("venv");
                return 0;
            }
        }
        for (int i = 0; i + 1 < args.Length; i++) {
            if (args[i] == "-m" && args[i + 1] == "pip") {
                Log("pip-start");
                foreach (System.Collections.DictionaryEntry entry in Environment.GetEnvironmentVariables()) {
                    string name = (string)entry.Key;
                    if (name.StartsWith("PIP_", StringComparison.OrdinalIgnoreCase) &&
                        !name.Equals("PIP_CONFIG_FILE", StringComparison.OrdinalIgnoreCase)) return 20;
                }
                if (Environment.GetEnvironmentVariable("PIP_CONFIG_FILE") != "nul") return 21;
                if (Array.IndexOf(args, "--require-hashes") < 0 &&
                    (Array.IndexOf(args, "--no-build-isolation") < 0 || Array.IndexOf(args, "--no-deps") < 0)) return 22;
                string failText = Environment.GetEnvironmentVariable("CAELESTIA_TEST_PIP_FAIL");
                if (!String.IsNullOrEmpty(failText)) {
                    Console.Error.WriteLine("ERROR: could not open " + failText);
                    return 1;
                }
                int seconds = 1;
                string raw = Environment.GetEnvironmentVariable("CAELESTIA_TEST_PIP_SECONDS");
                if (!String.IsNullOrEmpty(raw)) Int32.TryParse(raw, out seconds);
                Thread.Sleep(Math.Max(0, seconds) * 1000);
                Log("pip-end");
                return 0;
            }
        }
        for (int i = 0; i + 1 < args.Length; i++) {
            if (args[i] == "-c") {
                string code = args[i + 1];
                if (code.Contains("site.getsitepackages")) {
                    string venv = Path.GetDirectoryName(Path.GetDirectoryName(exe));
                    Console.WriteLine(Path.Combine(venv, "Lib", "site-packages"));
                } else if (code.Contains("sys.executable")) {
                    Console.WriteLine(exe);
                }
                Log("check");
                // A hang.txt next to this python makes only this generation hang.
                if (File.Exists(Path.Combine(Path.GetDirectoryName(exe), "hang.txt"))) Thread.Sleep(30000);
                int wait = 0;
                Int32.TryParse(Environment.GetEnvironmentVariable("CAELESTIA_TEST_CHECK_SECONDS"), out wait);
                if (wait > 0) Thread.Sleep(wait * 1000);
                int exitCode = 0;
                Int32.TryParse(Environment.GetEnvironmentVariable("CAELESTIA_TEST_CHECK_EXIT"), out exitCode);
                return exitCode;
            }
        }
        Log("other");
        return 0;
    }
}
'@
        # The venv launcher follows pyvenv.cfg's home to a python.exe.
        Copy-Item -LiteralPath $script:fakePython -Destination (Join-Path $directory 'python.exe')
    }
    return $script:fakePython
}
function Read-SchemeResult([string]$Path) {
    $lines = @(Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue)
    if (-not $lines.Count) { return $null }
    try { return ($lines[-1] | ConvertFrom-Json) } catch { return $null }
}
function Get-DirectoryHash([string]$Directory) {
    $builder = [Text.StringBuilder]::new()
    foreach ($file in @(Get-ChildItem -LiteralPath $Directory -Recurse -File | Sort-Object FullName)) {
        $null = $builder.Append($file.FullName.Substring($Directory.Length + 1))
        $null = $builder.Append(':')
        $null = $builder.Append((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash)
        $null = $builder.Append("`n")
    }
    return $builder.ToString()
}
# A generation whose interpreter is the fake python, with its own base
# interpreter directory so a test can break it. Created sets the directory's
# creation time, which orders generations of one identity.
function New-TestGeneration([string]$Runtimes, [string]$Name, [string]$Revision, [string]$IdentityId, [object]$Created = $null, [switch]$BrokenBase) {
    $generationRoot = Join-Path $Runtimes $Name
    $scripts = Join-Path $generationRoot 'venv\Scripts'
    $baseDirectory = Join-Path $generationRoot 'base'
    New-Item -ItemType Directory -Force -Path $scripts, $baseDirectory | Out-Null
    $fake = Get-FakePythonFixture
    Copy-Item -LiteralPath $fake -Destination (Join-Path $scripts 'python.exe')
    if (-not $BrokenBase) { Copy-Item -LiteralPath $fake -Destination (Join-Path $baseDirectory 'python.exe') }
    [IO.File]::WriteAllText((Join-Path $generationRoot 'venv\pyvenv.cfg'), "home = $baseDirectory`r`n")
    'fixture' | Set-Content -LiteralPath (Join-Path $generationRoot 'win_scheme.py') -Encoding UTF8
    @{ revision = $Revision; generation = $Name; identity = $IdentityId } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $generationRoot 'generation.json') -Encoding UTF8
    if ($Created) { (Get-Item -LiteralPath $generationRoot).CreationTimeUtc = $Created }
    return $generationRoot
}
function Read-Pointer([string]$ProfileRoot) {
    return (Get-Content -LiteralPath (Join-Path $ProfileRoot 'scheme\runtime.json') -Raw | ConvertFrom-Json)
}
# Production activation selects before the stop and publishes that decision
# with the setter afterwards. Tests that need a fresh probe follow the same
# two-step path; the setter itself can no longer start a process.
function Update-SchemeRuntimeForRevision([string]$ProfileRoot, [string]$Revision, [string]$RuntimePrefix = '', [int]$BudgetSeconds = $script:CaelestiaSchemeProbeBudgetSeconds, [int]$CandidateSeconds = $script:CaelestiaSchemeProbeSliceSeconds) {
    $decision = Select-CaelestiaSchemeGeneration $ProfileRoot $Revision $RuntimePrefix $BudgetSeconds $CandidateSeconds
    return Set-CaelestiaSchemeRuntimeForRevision $ProfileRoot $Revision $RuntimePrefix -Verified $decision
}
# Names and sizes only, so a file held open exclusively can still be compared.
function Get-DirectoryListing([string]$Directory) {
    return ((Get-ChildItem -LiteralPath $Directory -Recurse -File | Sort-Object FullName | ForEach-Object {
        $_.FullName.Substring($Directory.Length + 1) + ':' + $_.Length
    }) -join "`n")
}
# The shell was stopped at 'quit' and relaunched at 'launch'. Verify the
# forbidden work directly, not against an arbitrary hosted-runner wall clock:
# scheduling, filesystem and antivirus latency are not a scheme probe.
# Report elapsed time as diagnostics, not as native performance qualification.
# Separate hung-probe tests below continue to enforce their execution budgets.
function Assert-NoPostQuitProbe([string]$Log, [string]$What, [switch]$LastLaunch, [switch]$NoProbesExpected) {
    $events = @(Get-Content -LiteralPath $Log | ForEach-Object {
        $parts = $_ -split ','
        [pscustomobject]@{ Ticks = [long]$parts[0]; Event = $parts[2] }
    })
    $quit = $events | Where-Object { $_.Event -eq 'quit' } | Select-Object -First 1
    Assert ($null -ne $quit) "$What never stopped the old shell."
    $launches = @($events | Where-Object { $_.Event -eq 'launch' -and $_.Ticks -ge $quit.Ticks })
    Assert ($launches.Count -ge 1) "$What never relaunched the shell."
    $launch = if ($LastLaunch) { $launches[-1] } else { $launches[0] }
    if ($NoProbesExpected) {
        Assert (@($events | Where-Object { $_.Event -eq 'check' }).Count -eq 0) "$What probed a generation although the scheme lock was busy."
    } else {
        Assert (@($events | Where-Object { $_.Event -eq 'check' -and $_.Ticks -lt $quit.Ticks }).Count -ge 1) "$What did not probe before stopping the shell."
    }
    Assert (@($events | Where-Object { $_.Event -eq 'check' -and $_.Ticks -gt $quit.Ticks }).Count -eq 0) "$What probed a generation after the shell had stopped."
    $unexpected = @($events | Where-Object {
        $_.Event -in @('py-launcher', 'venv', 'pip-start', 'pip-end') -and $_.Ticks -gt $quit.Ticks
    })
    Assert ($unexpected.Count -eq 0) "$What started scheme discovery or provisioning after the shell had stopped."
    $stopped = ($launch.Ticks - $quit.Ticks) / 1e7
    Write-Output ("INFO {0}: quit-to-launch={1:N3}s (fixture timing, not a latency gate)." -f $What, $stopped)
}
function New-LauncherPayload([string]$Prefix, [string]$ProfileRoot, [string]$Label, [string]$ProvisionMode, [switch]$LegacyStart) {
    $path = Join-Path $root ('launcher-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($path) | Out-Null
    Copy-Item -LiteralPath (Get-SchemeQsFixture) -Destination (Join-Path $path 'qs.exe')
    foreach ($name in @('Start-CaelestiaEntry.ps1', 'Switch-CaelestiaToWindows.ps1', 'Caelestia-Launcher.ps1',
        'Caelestia-InstallCommon.ps1', 'Caelestia-Versions.ps1', 'Manage-Caelestia.ps1', 'Uninstall-Caelestia.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $path
    }
    foreach ($name in @('Caelestia-SemVer.ps1', 'Caelestia-UpdateTrust.ps1', 'Caelestia-Update.ps1', 'Caelestia-UpdateSecurity.cs')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $path
    }
    if ($LegacyStart) {
        @'
[CmdletBinding()]
param([string]$Prefix, [string]$Command = 'Start', [switch]$SkipSchemeRuntime)
if ($Command -eq 'Quit' -and $env:CAELESTIA_TEST_PROVISION_LOG) { Add-Content -LiteralPath $env:CAELESTIA_TEST_PROVISION_LOG -Value ("{0},0,quit" -f [DateTime]::UtcNow.Ticks) }
if ($Command -ne 'Start') { return }
if (-not $SkipSchemeRuntime) {
    $null = & (Join-Path $PSScriptRoot 'Install-SchemeRuntime.ps1') -ProfileRoot (Join-Path $PSScriptRoot 'fixture-profile.txt') -LockWaitSeconds 0
}
'started' | Set-Content -LiteralPath (Join-Path $Prefix 'shell-started.txt') -Encoding UTF8
'' | Set-Content -LiteralPath (Join-Path $Prefix 'shell-scheme.txt') -Encoding UTF8
'ready' | Set-Content -LiteralPath (Join-Path $Prefix 'shell-ready.txt') -Encoding UTF8
'@ | Set-Content -LiteralPath (Join-Path $path 'Start-Caelestia.ps1') -Encoding UTF8
    } else {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Start-Caelestia.ps1') -Destination $path
    }
    @'
param($StartInfo, $StateDirectory, $ConfigPath, $StdoutPath, $StderrPath)
# Exercise the production launch.json writer without a desktop supervisor.
# Only the process boundary is replaced, and only the disposable qs runs.
function Start-Process {
    param($FilePath, $ArgumentList, $WindowStyle, [switch]$PassThru, $WorkingDirectory, $RedirectStandardOutput, $RedirectStandardError)
    if ($WorkingDirectory -ne $StartInfo.WorkingDirectory) { throw 'Watchdog cwd differs from the shell cwd.' }
    '{"phase":"running"}' | Set-Content -LiteralPath (Join-Path $StateDirectory 'watchdog.json') -Encoding UTF8
    $process = [Diagnostics.Process]::Start($StartInfo)
    $null = $process.WaitForExit(5000)
    return $process
}
& (Join-Path $PSScriptRoot 'Fixture-StartDesktopShell.ps1') @PSBoundParameters
'@ | Set-Content -LiteralPath (Join-Path $path 'Start-DesktopShell.ps1') -Encoding UTF8
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Start-DesktopShell.ps1') -Destination (Join-Path $path 'Fixture-StartDesktopShell.ps1')
    @'
[CmdletBinding()]
param([string]$ProfileRoot, [int]$LockWaitSeconds = 0)
$mode = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'provision-mode.txt') -Raw).Trim()
Add-Content -LiteralPath (Join-Path $PSScriptRoot 'scheme-provision-called.txt') -Value $mode
if ($mode -eq 'fail') { throw 'injected provisioning failure' }
Start-Sleep -Seconds 22
'{"available":true,"revision":"test","generation":"stub","python":"stub","helper":"stub","message":"slow"}'
'@ | Set-Content -LiteralPath (Join-Path $path 'Install-SchemeRuntime.ps1') -Encoding UTF8
    @'
param([string]$CacheRoot)
''
'@ | Set-Content -LiteralPath (Join-Path $path 'Get-AccountPicture.ps1') -Encoding UTF8
    New-Item -ItemType Directory -Path (Join-Path $path 'defaults'), (Join-Path $path 'shell'), (Join-Path $path 'licenses'), (Join-Path $path 'scheme') | Out-Null
    foreach ($name in @('shell.json', 'keybinds.json', 'windows.json')) {
        '{}' | Set-Content -LiteralPath (Join-Path $path "defaults\$name") -Encoding UTF8
    }
    '{"schemeCli":{"revision":"test"}}' | Set-Content -LiteralPath (Join-Path $path 'licenses\sources.lock.json') -Encoding UTF8
    'fixture-helper' | Set-Content -LiteralPath (Join-Path $path 'scheme\win_scheme.py') -Encoding UTF8
    'fixture-requirements' | Set-Content -LiteralPath (Join-Path $path 'scheme\requirements.lock.txt') -Encoding UTF8
    'fixture-shim' | Set-Content -LiteralPath (Join-Path $path 'scheme\fcntl.py') -Encoding UTF8
    $ProvisionMode | Set-Content -LiteralPath (Join-Path $path 'provision-mode.txt') -Encoding UTF8
    @{
        product = 'caelestia-windows'; version = 1; prefix = $Prefix; profile = $ProfileRoot
        installId = 'scheme-test'; sourceRevision = $Label
        executableSha256 = (Get-FileHash (Join-Path $path 'qs.exe')).Hash
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $path 'install.json') -Encoding UTF8
    return $path
}
try {
    if (Test-VersionedInstallSection 'core') {
    # Exercise the event assertion itself. Synthetic timestamps simulate a
    # slow hosted handoff without sleeping; forbidden work must fail even
    # when its duration would fit the old three-second wall-clock limit.
    $eventControl = Join-Path $root 'event-controls.log'
    [IO.File]::WriteAllLines($eventControl, @('100,0,check', '200,0,quit', '100000200,0,launch'))
    Assert-NoPostQuitProbe $eventControl 'Synthetic slow handoff'
    foreach ($forbidden in @('check', 'py-launcher', 'venv', 'pip-start', 'pip-end')) {
        [IO.File]::WriteAllLines($eventControl, @('100,0,check', '200,0,quit', "300,0,$forbidden", '400,0,launch'))
        $rejected = $false
        try { Assert-NoPostQuitProbe $eventControl "Injected $forbidden" }
        catch { $rejected = $true }
        Assert $rejected "Post-quit $forbidden negative control was accepted."
    }
    [IO.File]::WriteAllLines($eventControl, @('100,0,check', '200,0,quit', '400,0,launch'))
    $rejected = $false
    try { Assert-NoPostQuitProbe $eventControl 'Injected probe under lock contention' -NoProbesExpected }
    catch { $rejected = $true }
    Assert $rejected 'Lock-contention negative control accepted a probe.'
    Write-Output 'PASS activation event controls: hosted delay is diagnostic; post-quit probes, discovery and provisioning remain forbidden.'

    $prefix = Join-Path $root 'app'
    $a = Install-CaelestiaVersion $prefix (New-Payload $prefix 'A')
    $recordA = Read-CaelestiaInstall $prefix
    $aHash = (Get-FileHash (Join-Path $a 'install.json')).Hash
    Assert ($recordA.version -eq 2 -and (Resolve-CaelestiaRuntimePrefix $prefix) -eq $a) 'Fresh install is not routed to its version.'
    Assert ((& (Join-Path $PSScriptRoot 'Start-Caelestia.ps1') -Prefix $prefix -Command State) -eq 'fixture') 'Repository launcher did not route to the selected payload.'
    # Match the Run entry: a fresh Windows PowerShell -File process, no -Prefix.
    # In-process invocation does not reproduce $PSScriptRoot parameter defaults.
    $entry = Join-Path $prefix 'Start-Caelestia.ps1'
    $output = & (Get-CaelestiaPowerShellPath) -NoProfile -ExecutionPolicy Bypass -File $entry
    Assert ($LASTEXITCODE -eq 0 -and $output -eq 'fixture-start') 'Sign-in launcher did not start the selected payload without -Prefix.'
    $output = & (Get-CaelestiaPowerShellPath) -NoProfile -ExecutionPolicy Bypass -File $entry -Command State
    Assert ($LASTEXITCODE -eq 0 -and $output -eq 'fixture') 'Installed launcher did not route State without -Prefix.'
    $output = & (Get-CaelestiaPowerShellPath) -NoProfile -ExecutionPolicy Bypass -File $entry -Prefix $prefix -Command State
    Assert ($LASTEXITCODE -eq 0 -and $output -eq 'fixture') 'Installed launcher did not preserve an explicit -Prefix.'
    $failed = $false
    $beforeNested = Get-DirectoryHash $a
    try { Install-CaelestiaVersion $a (New-Payload $a 'nested') } catch { $failed = $true }
    Assert $failed 'An immutable payload was accepted as an install root.'
    Assert ((Get-DirectoryHash $a) -eq $beforeNested) 'A refused nested install modified the immutable payload.'
    Assert ((Read-CaelestiaInstall $prefix).current -eq $recordA.current) 'A refused nested install changed the selector.'
    $b = Install-CaelestiaVersion $prefix (New-Payload $prefix 'B')
    $recordB = Read-CaelestiaInstall $prefix
    Assert ($recordB.previous -eq $recordA.current) 'Update did not retain its previous version.'
    Assert ((Get-FileHash (Join-Path $a 'install.json')).Hash -eq $aHash) 'Published metadata was modified.'
    $script:runningPaths = @((Join-Path $a 'qs.exe'))
    Assert ((Resolve-CaelestiaRuntimePrefix $prefix -Running) -eq $a) 'IPC does not route to the actually running version.'
    $script:runningPaths = @()
    Switch-CaelestiaVersion $prefix $recordA.current
    Assert ((Read-CaelestiaInstall $prefix).current -eq $recordA.current) 'Rollback did not select A.'
    Assert ((Read-CaelestiaInstall $prefix).previous -eq $recordB.current) 'Rollback cannot return to B.'

    $script:failStart = $true
    $failed = $false
    try { Install-CaelestiaVersion $prefix (New-Payload $prefix 'broken') -Restart } catch { $failed = $true }
    Assert ($failed -and -not $script:failStart) 'Injected activation failure was hidden or never reached.'
    Assert ((Read-CaelestiaInstall $prefix).current -eq $recordA.current) 'Failed activation did not restore A.'
    Assert ((Read-CaelestiaInstall $prefix).previous -eq $recordB.current) 'Failed activation lost previous-version history.'
    $status = & (Join-Path $prefix 'Manage-Caelestia.ps1') -Prefix $prefix -Command Status | ConvertFrom-Json
    Assert ($status.schema -eq 1 -and $status.current -eq $recordA.current -and $status.canRollback) 'Settings status does not match the selector.'
    $failed = $false
    try { & (Join-Path $prefix 'Manage-Caelestia.ps1') -Prefix $prefix -Command Rollback -ExpectedCurrent $recordB.current }
    catch { $failed = $true }
    Assert $failed 'A stale UI request was allowed to queue rollback.'
    Assert ((Read-CaelestiaInstall $prefix).current -eq $recordA.current) 'A stale UI request changed the selector.'

    $script:failStart = $true
    $failed = $false
    try { Switch-CaelestiaVersion $prefix $recordB.current -Restart } catch { $failed = $true }
    Assert ($failed -and -not $script:failStart -and (Read-CaelestiaInstall $prefix).current -eq $recordA.current) 'Failed rollback did not restore selector.'

    # A queued rollback whose task dies must not leave Settings > Updates in a
    # permanent working phase. The deadline watchdog records the failure the
    # page observes, and only for its own operation.
    $operationFile = Join-Path $root 'profile\state\update-operation.json'
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($operationFile)) | Out-Null
    $watchId = [guid]::NewGuid().ToString('N')
    @{ schema = 1; operationId = $watchId; phase = 'working' } |
        ConvertTo-Json | Set-Content -LiteralPath $operationFile -Encoding UTF8
    & (Join-Path $PSScriptRoot 'Manage-Caelestia.ps1') -Prefix $prefix -Command Watch -OperationId $watchId
    $expired = Get-Content -LiteralPath $operationFile -Raw | ConvertFrom-Json
    Assert ($expired.phase -eq 'failed' -and $expired.operationId -eq $watchId) 'A working rollback with a dead task never failed.'
    @{ schema = 1; operationId = $watchId; phase = 'complete' } |
        ConvertTo-Json | Set-Content -LiteralPath $operationFile -Encoding UTF8
    & (Join-Path $PSScriptRoot 'Manage-Caelestia.ps1') -Prefix $prefix -Command Watch -OperationId $watchId
    Assert ((Get-Content -LiteralPath $operationFile -Raw | ConvertFrom-Json).phase -eq 'complete') 'The deadline watchdog changed a completed rollback.'
    $otherId = [guid]::NewGuid().ToString('N')
    @{ schema = 1; operationId = $otherId; phase = 'working' } |
        ConvertTo-Json | Set-Content -LiteralPath $operationFile -Encoding UTF8
    & (Join-Path $PSScriptRoot 'Manage-Caelestia.ps1') -Prefix $prefix -Command Watch -OperationId $watchId
    Assert ((Get-Content -LiteralPath $operationFile -Raw | ConvertFrom-Json).phase -eq 'working') 'A deadline watchdog expired another operation.'
    # The queued path schedules the bound itself: the worker task and a separate
    # watchdog one deadline later, so a task that dies after 'queued' is ended.
    $global:queuedTasks = [Collections.ArrayList]::new()
    $queued = & {
        function New-ScheduledTaskAction {
            param($Execute, $WorkingDirectory, $Argument)
            [pscustomobject]@{ Execute = $Execute; WorkingDirectory = $WorkingDirectory; Argument = $Argument }
        }
        function New-ScheduledTaskPrincipal { param($UserId, $LogonType, $RunLevel) return $null }
        function New-ScheduledTaskSettingsSet {
            param([switch]$AllowStartIfOnBatteries, [switch]$DontStopIfGoingOnBatteries, [switch]$StartWhenAvailable, $ExecutionTimeLimit, $RestartCount, $RestartInterval)
            [pscustomobject]@{ ExecutionTimeLimit = $ExecutionTimeLimit }
        }
        function New-ScheduledTaskTrigger { param([switch]$Once, $At) [pscustomobject]@{ At = $At } }
        function Register-ScheduledTask {
            param($TaskName, $Action, $Trigger, $Principal, $Settings, $ErrorAction)
            $null = $global:queuedTasks.Add([pscustomobject]@{ Name = $TaskName; Action = $Action; Trigger = $Trigger; Settings = $Settings })
        }
        function Start-ScheduledTask { param($TaskName, $ErrorAction) }
        function Get-ScheduledTask { param($TaskName, $TaskPath, $ErrorAction) }
        function Stop-ScheduledTask { param($TaskName, $TaskPath, $ErrorAction) }
        function Unregister-ScheduledTask { param($TaskName, $TaskPath, [switch]$Confirm, $ErrorAction) }
        & (Join-Path $PSScriptRoot 'Manage-Caelestia.ps1') -Prefix $prefix -Command Rollback -ExpectedCurrent $recordA.current -PhaseTimeoutSeconds 5
    }
    $queuedId = ($queued | ConvertFrom-Json).operationId
    Assert ($queuedId -match '^[a-f0-9]{32}$') 'A queued rollback did not report its operation.'
    $watchTaskItem = @($global:queuedTasks | Where-Object { $_.Name -eq "Caelestia-MaintenanceWatch-$queuedId" })
    $workerTaskItem = @($global:queuedTasks | Where-Object { $_.Name -eq "Caelestia-Maintenance-$queuedId" })
    Remove-Variable -Scope Global -Name queuedTasks -ErrorAction SilentlyContinue
    Assert ($watchTaskItem.Count -eq 1 -and $workerTaskItem.Count -eq 1) 'A queued rollback did not schedule its worker and deadline watchdog.'
    Assert ($watchTaskItem[0].Action.Argument -match '-Command Watch' -and $watchTaskItem[0].Action.Argument -match $queuedId) 'The deadline watchdog does not expire its own operation.'
    $delay = ($watchTaskItem[0].Trigger.At - [DateTime]::Now).TotalSeconds
    Assert ($delay -gt 2 -and $delay -lt 8) "The deadline watchdog was scheduled $([Math]::Round($delay, 1)) s out instead of the bound."
    Assert ($workerTaskItem[0].Settings.ExecutionTimeLimit.TotalSeconds -eq 65) 'The worker task has no bounded execution time.'
    Assert ((Get-Content -LiteralPath $operationFile -Raw | ConvertFrom-Json).phase -eq 'queued') 'A queued rollback did not record its phase.'
    Write-Output 'PASS operation watchdog: a dead rollback task is bounded, its queued path schedules the deadline, and terminal or foreign phases are left alone.'

    foreach ($id in @('..\escape', '..', 'C:\escape', 'a/b')) {
        $failed = $false
        try { Get-CaelestiaVersionPrefix $prefix $id } catch { $failed = $true }
        Assert $failed 'Escaping version identifier accepted.'
    }
    $failed = $false
    $beforeOverwrite = Get-DirectoryHash $a
    try { Publish-CaelestiaPayload $prefix (New-Payload $prefix 'overwrite') $recordA.current } catch { $failed = $true }
    Assert $failed 'Published version was overwritten.'
    Assert ((Get-DirectoryHash $a) -eq $beforeOverwrite) 'A refused publish modified the existing version.'
    $unused = Get-ChildItem (Join-Path $prefix 'versions') -Directory | Where-Object Name -notin @($recordA.current, $recordB.current) | Select-Object -First 1
    $script:runningPaths = @((Join-Path $unused.FullName 'qs.exe'))
    Remove-CaelestiaRetiredVersions $prefix
    Assert (Test-Path -LiteralPath $unused.FullName) 'Retention removed a running version.'
    $script:runningPaths = @()
    Remove-CaelestiaRetiredVersions $prefix
    Assert ((Get-ChildItem (Join-Path $prefix 'versions') -Directory).Count -eq 2) 'Retention did not keep exactly current and previous.'
    Assert (Test-Path -LiteralPath $a) 'Retention removed the active payload.'
    Assert (Test-Path -LiteralPath $b) 'Retention removed the previous payload.'
    $emptyRetired = Join-Path $prefix 'versions\empty-retired'
    $unownedRetired = Join-Path $prefix 'versions\unowned-retired'
    $heldRetired = Join-Path $prefix 'versions\held-retired'
    foreach ($path in @($emptyRetired, $unownedRetired, $heldRetired)) {
        [IO.Directory]::CreateDirectory($path) | Out-Null
    }
    $unownedFile = Join-Path $unownedRetired 'user.txt'
    [IO.File]::WriteAllText($unownedFile, 'unowned data')
    $holder = Start-Process -FilePath (Get-CaelestiaPowerShellPath) -ArgumentList '-NoProfile', '-Command', 'Start-Sleep -Seconds 60' `
        -WorkingDirectory $heldRetired -WindowStyle Hidden -PassThru
    try {
        $retiredWarnings = @(Remove-CaelestiaRetiredVersions $prefix 3>&1)
        Assert (-not (Test-Path -LiteralPath $emptyRetired)) 'An empty, unowned valid-id retired directory was not removed.'
        Assert ((Get-Content -LiteralPath $unownedFile -Raw) -ceq 'unowned data') 'Cleanup changed an unowned non-empty directory.'
        Assert ((Test-Path -LiteralPath $heldRetired) -and @(Get-ChildItem -LiteralPath $heldRetired -Force).Count -eq 0) 'Cleanup did not retain the empty directory held as a process cwd.'
        Assert (@($retiredWarnings | Where-Object { "$_" -ceq 'Kept a retired version; cleanup could not safely complete.' }).Count -eq 2) 'Cleanup did not warn for both the unowned payload and held cwd.'
    } finally {
        if (-not $holder.HasExited) { $holder.Kill() }
        $holder.WaitForExit()
        $holder.Dispose()
    }
    $null = @(Remove-CaelestiaRetiredVersions $prefix 3>&1)
    Assert (-not (Test-Path -LiteralPath $heldRetired)) 'Cleanup did not retry the empty retired directory after its cwd was released.'
    Assert (Test-Path -LiteralPath $unownedFile) 'A later cleanup removed unowned data.'
    # Only these fixture paths are removed. Restore the two-version baseline.
    Remove-Item -LiteralPath $unownedRetired -Recurse -Force
    Write-Output 'PASS retired cleanup: empty valid-id directories retry after cwd release; non-empty unowned directories remain untouched.'
    $linkedRoot = Join-Path $root 'linked-app'
    $outside = Join-Path $root 'link-target'
    [IO.Directory]::CreateDirectory($linkedRoot) | Out-Null
    [IO.Directory]::CreateDirectory($outside) | Out-Null
    $junction = Join-Path $linkedRoot 'versions'
    New-Item -ItemType Junction -Path $junction -Target $outside | Out-Null
    try {
        $failed = $false
        try { Publish-CaelestiaPayload $linkedRoot (New-Payload $linkedRoot 'linked') 'version' }
        catch { $failed = $true }
        Assert $failed 'Publishing followed a versions junction.'
        Assert (@(Get-ChildItem -LiteralPath $outside -Force).Count -eq 0) 'Publishing wrote through a junction.'
    } finally {
        # Delete only this test's junction, not its target or contents.
        [IO.Directory]::Delete($junction, $false)
    }
    Write-Output 'PASS versioned: immutable payloads, running-version routing, rollback/roll-forward, activation failure and traversal refusal.'

    # A crash can leave a staging directory beside the prefix. The marker is
    # written first, so the crash window only leaves an empty directory; both
    # are safe to remove, while a populated unowned directory is never touched
    # and a live owner blocks the next install.
    $stageParent = Join-Path $root 'stage-parent'
    $stagePrefix = Join-Path $stageParent 'app'
    [IO.Directory]::CreateDirectory($stagePrefix) | Out-Null
    $deadPid = 999999
    while (Get-Process -Id $deadPid -ErrorAction SilentlyContinue) { $deadPid-- }
    $emptyStage = "$stagePrefix.staging-$deadPid"
    [IO.Directory]::CreateDirectory($emptyStage) | Out-Null
    Remove-CaelestiaStagingDirectories $stagePrefix
    Assert (-not (Test-Path -LiteralPath $emptyStage)) 'An empty staging directory from a crash was not removed.'
    $markedStage = "$stagePrefix.staging-$deadPid"
    [IO.Directory]::CreateDirectory($markedStage) | Out-Null
    '{}' | Set-Content -LiteralPath (Join-Path $markedStage '.caelestia-staging.json') -Encoding UTF8
    Remove-CaelestiaStagingDirectories $stagePrefix
    Assert (-not (Test-Path -LiteralPath $markedStage)) 'An owned staging directory was not removed.'
    $unownedStage = "$stagePrefix.staging-$deadPid"
    [IO.Directory]::CreateDirectory($unownedStage) | Out-Null
    'user data' | Set-Content -LiteralPath (Join-Path $unownedStage 'notes.txt') -Encoding UTF8
    $refused = $false
    try { Remove-CaelestiaStagingDirectories $stagePrefix } catch { $refused = $true }
    Assert ($refused -and (Test-Path -LiteralPath (Join-Path $unownedStage 'notes.txt'))) 'An unowned populated staging directory was removed.'
    Remove-Item -LiteralPath $unownedStage -Recurse -Force
    # A PID that is our own is stale (PIDs are unique), not a live other install.
    $ownStage = "$stagePrefix.staging-$PID"
    [IO.Directory]::CreateDirectory($ownStage) | Out-Null
    '{}' | Set-Content -LiteralPath (Join-Path $ownStage '.caelestia-staging.json') -Encoding UTF8
    Remove-CaelestiaStagingDirectories $stagePrefix
    Assert (-not (Test-Path -LiteralPath $ownStage)) 'A stale staging directory with a reused PID of this process was not removed.'
    $sleeper = Start-Process -FilePath (Get-CaelestiaPowerShellPath) -ArgumentList '-NoProfile', '-Command', 'Start-Sleep -Seconds 60' `
        -WindowStyle Hidden -PassThru
    try {
        $liveStage = "$stagePrefix.staging-$($sleeper.Id)"
        [IO.Directory]::CreateDirectory($liveStage) | Out-Null
        '{}' | Set-Content -LiteralPath (Join-Path $liveStage '.caelestia-staging.json') -Encoding UTF8
        $refused = $false
        try { Remove-CaelestiaStagingDirectories $stagePrefix } catch { $refused = $true }
        Assert ($refused -and (Test-Path -LiteralPath $liveStage)) 'A live staging owner was removed or ignored.'
    } finally {
        if (-not $sleeper.HasExited) { $sleeper.Kill() }
        $sleeper.WaitForExit()
    }
    Write-Output 'PASS staging: crash leftovers are removed, a live owner blocks, and a populated unowned directory is kept.'

    # Integration is part of the activation transaction. A shortcut or Run
    # entry that cannot be written restores the previous integration, selects
    # the previous version again, and leaves no half-written shortcut behind.
    $uiPrefix = Join-Path $shortRoot 'ui'
    $null = Install-CaelestiaVersion $uiPrefix (New-Payload $uiPrefix 'ui-a')
    $uiA = (Read-CaelestiaInstall $uiPrefix).current
    $null = Install-CaelestiaVersion $uiPrefix (New-Payload $uiPrefix 'ui-b')
    $uiB = (Read-CaelestiaInstall $uiPrefix).current
    $uiShortcut = Join-Path $root 'ui-shortcut\Caelestia.lnk'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $uiShortcut)) | Out-Null
    'previous shortcut' | Set-Content -LiteralPath $uiShortcut -Encoding UTF8
    $originalShortcut = ${function:New-CaelestiaShortcut}
    try {
        ${function:New-CaelestiaShortcut} = {
            param([string]$Path, [string]$PowerShellPath, [string]$Arguments, [string]$WorkingDirectory, [string]$Icon)
            [IO.File]::WriteAllText($Path, 'half-written')
            throw 'Injected shortcut failure.'
        }
        $failed = $false
        try { Complete-CaelestiaInstallIntegration $uiPrefix (Join-Path $uiPrefix "versions\$uiB") -Previous $uiA -Shortcut $uiShortcut -RunName 'CaelestiaTest' }
        catch { $failed = $true }
        Assert $failed 'An integration failure was hidden.'
        Assert ((Get-Content -LiteralPath $uiShortcut -Raw).Trim() -eq 'previous shortcut') 'A failed integration did not restore the previous shortcut.'
        Assert (@(Get-ChildItem -LiteralPath (Split-Path -Parent $uiShortcut) -Filter '*.integration-*').Count -eq 0) 'A failed integration left its shortcut backup behind.'
        Assert ((Read-CaelestiaInstall $uiPrefix).current -eq $uiA) 'An integration failure did not select the previous version again.'
        # A first install has no previous payload: the partial integration is
        # removed and the installed version stays selected.
        $freshPrefix = Join-Path $shortRoot 'fresh'
        $null = Install-CaelestiaVersion $freshPrefix (New-Payload $freshPrefix 'fresh')
        $freshId = (Read-CaelestiaInstall $freshPrefix).current
        $freshShortcut = Join-Path $root 'fresh-shortcut\Caelestia.lnk'
        [IO.Directory]::CreateDirectory((Split-Path -Parent $freshShortcut)) | Out-Null
        $failed = $false
        try { Complete-CaelestiaInstallIntegration $freshPrefix (Join-Path $freshPrefix "versions\$freshId") -Shortcut $freshShortcut -RunName 'CaelestiaTest' }
        catch { $failed = $true }
        Assert $failed 'A first-install integration failure was hidden.'
        Assert (-not (Test-Path -LiteralPath $freshShortcut)) 'A failed first-install integration left a partial shortcut behind.'
        Assert ((Read-CaelestiaInstall $freshPrefix).current -eq $freshId) 'A failed first-install integration changed the selector.'
    } finally {
        ${function:New-CaelestiaShortcut} = $originalShortcut
    }
    Write-Output 'PASS integration: a failed shortcut rolls back the activation or cleans up a first install.'

    # Regression: the Run value is snapshotted before any work that can fail.
    # A shortcut failure must not remove a pre-existing autostart entry that
    # this transaction never wrote.
    $autoPrefix = Join-Path $shortRoot 'auto'
    $null = Install-CaelestiaVersion $autoPrefix (New-Payload $autoPrefix 'auto-a')
    $autoA = (Read-CaelestiaInstall $autoPrefix).current
    $null = Install-CaelestiaVersion $autoPrefix (New-Payload $autoPrefix 'auto-b')
    $autoB = (Read-CaelestiaInstall $autoPrefix).current
    $autoShortcut = Join-Path $root 'auto-shortcut\Caelestia.lnk'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $autoShortcut)) | Out-Null
    'previous shortcut' | Set-Content -LiteralPath $autoShortcut -Encoding UTF8
    $fixtureRegistryKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey(
        'Software\CaelestiaWindowsTests\' + $script:registryTestId)
    $fixtureRegistryKey.Dispose()
    $runKey = Get-CaelestiaAutostartKey
    $autoRunName = 'CaelestiaTestAuto-' + [guid]::NewGuid().ToString('N')
    $autoRunValue = '"C:\existing\CaelestiaWindows.exe"'
    if (-not (Test-Path -LiteralPath $runKey)) { New-Item -Path $runKey | Out-Null }
    New-ItemProperty -Path $runKey -Name $autoRunName -PropertyType String -Value $autoRunValue -Force | Out-Null
    try {
        ${function:New-CaelestiaShortcut} = {
            param([string]$Path, [string]$PowerShellPath, [string]$Arguments, [string]$WorkingDirectory, [string]$Icon)
            [IO.File]::WriteAllText($Path, 'half-written')
            throw 'Injected shortcut failure.'
        }
        $failed = $false
        try {
            Complete-CaelestiaInstallIntegration $autoPrefix (Join-Path $autoPrefix "versions\$autoB") -Previous $autoA -Autostart `
                -Shortcut $autoShortcut -RunName $autoRunName
        } catch { $failed = $true }
        Assert $failed 'An -Autostart integration failure was hidden.'
        $runNow = Get-ItemProperty -LiteralPath $runKey -Name $autoRunName -ErrorAction SilentlyContinue
        Assert ($null -ne $runNow -and [string]$runNow.$autoRunName -eq $autoRunValue) 'A failed -Autostart integration removed a pre-existing Run entry it never wrote.'
        Assert ((Read-CaelestiaInstall $autoPrefix).current -eq $autoA) 'An -Autostart integration failure did not select the previous version again.'
        Assert ((Get-Content -LiteralPath $autoShortcut -Raw).Trim() -eq 'previous shortcut') 'An -Autostart integration failure did not restore the previous shortcut.'

        # A retry can fail again after the first rollback already selected the
        # previous version. The rollback must be a no-op there, not replace the
        # integration failure with "That version is already selected."
        $masked = $false
        $maskedMessage = ''
        try {
            Complete-CaelestiaInstallIntegration $autoPrefix (Join-Path $autoPrefix "versions\$autoB") -Previous $autoA -Autostart `
                -Shortcut $autoShortcut -RunName $autoRunName
        } catch { $masked = $true; $maskedMessage = $_.Exception.Message }
        Assert $masked 'A repeated integration failure was hidden.'
        Assert ($maskedMessage -notmatch 'already selected|Rollback to') 'An already-selected previous version masked the integration failure.'
        Assert ((Read-CaelestiaInstall $autoPrefix).current -eq $autoA) 'A masked rollback changed the selected version.'
    } finally {
        Remove-ItemProperty -LiteralPath $runKey -Name $autoRunName -ErrorAction SilentlyContinue
        ${function:New-CaelestiaShortcut} = $originalShortcut
    }
    Write-Output 'PASS integration autostart: a shortcut failure leaves a pre-existing Run entry untouched.'

    # Regression: a successful -Autostart integration writes only its own Run
    # value. New-Item -Force on the existing Run key used to recreate it empty,
    # deleting every other application's startup entry.
    $otherRunName = 'CaelestiaTestOther-' + [guid]::NewGuid().ToString('N')
    $ownRunName = 'CaelestiaTestOwn-' + [guid]::NewGuid().ToString('N')
    New-ItemProperty -Path $runKey -Name $otherRunName -PropertyType String -Value '"C:\other\app.exe"' -Force | Out-Null
    try {
        Complete-CaelestiaInstallIntegration $autoPrefix (Join-Path $autoPrefix "versions\$autoB") -Previous $autoA -Autostart `
            -Shortcut (Join-Path $root 'auto-shortcut\Own.lnk') -RunName $ownRunName
        $other = Get-ItemProperty -LiteralPath $runKey -Name $otherRunName -ErrorAction SilentlyContinue
        Assert ($null -ne $other -and [string]$other.$otherRunName -eq '"C:\other\app.exe"') 'An -Autostart integration deleted another application''s Run entry.'
        Assert ($null -ne (Get-ItemProperty -LiteralPath $runKey -Name $ownRunName -ErrorAction SilentlyContinue)) 'An -Autostart integration did not write its Run entry.'
    } finally {
        Remove-ItemProperty -LiteralPath $runKey -Name $otherRunName, $ownRunName -ErrorAction SilentlyContinue
    }
    Write-Output 'PASS integration autostart: other applications'' Run entries survive.'

    # Removal reports the observed registry state instead of hiding every
    # error. The disposable root from Get-CaelestiaAutostartKey is the only key
    # touched here, never Windows' live Run key.
    $removePrefix = Join-Path $root 'autostart-remove'
    $otherPrefix = Join-Path $root 'autostart-other'
    $removeIntegration = Get-CaelestiaIntegration $removePrefix
    $otherIntegration = Get-CaelestiaIntegration $otherPrefix
    Assert ($removeIntegration.RunName -ne $otherIntegration.RunName) 'Two prefixes produced the same Run name.'
    # This block tests the add/remove state machine, not command generation. The
    # fixture prefix is deeper than a real installation, so its generated Run
    # value may need the launcher's 8.3 path; use a short fixture value here and
    # exercise the real builder in the length tests below.
    $savedAutostartValue = ${function:Get-CaelestiaAutostartValue}
    ${function:Get-CaelestiaAutostartValue} = { param([string]$Prefix) return 'fixture-run:' + $Prefix }
    try {
        $removeEnabled = Set-CaelestiaAutostart -Prefix $removePrefix -Enabled:$true
        $otherEnabled = Set-CaelestiaAutostart -Prefix $otherPrefix -Enabled:$true
        Assert ($removeEnabled.ok -and $removeEnabled.present -and $removeEnabled.changed -and $removeEnabled.verified) `
            'Enabling autostart did not report the written entry.'
        Assert ($otherEnabled.ok -and $otherEnabled.present) 'Enabling the second prefix did not report its entry.'

        $removed = Set-CaelestiaAutostart -Prefix $removePrefix -Enabled:$false
        Assert ($removed.ok -and $removed.verified -and -not $removed.present -and $removed.changed) `
            'Removing autostart did not report the removed entry.'
        Assert (-not (Test-CaelestiaAutostart $removePrefix)) 'The removed Run entry is still present.'
        Assert (Test-CaelestiaAutostart $otherPrefix) 'Removing one prefix removed another prefix''s Run entry.'

        # Already absent is the requested end state, not a removal failure.
        $already = Set-CaelestiaAutostart -Prefix $removePrefix -Enabled:$false
        Assert ($already.ok -and $already.verified -and -not $already.present -and -not $already.changed) `
            'An already-absent Run entry was reported as a failure.'

        # Deny removal and prove the call reports the failure while the entry
        # remains, rather than returning success with the Run value intact.
        $originalRemove = ${function:Remove-ItemProperty}
        try {
            ${function:Remove-ItemProperty} = {
                throw [System.UnauthorizedAccessException]::new('Injected registry access denied.')
            }
            $denied = Set-CaelestiaAutostart -Prefix $otherPrefix -Enabled:$false
        } finally {
            ${function:Remove-ItemProperty} = $originalRemove
        }
        Assert (-not $denied.ok -and $denied.verified -and $denied.present) `
            'A denied Run removal was reported as success or as absent.'
        Assert ($denied.error -match 'Injected registry access denied') 'The denied removal did not report its error.'
        Assert (Test-CaelestiaAutostart $otherPrefix) 'The denied removal changed the Run entry.'

        $final = Set-CaelestiaAutostart -Prefix $otherPrefix -Enabled:$false
        Assert ($final.ok -and $final.verified -and -not $final.present) 'The final Run removal did not succeed.'
    } finally {
        Remove-ItemProperty -LiteralPath $runKey `
            -Name $removeIntegration.RunName, $otherIntegration.RunName -ErrorAction SilentlyContinue
        Set-Item -Path function:Get-CaelestiaAutostartValue -Value $savedAutostartValue
    }
    Write-Output 'PASS autostart removal: isolated names, already-absent success and verified denied failure.'

    # The failure report falls back to the compiler-free presenter when the
    # native one cannot compile, and never throws. Both presenters are
    # replaced here, so no real dialog appears.
    $originalNativeBox = ${function:Show-CaelestiaTopmostNativeBox}
    $originalFormsBox = ${function:Show-CaelestiaTopmostFormsBox}
    $script:presented = @()
    try {
        ${function:Show-CaelestiaTopmostNativeBox} = { param($Message) $script:presented += "native:$Message" }
        ${function:Show-CaelestiaTopmostFormsBox} = { param($Message) $script:presented += "forms:$Message" }
        Show-CaelestiaHandoffDialog 'one'
        Assert (($script:presented -join '|') -eq 'native:one') 'The native report did not run alone when it succeeded.'

        $script:presented = @()
        ${function:Show-CaelestiaTopmostNativeBox} = { param($Message) throw 'Injected Add-Type denial.' }
        Show-CaelestiaHandoffDialog 'two'
        Assert (($script:presented -join '|') -eq 'forms:two') 'A native compile failure did not fall back to the Forms report.'

        ${function:Show-CaelestiaTopmostFormsBox} = { param($Message) throw 'Injected Forms denial.' }
        Show-CaelestiaHandoffDialog 'three'
    } finally {
        ${function:Show-CaelestiaTopmostNativeBox} = $originalNativeBox
        ${function:Show-CaelestiaTopmostFormsBox} = $originalFormsBox
    }
    Write-Output 'PASS failure report: native topmost box, Forms fallback when compilation is denied, never throws.'

    # The Run value has one builder. The autostart writer must use the same
    # no-window launch command as the Start-menu shortcut and Apps & features
    # entry, so a signed launcher (#20) changes in one place.
    $existingLaunch = ${function:Get-CaelestiaLaunchCommand}
    function Get-CaelestiaLaunchCommand([string]$Prefix, [string]$Action, [int]$MaxLength = 0) {
        return [pscustomobject]@{ Target = 'conhost.exe'; Arguments = ''; CommandLine = 'hidden:' + $Action + ':' + $Prefix }
    }
    try {
        $hiddenSet = Set-CaelestiaAutostart -Prefix $removePrefix -Enabled:$true
        Assert ($hiddenSet.ok -and $hiddenSet.present) 'The hidden-command fixture did not write its Run entry.'
        $hiddenValueNow = Get-ItemProperty -LiteralPath $runKey -Name (Get-CaelestiaIntegration $removePrefix).RunName
        Assert ($hiddenValueNow.((Get-CaelestiaIntegration $removePrefix).RunName) -eq "hidden:start:$removePrefix") `
            'Set-CaelestiaAutostart did not use the single hidden launch command builder.'
        $null = Set-CaelestiaAutostart -Prefix $removePrefix -Enabled:$false
    } finally {
        if ($null -ne $existingLaunch) {
            Set-Item -Path function:Get-CaelestiaLaunchCommand -Value $existingLaunch
        } else {
            Remove-Item function:Get-CaelestiaLaunchCommand -ErrorAction SilentlyContinue
        }
    }
    Write-Output 'PASS autostart command: the Run value comes from the single launch-command builder.'

    # The stable root is a copy of Start-CaelestiaEntry.ps1, not the payload's
    # Start-Caelestia.ps1. It must accept the shell's Quit -DisableAutostart and
    # AutostartStatus commands, or the detached launcher fails before Quit.
    $entryPrefix = Join-Path $shortRoot 'entry'
    $null = Install-CaelestiaVersion $entryPrefix (New-Payload $entryPrefix 'entry-a')
    $entryRuntime = Resolve-CaelestiaRuntimePrefix $entryPrefix
    $entryQuit = Join-Path $root 'entry-quit.txt'
    @"
param([string]`$Prefix, [string]`$Command = 'Start')
Set-Content -LiteralPath '$($entryQuit.Replace("'", "''"))' -Value `$Command
"@ | Set-Content -LiteralPath (Join-Path $entryRuntime 'Start-Caelestia.ps1') -Encoding UTF8
    # Run a copy of the stable root so its autostart key can point at the same
    # disposable test key. The real HKCU Run key is never read or written.
    $entryFixture = Join-Path $root 'entry-fixture'
    [IO.Directory]::CreateDirectory($entryFixture) | Out-Null
    foreach ($name in @('Caelestia-InstallCommon.ps1', 'Caelestia-Versions.ps1', 'Caelestia-SemVer.ps1',
        'Caelestia-UpdateTrust.ps1', 'Caelestia-Update.ps1', 'Caelestia-UpdateSecurity.cs')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $entryFixture
    }
    # The installer copies Start-CaelestiaEntry.ps1 to this exact name at the
    # stable root, which is the path NativeSessionBackend invokes.
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Start-CaelestiaEntry.ps1') `
        -Destination (Join-Path $entryFixture 'Start-Caelestia.ps1')
    $entryVersions = Join-Path $entryFixture 'Caelestia-Versions.ps1'
    $entryVersionsText = [IO.File]::ReadAllText($entryVersions)
    $entryKeyPattern = "(function Get-CaelestiaAutostartKey \{(?s:.*?)return ')[^']+(')"
    $entryPatched = [regex]::Replace($entryVersionsText, $entryKeyPattern, ('$1' + $runKey + '$2'))
    if ($entryPatched -eq $entryVersionsText) { throw 'Could not redirect the stable-root fixture autostart key.' }
    # Record the native handoff report instead of opening a real dialog. The
    # denied-removal case below proves the report is reached when notifications
    # are unavailable.
    $entryReport = Join-Path $root 'entry-report.txt'
    $entryStub = @'

# Test seam: record the native handoff report instead of opening a dialog.
function Show-CaelestiaHandoffDialog([string]$Message) {
    Set-Content -LiteralPath 'REPORT_PATH' -Value $Message
}
'@
    $entryPatched += "`r`n" + $entryStub.Replace('REPORT_PATH', $entryReport.Replace("'", "''"))
    [IO.File]::WriteAllText($entryVersions, $entryPatched, (New-Object Text.UTF8Encoding($false)))
    $entryLauncher = Join-Path $entryFixture 'Start-Caelestia.ps1'
    # The stable-root fixture runs in a child process without this test's
    # function overrides. Use the real integration naming helper here too, so
    # the parent and the child agree on the Run value name.
    $savedEntryIntegration = ${function:Get-CaelestiaIntegration}
    ${function:Get-CaelestiaIntegration} = $script:realGetIntegration
    $entryRunName = (Get-CaelestiaIntegration $entryPrefix).RunName
    try {
        # No notifications are available in this fixture, so a failure can only
        # be reported through the native dialog the stub replaces.
        $entrySet = Set-CaelestiaAutostart -Prefix $entryPrefix -Enabled:$true
        Assert ($entrySet.ok -and $entrySet.present) 'The stable-root fixture did not register its Run entry.'
        $entryStatus = & $entryLauncher -Prefix $entryPrefix -Command AutostartStatus | ConvertFrom-Json
        Assert ($entryStatus.schema -eq 1 -and $entryStatus.enabled -eq $true) `
            'The stable-root entry did not report its autostart status.'

        & $entryLauncher -Prefix $entryPrefix -Command Quit -DisableAutostart
        Assert ((Get-Content -LiteralPath $entryQuit -Raw).Trim() -eq 'Quit') 'Quit did not reach the versioned launcher.'
        Assert (-not (Test-CaelestiaAutostart $entryPrefix)) 'The stable-root entry did not remove its Run entry.'

        # A denied removal must not stop Quit, but the launcher must fail after
        # routing. Remove the earlier call's markers so this run proves Quit
        # still arrives and that the fallback report is the visible failure.
        $null = Set-CaelestiaAutostart -Prefix $entryPrefix -Enabled:$true
        Remove-Item -LiteralPath $entryQuit -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $entryReport -ErrorAction SilentlyContinue
        $originalEntryRemove = ${function:Remove-ItemProperty}
        try {
            ${function:Remove-ItemProperty} = {
                throw [System.UnauthorizedAccessException]::new('Injected registry access denied.')
            }
            $entryFailed = $false
            try {
                & $entryLauncher -Prefix $entryPrefix -Command Quit -DisableAutostart 2>$null 3>$null
            } catch {
                $entryFailed = $true
            }
        } finally {
            ${function:Remove-ItemProperty} = $originalEntryRemove
        }
        Assert $entryFailed 'The stable-root entry hid an autostart removal failure.'
        Assert (Test-Path -LiteralPath $entryQuit) `
            'A denied autostart removal stopped Quit before the versioned launcher.'
        Assert ((Get-Content -LiteralPath $entryQuit -Raw).Trim() -eq 'Quit') `
            'The versioned launcher received something other than Quit.'
        Assert (Test-Path -LiteralPath $entryReport) `
            'A denied autostart removal with notifications unavailable showed no failure report.'
        $entryMessage = [IO.File]::ReadAllText($entryReport)
        Assert ($entryMessage.Contains($entryRunName)) `
            'The failure report did not name the Run entry that remains.'
        Assert ($entryMessage -match 'Settings > Apps > Startup') `
            'The failure report did not say how to remove the remaining entry.'
        Assert (Test-CaelestiaAutostart $entryPrefix) 'The stable-root entry removed the Run entry despite a denied removal.'
        $entryStatus = & $entryLauncher -Prefix $entryPrefix -Command AutostartStatus | ConvertFrom-Json
        Assert ($entryStatus.enabled -eq $true) 'The stable-root status did not verify the remaining Run entry.'
    } finally {
        Remove-ItemProperty -LiteralPath $runKey -Name $entryRunName -ErrorAction SilentlyContinue
        ${function:Get-CaelestiaIntegration} = $savedEntryIntegration
    }
    Write-Output 'PASS stable root: AutostartStatus and Quit -DisableAutostart route without hiding removal failures.'
    # An upgrade refreshes an existing owned Run value even without -Autostart,
    # so the old console-flashing command is replaced. It must never create the
    # value for a user who never enabled autostart.
    $refreshRunName = 'CaelestiaTestRefresh-' + [guid]::NewGuid().ToString('N')
    New-ItemProperty -Path $runKey -Name $refreshRunName -PropertyType String -Value '"C:\old\Caelestia-Launcher.vbs"' -Force | Out-Null
    try {
        Complete-CaelestiaInstallIntegration $autoPrefix (Join-Path $autoPrefix "versions\$autoB") -Previous $autoA `
            -Shortcut (Join-Path $root 'auto-shortcut\Refresh.lnk') -RunName $refreshRunName
        $refreshed = Get-ItemProperty -LiteralPath $runKey -Name $refreshRunName -ErrorAction SilentlyContinue
        Assert ($null -ne $refreshed -and [string]$refreshed.$refreshRunName -match 'conhost\.exe.*-Action start') 'An upgrade did not refresh an existing owned Run value.'
        $absentRunName = 'CaelestiaTestAbsent-' + [guid]::NewGuid().ToString('N')
        Complete-CaelestiaInstallIntegration $autoPrefix (Join-Path $autoPrefix "versions\$autoB") -Previous $autoA `
            -Shortcut (Join-Path $root 'auto-shortcut\NoAutostart.lnk') -RunName $absentRunName
        Assert ($null -eq (Get-ItemProperty -LiteralPath $runKey -Name $absentRunName -ErrorAction SilentlyContinue)) 'An upgrade enabled autostart for a user who never did.'
    } finally {
        Remove-ItemProperty -LiteralPath $runKey -Name $refreshRunName -ErrorAction SilentlyContinue
    }
    Write-Output 'PASS integration autostart: an existing owned Run value is refreshed without enabling autostart.'

    # Regression: an existing shortcut that cannot be snapshotted aborts
    # integration before any write. The armed shortcut writer must not run, so
    # the original file survives instead of being deleted as a partial file.
    $snapshotPrefix = Join-Path $shortRoot 'snap'
    $null = Install-CaelestiaVersion $snapshotPrefix (New-Payload $snapshotPrefix 'snapshot-a')
    $snapshotA = (Read-CaelestiaInstall $snapshotPrefix).current
    $null = Install-CaelestiaVersion $snapshotPrefix (New-Payload $snapshotPrefix 'snapshot-b')
    $snapshotB = (Read-CaelestiaInstall $snapshotPrefix).current
    $snapshotShortcut = Join-Path $root 'snapshot-shortcut\Caelestia.lnk'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $snapshotShortcut)) | Out-Null
    'original shortcut' | Set-Content -LiteralPath $snapshotShortcut -Encoding UTF8
    $script:shortcutWriterCalled = $false
    # Deny read sharing so the snapshot copy fails, but allow deletion: the
    # old cleanup path would remove this original as if it were a partial file.
    $snapshotLock = [IO.File]::Open($snapshotShortcut, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Delete)
    try {
        ${function:New-CaelestiaShortcut} = {
            param([string]$Path, [string]$PowerShellPath, [string]$Arguments, [string]$WorkingDirectory, [string]$Icon)
            $script:shortcutWriterCalled = $true
            throw 'Injected shortcut failure.'
        }
        $failed = $false
        try {
            Complete-CaelestiaInstallIntegration $snapshotPrefix (Join-Path $snapshotPrefix "versions\$snapshotB") -Previous $snapshotA `
                -Shortcut $snapshotShortcut -RunName 'CaelestiaTest'
        } catch { $failed = $true }
        Assert $failed 'A shortcut backup failure did not abort integration.'
        Assert (-not $script:shortcutWriterCalled) 'Integration wrote a shortcut after failing to snapshot the existing one.'
        Assert (Test-Path -LiteralPath $snapshotShortcut) 'A shortcut backup failure deleted the original shortcut.'
        Assert ((Read-CaelestiaInstall $snapshotPrefix).current -eq $snapshotA) 'A shortcut backup failure did not select the previous version again.'
        Assert (@(Get-ChildItem -LiteralPath (Split-Path -Parent $snapshotShortcut) -Filter '*.integration-*').Count -eq 0) 'A shortcut backup failure left a partial backup behind.'
    } finally {
        $snapshotLock.Dispose()
        ${function:New-CaelestiaShortcut} = $originalShortcut
    }
    Assert ((Get-Content -LiteralPath $snapshotShortcut -Raw).Trim() -eq 'original shortcut') 'A shortcut backup failure changed the original shortcut.'
    Write-Output 'PASS integration snapshot: an unreadable existing shortcut aborts before it can be replaced or deleted.'

    # Every user-visible path without a terminal: Start-menu launch and
    # switch-back entries, the optional desktop entry, autostart and the
    # Settings > Apps > Installed apps entry. Version selection and rollback
    # must keep them pointing at the version that is actually selected, and
    # uninstall must remove exactly these prefix-derived entries.
    $ui2Prefix = Join-Path $shortRoot 'life'
    $null = Install-CaelestiaVersion $ui2Prefix (New-Payload $ui2Prefix 'life-a' '1.0.0')
    $ui2A = (Read-CaelestiaInstall $ui2Prefix).current
    $null = Install-CaelestiaVersion $ui2Prefix (New-Payload $ui2Prefix 'life-b' '2.0.0')
    $ui2B = (Read-CaelestiaInstall $ui2Prefix).current
    $ui2 = Get-CaelestiaIntegration $ui2Prefix
    $ui2KeyPath = Get-CaelestiaUninstallKeyPath $ui2Prefix
    Complete-CaelestiaInstallIntegration $ui2Prefix (Join-Path $ui2Prefix "versions\$ui2B")
    Assert (Test-Path -LiteralPath $ui2.Shortcut) 'The launch shortcut was not created.'
    Assert (Test-Path -LiteralPath $ui2.SwitchBackShortcut) 'The switch-back shortcut was not created.'
    Assert (-not (Test-Path -LiteralPath $ui2.DesktopShortcut)) 'A desktop shortcut was created without the opt-in switch.'
    Assert (Test-Path -LiteralPath $ui2KeyPath) 'The Apps & features entry was not created.'
    $launch = Read-Shortcut $ui2.Shortcut
    Assert ((Split-Path -Leaf $launch.TargetPath) -eq 'conhost.exe') 'The launch shortcut does not use the no-window console host.'
    Assert ($launch.Arguments -match ('^--headless ".+\\(powershell|pwsh)\.exe" -NoProfile -ExecutionPolicy Bypass -File "' +
        [regex]::Escape((Join-Path $ui2Prefix 'Caelestia-Launcher.ps1')) + '" -Action start$')) 'The launch shortcut does not start through the hidden launcher.'
    Assert ($launch.Arguments -notmatch '-Prefix|-WindowStyle') 'The launch shortcut repeats the prefix or hides a redundant window style.'
    Assert ($launch.IconLocation -eq ((Join-Path $ui2Prefix "versions\$ui2B") + '\qs.exe,0')) 'The launch shortcut icon does not name the installed version.'
    $switchBack = Read-Shortcut $ui2.SwitchBackShortcut
    Assert ((Split-Path -Leaf $switchBack.TargetPath) -eq 'conhost.exe') 'The switch-back shortcut does not use the no-window console host.'
    Assert ($switchBack.Arguments -match '-Action switch-back$') 'The switch-back shortcut does not use the switch-back action.'
    Assert ($switchBack.Arguments -notmatch '-Prefix|-WindowStyle') 'The switch-back shortcut repeats the prefix or hides a redundant window style.'
    $entry = Get-ItemProperty -LiteralPath $ui2KeyPath
    Assert ($entry.DisplayName -eq 'Caelestia for Windows') 'The Apps & features display name changed.'
    Assert ($entry.DisplayVersion -eq '2.0.0') 'The Apps & features entry has the wrong version.'
    Assert ($entry.Publisher -eq 'KldsSeeGhosts') 'The Apps & features publisher is missing.'
    Assert ($entry.InstallLocation -eq $ui2Prefix) 'The Apps & features install location is wrong.'
    Assert ($entry.NoModify -eq 1 -and $entry.NoRepair -eq 1) 'The Apps & features entry must disable modify and repair.'
    Assert ($entry.EstimatedSize -ge 1) 'The Apps & features entry has no size.'
    Assert ($entry.DisplayIcon -eq ((Join-Path $ui2Prefix "versions\$ui2B") + '\qs.exe,0')) 'The Apps & features icon does not name the installed version.'
    Assert ($entry.UninstallString -match '^".*conhost\.exe" --headless ".+\\(powershell|pwsh)\.exe" .*Caelestia-Launcher\.ps1" -Action uninstall$') 'Uninstall from Settings is not the conhost uninstall command.'
    Assert ($entry.UninstallString -notmatch 'uninstall-quiet') 'The interactive uninstall command asks no purge question.'
    Assert ($entry.QuietUninstallString -match '-Action uninstall-quiet$') 'The quiet uninstall command is wrong.'
    Assert ($entry.UninstallString -notmatch '-Prefix|-WindowStyle') 'Uninstall from Settings repeats the prefix or hides a redundant window style.'
    $launcherText = [IO.File]::ReadAllText((Join-Path $ui2Prefix 'Caelestia-Launcher.ps1'))
    Assert ($launcherText -match 'Switch-CaelestiaToWindows\.ps1' -and $launcherText -match 'Uninstall-Caelestia\.ps1') 'The launcher does not map its actions to the installed scripts.'
    Assert ($launcherText -match 'AskPurge\s*=\s*\$true' -and $launcherText -match 'uninstall-quiet') 'The launcher does not use the purge prompt or the quiet action.'
    Assert ($launcherText -notmatch 'wscript\.exe|Caelestia-Launcher\.vbs') 'The launcher still depends on Windows Script Host or VBScript.'
    Assert (@(Get-ChildItem -LiteralPath $ui2Prefix -Filter '*.vbs' -Recurse -File).Count -eq 0) 'A VBS launcher was installed.'
    $switchText = [IO.File]::ReadAllText((Join-Path $ui2Prefix 'Switch-CaelestiaToWindows.ps1'))
    Assert ($switchText -match 'Start-Caelestia\.ps1' -and $switchText -match '-Command Quit' -and
        $switchText -match 'DisableAutostart') 'Switch back does not delegate Quit and the autostart choice to the stable root.'
    Assert ($switchText -notmatch 'Restore-Desktop\.ps1') 'Switch back kept its own desktop restore fallback.'
    Assert ($switchText -notmatch 'Remove-ItemProperty') 'Switch back still removes the Run entry itself.'
    $purgeText = Get-CaelestiaPurgePromptText (Join-Path $root 'profile')
    Assert ($purgeText -match 'caelestia-update-trust' -and $purgeText -match 'kept') 'The uninstall dialog does not explain update-trust retention.'
    Assert ($purgeText.Contains('%LOCALAPPDATA%\quickshell\cache\crashes') -and
        $purgeText -match 'kept either way' -and $purgeText -match 'cannot be redacted') 'The uninstall dialog does not explain shared crash-cache retention and memory privacy.'
    Assert ($purgeText -match 'No \(default\)') 'The uninstall dialog does not default to keeping settings.'
    Write-Output 'PASS integration entries: the launch, switch-back and Apps & features entries are created and described.'

    Complete-CaelestiaInstallIntegration $ui2Prefix (Join-Path $ui2Prefix "versions\$ui2B") -Autostart -DesktopShortcut
    Assert (Test-Path -LiteralPath $ui2.DesktopShortcut) 'The opt-in desktop shortcut was not created.'
    $run = Get-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $ui2.RunName -ErrorAction SilentlyContinue
    $runValue = if ($null -ne $run) { [string]$run.($ui2.RunName) } else { '' }
    # The fixture uses the same single builder as every other entry; check the
    # command shape and that the builder produced this value.
    Assert ($runValue -match '^".*conhost\.exe" --headless ".+\\(powershell|pwsh)\.exe" .*\.ps1" -Action start$') 'Autostart does not use the no-window launcher.'
    Assert ($runValue -eq (Get-CaelestiaAutostartValue $ui2Prefix)) 'Autostart is not the single launch command for this prefix.'
    Assert ($runValue -notmatch '-Prefix|-WindowStyle') 'The autostart command repeats the prefix or hides a redundant window style.'
    Write-Output 'PASS integration desktop/autostart: the opt-in entries use the same hidden launch path.'

    $null = Switch-CaelestiaVersion $ui2Prefix $ui2A
    Assert ((Read-CaelestiaInstall $ui2Prefix).current -eq $ui2A) 'The lifecycle rollback did not select the first version.'
    $entry = Get-ItemProperty -LiteralPath $ui2KeyPath
    Assert ($entry.DisplayVersion -eq '1.0.0') 'Rollback left a stale Apps & features version.'
    # The rollback resolves the payload itself, so its icon path can be the
    # long spelling of a prefix the caller passed short. Compare the location,
    # not the spelling.
    Assert (Test-CaelestiaSamePath ($entry.DisplayIcon -replace ',0$', '') (Join-Path $ui2Prefix "versions\$ui2A\qs.exe")) 'Rollback left the Apps & features icon on the replaced version.'
    Assert (Test-CaelestiaSamePath ((Read-Shortcut $ui2.Shortcut).IconLocation -replace ',0$', '') (Join-Path $ui2Prefix "versions\$ui2A\qs.exe")) 'Rollback left the launch shortcut icon on the replaced version.'
    Assert ((Test-Path -LiteralPath $ui2.SwitchBackShortcut) -and (Test-Path -LiteralPath $ui2.DesktopShortcut)) 'Rollback removed an existing integration entry.'
    Write-Output 'PASS integration rollback: version and icon follow the selected payload, entries stay valid.'

    Remove-CaelestiaUserIntegration $ui2Prefix
    foreach ($path in @($ui2.Shortcut, $ui2.SwitchBackShortcut, $ui2.DesktopShortcut)) {
        Assert (-not (Test-Path -LiteralPath $path)) 'Uninstall cleanup left an integration shortcut behind.'
    }
    Assert (-not (Test-Path -LiteralPath $ui2KeyPath)) 'Uninstall cleanup left the Apps & features entry behind.'
    Assert ($null -eq (Get-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $ui2.RunName -ErrorAction SilentlyContinue)) 'Uninstall cleanup left the autostart entry behind.'
    # Refresh-only (rollback) must never recreate entries for an installation
    # that deliberately registered none, such as a NoIntegration packaging
    # prefix. Only the installer's explicit integration step creates them.
    Update-CaelestiaIntegrationRecords $ui2Prefix (Join-Path $ui2Prefix "versions\$ui2A")
    Assert (-not (Test-Path -LiteralPath $ui2.Shortcut) -and -not (Test-Path -LiteralPath $ui2KeyPath)) 'A refresh recreated integration entries that did not exist.'
    Write-Output 'PASS integration cleanup: uninstall removes shortcuts, autostart and the Apps & features entry; refresh never creates them.'

    # The no-window entrypoint itself: the generated conhost command starts the
    # installed script, and the launcher refuses a copied shortcut that names
    # another prefix or a directory without install.json. A synthetic start
    # script records its console state and that it ran; no real shell,
    # supervisor or desktop is involved.
    function Invoke-Launcher([string]$LauncherPath, [string]$PrefixArgument, [string]$ActionName, [string]$OutcomePath) {
        $launcherArguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $LauncherPath + '" -Action ' + $ActionName
        if ($PrefixArgument) { $launcherArguments += ' -Prefix "' + $PrefixArgument + '"' }
        $launcherArguments += ' -NoDialogs'
        if ($OutcomePath) { $launcherArguments += ' -OutcomeFile "' + $OutcomePath + '"' }
        return (Start-Process -FilePath (Get-CaelestiaPowerShellPath) -ArgumentList $launcherArguments -Wait -PassThru).ExitCode
    }
    $launcherPrefix = Join-Path $root 'launcher'
    [IO.Directory]::CreateDirectory($launcherPrefix) | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Caelestia-Launcher.ps1') -Destination $launcherPrefix
    '{"product":"caelestia-windows"}' | Set-Content -LiteralPath (Join-Path $launcherPrefix 'install.json') -Encoding UTF8
    $launcherMarker = Join-Path $root 'launcher-marker.txt'
    $startScript = @'
param([string]$Prefix, [string]$Command = 'Start')
Add-Type -Namespace CaelestiaLauncherProbe -Name Native -MemberDefinition '[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern System.IntPtr GetConsoleWindow();'
$hasWindow = [CaelestiaLauncherProbe.Native]::GetConsoleWindow() -ne [IntPtr]::Zero
[IO.File]::WriteAllText('__MARKER__', ('started:' + $Prefix + ':consoleWindow=' + $hasWindow))
'@
    $startScript.Replace('__MARKER__', $launcherMarker.Replace("'", "''")) |
        Set-Content -LiteralPath (Join-Path $launcherPrefix 'Start-Caelestia.ps1') -Encoding UTF8
    $launcher = Join-Path $launcherPrefix 'Caelestia-Launcher.ps1'
    # Touch the same script shape the Start-menu entry uses, then invoke the
    # launcher directly so its own exit codes are observable.
    $directOutcome = Join-Path $root 'launcher-direct.json'
    Remove-Item -LiteralPath $launcherMarker, $directOutcome -ErrorAction SilentlyContinue
    $directExit = Invoke-Launcher $launcher $launcherPrefix 'start' $directOutcome
    Assert ($directExit -eq 0) 'The launcher refused its own installed prefix.'
    Assert (Test-Path -LiteralPath $launcherMarker) 'The launcher did not start the installed script.'
    $marker = (Get-Content -LiteralPath $launcherMarker -Raw).Trim()
    Assert ($marker -match ('^started:' + [regex]::Escape($launcherPrefix) + ':consoleWindow=')) 'The launcher passed the wrong prefix.'
    $directResult = Get-Content -LiteralPath $directOutcome -Raw | ConvertFrom-Json
    Assert ($directResult.exitCode -eq 0 -and $directResult.action -eq 'start') 'The direct launcher outcome is wrong.'

    # The generated command no longer names the prefix, so the launcher must
    # derive it from its own path. A copied shortcut that names a different
    # directory is still refused in the checks below.
    $derivedOutcome = Join-Path $root 'launcher-derived.json'
    Remove-Item -LiteralPath $launcherMarker, $derivedOutcome -ErrorAction SilentlyContinue
    $derivedExit = Invoke-Launcher $launcher '' 'start' $derivedOutcome
    Assert ($derivedExit -eq 0) 'The launcher did not derive its own prefix.'
    Assert (Test-Path -LiteralPath $launcherMarker) 'The launcher did not start the installed script without -Prefix.'
    $marker = (Get-Content -LiteralPath $launcherMarker -Raw).Trim()
    Assert ($marker -match ('^started:' + [regex]::Escape($launcherPrefix) + ':consoleWindow=')) 'The launcher derived the wrong prefix.'
    $derivedResult = Get-Content -LiteralPath $derivedOutcome -Raw | ConvertFrom-Json
    Assert ($derivedResult.exitCode -eq 0 -and $derivedResult.prefix -eq $launcherPrefix) 'The launcher outcome did not report its derived prefix.'

    # The installed Start-menu target: conhost --headless, then the same launcher.
    # conhost returns 0 even when the child fails (microsoft/terminal#17178), so
    # the outcome file, not conhost's status, carries the launcher result.
    $launchCommand = Get-CaelestiaLaunchCommand $launcherPrefix 'start'
    $conhostOutcome = Join-Path $root 'launcher-conhost.json'
    Remove-Item -LiteralPath $launcherMarker, $conhostOutcome -ErrorAction SilentlyContinue
    $conhostExit = (Start-Process -FilePath $launchCommand.Target `
        -ArgumentList ($launchCommand.Arguments + ' -OutcomeFile "' + $conhostOutcome + '"') -Wait -PassThru).ExitCode
    Assert ($conhostExit -eq 0) 'The conhost launch failed.'
    $markerClock = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $launcherMarker) -and $markerClock.Elapsed.TotalSeconds -lt 15) { Start-Sleep -Milliseconds 50 }
    Assert (Test-Path -LiteralPath $launcherMarker) 'The conhost launch did not start the installed script.'
    $marker = (Get-Content -LiteralPath $launcherMarker -Raw).Trim()
    Assert ($marker -eq ('started:' + $launcherPrefix + ':consoleWindow=False')) 'The installed Start-menu target created a console window.'
    Assert ((Get-Content -LiteralPath $conhostOutcome -Raw | ConvertFrom-Json).exitCode -eq 0) 'The conhost launch outcome is wrong.'

    $wrongPrefix = Join-Path $root 'not-the-launcher-directory'
    [IO.Directory]::CreateDirectory($wrongPrefix) | Out-Null
    $wrongOutcome = Join-Path $root 'launcher-wrong-prefix.json'
    $wrongExit = Invoke-Launcher $launcher $wrongPrefix 'start' $wrongOutcome
    Assert ($wrongExit -eq 3) 'The launcher accepted a prefix that does not own it.'
    Assert ((Get-Content -LiteralPath $wrongOutcome -Raw | ConvertFrom-Json).exitCode -eq 3) 'The foreign-prefix outcome is wrong.'
    $missingPrefix = Join-Path $root 'launcher-missing-install'
    [IO.Directory]::CreateDirectory($missingPrefix) | Out-Null
    Copy-Item -LiteralPath $launcher -Destination $missingPrefix
    $missingOutcome = Join-Path $root 'launcher-missing-install.json'
    $missingExit = Invoke-Launcher (Join-Path $missingPrefix 'Caelestia-Launcher.ps1') $missingPrefix 'start' $missingOutcome
    Assert ($missingExit -eq 4) 'The launcher ran a directory without install.json.'
    $unknownExit = Invoke-Launcher $launcher $launcherPrefix 'not-an-action' (Join-Path $root 'launcher-unknown.json')
    Assert ($unknownExit -eq 2) 'The launcher accepted an unknown action.'
    $missingTargetPrefix = Join-Path $root 'launcher-missing-target'
    [IO.Directory]::CreateDirectory($missingTargetPrefix) | Out-Null
    Copy-Item -LiteralPath $launcher -Destination $missingTargetPrefix
    '{"product":"caelestia-windows"}' | Set-Content -LiteralPath (Join-Path $missingTargetPrefix 'install.json') -Encoding UTF8
    $missingTargetExit = Invoke-Launcher (Join-Path $missingTargetPrefix 'Caelestia-Launcher.ps1') $missingTargetPrefix 'start' (Join-Path $root 'launcher-missing-target.json')
    Assert ($missingTargetExit -eq 5) 'The launcher ignored a missing action script.'
    $failurePrefix = Join-Path $root 'launcher-failure'
    [IO.Directory]::CreateDirectory($failurePrefix) | Out-Null
    Copy-Item -LiteralPath $launcher -Destination $failurePrefix
    '{"product":"caelestia-windows"}' | Set-Content -LiteralPath (Join-Path $failurePrefix 'install.json') -Encoding UTF8
    'throw "Injected start failure."' | Set-Content -LiteralPath (Join-Path $failurePrefix 'Start-Caelestia.ps1') -Encoding UTF8
    $failureOutcome = Join-Path $root 'launcher-failure.json'
    $failureExit = Invoke-Launcher (Join-Path $failurePrefix 'Caelestia-Launcher.ps1') $failurePrefix 'start' $failureOutcome
    Assert ($failureExit -eq 1) 'The launcher did not propagate a failed action.'
    Assert ((Get-Content -LiteralPath $failureOutcome -Raw | ConvertFrom-Json).exitCode -eq 1) 'The failed-action outcome is wrong.'

    # A shortcut or sign-in command can name the launcher through an 8.3 path.
    # The launcher must derive and compare one long prefix, not refuse its own
    # installation because the invocation spelling differs.
    $shortLauncherRoot = Join-Path (Get-CaelestiaLongPath $root) ('launcher-short-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($shortLauncherRoot) | Out-Null
    Copy-Item -LiteralPath $launcher -Destination $shortLauncherRoot
    '{"product":"caelestia-windows"}' | Set-Content -LiteralPath (Join-Path $shortLauncherRoot 'install.json') -Encoding UTF8
    $shortLauncherMarker = Join-Path $root 'launcher-short-marker.txt'
    $startScript.Replace('__MARKER__', $shortLauncherMarker.Replace("'", "''")) |
        Set-Content -LiteralPath (Join-Path $shortLauncherRoot 'Start-Caelestia.ps1') -Encoding UTF8
    $shortLauncherDir = ''
    $fileSystem = $null
    try {
        $fileSystem = New-Object -ComObject Scripting.FileSystemObject
        $shortLauncherDir = [string]$fileSystem.GetFolder($shortLauncherRoot).ShortPath
    } catch { } finally {
        if ($fileSystem) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($fileSystem) }
    }
    if (-not $shortLauncherDir -or [string]::Equals($shortLauncherDir, $shortLauncherRoot, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Output 'SKIP short launcher: the test volume creates no 8.3 short names.'
    } else {
        $shortLauncherOutcome = Join-Path $root 'launcher-short.json'
        Remove-Item -LiteralPath $shortLauncherMarker, $shortLauncherOutcome -ErrorAction SilentlyContinue
        $shortLauncherExit = Invoke-Launcher (Join-Path $shortLauncherDir 'Caelestia-Launcher.ps1') '' 'start' $shortLauncherOutcome
        Assert ($shortLauncherExit -eq 0) 'The launcher refused a short spelling of its own path.'
        Assert ((Get-Content -LiteralPath $shortLauncherMarker -Raw).Trim() -match ('^started:' + [regex]::Escape($shortLauncherRoot) + ':consoleWindow=')) 'The launcher did not normalize a short invocation path.'
        Remove-Item -LiteralPath $shortLauncherMarker, $shortLauncherOutcome -ErrorAction SilentlyContinue
        $shortPrefixExit = Invoke-Launcher (Join-Path $shortLauncherRoot 'Caelestia-Launcher.ps1') $shortLauncherDir 'start' $shortLauncherOutcome
        Assert ($shortPrefixExit -eq 0) 'The launcher refused the short spelling of its own prefix.'
        Assert ((Get-Content -LiteralPath $shortLauncherMarker -Raw).Trim() -match ('^started:' + [regex]::Escape($shortLauncherRoot) + ':consoleWindow=')) 'The launcher passed the short spelling to the installed script.'
        Write-Output 'PASS launcher short path: a short invocation and a short -Prefix match the long installation.'
    }
    Write-Output 'PASS launcher: conhost --headless starts the installed script with no console window, and exit codes and refusals are correct.'

    # Windows limits a Run value to 260 characters. The generated command no
    # longer repeats the prefix, so a default installation stays under the limit
    # even with the longest supported user name (20 characters) when the host
    # path is the short MSI spelling. The Microsoft Store alias is longer, so
    # on a Store install the default prefix fits only through an 8.3 name; the
    # Run-value builder applies that shortening. Stub the host path for a fixed
    # MSI spelling and a fixed Store spelling so the length check is asserted
    # deterministically on every machine, not skipped when this host resolves a
    # different candidate.
    $defaultPrefix = 'C:\Users\' + ('a' * 20) + '\AppData\Local\Programs\caelestia-windows'
    $pinnedMsiHost = 'C:\Program Files\PowerShell\7\pwsh.exe'
    $pinnedStoreHost = 'C:\Users\TwentyCharUserNameXX\AppData\Local\Microsoft\WindowsApps\Microsoft.PowerShell_8wekyb3d8bbwe\pwsh.exe'
    $savedPowerShellPath = ${function:Get-CaelestiaPowerShellPath}
    try {
        ${function:Get-CaelestiaPowerShellPath} = { return $pinnedMsiHost }
        $defaultLaunch = Get-CaelestiaLaunchCommand $defaultPrefix 'start'
        Assert ($defaultLaunch.CommandLine.Length -le 260) ('The default-prefix launch command is {0} characters under the MSI host; a Run value allows 260.' -f $defaultLaunch.CommandLine.Length)
        $defaultRun = Get-CaelestiaAutostartValue $defaultPrefix
        Assert ($defaultRun -and $defaultRun.Length -le 260) 'The default-prefix Run value exceeds 260 characters under the MSI host.'

        ${function:Get-CaelestiaPowerShellPath} = { return $pinnedStoreHost }
        $storeFailed = $false
        $storeText = ''
        try { $null = Get-CaelestiaAutostartValue $defaultPrefix } catch { $storeFailed = $true; $storeText = $_.Exception.Message }
        # A Store alias under the longest supported user name cannot fit a Run
        # value even with 8.3 shortening of a prefix that does not exist, so the
        # builder must refuse with the documented limit message.
        Assert ($storeFailed -and $storeText -match '260') 'The Store-alias default-prefix Run value was not refused at the 260-character limit.'
    } finally {
        Set-Item -Path function:Get-CaelestiaPowerShellPath -Value $savedPowerShellPath
    }
    Assert ($defaultLaunch.CommandLine -match '^".*conhost\.exe" --headless ".*(powershell|pwsh)\.exe" -NoProfile -ExecutionPolicy Bypass -File "') 'The launch command does not start through the fully qualified conhost and PowerShell paths.'
    Assert ($defaultLaunch.Arguments -notmatch '-Prefix|-WindowStyle') 'The launch command repeats the prefix or hides a redundant window style.'
    Write-Output 'PASS launch length: the default prefix stays inside the 260-character Run-value limit.'

    # Real shortening: a deep custom prefix still registers autostart by using
    # the launcher's 8.3 name. That depends on the test volume creating short
    # names, so skip with a clear message where they are disabled. The refusal
    # case below does not depend on them.
    $longPrefix = Join-Path $root ('long-prefix-' + ('x' * 120))
    [IO.Directory]::CreateDirectory($longPrefix) | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Caelestia-Launcher.ps1') -Destination $longPrefix
    '{"product":"caelestia-windows"}' | Set-Content -LiteralPath (Join-Path $longPrefix 'install.json') -Encoding UTF8
    $longLauncher = Join-Path $longPrefix 'Caelestia-Launcher.ps1'
    $shortLauncher = Get-CaelestiaShortPath $longLauncher
    if (-not $shortLauncher) {
        Write-Output 'SKIP launch shortening: the test volume creates no 8.3 short names for the long-prefix fixture.'
    } else {
        $longRunName = (Get-CaelestiaIntegration $longPrefix).RunName
        try {
            $longResult = Set-CaelestiaAutostart -Prefix $longPrefix -Enabled:$true
            Assert ($longResult.ok) 'Autostart refused a long prefix that has a usable 8.3 name.'
            $longEntry = Get-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $longRunName -ErrorAction SilentlyContinue
            Assert ($null -ne $longEntry) 'Autostart reported success for a long prefix without writing its Run value.'
            $longValue = [string]$longEntry.$longRunName
            Assert ($longValue.Length -le 260) 'A long-prefix Run value exceeds the 260-character limit.'
            Assert ($longValue.Contains($shortLauncher)) 'A long-prefix Run value did not use the launcher short path.'
        } finally {
            Remove-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $longRunName -ErrorAction SilentlyContinue
        }
        Write-Output 'PASS launch length: a long custom prefix uses the launcher short path.'
    }

    # Clean refusal: no short name can make the command fit. Nothing may be
    # written, and an existing owned Run value must survive.
    $tooLongPrefix = Join-Path $root 'too-long-command'
    [IO.Directory]::CreateDirectory($tooLongPrefix) | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Caelestia-Launcher.ps1') -Destination $tooLongPrefix
    '{"product":"caelestia-windows"}' | Set-Content -LiteralPath (Join-Path $tooLongPrefix 'install.json') -Encoding UTF8
    $tooLongRunName = (Get-CaelestiaIntegration $tooLongPrefix).RunName
    $savedSystemRoot = $env:SystemRoot
    try {
        New-CaelestiaRegistryKey (Get-CaelestiaAutostartKey)
        New-ItemProperty -Path (Get-CaelestiaAutostartKey) -Name $tooLongRunName -PropertyType String `
            -Value 'existing owned value' -Force | Out-Null
        # Force a command that no launcher shortening can fit, so the refusal
        # path is exercised without a filesystem deep enough to defeat the 8.3
        # name.
        $env:SystemRoot = Join-Path $root ('system-root-' + ('y' * 120))
        $refused = Set-CaelestiaAutostart -Prefix $tooLongPrefix -Enabled:$true
        Assert (-not $refused.ok) 'A launch command longer than a Run value was accepted.'
        Assert ($refused.error -match '260') 'A refused launch command did not explain the 260-character limit.'
        $keptEntry = Get-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $tooLongRunName -ErrorAction SilentlyContinue
        Assert ($null -ne $keptEntry -and [string]$keptEntry.$tooLongRunName -eq 'existing owned value') 'A refused launch command changed the existing Run value.'
    } finally {
        $env:SystemRoot = $savedSystemRoot
        Remove-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $tooLongRunName -ErrorAction SilentlyContinue
    }
    Write-Output 'PASS launch length: a command that cannot fit is refused and leaves the existing Run value untouched.'

    # An upgrade whose existing Run value fits main's format but whose new
    # command does not must fail before publication, with the selected version,
    # root scripts and every entry untouched. A late refusal during integration
    # must also roll back to the previous version without rebuilding the
    # refused command. Shortening is disabled for this scenario so it runs on
    # every volume. Pin the host to a Store alias so the command exceeds the
    # limit even on machines whose real PowerShell path is the shorter MSI path.
    $savedShortPath = ${function:Get-CaelestiaShortPath}
    $savedPowerShellPath = ${function:Get-CaelestiaPowerShellPath}
    ${function:Get-CaelestiaShortPath} = { param([string]$Path) return '' }
    ${function:Get-CaelestiaPowerShellPath} = { return $pinnedStoreHost }
    try {
        $preflightNameLength = 80 - $shortRoot.Length - 1
        if ($preflightNameLength -lt 4) {
            Write-Output 'SKIP run-value preflight: TEMP is too deep for the 80-character prefix fixture.'
        } else {
            $preflightPrefix = Join-Path $shortRoot ('pf-' + ('x' * ($preflightNameLength - 3)))
            Assert ($preflightPrefix.Length -eq 80) 'The preflight fixture prefix has the wrong length.'
            [IO.Directory]::CreateDirectory($preflightPrefix) | Out-Null
            $null = Install-CaelestiaVersion $preflightPrefix (New-Payload $preflightPrefix 'pf-a')
            $preflightA = (Read-CaelestiaInstall $preflightPrefix).current
            $preflightIntegration = Get-CaelestiaIntegration $preflightPrefix
            $preflightRunKey = Get-CaelestiaAutostartKey
            $oldFormatRun = '"' + (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') +
                '" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' +
                (Join-Path $preflightPrefix 'Start-Caelestia.ps1') + '"'
            Assert ($oldFormatRun.Length -le 260) 'The preflight fixture''s existing Run value does not fit.'
            Assert ((Get-CaelestiaLaunchCommand $preflightPrefix 'start').CommandLine.Length -gt 260) `
                'The preflight fixture''s new Run command fits; the fixture cannot reproduce the refusal.'
            New-CaelestiaRegistryKey $preflightRunKey
            New-ItemProperty -Path $preflightRunKey -Name $preflightIntegration.RunName -PropertyType String `
                -Value $oldFormatRun -Force | Out-Null
            $preflightShortcut = $preflightIntegration.Shortcut
            [IO.Directory]::CreateDirectory((Split-Path -Parent $preflightShortcut)) | Out-Null
            'existing shortcut' | Set-Content -LiteralPath $preflightShortcut -Encoding UTF8
            $preflightUninstallKey = Get-CaelestiaUninstallKeyPath $preflightPrefix
            New-CaelestiaRegistryKey $preflightUninstallKey
            New-ItemProperty -LiteralPath $preflightUninstallKey -Name 'DisplayVersion' -PropertyType String `
                -Value '1.0.0' -Force | Out-Null
            try {
                $beforeVersions = @(Get-ChildItem -LiteralPath (Join-Path $preflightPrefix 'versions') -Directory).Count
                $failureText = ''
                try { $null = Install-CaelestiaVersion $preflightPrefix (New-Payload $preflightPrefix 'pf-b') }
                catch { $failureText = $_.Exception.Message }
                Assert ($failureText -match '260 characters') "Expected a Run-value length refusal before activation; got: $failureText"
                Assert ((Read-CaelestiaInstall $preflightPrefix).current -eq $preflightA) 'A refused Run value changed the selected version.'
                Assert (@(Get-ChildItem -LiteralPath (Join-Path $preflightPrefix 'versions') -Directory).Count -eq $beforeVersions) 'A refused Run value published a version.'
                $keptRun = Get-ItemProperty -LiteralPath $preflightRunKey -Name $preflightIntegration.RunName -ErrorAction SilentlyContinue
                Assert ($null -ne $keptRun -and [string]$keptRun.($preflightIntegration.RunName) -eq $oldFormatRun) 'A refused Run value changed the existing entry.'
                Assert ((Get-Content -LiteralPath $preflightShortcut -Raw).Trim() -eq 'existing shortcut') 'A refused Run value changed the existing shortcut.'

                # Late refusal: activate the replacement first, then let the
                # integration step refuse. The rollback must select the previous
                # version and keep its untouched entries.
                Remove-ItemProperty -LiteralPath $preflightRunKey -Name $preflightIntegration.RunName -ErrorAction SilentlyContinue
                $null = Install-CaelestiaVersion $preflightPrefix (New-Payload $preflightPrefix 'pf-c')
                $preflightB = (Read-CaelestiaInstall $preflightPrefix).current
                New-ItemProperty -Path $preflightRunKey -Name $preflightIntegration.RunName -PropertyType String `
                    -Value $oldFormatRun -Force | Out-Null
                $failureText = ''
                try {
                    Complete-CaelestiaInstallIntegration $preflightPrefix (Join-Path $preflightPrefix "versions\$preflightB") -Previous $preflightA
                } catch { $failureText = $_.Exception.Message }
                Assert ($failureText -match '260 characters') "Expected a Run-value length refusal during integration; got: $failureText"
                Assert ($failureText -notmatch 'Rollback to') 'A late Run-value refusal failed its rollback.'
                Assert ((Read-CaelestiaInstall $preflightPrefix).current -eq $preflightA) 'A late Run-value refusal left the replacement selected.'
                $keptRun = Get-ItemProperty -LiteralPath $preflightRunKey -Name $preflightIntegration.RunName -ErrorAction SilentlyContinue
                Assert ($null -ne $keptRun -and [string]$keptRun.($preflightIntegration.RunName) -eq $oldFormatRun) 'A late Run-value refusal rebuilt or changed the untouched entry.'
                Assert ((Get-Content -LiteralPath $preflightShortcut -Raw).Trim() -eq 'existing shortcut') 'A late Run-value refusal changed the untouched shortcut.'
                Assert ((Get-ItemProperty -LiteralPath $preflightUninstallKey -Name 'DisplayVersion').DisplayVersion -eq '1.0.0') 'A late Run-value refusal changed the untouched Apps & features entry.'
            } finally {
                Remove-ItemProperty -LiteralPath $preflightRunKey -Name $preflightIntegration.RunName -ErrorAction SilentlyContinue
            }

            # Baseline upgrade: main installs directly into the prefix and has
            # no root launcher. A refusal must still happen before a version
            # directory, replaced root scripts or a probe launcher is left.
            $baselinePrefix = Join-Path $shortRoot ('bl-' + ('b' * ($preflightNameLength - 3)))
            Assert ($baselinePrefix.Length -eq 80) 'The baseline fixture prefix has the wrong length.'
            [IO.Directory]::CreateDirectory($baselinePrefix) | Out-Null
            $baselinePayload = New-Payload $baselinePrefix 'baseline'
            foreach ($baselineFile in @(Get-ChildItem -LiteralPath $baselinePayload -File)) {
                [IO.File]::Move($baselineFile.FullName, (Join-Path $baselinePrefix $baselineFile.Name))
            }
            [IO.Directory]::Delete($baselinePayload)
            Remove-Item -LiteralPath (Join-Path $baselinePrefix 'Caelestia-Launcher.ps1') -Force
            $baselineRecord = Get-Content -LiteralPath (Join-Path $baselinePrefix 'install.json') -Raw
            $baselineStart = Get-Content -LiteralPath (Join-Path $baselinePrefix 'Start-Caelestia.ps1') -Raw
            $baselineIntegration = Get-CaelestiaIntegration $baselinePrefix
            $baselineRunKey = Get-CaelestiaAutostartKey
            $baselineRun = '"' + (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') +
                '" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' +
                (Join-Path $baselinePrefix 'Start-Caelestia.ps1') + '"'
            New-CaelestiaRegistryKey $baselineRunKey
            New-ItemProperty -Path $baselineRunKey -Name $baselineIntegration.RunName -PropertyType String `
                -Value $baselineRun -Force | Out-Null
            try {
                $baselineFailed = $false
                $baselineText = ''
                try { $null = Install-CaelestiaVersion $baselinePrefix (New-Payload $baselinePrefix 'baseline-update') }
                catch { $baselineFailed = $true; $baselineText = $_.Exception.Message }
                Assert $baselineFailed 'A baseline upgrade with an oversized Run value was accepted.'
                Assert ($baselineText -match '260') 'A refused baseline upgrade did not explain the 260-character limit.'
                Assert (-not (Test-Path -LiteralPath (Join-Path $baselinePrefix 'versions'))) 'A refused baseline upgrade published a version.'
                Assert (-not (Test-Path -LiteralPath (Join-Path $baselinePrefix 'Caelestia-Launcher.ps1'))) 'A refused baseline upgrade left a launcher probe behind.'
                Assert ((Get-Content -LiteralPath (Join-Path $baselinePrefix 'install.json') -Raw) -eq $baselineRecord) 'A refused baseline upgrade rewrote the root record.'
                Assert ((Get-Content -LiteralPath (Join-Path $baselinePrefix 'Start-Caelestia.ps1') -Raw) -eq $baselineStart) 'A refused baseline upgrade replaced a root script.'
                $baselineKept = Get-ItemProperty -LiteralPath $baselineRunKey -Name $baselineIntegration.RunName -ErrorAction SilentlyContinue
                Assert ($null -ne $baselineKept -and [string]$baselineKept.($baselineIntegration.RunName) -eq $baselineRun) 'A refused baseline upgrade changed the existing Run value.'
            } finally {
                Remove-ItemProperty -LiteralPath $baselineRunKey -Name $baselineIntegration.RunName -ErrorAction SilentlyContinue
            }
            Write-Output 'PASS run-value preflight: a command that no longer fits fails before publication, including a baseline upgrade without a launcher, and a late refusal rolls back untouched.'
        }
    } finally {
        Set-Item -Path function:Get-CaelestiaShortPath -Value $savedShortPath
        Set-Item -Path function:Get-CaelestiaPowerShellPath -Value $savedPowerShellPath
    }

    # Regression: TEMP itself can be an 8.3 short path (hosted runners use
    # C:\Users\RUNNER~1\AppData\Local\Temp). Records are written through the
    # long path while a caller can name the same prefix short. Install, upgrade,
    # integration and rollback must agree that both spellings are one install.
    $shortFormParent = Join-Path $root ('short-prefix-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($shortFormParent) | Out-Null
    $shortFormPrefix = ''
    $fileSystem = $null
    try {
        $fileSystem = New-Object -ComObject Scripting.FileSystemObject
        $shortFormPrefix = [string]$fileSystem.GetFolder($shortFormParent).ShortPath
    } catch { } finally {
        if ($fileSystem) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($fileSystem) }
    }
    if (-not $shortFormPrefix -or [string]::Equals($shortFormPrefix, $shortFormParent, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Output 'SKIP short-form prefix: the test volume creates no 8.3 short names.'
    } else {
        Assert ((Get-CaelestiaInstallLockKey $shortFormPrefix) -eq (Get-CaelestiaInstallLockKey $shortFormParent)) 'Two spellings of one prefix took different install locks.'
        Assert ((& $script:realGetIntegration $shortFormPrefix).RunName -eq (& $script:realGetIntegration $shortFormParent).RunName) 'Two spellings of one prefix derived different integration names.'
        $null = Install-CaelestiaVersion $shortFormPrefix (New-Payload $shortFormPrefix 'short-a' '1.0.0')
        $shortA = (Read-CaelestiaInstall $shortFormPrefix).current
        $null = Install-CaelestiaVersion $shortFormPrefix (New-Payload $shortFormPrefix 'short-b' '2.0.0')
        $shortB = (Read-CaelestiaInstall $shortFormPrefix).current
        Assert ($shortB -ne $shortA) 'A short-form prefix upgrade did not publish a new version.'
        # The caller holds the short runtime spelling; the record was written
        # through the long one.
        $shortBRuntime = Join-Path $shortFormPrefix "versions\$shortB"
        Assert ((Read-CaelestiaInstall $shortBRuntime).versionId -eq $shortB) 'A short runtime path did not read its long-path record.'
        $shortKeyPath = Get-CaelestiaUninstallKeyPath $shortFormPrefix
        Complete-CaelestiaInstallIntegration $shortFormPrefix $shortBRuntime -Previous $shortA
        Assert ((Read-CaelestiaInstall $shortFormPrefix).current -eq $shortB) 'A short-form integration changed the selected version.'
        Assert ((Get-ItemProperty -LiteralPath $shortKeyPath -Name 'DisplayVersion').DisplayVersion -eq '2.0.0') 'A short-form integration did not describe the upgraded version.'
        $null = Switch-CaelestiaVersion $shortFormPrefix $shortA
        Assert ((Read-CaelestiaInstall $shortFormPrefix).current -eq $shortA) 'A short-form rollback did not select the previous version.'
        Assert ((Get-ItemProperty -LiteralPath $shortKeyPath -Name 'DisplayVersion').DisplayVersion -eq '1.0.0') 'A short-form rollback left the Apps & features version on the replaced payload.'
        Assert (Test-CaelestiaSamePath (Get-CaelestiaVersionPrefix $shortFormPrefix $shortA) (Join-Path $shortFormParent "versions\$shortA")) 'A short-form rollback resolved the wrong payload.'
        Write-Output 'PASS short-form prefix: install, upgrade, integration and rollback accept an 8.3 prefix spelling.'
    }

    }
    if (Test-VersionedInstallSection 'migration') {
    # Behavioural switch-back delegation: the wrapper only collects the
    # autostart choice and calls the stable-root Quit entry. It must not keep
    # its own restore fallback or remove the Run entry. A disposable prefix
    # drives the real wrapper against a stub common layer and a stub entry.
    $switchBackStub = @'
function Resolve-CaelestiaDirectory([string]$Path) { return [IO.Path]::GetFullPath($Path).TrimEnd('\') }
function Test-CaelestiaAutostart([string]$Prefix) {
    return [IO.File]::Exists((Join-Path $PSScriptRoot 'autostart-enabled.txt'))
}
function Read-CaelestiaConfirmation { param([string]$Title, [string]$Text, [switch]$DefaultYes) return $true }
function Get-CaelestiaAutostartPromptText { return 'stub prompt' }
function Show-CaelestiaHandoffDialog { param([string]$Message)
    Set-Content -LiteralPath (Join-Path $PSScriptRoot 'dialog.txt') -Value $Message }
'@
    function New-SwitchBackCase([string]$Name, [string]$EntryBehaviour, [switch]$AutostartEnabled) {
        $case = Join-Path $root ('switch-back-' + $Name)
        [IO.Directory]::CreateDirectory($case) | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Switch-CaelestiaToWindows.ps1') -Destination $case
        $switchBackStub | Set-Content -LiteralPath (Join-Path $case 'Caelestia-InstallCommon.ps1') -Encoding UTF8
        '{"product":"caelestia-windows","version":2}' | Set-Content -LiteralPath (Join-Path $case 'install.json') -Encoding UTF8
        if ($AutostartEnabled) { 'enabled' | Set-Content -LiteralPath (Join-Path $case 'autostart-enabled.txt') -Encoding UTF8 }
        $entry = @'
param([string]$Prefix, [string]$Command = 'Start', [switch]$DisableAutostart)
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'entry.txt'), ($Command + '|Disable=' + $DisableAutostart))
if ('__BEHAVIOUR__' -eq 'throw') { throw 'Injected quit or desktop restore failure.' }
'@
        $entry.Replace('__BEHAVIOUR__', $EntryBehaviour) |
            Set-Content -LiteralPath (Join-Path $case 'Start-Caelestia.ps1') -Encoding UTF8
        return $case
    }
    function Invoke-SwitchBackCase([string]$Case, [string]$AutostartMode = 'Ask') {
        $stdout = Join-Path $Case 'stdout.txt'
        $stderr = Join-Path $Case 'stderr.txt'
        $process = Start-Process -FilePath (Get-CaelestiaPowerShellPath) -ArgumentList (
            '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $Case 'Switch-CaelestiaToWindows.ps1') +
            '" -Prefix "' + $Case + '" -Autostart ' + $AutostartMode + ' -NoDialogs') -Wait -PassThru `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        return [pscustomobject]@{
            ExitCode = $process.ExitCode
            Output = $(if (Test-Path -LiteralPath $stdout) { [IO.File]::ReadAllText($stdout) } else { '' }) +
                $(if (Test-Path -LiteralPath $stderr) { [IO.File]::ReadAllText($stderr) } else { '' })
        }
    }
    $failed = Invoke-SwitchBackCase (New-SwitchBackCase 'failed' 'throw')
    Assert ($failed.ExitCode -ne 0) 'Switch back reported success when the stable Quit entry failed.'
    Assert ($failed.Output -notmatch 'taskbar and desktop are back') 'Switch back claimed success after the stable Quit entry failed.'
    Assert (Test-Path -LiteralPath (Join-Path $root 'switch-back-failed\entry.txt')) 'Switch back did not call the stable Quit entry.'
    $success = Invoke-SwitchBackCase (New-SwitchBackCase 'success' 'ok')
    Assert ($success.ExitCode -eq 0) 'Switch back failed after a successful stable Quit.'
    Assert ($success.Output -match 'taskbar and desktop are back') 'Switch back did not report a successful Quit.'
    Assert ((Get-Content -LiteralPath (Join-Path $root 'switch-back-success\entry.txt') -Raw).Trim() -eq 'Quit|Disable=False') 'Switch back changed the autostart choice without one.'
    $asked = Invoke-SwitchBackCase (New-SwitchBackCase 'asked' 'ok' -AutostartEnabled) 'Disable'
    Assert ($asked.ExitCode -eq 0) 'Switch back failed after an accepted autostart choice.'
    Assert ((Get-Content -LiteralPath (Join-Path $root 'switch-back-asked\entry.txt') -Raw).Trim() -eq 'Quit|Disable=True') 'Switch back did not pass the chosen autostart removal to the stable entry.'
    $kept = Invoke-SwitchBackCase (New-SwitchBackCase 'kept' 'ok' -AutostartEnabled) 'Keep'
    Assert ((Get-Content -LiteralPath (Join-Path $root 'switch-back-kept\entry.txt') -Raw).Trim() -eq 'Quit|Disable=False') 'Switch back ignored the Keep choice.'
    Write-Output 'PASS switch back: only the stable Quit entry runs; failures are reported and the autostart choice is delegated.'

    # A genuine pre-migration legacy payload is a flat root install: no
    # dispatcher, its Start-Caelestia.ps1 invokes the supervisor in-process,
    # and DesktopTakeover.cs still uses System.Web.Script.Serialization so it
    # can only compile on Windows PowerShell 5.1. The first live upgrade must
    # quit the outgoing shell on that 5.1 host and schedule its restart task
    # with pwsh; a rollback to the retained legacy payload does the reverse.
    foreach ($injectFailure in @($false, $true)) {
        $legacy = Join-Path $root ('legacy-' + $injectFailure)
        $legacyPayload = New-Payload $legacy 'legacy-original'
        [IO.Directory]::Move($legacyPayload, $legacy)
        # Overwrite the fixture start script with a flat pre-versioning one and
        # drop in the 5.1-only supervisor source that pins the payload host.
        @'
[CmdletBinding()]
param([string]$Prefix, [string]$Command = 'Start', [switch]$SkipSchemeRuntime)
if ($Command -eq 'Quit') { if ($env:CAELESTIA_TEST_PROVISION_LOG) { Add-Content -LiteralPath $env:CAELESTIA_TEST_PROVISION_LOG -Value ("{0},0,quit" -f [DateTime]::UtcNow.Ticks) } }
if ($Command -ne 'Start') { return }
'@ | Set-Content -LiteralPath (Join-Path $legacy 'Start-Caelestia.ps1') -Encoding UTF8
        'using System.Web.Script.Serialization; public static class LegacyTakeover {}' |
            Set-Content -LiteralPath (Join-Path $legacy 'DesktopTakeover.cs') -Encoding UTF8
        $script:taskExecutes.Clear()
        $script:failStart = $injectFailure
        $failed = $false
        try { $null = Install-CaelestiaVersion $legacy (New-Payload $legacy 'migrated') -Restart }
        catch { if (-not $injectFailure) { throw }; $failed = $true }
        Assert ($failed -eq $injectFailure -and -not $script:failStart) 'Legacy migration did not reach the expected activation outcome.'
        $record = Read-CaelestiaInstall $legacy
        Assert ($record.version -eq 2) 'Legacy root did not migrate.'
        $runtime = Resolve-CaelestiaRuntimePrefix $legacy
        $expected = if ($injectFailure) { 'legacy-original' } else { 'migrated' }
        Assert ([IO.File]::ReadAllText((Join-Path $runtime 'qs.exe')) -eq $expected) 'Legacy migration/rollback selected wrong bytes.'
        Assert ((Get-ChildItem (Join-Path $legacy 'versions') -Directory).Count -eq 2) 'Legacy copy recursed into versions.'
        # The restart task is built for the incoming payload, whose
        # DesktopTakeover.cs-free supervisor compiles on PowerShell 7; the
        # outgoing 5.1 flat payload was quit on powershell.exe through
        # Invoke-CaelestiaPayloadCommand before the root router was replaced.
        Assert (@($script:taskExecutes | Where-Object { (Split-Path -Leaf $_) -ieq 'pwsh.exe' }).Count -eq 1) `
            'The migration restart task did not schedule the pwsh.exe host.'
    }
    Write-Output 'PASS migration: legacy payload retained without recursion; the outgoing 5.1 shell is quit on its own host and the restart task schedules the incoming host.'

    # Rollback to the retained 5.1 payload quits the running Core shell and
    # schedules the restart task on powershell.exe.
    $rollbackPrefix = Join-Path $root 'legacy-rb-host'
    $null = Install-CaelestiaVersion $rollbackPrefix (New-Payload $rollbackPrefix 'rb-new')
    $newId = (Read-CaelestiaInstall $rollbackPrefix).current
    $legacyVersion = Join-Path $rollbackPrefix 'versions\rb-legacy'
    [IO.Directory]::CreateDirectory($legacyVersion) | Out-Null
    Copy-Item -LiteralPath (Join-Path $root 'legacy-False\Start-Caelestia.ps1') -Destination $legacyVersion -ErrorAction SilentlyContinue
    'using System.Web.Script.Serialization; public static class LegacyTakeover {}' |
        Set-Content -LiteralPath (Join-Path $legacyVersion 'DesktopTakeover.cs') -Encoding UTF8
    [IO.File]::WriteAllText((Join-Path $legacyVersion 'qs.exe'), 'legacy-bytes')
    @{
        product = 'caelestia-windows'; version = 1; prefix = $legacyVersion
        profile = (Join-Path $root 'profile'); installId = 'version-test'
        installRoot = $rollbackPrefix; versionId = 'rb-legacy'
        sourceRevision = 'legacy'; executableSha256 = (Get-FileHash (Join-Path $legacyVersion 'qs.exe')).Hash
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $legacyVersion 'install.json') -Encoding UTF8
    $rollbackRecord = Read-CaelestiaInstall $rollbackPrefix
    $rollbackRecord.previous = 'rb-legacy'
    Write-CaelestiaJsonAtomic (Join-Path $rollbackPrefix 'install.json') $rollbackRecord
    $script:taskExecutes.Clear()
    $script:failStart = $false
    $null = Switch-CaelestiaVersion $rollbackPrefix 'rb-legacy' -Restart
    Assert (@($script:taskExecutes | Where-Object { (Split-Path -Leaf $_) -ieq 'powershell.exe' }).Count -eq 1) `
        'The rollback restart task did not schedule the 5.1 host.'

    # Cross-edition dispatch must preserve the exact bound-parameter set the
    # caller built. A bound switch set to $false, an empty string, embedded
    # quotes and a trailing backslash are all corrupted by naive -File
    # dispatch; the encoded bootstrap rebuilds them verbatim, and a nonzero
    # payload exit propagates its exact code.
    $dispatchRuntime = Join-Path $root 'dispatch-payload'
    [IO.Directory]::CreateDirectory($dispatchRuntime) | Out-Null
    @'
[CmdletBinding()]
param(
    [string]$Prefix, [string]$Command = 'Start', [string]$Text = '',
    [switch]$SkipSchemeRuntime, [switch]$PreparedSchemeRuntime, [switch]$Smoke
)
$bound = $PSBoundParameters
"skip-bound=$($bound.ContainsKey('SkipSchemeRuntime')) skip=$($SkipSchemeRuntime.IsPresent) " +
    "prepared-bound=$($bound.ContainsKey('PreparedSchemeRuntime')) prepared=$($PreparedSchemeRuntime.IsPresent) " +
    "smoke-bound=$($bound.ContainsKey('Smoke')) smoke=$($Smoke.IsPresent) " +
    "text=[$Text] tail=[$($Prefix.Substring($Prefix.Length - 1))] edition=$($PSVersionTable.PSEdition)"
'@ | Set-Content -LiteralPath (Join-Path $dispatchRuntime 'Start-Caelestia.ps1') -Encoding UTF8
    # Force the cross-edition path by pointing the payload host at the other
    # shell for each direction.
    $savedPayloadHost = ${function:Get-CaelestiaPayloadPowerShellPath}
    try {
        # Desktop target: run the fixture on Windows PowerShell 5.1.
        ${function:Get-CaelestiaPayloadPowerShellPath} = { param([string]$r) Get-WindowsPowerShellPath }
        $out = Invoke-CaelestiaPayloadCommand $dispatchRuntime @{
            Command = 'Start'
            SkipSchemeRuntime = [System.Management.Automation.SwitchParameter]::new($false)
            PreparedSchemeRuntime = [System.Management.Automation.SwitchParameter]::new($true)
            Text = 'say "hi"'
        }
        Assert ($out -match 'skip-bound=True skip=False') 'Cross-host dispatch lost a bound -Switch:$false.'
        Assert ($out -match 'prepared-bound=True prepared=True') 'Cross-host dispatch lost a bound switch.'
        Assert ($out -match 'text=\[say "hi"\]') 'Cross-host dispatch corrupted embedded quotes.'
        Assert ($out -match 'edition=Desktop') 'The payload did not run on the Desktop host.'

        $out2 = Invoke-CaelestiaPayloadCommand $dispatchRuntime @{ Command = 'Start'; Text = '' }
        Assert ($out2 -match 'text=\[\]') 'Cross-host dispatch corrupted an empty string.'
        $outIso = Invoke-CaelestiaPayloadCommand $dispatchRuntime @{ Command = 'Start'; Text = '2026-11-20T04:00:00Z' }
        Assert ($outIso -match 'text=\[2026-11-20T04:00:00Z\]') 'Cross-host dispatch coerced an ISO-looking string.'
        $backslashRuntime = Join-Path $root ('dispatch-trail\')
        [IO.Directory]::CreateDirectory($backslashRuntime.TrimEnd('\')) | Out-Null
        Copy-Item -LiteralPath (Join-Path $dispatchRuntime 'Start-Caelestia.ps1') -Destination $backslashRuntime
        $out3 = Invoke-CaelestiaPayloadCommand $backslashRuntime @{ Command = 'Start' }
        Assert ($out3 -match 'tail=\[\\\]') 'Cross-host dispatch corrupted a trailing backslash.'

        'exit 7' | Set-Content -LiteralPath (Join-Path $dispatchRuntime 'Start-Caelestia.ps1') -Encoding UTF8
        $threw = $false
        try { Invoke-CaelestiaPayloadCommand $dispatchRuntime @{ Command = 'Quit' } } catch { $threw = $true }
        Assert ($threw -and $global:CaelestiaLastPayloadExitCode -eq 7) 'Cross-host dispatch did not propagate the exact payload exit code.'

        # Same-host nonzero exit must also fail and record the exact exit code.
        ${function:Get-CaelestiaPayloadPowerShellPath} = { param([string]$r) Get-CaelestiaPowerShellPath }
        'exit 2' | Set-Content -LiteralPath (Join-Path $dispatchRuntime 'Start-Caelestia.ps1') -Encoding UTF8
        $sameThrew = $false
        try { Invoke-CaelestiaPayloadCommand $dispatchRuntime @{ Command = 'Quit' } } catch { $sameThrew = $true }
        Assert ($sameThrew -and $global:CaelestiaLastPayloadExitCode -eq 2) 'Same-host dispatch returned success for a payload that exited 2.'

        # Host discovery failure must reset CaelestiaLastPayloadExitCode first so
        # a prior nonzero exit code is never reused.
        ${function:Get-CaelestiaPayloadPowerShellPath} = { param([string]$r) throw 'synthetic discovery failure' }
        $discThrew = $false
        try { Invoke-CaelestiaPayloadCommand $dispatchRuntime @{ Command = 'Quit' } } catch { $discThrew = $true }
        Assert ($discThrew -and $global:CaelestiaLastPayloadExitCode -eq 0) 'A discovery failure reused a stale CaelestiaLastPayloadExitCode.'
    } finally {
        Set-Item -Path function:Get-CaelestiaPayloadPowerShellPath -Value $savedPayloadHost
    }

    # Actual entry-script subprocess tests in both directions (Core -> Core,
    # Core -> Desktop, Desktop -> Core): verify exact exit codes and ISO-looking
    # string arguments across the real Start-CaelestiaEntry.ps1 executable boundary.
    $entryDispatchRoot = Join-Path $root 'entry-dispatch'
    $entryDispatchV1 = New-Payload $entryDispatchRoot 'ed-ps7'
    $entryDispatchRuntime = Install-CaelestiaVersion $entryDispatchRoot $entryDispatchV1
    $entryScriptPath = Join-Path $entryDispatchRoot 'Start-Caelestia.ps1'
    # 1) Same-host (Core -> Core) nonzero exit 2 via actual entry script.
    "param([string]`$Prefix, [string]`$Command = 'Start', [string]`$TilingIncluded = '')`nexit 2" |
        Set-Content -LiteralPath (Join-Path $entryDispatchRuntime 'Start-Caelestia.ps1') -Encoding UTF8
    & (Get-CaelestiaPowerShellPath) -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $entryScriptPath -Prefix $entryDispatchRoot -Command State *> $null
    Assert ($LASTEXITCODE -eq 2) ("Same-host entry executable returned $LASTEXITCODE instead of 2.")
    # 2) Desktop -> Core: ISO-looking string survives PS 7.5+ ConvertFrom-Json and exact exit 9 propagates.
    $isoCapture = Join-Path $root 'iso-core-capture.txt'
    ("param([string]`$Prefix, [string]`$Command = 'Start', [string]`$TilingIncluded = '')`n" +
        "[IO.File]::WriteAllText('" + $isoCapture.Replace("'", "''") + "', (`$PSVersionTable.PSEdition + '|' + `$TilingIncluded))`n" +
        'exit 9') | Set-Content -LiteralPath (Join-Path $entryDispatchRuntime 'Start-Caelestia.ps1') -Encoding UTF8
    & (Get-WindowsPowerShellPath) -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $entryScriptPath -Prefix $entryDispatchRoot -Command State -TilingIncluded '2026-11-20T04:00:00Z' *> $null
    Assert ($LASTEXITCODE -eq 9) ("Desktop->Core entry executable returned $LASTEXITCODE instead of 9.")
    Assert ((Get-Content -LiteralPath $isoCapture -Raw) -ceq 'Core|2026-11-20T04:00:00Z') 'Desktop->Core dispatch coerced an ISO-looking string.'
    # 3) Core -> Desktop: legacy 5.1 payload exits 7 via actual entry script.
    [IO.File]::WriteAllText((Join-Path $entryDispatchRuntime 'DesktopTakeover.cs'), 'using System.Web.Script.Serialization; // legacy')
    $isoCapture51 = Join-Path $root 'iso-desktop-capture.txt'
    ("param([string]`$Prefix, [string]`$Command = 'Start', [string]`$TilingIncluded = '')`n" +
        "[IO.File]::WriteAllText('" + $isoCapture51.Replace("'", "''") + "', (`$PSVersionTable.PSEdition + '|' + `$TilingIncluded))`n" +
        'exit 7') | Set-Content -LiteralPath (Join-Path $entryDispatchRuntime 'Start-Caelestia.ps1') -Encoding UTF8
    & (Get-CaelestiaPowerShellPath) -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $entryScriptPath -Prefix $entryDispatchRoot -Command State -TilingIncluded '2026-11-20T04:00:00Z' *> $null
    Assert ($LASTEXITCODE -eq 7) ("Core->Desktop entry executable returned $LASTEXITCODE instead of 7.")
    Assert ((Get-Content -LiteralPath $isoCapture51 -Raw) -ceq 'Desktop|2026-11-20T04:00:00Z') 'Core->Desktop dispatch coerced an ISO-looking string.'

    # Nested launcher regression: Caelestia-Launcher.ps1 -> Switch-CaelestiaToWindows.ps1
    # -> Start-Caelestia.ps1 must propagate nonzero exit 2 and never print the
    # restored-desktop success message or exit 0.
    $nestedRoot = Join-Path $root 'nested-launcher-exit'
    $nestedV1 = New-Payload $nestedRoot 'nl-ps7'
    $nestedRuntime = Install-CaelestiaVersion $nestedRoot $nestedV1
    "param([string]`$Prefix, [string]`$Command = 'Start')`nexit 2" |
        Set-Content -LiteralPath (Join-Path $nestedRuntime 'Start-Caelestia.ps1') -Encoding UTF8
    $nestedOutcome = Join-Path $root 'nested-outcome.json'
    $nestedOut = (& (Get-CaelestiaPowerShellPath) -NoProfile -NonInteractive -ExecutionPolicy Bypass `
        -File (Join-Path $nestedRoot 'Caelestia-Launcher.ps1') -Action switch-back -NoDialogs -OutcomeFile $nestedOutcome 2>&1 | Out-String)
    $nestedExit = $LASTEXITCODE
    Assert ($nestedExit -ne 0) ("Nested launcher reported exit 0 for a Quit that exited 2.")
    Assert ($nestedOut -notmatch 'taskbar and desktop are back') 'Switch-CaelestiaToWindows printed success after a nonzero Quit exit.'
    Assert ((Get-Content -LiteralPath $nestedOutcome -Raw | ConvertFrom-Json).exitCode -ne 0) 'Nested launcher outcome recorded exitCode 0.'
    # Direct Caelestia-Launcher -Action start must preserve exact child exit 2.
    $nestedStartOutcome = Join-Path $root 'nested-start-outcome.json'
    & (Get-CaelestiaPowerShellPath) -NoProfile -NonInteractive -ExecutionPolicy Bypass `
        -File (Join-Path $nestedRoot 'Caelestia-Launcher.ps1') -Action start -NoDialogs -OutcomeFile $nestedStartOutcome *> $null
    Assert ($LASTEXITCODE -eq 2) ("Nested launcher start returned $LASTEXITCODE instead of 2.")
    Assert ((Get-Content -LiteralPath $nestedStartOutcome -Raw | ConvertFrom-Json).exitCode -eq 2) 'Nested launcher start outcome did not record exit 2.'
    Write-Output 'PASS cross-host dispatch: bound switches, empty strings, quotes, backslashes and exit codes survive edition crossing.'

    # A rollback Run-value that cannot fit the 260-character limit must be
    # refused before the shell is stopped or launched (even on a stopped
    # installation), and a Run-only installation (no shortcuts or Apps &
    # features entry) must still have its Run command refreshed when the
    # selected version changes. Pin the host path so the test never skips or
    # depends on the machine's active pwsh install path length.
    $savedShortPath3 = ${function:Get-CaelestiaShortPath}
    $savedPwsh3 = ${function:Get-CaelestiaPowerShellPath}
    ${function:Get-CaelestiaShortPath} = { param([string]$Path) return '' }
    try {
        $rbPad = [Math]::Max(4, 80 - $shortRoot.Length - 4)
        $rbPreflightPrefix = Join-Path $shortRoot ('rp-' + ('x' * $rbPad))
        [IO.Directory]::CreateDirectory($rbPreflightPrefix) | Out-Null
        ${function:Get-CaelestiaPowerShellPath} = { param([version]$MinimumVersion = [version]'7.4.0') return $pinnedMsiHost }
        $null = Install-CaelestiaVersion $rbPreflightPrefix (New-Payload $rbPreflightPrefix 'rp-a')
        $rpA = (Read-CaelestiaInstall $rbPreflightPrefix).current
        $null = Install-CaelestiaVersion $rbPreflightPrefix (New-Payload $rbPreflightPrefix 'rp-b')
        $rpIntegration = Get-CaelestiaIntegration $rbPreflightPrefix
        New-CaelestiaRegistryKey (Get-CaelestiaAutostartKey)
        New-ItemProperty -Path (Get-CaelestiaAutostartKey) -Name $rpIntegration.RunName -PropertyType String `
            -Value 'existing owned value' -Force | Out-Null
        # Pin the target host to the long Store-alias length so the rollback
        # Run command deterministically exceeds 260 characters. Record Quit and
        # Start calls: a refused rollback on a stopped install must invoke
        # neither Quit nor launch.
        ${function:Get-CaelestiaPowerShellPath} = { param([version]$MinimumVersion = [version]'7.4.0') return $pinnedStoreHost }
        $rbQuitMarker = Join-Path $root 'rb-preflight-quit.txt'
        $rpBRuntime = Resolve-CaelestiaRuntimePrefix $rbPreflightPrefix
        ("param([string]`$Prefix, [string]`$Command = 'Start')`n" +
            "[IO.File]::WriteAllText('" + $rbQuitMarker.Replace("'", "''") + "', `$Command)") |
            Set-Content -LiteralPath (Join-Path $rpBRuntime 'Start-Caelestia.ps1') -Encoding UTF8
        $script:taskExecutes.Clear()
        $failed = $false
        $failureText = ''
        try { Switch-CaelestiaVersion $rbPreflightPrefix $rpA -Restart } catch { $failed = $true; $failureText = $_.Exception.Message }
        Assert ($failed -and $failureText -match '260') 'A rollback that cannot fit its Run value was not refused at the limit.'
        Assert ((Read-CaelestiaInstall $rbPreflightPrefix).current -ne $rpA) 'A refused rollback still changed the selected version.'
        Assert ($script:taskExecutes.Count -eq 0) 'A refused rollback still scheduled or launched a task.'
        Assert (-not (Test-Path -LiteralPath $rbQuitMarker)) 'A refused rollback still invoked Quit.'
        $keptRun = Get-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $rpIntegration.RunName -ErrorAction SilentlyContinue
        Assert ($null -ne $keptRun -and [string]$keptRun.($rpIntegration.RunName) -eq 'existing owned value') 'A refused rollback changed the existing Run value.'

        # Same over-limit rollback WITHOUT -Restart must also refuse before any
        # host stop, selector write, or Quit.
        $script:taskExecutes.Clear()
        $stoppedFailed = $false
        $stoppedFailureText = ''
        try { Switch-CaelestiaVersion $rbPreflightPrefix $rpA } catch { $stoppedFailed = $true; $stoppedFailureText = $_.Exception.Message }
        Assert ($stoppedFailed -and $stoppedFailureText -match '260') 'A stopped rollback that cannot fit its Run value was not refused at the limit.'
        Assert ((Read-CaelestiaInstall $rbPreflightPrefix).current -ne $rpA) 'A refused stopped rollback changed the selected version.'
        Assert ($script:taskExecutes.Count -eq 0) 'A refused stopped rollback scheduled or launched a task.'
        Assert (-not (Test-Path -LiteralPath $rbQuitMarker)) 'A refused stopped rollback invoked Quit.'
        $keptRun2 = Get-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $rpIntegration.RunName -ErrorAction SilentlyContinue
        Assert ($null -ne $keptRun2 -and [string]$keptRun2.($rpIntegration.RunName) -eq 'existing owned value') 'A refused stopped rollback changed the existing Run value.'
        Remove-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $rpIntegration.RunName -ErrorAction SilentlyContinue
        Write-Output 'PASS rollback Run preflight: an over-limit command is refused before Quit or launch.'

        # Run-only refresh: the same install without any shortcuts or Apps &
        # features entry still gets its Run command rewritten on switch.
        ${function:Get-CaelestiaPowerShellPath} = { param([version]$MinimumVersion = [version]'7.4.0') return $pinnedMsiHost }
        $runOnlyPrefix = Join-Path $shortRoot 'runonly'
        $null = Install-CaelestiaVersion $runOnlyPrefix (New-Payload $runOnlyPrefix 'ro-a')
        $roA = (Read-CaelestiaInstall $runOnlyPrefix).current
        $null = Install-CaelestiaVersion $runOnlyPrefix (New-Payload $runOnlyPrefix 'ro-b')
        $roIntegration = Get-CaelestiaIntegration $runOnlyPrefix
        New-ItemProperty -Path (Get-CaelestiaAutostartKey) -Name $roIntegration.RunName -PropertyType String `
            -Value 'stale run command' -Force | Out-Null
        Switch-CaelestiaVersion $runOnlyPrefix $roA
        $refreshed = Get-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $roIntegration.RunName -ErrorAction SilentlyContinue
        Assert ($null -ne $refreshed -and [string]$refreshed.($roIntegration.RunName) -ne 'stale run command') `
            'A Run-only install did not refresh its Run command on version switch.'
        Assert ([string]$refreshed.($roIntegration.RunName) -match 'conhost\.exe') 'A Run-only refresh did not write the launch command.'
        Remove-ItemProperty -LiteralPath (Get-CaelestiaAutostartKey) -Name $roIntegration.RunName -ErrorAction SilentlyContinue
        Write-Output 'PASS Run-only refresh: a version switch updates the Run command even without other integration entries.'
    } finally {
        Set-Item -Path function:Get-CaelestiaShortPath -Value $savedShortPath3
        Set-Item -Path function:Get-CaelestiaPowerShellPath -Value $savedPwsh3
    }

    # Scheme dependencies are optional and are prepared before the activation
    }
    if (Test-VersionedInstallSection 'scheme-basic') {
    # handoff. Activation must never run the provisioner inside its 20 s
    # readiness budget, and a failed provisioning record must still start the
    # shell on its fixed palette instead of rolling the update back.
    $schemePrefix = Join-Path $root 'scheme-app'
    $schemeProfile = Join-Path $root 'scheme-profile'
    [IO.Directory]::CreateDirectory($schemeProfile) | Out-Null
    Write-CaelestiaProfileOwner $schemeProfile $schemePrefix 'scheme-test' $true
    $script:runLauncher = $true
    try {
        $null = Install-CaelestiaVersion $schemePrefix (New-LauncherPayload $schemePrefix $schemeProfile 'A' 'slow')
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $bRuntime = Install-CaelestiaVersion $schemePrefix (New-LauncherPayload $schemePrefix $schemeProfile 'B' 'slow') -Restart
        $elapsed = $clock.Elapsed.TotalSeconds
        $record = Read-CaelestiaInstall $schemePrefix
        Assert ($record.current -eq (Split-Path -Leaf $bRuntime)) 'A cold slow provisioner rolled back the activation.'
        Assert ($elapsed -lt 15) "Activation waited $([Math]::Round($elapsed, 1)) s for the provisioner."
        Assert (Test-Path -LiteralPath (Join-Path $bRuntime 'shell-started.txt') -PathType Leaf) 'The shell did not start on the fixed palette.'
        $specs = @(Get-ChildItem -LiteralPath (Join-Path $schemeProfile 'runtime') -Filter launch.json -Recurse |
            ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json } |
            Where-Object { Test-CaelestiaSamePath $_.Executable (Join-Path $bRuntime 'qs.exe') })
        Assert ($specs.Count -eq 1) 'Activation did not generate exactly one launch spec for the new payload.'
        Assert (Test-CaelestiaSamePath $specs[0].WorkingDirectory $env:USERPROFILE) 'The generated launch spec does not use USERPROFILE as cwd.'
        Assert (-not $specs[0].WorkingDirectory.StartsWith((Join-Path $schemePrefix 'versions') + '\', [StringComparison]::OrdinalIgnoreCase)) 'The launch spec pins a version directory.'
        Assert (Test-CaelestiaSamePath (Get-Content -LiteralPath (Join-Path $bRuntime 'shell-cwd.txt') -Raw) $env:USERPROFILE) 'The shell did not actually inherit USERPROFILE as cwd.'
        Write-Output 'PASS launch cwd: generated launch.json, watchdog and shell use USERPROFILE outside the version tree.'
        Assert (-not (Test-Path -LiteralPath (Join-Path $bRuntime 'scheme-provision-called.txt'))) 'Activation ran the slow provisioner.'
        $applied = Get-Content -LiteralPath (Join-Path $bRuntime 'shell-scheme.txt') -Raw
        Assert (-not $applied.Trim()) 'A cold profile passed scheme runtime paths to the shell.'
        $log = Get-Content -LiteralPath (Join-Path $schemeProfile 'logs\scheme-runtime.log') -Raw
        Assert ($log -match 'event=scheme-runtime' -and $log -match 'action=fixed-palette') 'The fixed-palette fallback was not reported.'
        $exposed = $log -match [regex]::Escape($schemeProfile)
        if ($env:USERNAME) { $exposed = $exposed -or ($log -match [regex]::Escape($env:USERNAME)) }
        Assert (-not $exposed) 'The activation log exposed a user path.'
        Write-Output 'PASS scheme activation: cold slow provisioning stays out of the readiness budget.'

        $schemeRoot = Join-Path $schemeProfile 'scheme'
        New-Item -ItemType Directory -Force -Path $schemeRoot | Out-Null
        @{
            available = $false; revision = 'test'; message = 'injected provisioning failure'
            attemptedAt = (Get-Date).ToString('o')
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $schemeRoot 'runtime.json') -Encoding UTF8
        $cRuntime = Install-CaelestiaVersion $schemePrefix (New-LauncherPayload $schemePrefix $schemeProfile 'C' 'fail') -Restart
        Assert ((Read-CaelestiaInstall $schemePrefix).current -eq (Split-Path -Leaf $cRuntime)) 'A provisioning failure rolled back the activation.'
        Assert (Test-Path -LiteralPath (Join-Path $cRuntime 'shell-started.txt') -PathType Leaf) 'A provisioning failure stopped the shell.'
        Assert (-not (Test-Path -LiteralPath (Join-Path $cRuntime 'scheme-provision-called.txt'))) 'A failed record retried provisioning during activation.'
        Assert (-not (Get-Content -LiteralPath (Join-Path $cRuntime 'shell-scheme.txt') -Raw).Trim()) 'A failed record passed scheme runtime paths to the shell.'
        Write-Output 'PASS scheme failure: a failed record keeps the shell running on the fixed palette.'

        $generation = '0123456789abcdef0123456789abcdef01234567'
        $generationRoot = Join-Path $schemeRoot "runtimes\$generation"
        $python = Join-Path $generationRoot 'venv\Scripts\python.exe'
        $helper = Join-Path $generationRoot 'win_scheme.py'
        $null = New-TestGeneration (Join-Path $schemeRoot 'runtimes') $generation 'test' (Get-CaelestiaSchemeIdentity $cRuntime 'test').Id $null
        $null = Publish-CaelestiaSchemeRuntime $schemeProfile 'test' $generationRoot
        $dRuntime = Install-CaelestiaVersion $schemePrefix (New-LauncherPayload $schemePrefix $schemeProfile 'D' 'fail') -Restart
        Assert ((Read-CaelestiaInstall $schemePrefix).current -eq (Split-Path -Leaf $dRuntime)) 'A prepared runtime rolled back the activation.'
        $applied = Get-Content -LiteralPath (Join-Path $dRuntime 'shell-scheme.txt') -Raw
        Assert ($applied -match [regex]::Escape($python) -and $applied -match [regex]::Escape($helper)) 'A prepared runtime was not passed to the shell.'
        Assert (-not (Test-Path -LiteralPath (Join-Path $dRuntime 'scheme-provision-called.txt'))) 'A prepared runtime was provisioned again.'
        Write-Output 'PASS scheme ready: a prepared runtime reaches the shell without provisioning.'

        # Activation must never start Python. With no scheme runtime the old
        # code ran py.exe to find an interpreter for the Wallpaper Engine
        # bridge; a stalled launcher then consumed the readiness budget.
        # The interpreter is now recorded while preparing and only read back.
        $stallDirectory = Split-Path -Parent (Get-FakePythonFixture)
        $stallLog = Join-Path $root 'launcher-stall.log'
        $savedPath = $env:PATH
        try {
            $env:PATH = "$stallDirectory;$savedPath"
            $env:CAELESTIA_TEST_PROVISION_LOG = $stallLog
            $env:CAELESTIA_TEST_PY_LAUNCHER_SECONDS = '25'
            Remove-Item -LiteralPath (Join-Path $schemeRoot 'runtime.json') -Force
            Remove-Item -LiteralPath (Join-Path $schemeRoot 'runtimes') -Recurse -Force
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $eRuntime = Install-CaelestiaVersion $schemePrefix (New-LauncherPayload $schemePrefix $schemeProfile 'E' 'fail') -Restart
            $elapsedE = $clock.Elapsed.TotalSeconds
            Assert ((Read-CaelestiaInstall $schemePrefix).current -eq (Split-Path -Leaf $eRuntime)) 'A stalled interpreter launcher rolled back the activation.'
            Assert ($elapsedE -lt 15) "Activation waited $([Math]::Round($elapsedE, 1)) s on a Python launcher."
            Assert (-not ((Test-Path -LiteralPath $stallLog) -and (Get-Content -LiteralPath $stallLog -Raw) -match 'py-launcher')) 'Activation started the Python launcher.'
            Assert (-not ([IO.File]::ReadAllText((Join-Path $eRuntime 'shell-scheme.txt')) -split "`n")[2].Trim()) 'Activation invented a Wallpaper Engine interpreter.'
            # A recorded interpreter reaches the bridge without being discovered.
            $recorded = Get-FakePythonFixture
            Set-CaelestiaSchemeInterpreter $schemeProfile $recorded
            $fRuntime = Install-CaelestiaVersion $schemePrefix (New-LauncherPayload $schemePrefix $schemeProfile 'F' 'fail') -Restart
            Assert (-not ((Test-Path -LiteralPath $stallLog) -and (Get-Content -LiteralPath $stallLog -Raw) -match 'py-launcher')) 'Activation started the Python launcher with a recorded interpreter.'
            Assert ((([IO.File]::ReadAllText((Join-Path $fRuntime 'shell-scheme.txt')) -split "`n")[2]).Trim() -eq $recorded) 'The recorded interpreter did not reach the Wallpaper Engine bridge.'
            Assert (-not (Test-Path -LiteralPath (Join-Path $fRuntime 'scheme-provision-called.txt'))) 'Activation provisioned again.'
        } finally {
            $env:PATH = $savedPath
            $env:CAELESTIA_TEST_PROVISION_LOG = $null
            $env:CAELESTIA_TEST_PY_LAUNCHER_SECONDS = $null
        }
        Write-Output 'PASS activation: no Python is started; the Wallpaper Engine interpreter is read from the prepared record.'
    } finally {
        $script:runLauncher = $false
    }

    }
    if (Test-VersionedInstallSection 'scheme-ordering') {
    # A retained pre-versioning payload has no -PreparedSchemeRuntime parameter.
    # Its launcher is an advanced function, so an unknown switch fails binding
    # instead of being swallowed through $args. Activation must also disable its
    # provisioner so pip cannot run inside the readiness budget.
    $legacyRouterPrefix = Join-Path $root 'legacy-router'
    $legacyRouterVersion = Join-Path $legacyRouterPrefix 'versions\v1'
    [IO.Directory]::CreateDirectory($legacyRouterVersion) | Out-Null
    @'
[CmdletBinding()]
param([string]$Prefix, [string]$Command = 'Start', [switch]$SkipSchemeRuntime)
"legacy-router-ok:$Command skip=$($SkipSchemeRuntime.IsPresent)"
'@ | Set-Content -LiteralPath (Join-Path $legacyRouterVersion 'Start-Caelestia.ps1') -Encoding UTF8
    @{
        product = 'caelestia-windows'; version = 1; prefix = $legacyRouterVersion
        profile = (Join-Path $root 'legacy-router-profile'); installId = 'legacy-router'
        installRoot = $legacyRouterPrefix; versionId = 'v1'
        sourceRevision = 'legacy'; executableSha256 = 'legacy'
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $legacyRouterVersion 'install.json') -Encoding UTF8
    @{
        product = 'caelestia-windows'; version = 2; prefix = $legacyRouterPrefix
        profile = (Join-Path $root 'legacy-router-profile'); installId = 'legacy-router'
        current = 'v1'; previous = ''
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $legacyRouterPrefix 'install.json') -Encoding UTF8
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Start-CaelestiaEntry.ps1') -Destination (Join-Path $legacyRouterPrefix 'Start-Caelestia.ps1')
    foreach ($name in @('Caelestia-InstallCommon.ps1', 'Caelestia-Versions.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $legacyRouterPrefix
    }
    $legacyOutput = & (Join-Path $legacyRouterPrefix 'Start-Caelestia.ps1') -Prefix $legacyRouterPrefix -Command Start -PreparedSchemeRuntime
    Assert ($legacyOutput -match 'legacy-router-ok:Start skip=True') 'The router did not disable provisioning on a legacy activation.'
    Write-Output 'PASS router: a legacy payload starts with provisioning disabled and no prepared switch.'

    # Update and rollback pick and verify the target's generation BEFORE the
    # running shell is stopped, so a slow probe is not an outage, and the
    # verified generation is repointed without a second probe.
    $vqPrefix = Join-Path $root 'vq'
    $vqProfile = Join-Path $root 'vqp'
    [IO.Directory]::CreateDirectory($vqProfile) | Out-Null
    Write-CaelestiaProfileOwner $vqProfile $vqPrefix 'vq-test' $true
    $vqLog = Join-Path $root 'vq.log'
    $script:runLauncher = $true
    $env:CAELESTIA_TEST_PROVISION_LOG = $vqLog
    try {
        $null = Install-CaelestiaVersion $vqPrefix (New-LauncherPayload $vqPrefix $vqProfile 'A' 'fail' -LegacyStart)
        $vqTarget = New-LauncherPayload $vqPrefix $vqProfile 'B' 'fail'
        $null = New-TestGeneration (Join-Path $vqProfile 'scheme\runtimes') ('3' * 40) 'test' (Get-CaelestiaSchemeIdentity $vqTarget 'test').Id
        $null = Install-CaelestiaVersion $vqPrefix $vqTarget -Restart
        $bId = (Read-CaelestiaInstall $vqPrefix).current
        $events = @(Get-Content -LiteralPath $vqLog | ForEach-Object { ($_ -split ',')[2] })
        Assert ($events -contains 'quit' -and $events -contains 'check') 'The update did not probe the generation and stop the old shell.'
        Assert ([array]::IndexOf($events, 'check') -lt [array]::IndexOf($events, 'quit')) 'Update stopped the old shell before verifying the generation.'
        Assert (@($events | Where-Object { $_ -eq 'check' }).Count -eq 1) 'Update probed the generation again after stopping the old shell.'
        Assert ((Read-Pointer $vqProfile).generation -eq ('3' * 40) -and (Read-Pointer $vqProfile).available -eq $true) 'Update did not publish the verified generation.'
        # Roll back to it from a launcher that records its quit.
        $null = Install-CaelestiaVersion $vqPrefix (New-LauncherPayload $vqPrefix $vqProfile 'C' 'fail' -LegacyStart)
        Remove-Item -LiteralPath $vqLog -Force
        $null = Switch-CaelestiaVersion $vqPrefix $bId -Restart
        $events = @(Get-Content -LiteralPath $vqLog | ForEach-Object { ($_ -split ',')[2] })
        Assert ($events -contains 'quit' -and [array]::IndexOf($events, 'check') -ge 0 -and [array]::IndexOf($events, 'check') -lt [array]::IndexOf($events, 'quit')) 'Rollback stopped the running shell before verifying the generation.'
        Assert (@($events | Where-Object { $_ -eq 'check' }).Count -eq 1) 'Rollback probed the generation again after stopping the shell.'
        Write-Output 'PASS verify-first: update and rollback verify the generation before the running shell is stopped.'
    } finally {
        $script:runLauncher = $false
        $env:CAELESTIA_TEST_PROVISION_LOG = $null
    }

    # A pre-selection that found nothing usable is final: the shell is stopped
    # once and relaunched on the fixed palette. Two generations hang their
    # probe; nothing may be probed again after the stop, for update or rollback.
    $fvPrefix = Join-Path $root 'fv'
    $fvProfile = Join-Path $root 'fvp'
    [IO.Directory]::CreateDirectory($fvProfile) | Out-Null
    Write-CaelestiaProfileOwner $fvProfile $fvPrefix 'fv-test' $true
    $fvLog = Join-Path $root 'fv.log'
    $script:CaelestiaSchemeProbeBudgetSeconds = 5
    $script:CaelestiaSchemeProbeSliceSeconds = 2
    $script:runLauncher = $true
    $env:CAELESTIA_TEST_PROVISION_LOG = $fvLog
    try {
        $null = Install-CaelestiaVersion $fvPrefix (New-LauncherPayload $fvPrefix $fvProfile 'A' 'fail' -LegacyStart)
        $fvTarget = New-LauncherPayload $fvPrefix $fvProfile 'B' 'fail'
        $fvIdentity = (Get-CaelestiaSchemeIdentity $fvTarget 'test').Id
        $fvNow = [DateTime]::UtcNow
        foreach ($spec in @(@('1', -1), @('2', -2))) {
            $hungRoot = New-TestGeneration (Join-Path $fvProfile 'scheme\runtimes') ($spec[0] * 40) 'test' $fvIdentity $fvNow.AddMinutes($spec[1])
            'hang' | Set-Content -LiteralPath (Join-Path $hungRoot 'venv\Scripts\hang.txt')
        }
        $null = Install-CaelestiaVersion $fvPrefix $fvTarget -Restart
        $fvB = Resolve-CaelestiaRuntimePrefix $fvPrefix
        Assert-NoPostQuitProbe $fvLog 'Update'
        Assert ((Read-Pointer $fvProfile).available -eq $false) 'Update left a rejected generation published.'
        Assert (-not ([IO.File]::ReadAllText((Join-Path $fvB 'shell-scheme.txt')) -split "`n")[0].Trim()) 'Update launched with a scheme runtime that was never verified.'
        Assert (Test-Path -LiteralPath (Join-Path $fvB 'shell-started.txt')) 'Update did not start the shell on the fixed palette.'
        $bId = (Read-CaelestiaInstall $fvPrefix).current
        $null = Install-CaelestiaVersion $fvPrefix (New-LauncherPayload $fvPrefix $fvProfile 'C' 'fail' -LegacyStart)
        Remove-Item -LiteralPath $fvLog -Force
        $null = Switch-CaelestiaVersion $fvPrefix $bId -Restart
        Assert-NoPostQuitProbe $fvLog 'Rollback'
        Assert ((Read-Pointer $fvProfile).available -eq $false) 'Rollback left a rejected generation published.'
        Write-Output 'PASS pre-selection is final: update and rollback never probe after the shell has stopped and start on the fixed palette.'
    } finally {
        $script:CaelestiaSchemeProbeBudgetSeconds = 15
        $script:CaelestiaSchemeProbeSliceSeconds = 8
        $script:runLauncher = $false
        $env:CAELESTIA_TEST_PROVISION_LOG = $null
    }

    }
    if (Test-VersionedInstallSection 'scheme-recovery') {
    # Failure recovery runs after the shell has stopped, so it must never probe:
    # the fallback's decision is taken before the quit, with the target's. Each
    # scenario has hung generations for the target and a healthy one for the
    # version being restored.
    $script:failSelectorWrite = $false
    $script:originalJsonWriter = ${function:Write-CaelestiaJsonAtomic}
    function Write-CaelestiaJsonAtomic([string]$Path, $Value) {
        if ($script:failSelectorWrite -and $Path -like '*\install.json') {
            $script:failSelectorWrite = $false
            throw 'Injected selector write failure.'
        }
        & $script:originalJsonWriter $Path $Value
    }
    $script:recoveryCount = 0
    function Invoke-RecoveryScenario([string]$Kind) {
        $script:recoveryCount++
        $n = $script:recoveryCount
        $rcPrefix = Join-Path $root "rc$n"
        $rcProfile = Join-Path $root "rcp$n"
        $rcLog = Join-Path $root "rc$n.log"
        [IO.Directory]::CreateDirectory($rcProfile) | Out-Null
        Write-CaelestiaProfileOwner $rcProfile $rcPrefix "rc-test-$n" $true
        $script:CaelestiaSchemeProbeBudgetSeconds = 5
        $script:CaelestiaSchemeProbeSliceSeconds = 2
        $script:runLauncher = $true
        try {
            $target = New-LauncherPayload $rcPrefix $rcProfile 'T' 'fail'
            $restore = New-LauncherPayload $rcPrefix $rcProfile 'R' 'fail' -LegacyStart
            'restore helper' | Set-Content -LiteralPath (Join-Path $restore 'scheme\win_scheme.py') -Encoding UTF8
            $targetId = (Get-CaelestiaSchemeIdentity $target 'test').Id
            $restoreId = (Get-CaelestiaSchemeIdentity $restore 'test').Id
            $targetVersion = ''
            if ($Kind -ne 'update') {
                $null = Install-CaelestiaVersion $rcPrefix $target
                $targetVersion = (Read-CaelestiaInstall $rcPrefix).current
            }
            $null = Install-CaelestiaVersion $rcPrefix $restore
            $restoreVersion = (Read-CaelestiaInstall $rcPrefix).current
            $runtimes = Join-Path $rcProfile 'scheme\runtimes'
            $now = [DateTime]::UtcNow
            $null = New-TestGeneration $runtimes ('4' * 40) 'test' $restoreId $now.AddMinutes(-10)
            foreach ($spec in @(@('1', -1), @('2', -2))) {
                $hungRoot = New-TestGeneration $runtimes ($spec[0] * 40) 'test' $targetId $now.AddMinutes($spec[1])
                'hang' | Set-Content -LiteralPath (Join-Path $hungRoot 'venv\Scripts\hang.txt')
            }
            Remove-Item -LiteralPath $rcLog -Force -ErrorAction SilentlyContinue
            $env:CAELESTIA_TEST_PROVISION_LOG = $rcLog
            $failed = $false
            try {
                switch ($Kind) {
                    'update' { $script:failStart = $true; $null = Install-CaelestiaVersion $rcPrefix $target -Restart }
                    'rollback' { $script:failStart = $true; $null = Switch-CaelestiaVersion $rcPrefix $targetVersion -Restart }
                    'selector' { $script:failSelectorWrite = $true; $null = Switch-CaelestiaVersion $rcPrefix $targetVersion -Restart }
                }
            } catch {
                $failed = $true
            }
            Assert ($failed -and -not $script:failStart -and -not $script:failSelectorWrite) "The $Kind scenario did not fail as injected."
            Assert-NoPostQuitProbe $rcLog "Recovery after a failed $Kind" -LastLaunch
            Assert ((Read-CaelestiaInstall $rcPrefix).current -eq $restoreVersion) "Recovery after a failed $Kind did not select the previous version."
            $pointer = Read-Pointer $rcProfile
            Assert ($pointer.available -eq $true -and $pointer.generation -eq ('4' * 40)) "Recovery after a failed $Kind did not publish the restored version's generation."
        } finally {
            $script:CaelestiaSchemeProbeBudgetSeconds = 15
            $script:CaelestiaSchemeProbeSliceSeconds = 8
            $script:runLauncher = $false
            $script:failStart = $false
            $script:failSelectorWrite = $false
            $env:CAELESTIA_TEST_PROVISION_LOG = $null
        }
    }
    Invoke-RecoveryScenario 'update'
    Invoke-RecoveryScenario 'rollback'
    Invoke-RecoveryScenario 'selector'
    Write-Output 'PASS recovery: failed update activation, failed rollback activation and a selector-write failure restore the previous version without probing after the stop.'

    # The retained fallback can itself be gone. The activation catch must not
    # leave the selector claiming the failed replacement, must not launch a
    # payload it cannot trust, and must reselect a retained payload that exists
    # so a later start can use it.
    $svPrefix = Join-Path $root 'sv'
    $null = Install-CaelestiaVersion $svPrefix (New-Payload $svPrefix 'sv-a')
    $svA = (Read-CaelestiaInstall $svPrefix).current
    $null = Install-CaelestiaVersion $svPrefix (New-Payload $svPrefix 'sv-b')
    $svB = (Read-CaelestiaInstall $svPrefix).current
    # The fallback payload is lost exactly when the failed activation needs it,
    # as an interrupted prune could leave it.
    $script:breakFallbackPayload = Join-Path $svPrefix "versions\$svB"
    $script:started = 0
    $script:failStart = $true
    $failed = $false
    try { $null = Install-CaelestiaVersion $svPrefix (New-Payload $svPrefix 'sv-c') -Restart }
    catch { $failed = $true }
    finally {
        $script:failStart = $false
        $script:breakFallbackPayload = $null
    }
    Assert $failed 'The missing-fallback scenario did not fail as injected.'
    Assert ($script:started -eq 1) 'Activation with no usable fallback launched a payload a later start could not trust.'
    $reselect = Read-CaelestiaInstall $svPrefix
    Assert ($reselect.current -eq $svA) 'Activation did not reselect a retained payload that exists.'
    Assert (-not $reselect.previous) 'A missing previous payload stayed in the selector.'
    Assert ((Resolve-CaelestiaRuntimePrefix $svPrefix) -eq (Join-Path $svPrefix "versions\$svA")) 'A later start would not select the existing payload.'
    Write-Output 'PASS reselect: a missing fallback payload is replaced by an existing one without launching.'

    # Update while another process holds the scheme lock: nothing can be probed
    # or published, the shell still restarts (on the fixed palette) without
    # waiting, and nothing is probed after the stop.
    New-CaelestiaTestExecutable (Join-Path $root 'scheme-lock-holder.exe') @'
using System;
using System.IO;
using System.Threading;
public static class SchemeLockHolderFixture {
    public static int Main(string[] args) {
        Mutex mutex;
        try { mutex = new Mutex(false, "Global\\" + args[0]); }
        catch (UnauthorizedAccessException) { mutex = new Mutex(false, "Local\\" + args[0]); }
        if (!mutex.WaitOne(0)) return 2;
        File.WriteAllText("held.txt", "held");
        var deadline = DateTime.UtcNow.AddSeconds(90);
        while (DateTime.UtcNow < deadline && !File.Exists("stop.txt")) Thread.Sleep(25);
        mutex.ReleaseMutex();
        return 0;
    }
}
'@
    $lcPrefix = Join-Path $root 'lc'
    $lcProfile = Join-Path $root 'lcp'
    $lcLog = Join-Path $root 'lc.log'
    [IO.Directory]::CreateDirectory($lcProfile) | Out-Null
    Write-CaelestiaProfileOwner $lcProfile $lcPrefix 'lc-test' $true
    $script:runLauncher = $true
    $holderDirectory = Join-Path $root 'lock-holder'
    [IO.Directory]::CreateDirectory($holderDirectory) | Out-Null
    $holder = $null
    try {
        $lcTarget = New-LauncherPayload $lcPrefix $lcProfile 'T' 'fail'
        $null = Install-CaelestiaVersion $lcPrefix (New-LauncherPayload $lcPrefix $lcProfile 'R' 'fail' -LegacyStart)
        $null = New-TestGeneration (Join-Path $lcProfile 'scheme\runtimes') ('5' * 40) 'test' (Get-CaelestiaSchemeIdentity $lcTarget 'test').Id
        $lockName = 'CaelestiaScheme-' + (Get-CaelestiaInstallLockKey (Get-CaelestiaCanonicalPath $lcProfile))
        $holder = Start-Process -FilePath (Join-Path $root 'scheme-lock-holder.exe') -ArgumentList $lockName -WorkingDirectory $holderDirectory -PassThru -WindowStyle Hidden
        $deadline = [DateTime]::UtcNow.AddSeconds(15)
        while (-not (Test-Path -LiteralPath (Join-Path $holderDirectory 'held.txt')) -and [DateTime]::UtcNow -lt $deadline -and -not $holder.HasExited) { Start-Sleep -Milliseconds 25 }
        Assert (Test-Path -LiteralPath (Join-Path $holderDirectory 'held.txt')) 'The scheme lock holder did not start.'
        $env:CAELESTIA_TEST_PROVISION_LOG = $lcLog
        $lockClock = [Diagnostics.Stopwatch]::StartNew()
        $null = Install-CaelestiaVersion $lcPrefix $lcTarget -Restart
        $lockElapsed = $lockClock.Elapsed.TotalSeconds
        Assert ($lockElapsed -lt 15) "An update waited $([Math]::Round($lockElapsed, 1)) s on a busy scheme lock."
        Assert-NoPostQuitProbe $lcLog 'Update under lock contention' -NoProbesExpected
        $lcRuntime = Resolve-CaelestiaRuntimePrefix $lcPrefix
        Assert (Test-Path -LiteralPath (Join-Path $lcRuntime 'shell-started.txt')) 'The update did not start the shell while the scheme lock was busy.'
        Assert (-not ([IO.File]::ReadAllText((Join-Path $lcRuntime 'shell-scheme.txt')) -split "`n")[0].Trim()) 'A scheme runtime reached the shell although the lock was busy.'
        Assert (-not (Test-Path -LiteralPath (Join-Path $lcProfile 'scheme\runtime.json'))) 'A busy lock still allowed runtime.json to be written.'
        # Recovery: once the lock is free, the next repoint finds the generation.
        [IO.File]::WriteAllText((Join-Path $holderDirectory 'stop.txt'), '')
        Assert ($holder.WaitForExit(10000)) 'The scheme lock holder did not exit.'
        $later = Update-SchemeRuntimeForRevision $lcProfile 'test' $lcRuntime
        Assert ($later -and $later.generation -eq ('5' * 40)) 'The generation was not usable after the lock was released.'
        Write-Output 'PASS lock contention: an update under a busy scheme lock probes nothing, starts on the fixed palette and recovers on the next repoint.'
    } finally {
        $script:runLauncher = $false
        $env:CAELESTIA_TEST_PROVISION_LOG = $null
        if ($holder -and -not $holder.HasExited) {
            [IO.File]::WriteAllText((Join-Path $holderDirectory 'stop.txt'), '')
            if (-not $holder.WaitForExit(5000)) { $holder.Kill(); $holder.WaitForExit() }
        }
    }

    # Rolling back to a legacy payload with a 22 s fake provisioner must not
    # spend the readiness budget or roll forward again.
    $legacyPrefix = Join-Path $root 'legacy-rollback'
    $legacyProfile = Join-Path $root 'legacy-rollback-profile'
    [IO.Directory]::CreateDirectory($legacyProfile) | Out-Null
    Write-CaelestiaProfileOwner $legacyProfile $legacyPrefix 'legacy-rollback' $true
    $script:runLauncher = $true
    try {
        $null = Install-CaelestiaVersion $legacyPrefix (New-LauncherPayload $legacyPrefix $legacyProfile 'A' 'slow' -LegacyStart)
        $legacyRecordA = Read-CaelestiaInstall $legacyPrefix
        $null = Install-CaelestiaVersion $legacyPrefix (New-LauncherPayload $legacyPrefix $legacyProfile 'B' 'fail')
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $null = Switch-CaelestiaVersion $legacyPrefix $legacyRecordA.current -Restart
        $elapsed = $clock.Elapsed.TotalSeconds
        Assert ((Read-CaelestiaInstall $legacyPrefix).current -eq $legacyRecordA.current) 'Legacy rollback rolled forward again.'
        Assert ($elapsed -lt 10) "Legacy rollback waited $([Math]::Round($elapsed, 1)) s for provisioning."
        $runtime = Resolve-CaelestiaRuntimePrefix $legacyPrefix
        Assert (Test-Path -LiteralPath (Join-Path $runtime 'shell-started.txt') -PathType Leaf) 'Legacy rollback never started the shell.'
        Assert (-not (Test-Path -LiteralPath (Join-Path $runtime 'scheme-provision-called.txt'))) 'Legacy rollback ran the provisioner.'
        Write-Output 'PASS legacy rollback: provisioning stays out of the readiness budget.'
    } finally {
        $script:runLauncher = $false
    }

    }
    if (Test-VersionedInstallSection 'scheme-generations') {
    # Generation retention and repointing: keep current and previous revisions,
    # drop unrelated ones only with no shell, and point runtime.json at an
    # existing generation before activation starts its readiness clock.
    $prunePrefix = Join-Path $root 'prune-app'
    $pruneProfile = Join-Path $root 'prune-profile'
    $versionA = Join-Path $prunePrefix 'versions\vA'
    $versionB = Join-Path $prunePrefix 'versions\vB'
    foreach ($pair in @(
        @($versionA, 'vA', 'rev-a'),
        @($versionB, 'vB', 'rev-b')
    )) {
        [IO.Directory]::CreateDirectory($pair[0]) | Out-Null
        @{
            product = 'caelestia-windows'; version = 1; prefix = $pair[0]; profile = $pruneProfile
            installId = 'prune-test'; installRoot = $prunePrefix; versionId = $pair[1]
            sourceRevision = 'x'; executableSha256 = 'x'
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $pair[0] 'install.json') -Encoding UTF8
        New-Item -ItemType Directory -Force -Path (Join-Path $pair[0] 'licenses'), (Join-Path $pair[0] 'scheme') | Out-Null
        "{`"schemeCli`":{`"revision`":`"$($pair[2])`"}}" |
            Set-Content -LiteralPath (Join-Path $pair[0] 'licenses\sources.lock.json') -Encoding UTF8
        'fixture-helper' | Set-Content -LiteralPath (Join-Path $pair[0] 'scheme\win_scheme.py') -Encoding UTF8
        'fixture-requirements' | Set-Content -LiteralPath (Join-Path $pair[0] 'scheme\requirements.lock.txt') -Encoding UTF8
        'fixture-shim' | Set-Content -LiteralPath (Join-Path $pair[0] 'scheme\fcntl.py') -Encoding UTF8
    }
    @{
        product = 'caelestia-windows'; version = 2; prefix = $prunePrefix
        profile = $pruneProfile; installId = 'prune-test'; current = 'vB'; previous = 'vA'
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $prunePrefix 'install.json') -Encoding UTF8
    $pruneSchemeRoot = Join-Path $pruneProfile 'scheme'
    $pruneRuntimes = Join-Path $pruneSchemeRoot 'runtimes'
    New-Item -ItemType Directory -Force -Path $pruneRuntimes | Out-Null
    $gA = 'a' * 40; $gB = 'b' * 40; $gC = 'c' * 40; $gD = 'd' * 40
    $null = New-TestGeneration $pruneRuntimes $gA 'rev-a' (Get-CaelestiaSchemeIdentity $versionA 'rev-a').Id
    $null = New-TestGeneration $pruneRuntimes $gB 'rev-b' (Get-CaelestiaSchemeIdentity $versionB 'rev-b').Id
    $null = New-TestGeneration $pruneRuntimes $gC 'rev-c' ('c' * 64)
    @{ available = $true; revision = 'rev-b'; generation = $gB } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $pruneSchemeRoot 'runtime.json') -Encoding UTF8
    $script:runningPaths = @()
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert ((Test-Path -LiteralPath (Join-Path $pruneRuntimes $gA)) -and (Test-Path -LiteralPath (Join-Path $pruneRuntimes $gB))) 'Pruning removed a current or previous generation.'
    Assert (-not (Test-Path -LiteralPath (Join-Path $pruneRuntimes $gC))) 'Pruning kept an unreferenced generation.'
    $repoint = Update-SchemeRuntimeForRevision $pruneProfile 'rev-a' $versionA
    $repointRecord = Get-Content -LiteralPath (Join-Path $pruneSchemeRoot 'runtime.json') -Raw | ConvertFrom-Json
    Assert ($repoint -and $repoint.generation -eq $gA -and $repointRecord.generation -eq $gA) 'Activation did not repoint runtime.json to the retained revision.'
    Assert ($repointRecord.python -match "\\$gA\\") 'Repointed runtime does not use its generation paths.'
    $runningGeneration = New-TestGeneration $pruneRuntimes $gD 'rev-d' ('d' * 64)
    $script:runningPaths = @((Join-Path $prunePrefix 'versions\vA\qs.exe'))
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert (Test-Path -LiteralPath $runningGeneration) 'Pruning deleted a generation while a shell was running.'
    $script:runningPaths = @()
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Write-Output 'PASS generations: current/previous retained, unrelated pruned only while idle, rollback repoints the record.'

    # Pruning takes exclusive ownership by renaming the generation into
    # runtimes\.trash first. A process whose working directory or open file is
    # inside keeps the generation whole; only a successful rename allows a delete.
    $workGeneration = New-TestGeneration $pruneRuntimes ('e' * 40) 'rev-z' ('e' * 64)
    New-Item -ItemType Directory -Force -Path (Join-Path $workGeneration 'work') | Out-Null
    'in use' | Set-Content -LiteralPath (Join-Path $workGeneration 'work\state.txt') -Encoding UTF8
    $workBefore = Get-DirectoryHash $workGeneration
    $holder = Start-Process -FilePath (Get-CaelestiaPowerShellPath) -ArgumentList '-NoProfile', '-Command', 'Start-Sleep -Seconds 60' `
        -WorkingDirectory (Join-Path $workGeneration 'work') -WindowStyle Hidden -PassThru
    try {
        Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
        Assert (Test-Path -LiteralPath $workGeneration) 'Pruning removed a generation a live process works in.'
        Assert ((Get-DirectoryHash $workGeneration) -eq $workBefore) 'Pruning deleted part of a generation a live process works in.'
        Assert (-not (Test-Path -LiteralPath (Join-Path $pruneRuntimes '.trash'))) 'Pruning left the busy generation in .trash.'
    } finally {
        if (-not $holder.HasExited) { $holder.Kill() }
        $holder.WaitForExit()
    }
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert (-not (Test-Path -LiteralPath $workGeneration)) 'A retired generation was not removed once nothing used it.'

    $openGeneration = New-TestGeneration $pruneRuntimes ('f' * 40) 'rev-z' ('f' * 64)
    $openBefore = Get-DirectoryListing $openGeneration
    $openStream = [IO.File]::Open((Join-Path $openGeneration 'win_scheme.py'), 'Open', 'Read', 'None')
    try {
        Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
        Assert ((Test-Path -LiteralPath $openGeneration) -and (Get-DirectoryListing $openGeneration) -eq $openBefore) 'Pruning damaged a generation with an open file.'
    } finally { $openStream.Dispose() }
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert (-not (Test-Path -LiteralPath $openGeneration)) 'A generation was not removed after its file closed.'

    # A rename does not prove nobody runs code from a generation: a loaded DLL
    # did not block it. Pruning fails closed: a mapped image keeps the whole
    # generation, even when process inspection cannot read anything.
    $imageGeneration = New-TestGeneration $pruneRuntimes ('a1' * 20) 'rev-z' ('a1' * 32)
    New-Item -ItemType Directory -Force -Path (Join-Path $imageGeneration 'lib') | Out-Null
    $loadedDll = Join-Path $imageGeneration 'lib\version.dll'
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\version.dll') -Destination $loadedDll
    'sibling' | Set-Content -LiteralPath (Join-Path $imageGeneration 'lib\data.txt') -Encoding UTF8
    $imageBefore = Get-DirectoryListing $imageGeneration
    $loaderScript = Join-Path $root 'load-dll.ps1'
    $loadedMarker = Join-Path $root 'dll-loaded.txt'
    @'
param([string]$Dll, [string]$Marker)
Add-Type -Namespace T -Name K -MemberDefinition '[System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] public static extern System.IntPtr LoadLibraryW(string path);'
if ([T.K]::LoadLibraryW($Dll) -eq [IntPtr]::Zero) { exit 3 }
Set-Content -LiteralPath $Marker -Value loaded
Start-Sleep -Seconds 60
'@ | Set-Content -LiteralPath $loaderScript -Encoding UTF8
    $loader = Start-Process -FilePath (Get-CaelestiaPowerShellPath) -WindowStyle Hidden -PassThru `
        -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $loaderScript + '" -Dll "' + $loadedDll + '" -Marker "' + $loadedMarker + '"')
    $originalImagePaths = ${function:Get-CaelestiaProcessImagePaths}
    $originalImagesFree = ${function:Test-CaelestiaSchemeImagesFree}
    try {
        $deadline = [DateTime]::UtcNow.AddSeconds(30)
        while (-not (Test-Path -LiteralPath $loadedMarker) -and [DateTime]::UtcNow -lt $deadline -and -not $loader.HasExited) { Start-Sleep -Milliseconds 50 }
        Assert (Test-Path -LiteralPath $loadedMarker) 'The DLL loader did not start.'
        # Process inspection that cannot read any process.
        ${function:Get-CaelestiaProcessImagePaths} = { param($Process) throw 'injected: image paths are unreadable' }
        Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
        Assert ((Test-Path -LiteralPath $imageGeneration) -and (Get-DirectoryListing $imageGeneration) -eq $imageBefore) 'Pruning damaged a generation with a loaded DLL while process inspection failed.'
        Assert (@(Get-ChildItem -LiteralPath (Join-Path $pruneRuntimes '.trash') -Force -ErrorAction SilentlyContinue).Count -eq 0) 'Pruning moved a generation with a loaded DLL.'
        # Readable inspection alone also protects it, without the image probe.
        ${function:Test-CaelestiaSchemeImagesFree} = { param($Directory) $true }
        $loaderId = $loader.Id
        ${function:Get-CaelestiaProcessImagePaths} = { param($Process) if ($Process.Id -eq $loaderId) { @($loadedDll) } else { @() } }.GetNewClosure()
        Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
        Assert ((Test-Path -LiteralPath $imageGeneration) -and (Get-DirectoryListing $imageGeneration) -eq $imageBefore) 'Process module inspection did not protect a generation with a loaded DLL.'
    } finally {
        ${function:Get-CaelestiaProcessImagePaths} = $originalImagePaths
        ${function:Test-CaelestiaSchemeImagesFree} = $originalImagesFree
        if (-not $loader.HasExited) { $loader.Kill() }
        $loader.WaitForExit()
    }
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert (-not (Test-Path -LiteralPath $imageGeneration)) 'A generation was not removed once its DLL was unloaded.'

    # The window between the image check and the rename. A directory cannot be
    # renamed while any handle is open inside it, so the check's handles cannot
    # span the rename; instead the check is repeated at the new location and a
    # generation that gained a mapped image is put straight back.
    Add-Type -Namespace TRace -Name K -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern System.IntPtr LoadLibraryW(string path);
[System.Runtime.InteropServices.DllImport("kernel32.dll")]
public static extern bool FreeLibrary(System.IntPtr module);
'@
    $raceGeneration = New-TestGeneration $pruneRuntimes ('b2' * 20) 'rev-z' ('b2' * 32)
    New-Item -ItemType Directory -Force -Path (Join-Path $raceGeneration 'lib') | Out-Null
    $raceDll = Join-Path $raceGeneration 'lib\version.dll'
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\version.dll') -Destination $raceDll
    'sibling' | Set-Content -LiteralPath (Join-Path $raceGeneration 'lib\data.txt') -Encoding UTF8
    # While the check's handles are held, no image of the generation can be
    # mapped or launched, and the directory cannot be renamed.
    $held = Open-CaelestiaSchemeImageHandles $raceGeneration
    try {
        Assert ($null -ne $held -and $held.Count -ge 1) 'The image check opened no handles.'
        Assert ([TRace.K]::LoadLibraryW($raceDll) -eq [IntPtr]::Zero) 'An image mapped while the check held its handles.'
        $renameBlocked = $false
        try { [IO.Directory]::Move($raceGeneration, $raceGeneration + '.x') } catch { $renameBlocked = $true }
        Assert $renameBlocked 'A directory was renamed while image handles were open inside it.'
    } finally { foreach ($stream in $held) { $stream.Dispose() } }
    $raceBefore = Get-DirectoryListing $raceGeneration
    $race = @{ Module = [IntPtr]::Zero }
    $originalHook = ${function:Invoke-CaelestiaSchemePruneHook}
    try {
        # After the check passed and before the rename, a consumer maps an image.
        ${function:Invoke-CaelestiaSchemePruneHook} = { param($Stage, $Directory)
            if ($Stage -eq 'checked' -and $Directory -like '*b2b2b2*') { $race.Module = [TRace.K]::LoadLibraryW($raceDll) }
        }.GetNewClosure()
        Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
        Assert ($race.Module -ne [IntPtr]::Zero) 'The race hook did not map the image.'
        Assert ((Test-Path -LiteralPath $raceGeneration) -and (Get-DirectoryListing $raceGeneration) -eq $raceBefore) 'A generation whose image was mapped after the check was left moved.'
        Assert (@(Get-ChildItem -LiteralPath (Join-Path $pruneRuntimes '.trash') -Force -ErrorAction SilentlyContinue).Count -eq 0) 'A generation whose image was mapped after the check stayed in .trash.'
    } finally {
        ${function:Invoke-CaelestiaSchemePruneHook} = $originalHook
        if ($race.Module -ne [IntPtr]::Zero) { $null = [TRace.K]::FreeLibrary($race.Module) }
    }
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert (-not (Test-Path -LiteralPath $raceGeneration)) 'A generation was not removed once its image was unmapped.'

    # A read-only image is not in use. The write probe must clear that attribute
    # only for its open and put it back; before, these generations were never
    # pruned because the write open was denied by the attribute.
    $readOnlyGeneration = New-TestGeneration $pruneRuntimes ('d4' * 20) 'rev-z' ('d4' * 32)
    $readOnlyDirectory = Join-Path $readOnlyGeneration 'lib'
    New-Item -ItemType Directory -Force -Path $readOnlyDirectory | Out-Null
    $readOnlyImage = Join-Path $readOnlyDirectory 'version.dll'
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\version.dll') -Destination $readOnlyImage
    (Get-Item -LiteralPath $readOnlyImage).IsReadOnly = $true
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert (-not (Test-Path -LiteralPath $readOnlyGeneration)) 'A generation whose images are read-only was never pruned.'

    # A mapped read-only image is in use. The probe restores the attribute it
    # had to clear, so a kept generation is not silently changed.
    $readOnlyMapped = New-TestGeneration $pruneRuntimes ('e4' * 20) 'rev-z' ('e4' * 32)
    $readOnlyMappedDirectory = Join-Path $readOnlyMapped 'lib'
    New-Item -ItemType Directory -Force -Path $readOnlyMappedDirectory | Out-Null
    $readOnlyMappedImage = Join-Path $readOnlyMappedDirectory 'version.dll'
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\version.dll') -Destination $readOnlyMappedImage
    (Get-Item -LiteralPath $readOnlyMappedImage).IsReadOnly = $true
    $readOnlyMappedBefore = Get-DirectoryListing $readOnlyMapped
    $readOnlyModule = [TRace.K]::LoadLibraryW($readOnlyMappedImage)
    try {
        Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
        Assert ((Test-Path -LiteralPath $readOnlyMapped) -and (Get-DirectoryListing $readOnlyMapped) -eq $readOnlyMappedBefore) 'Pruning damaged a generation with a mapped read-only image.'
        Assert ((Get-Item -LiteralPath $readOnlyMappedImage).IsReadOnly) 'The image probe left a kept read-only image writable.'
        Assert (@(Get-ChildItem -LiteralPath (Join-Path $pruneRuntimes '.trash') -Force -ErrorAction SilentlyContinue).Count -eq 0) 'A mapped read-only image was moved to .trash.'
    } finally {
        if ($readOnlyModule -ne [IntPtr]::Zero) { $null = [TRace.K]::FreeLibrary($readOnlyModule) }
    }
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert (-not (Test-Path -LiteralPath $readOnlyMapped)) 'A generation was not removed once its read-only image was unmapped.'

    # If the move back fails (here an open file inside blocks the rename) the
    # generation stays whole in .trash and a path-free structured line is
    # logged. The restore is journaled, so the next prune puts the generation
    # back once before deleting; after that it can be retired normally.
    $strandGeneration = New-TestGeneration $pruneRuntimes ('c3' * 20) 'rev-z' ('c3' * 32)
    New-Item -ItemType Directory -Force -Path (Join-Path $strandGeneration 'lib') | Out-Null
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\version.dll') -Destination (Join-Path $strandGeneration 'lib\version.dll')
    'sibling' | Set-Content -LiteralPath (Join-Path $strandGeneration 'lib\data.txt') -Encoding UTF8
    $strandBefore = Get-DirectoryListing $strandGeneration
    $strand = @{ Module = [IntPtr]::Zero; Stream = $null }
    $originalHook = ${function:Invoke-CaelestiaSchemePruneHook}
    try {
        ${function:Invoke-CaelestiaSchemePruneHook} = { param($Stage, $Directory)
            if ($Stage -eq 'moved' -and $Directory -like '*c3c3c3*') {
                $strand.Module = [TRace.K]::LoadLibraryW((Join-Path $Directory 'lib\version.dll'))
                $strand.Stream = [IO.File]::Open((Join-Path $Directory 'lib\data.txt'), 'Open', 'Read', ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            }
        }.GetNewClosure()
        Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
        $stranded = @(Get-ChildItem -LiteralPath (Join-Path $pruneRuntimes '.trash') -Directory -Force -ErrorAction SilentlyContinue)
        Assert ($stranded.Count -eq 1 -and (Get-DirectoryListing $stranded[0].FullName) -eq $strandBefore) 'A generation that could not be moved back was damaged or lost.'
        Assert (-not (Test-Path -LiteralPath $strandGeneration)) 'The stranded generation is still at its original path.'
        $journalPath = Join-Path $pruneProfile 'scheme\prune-restore.json'
        Assert (Test-Path -LiteralPath $journalPath) 'A failed move-back was not journaled for recovery.'
        $strandLog = Get-Content -LiteralPath (Join-Path $pruneProfile 'logs\scheme-runtime.log') -Raw
        Assert ($strandLog -match 'event=scheme-prune' -and $strandLog -match 'stranded=1' -and $strandLog -match 'recovery=journal' -and
            $strandLog -notmatch [regex]::Escape($root)) 'The failed move-back was not logged as structured, path-free diagnostics.'
    } finally {
        ${function:Invoke-CaelestiaSchemePruneHook} = $originalHook
        if ($strand.Stream) { $strand.Stream.Dispose() }
        if ($strand.Module -ne [IntPtr]::Zero) { $null = [TRace.K]::FreeLibrary($strand.Module) }
    }
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert ((Test-Path -LiteralPath $strandGeneration) -and (Get-DirectoryListing $strandGeneration) -eq $strandBefore) 'The journal did not restore the generation that could not be moved back.'
    Assert (-not (Test-Path -LiteralPath (Join-Path $pruneRuntimes '.trash'))) 'The restored generation stayed in .trash.'
    Assert (-not (Test-Path -LiteralPath (Join-Path $pruneProfile 'scheme\prune-restore.json'))) 'The restore journal was not cleared after recovery.'
    # Recovery leaves the generation alone for that prune; the next one can
    # retire it now that nothing holds it.
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert (-not (Test-Path -LiteralPath $strandGeneration)) 'The restored generation was not retired by a later prune.'

    # A journal that cannot be read is not an empty journal. Prune must leave
    # the trash generation alone, then restore it on a later run once the
    # file can be read again.
    $lockedGeneration = 'f5' * 20
    $lockedLeaf = $lockedGeneration + '.a1b2c3d4'
    $lockedTrash = Join-Path $pruneRuntimes ('.trash\' + $lockedLeaf)
    New-Item -ItemType Directory -Force -Path $lockedTrash | Out-Null
    'awaiting-restore' | Set-Content -LiteralPath (Join-Path $lockedTrash 'marker.txt') -Encoding UTF8
    $lockedJournal = Join-Path $pruneSchemeRoot 'prune-restore.json'
    @{ generation = $lockedGeneration; trash = $lockedLeaf } | ConvertTo-Json | Set-Content -LiteralPath $lockedJournal -Encoding UTF8
    $lockedBefore = Get-Content -LiteralPath $lockedJournal -Raw
    $lockedStream = [IO.File]::Open($lockedJournal, 'Open', 'Read', 'None')
    try {
        Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
        Assert (Test-Path -LiteralPath (Join-Path $lockedTrash 'marker.txt')) 'Prune deleted a generation whose restore journal could not be read.'
        Assert (-not (Test-Path -LiteralPath (Join-Path $pruneRuntimes $lockedGeneration))) 'Prune restored a generation while its journal was still unreadable.'
    } finally { $lockedStream.Dispose() }
    Assert ((Get-Content -LiteralPath $lockedJournal -Raw) -eq $lockedBefore) 'An unreadable restore journal was rewritten.'
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    $lockedRestored = Join-Path (Join-Path $pruneRuntimes $lockedGeneration) 'marker.txt'
    Assert ((Get-Content -LiteralPath $lockedRestored -Raw).Trim() -eq 'awaiting-restore') 'The locked journal did not restore the generation on the next prune.'
    Assert (-not (Test-Path -LiteralPath $lockedTrash)) 'The restored generation stayed in .trash.'
    Assert (-not (Test-Path -LiteralPath $lockedJournal)) 'The restore journal was not cleared after the locked generation was restored.'

    # Interrupted staging directories (no lock holder owns them) are pruned, and
    # a partially deleted trash entry is finished by the next prune.
    $staleStaging = Join-Path $pruneRuntimes ('.staging-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path (Join-Path $staleStaging 'venv') | Out-Null
    'partial' | Set-Content -LiteralPath (Join-Path $staleStaging 'venv\partial.txt') -Encoding UTF8
    $leftover = Join-Path $pruneRuntimes '.trash\old.deadbeef'
    New-Item -ItemType Directory -Force -Path $leftover | Out-Null
    'held' | Set-Content -LiteralPath (Join-Path $leftover 'held.txt') -Encoding UTF8
    'free' | Set-Content -LiteralPath (Join-Path $leftover 'free.txt') -Encoding UTF8
    $leftoverStream = [IO.File]::Open((Join-Path $leftover 'held.txt'), 'Open', 'Read', 'None')
    try {
        Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
        Assert (-not (Test-Path -LiteralPath $staleStaging)) 'Pruning kept an interrupted staging directory.'
        Assert ((Test-Path -LiteralPath (Join-Path $leftover 'held.txt')) -and -not (Test-Path -LiteralPath (Join-Path $leftover 'free.txt'))) `
            'A partial delete was not left in .trash for the next prune.'
    } finally { $leftoverStream.Dispose() }
    Remove-CaelestiaSchemeGenerations $prunePrefix $pruneProfile
    Assert (-not (Test-Path -LiteralPath $leftover)) 'The next prune did not finish a partial delete.'
    Assert ((Test-Path -LiteralPath (Join-Path $pruneRuntimes $gA)) -and (Test-Path -LiteralPath (Join-Path $pruneRuntimes $gB))) 'Cleanup removed a retained generation.'
    Write-Output 'PASS prune: rename-first ownership keeps busy generations whole, staging and partial deletes are cleaned.'

    # Structured fields come before any free text: redacting an unquoted path
    # consumes the rest of the line, so step/exit/count diagnostics must survive.
    Write-CaelestiaSchemeRuntimeLog -ProfileRoot $pruneProfile -Event 'scheme-test' `
        -Fields ([ordered]@{ step = 'probe'; exit = 3 }) -Message ('failed at ' + (Join-Path $root 'user secret.txt') + ' after the path')
    $structuredLog = Get-Content -LiteralPath (Join-Path $pruneProfile 'logs\scheme-runtime.log') -Raw
    Assert ($structuredLog -match 'event=scheme-test exit=3 step=probe' -and
        $structuredLog -notmatch [regex]::Escape($root)) 'Structured diagnostics were swallowed by path redaction.'

    # Health is verified, not assumed: a lost base interpreter, a failing or a
    # hung venv python is unhealthy, and selection only ever considers verified
    # generations, newest first.
    $hp = Join-Path $root 'hp'
    $hprofile = Join-Path $root 'hprof'
    New-Item -ItemType Directory -Force -Path (Join-Path $hp 'scheme') | Out-Null
    foreach ($name in @('requirements.lock.txt', 'win_scheme.py', 'fcntl.py')) {
        "health-$name" | Set-Content -LiteralPath (Join-Path $hp "scheme\$name") -Encoding UTF8
    }
    $hid = (Get-CaelestiaSchemeIdentity $hp 'rev-h').Id
    $hRuntimes = Join-Path $hprofile 'scheme\runtimes'
    $now = [DateTime]::UtcNow
    $oldGood = New-TestGeneration $hRuntimes ('9' * 40) 'rev-h' $hid $now.AddMinutes(-30)
    $brokenNewest = New-TestGeneration $hRuntimes ('1' * 40) 'rev-h' $hid $now.AddMinutes(-1) -BrokenBase
    Assert (Test-CaelestiaSchemeHealth $oldGood) 'A working venv python was reported unhealthy.'
    Assert (-not (Test-CaelestiaSchemeBase $brokenNewest)) 'A venv whose base interpreter is gone passed the file check.'
    Assert (-not (Test-CaelestiaSchemeHealth $brokenNewest)) 'A venv whose base interpreter is gone was reported healthy.'
    @{ available = $true; revision = 'rev-h'; generation = ('1' * 40)
       python = (Join-Path $brokenNewest 'venv\Scripts\python.exe'); helper = (Join-Path $brokenNewest 'win_scheme.py') } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $hprofile 'scheme\runtime.json') -Encoding UTF8
    Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $hprofile 'rev-h' $hp)) 'A runtime with a lost base interpreter was accepted by activation.'
    Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $hprofile 'rev-h' $hp -Verify)) 'A runtime with a lost base interpreter was accepted by a start.'
    # Names sort the broken (newest) generation first: the old first-by-name
    # choice would have picked it.
    $chosen = Update-SchemeRuntimeForRevision $hprofile 'rev-h' $hp
    Assert ($chosen -and $chosen.generation -eq ('9' * 40) -and (Read-Pointer $hprofile).generation -eq ('9' * 40)) 'Repoint chose an unverified generation.'
    $null = New-TestGeneration $hRuntimes ('5' * 40) 'rev-h' $hid $now.AddMinutes(-10)
    $chosen = Update-SchemeRuntimeForRevision $hprofile 'rev-h' $hp
    Assert ($chosen -and $chosen.generation -eq ('5' * 40)) 'Repoint did not prefer the newest verified generation.'
    $chosen = Update-SchemeRuntimeForRevision $hprofile 'rev-h' $hp
    Assert ((Read-Pointer $hprofile).generation -eq ('5' * 40)) 'A second activation undid the repaired generation.'
    Remove-Item -LiteralPath (Join-Path (Join-Path $hRuntimes ('5' * 40)) 'base\python.exe') -Force
    Remove-Item -LiteralPath (Join-Path (Join-Path $hRuntimes ('9' * 40)) 'base\python.exe') -Force
    Assert ($null -eq (Update-SchemeRuntimeForRevision $hprofile 'rev-h' $hp)) 'Repoint returned an unverified generation.'
    # A failed check revokes the published generation: it must not stay
    # activatable just because its files exist.
    $revoked = Read-Pointer $hprofile
    Assert ($revoked.available -eq $false -and $revoked.generation -eq ('5' * 40)) 'A failed check left the rejected generation published.'
    Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $hprofile 'rev-h' $hp)) 'Activation accepted a generation that failed its check.'

    $vprofile = Join-Path $root 'vp'
    $vGeneration = New-TestGeneration (Join-Path $vprofile 'scheme\runtimes') ('7' * 40) 'rev-h' $hid
    $published = Publish-CaelestiaSchemeRuntime $vprofile 'rev-h' $vGeneration
    Assert ($published.verification.baseInterpreter -and $published.verification.pyvenvSha256) 'The published record carries no verification receipt.'
    Assert ($null -ne (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp -Verify)) 'A healthy runtime was rejected.'
    # Activation accepts a receipt by file metadata alone: no process starts.
    $probeLog = Join-Path $root 'probe.log'
    $env:CAELESTIA_TEST_PROVISION_LOG = $probeLog
    try {
        Assert ($null -ne (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Activation rejected a runtime with a valid receipt.'
        Assert (-not (Test-Path -LiteralPath $probeLog)) 'Activation started a process to check the runtime.'
    } finally { $env:CAELESTIA_TEST_PROVISION_LOG = $null }
    # A check that fails (here: the venv python cannot import) revokes the
    # record, through repoint and through a start.
    $env:CAELESTIA_TEST_CHECK_EXIT = '3'
    try {
        Assert (-not (Test-CaelestiaSchemeHealth $vGeneration)) 'A venv python that fails its import was reported healthy.'
        Assert ($null -eq (Update-SchemeRuntimeForRevision $vprofile 'rev-h' $hp)) 'Repoint returned a generation whose python fails.'
        Assert ((Read-Pointer $vprofile).available -eq $false) 'A failed repoint left the rejected generation published.'
        Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Activation reused a generation that failed its check.'
    } finally { $env:CAELESTIA_TEST_CHECK_EXIT = $null }
    $null = Update-SchemeRuntimeForRevision $vprofile 'rev-h' $hp
    Assert ($null -ne (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'A healthy generation was not republished.'
    $env:CAELESTIA_TEST_CHECK_EXIT = '3'
    try {
        Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp -Verify)) 'A start accepted a runtime whose python fails.'
        Assert ((Read-Pointer $vprofile).available -eq $false) 'A failed start check left the rejected generation published.'
    } finally { $env:CAELESTIA_TEST_CHECK_EXIT = $null }
    $null = Update-SchemeRuntimeForRevision $vprofile 'rev-h' $hp
    # The receipt covers the base interpreter and pyvenv.cfg. Changing either
    # invalidates it without a process: here pyvenv.cfg points at another
    # interpreter that exists but was never verified.
    $config = Join-Path $vGeneration 'venv\pyvenv.cfg'
    $configText = [IO.File]::ReadAllText($config)
    $otherBase = Join-Path $vGeneration 'base2'
    New-Item -ItemType Directory -Force -Path $otherBase | Out-Null
    Copy-Item -LiteralPath (Get-FakePythonFixture) -Destination (Join-Path $otherBase 'python.exe')
    [IO.File]::WriteAllText($config, "home = $otherBase`r`n")
    Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Activation accepted a changed pyvenv.cfg.'
    [IO.File]::WriteAllText($config, $configText)
    Assert ($null -ne (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Restoring pyvenv.cfg did not restore the receipt.'
    $baseDirectory = Join-Path $vGeneration 'base'
    [IO.File]::WriteAllText((Join-Path $baseDirectory 'python312.dll'), 'runtime dll v1')
    [IO.File]::WriteAllText((Join-Path $baseDirectory 'python3.dll'), 'stable abi dll')
    $null = Update-SchemeRuntimeForRevision $vprofile 'rev-h' $hp
    Assert ($null -ne (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'A receipt that covers runtime DLLs was rejected.'
    Assert ((Read-Pointer $vprofile).verification.runtimeDlls -match 'python312\.dll' -and (Read-Pointer $vprofile).verification.runtimeDlls -match 'python3\.dll') 'The receipt does not record the runtime DLLs.'
    $runtimeDll = Join-Path $baseDirectory 'python312.dll'
    $runtimeDllTime = (Get-Item -LiteralPath $runtimeDll).LastWriteTimeUtc
    [IO.File]::WriteAllText($runtimeDll, 'runtime dll v2, replaced')
    Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Activation accepted a replaced python3XX.dll.'
    [IO.File]::WriteAllText($runtimeDll, 'runtime dll v1')
    (Get-Item -LiteralPath $runtimeDll).LastWriteTimeUtc = $runtimeDllTime
    Assert ($null -ne (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Restoring python3XX.dll did not restore the receipt.'
    (Get-Item -LiteralPath $runtimeDll).LastWriteTimeUtc = $runtimeDllTime.AddMinutes(-3)
    Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Activation accepted a python3XX.dll with a new timestamp.'
    (Get-Item -LiteralPath $runtimeDll).LastWriteTimeUtc = $runtimeDllTime
    $stableTime = (Get-Item -LiteralPath (Join-Path $baseDirectory 'python3.dll')).LastWriteTimeUtc
    Remove-Item -LiteralPath (Join-Path $baseDirectory 'python3.dll') -Force
    Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Activation accepted a missing python3.dll.'
    [IO.File]::WriteAllText((Join-Path $baseDirectory 'python3.dll'), 'stable abi dll')
    (Get-Item -LiteralPath (Join-Path $baseDirectory 'python3.dll')).LastWriteTimeUtc = $stableTime
    # A receipt that changes between selection and publish is final as well: no
    # second probe, and the record becomes "unavailable".
    $decision = Select-CaelestiaSchemeGeneration $vprofile 'rev-h' $hp
    Assert ($decision -and $decision.Root) 'Selection did not find the healthy generation.'
    (Get-Item -LiteralPath $runtimeDll).LastWriteTimeUtc = $runtimeDllTime.AddMinutes(-9)
    $lateLog = Join-Path $root 'late.log'
    $env:CAELESTIA_TEST_PROVISION_LOG = $lateLog
    try { $late = Set-CaelestiaSchemeRuntimeForRevision $vprofile 'rev-h' $hp -Verified $decision }
    finally { $env:CAELESTIA_TEST_PROVISION_LOG = $null }
    Assert ($null -eq $late) 'A changed receipt was published.'
    Assert (-not (Test-Path -LiteralPath $lateLog)) 'A changed receipt triggered another probe.'
    Assert ((Read-Pointer $vprofile).available -eq $false) 'A changed receipt left the record published.'
    (Get-Item -LiteralPath $runtimeDll).LastWriteTimeUtc = $runtimeDllTime
    $null = Update-SchemeRuntimeForRevision $vprofile 'rev-h' $hp
    Assert ($null -ne (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Republishing after a restored receipt failed.'
    # The post-stop setter keeps the published record only while its receipt
    # matches, and never starts a process.
    $noProbeLog = Join-Path $root 'noprobe.log'
    $env:CAELESTIA_TEST_PROVISION_LOG = $noProbeLog
    try {
        $kept = Set-CaelestiaSchemeRuntimeForRevision $vprofile 'rev-h' $hp
        Assert ($kept -and $kept.generation -eq ('7' * 40)) 'A matching receipt was not kept by the post-stop setter.'
        (Get-Item -LiteralPath $runtimeDll).LastWriteTimeUtc = $runtimeDllTime.AddMinutes(-4)
        $dropped = Set-CaelestiaSchemeRuntimeForRevision $vprofile 'rev-h' $hp
        Assert ($null -eq $dropped -and (Read-Pointer $vprofile).available -eq $false) 'A changed receipt was kept by the post-stop setter.'
        Assert (-not (Test-Path -LiteralPath $noProbeLog)) 'The post-stop setter started a process.'
    } finally {
        $env:CAELESTIA_TEST_PROVISION_LOG = $null
        (Get-Item -LiteralPath $runtimeDll).LastWriteTimeUtc = $runtimeDllTime
    }
    $null = Update-SchemeRuntimeForRevision $vprofile 'rev-h' $hp
    Assert ($null -ne (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Republishing after the no-probe check failed.'
    $baseExe = Join-Path $vGeneration 'base\python.exe'
    $baseTime = (Get-Item -LiteralPath $baseExe).LastWriteTimeUtc
    (Get-Item -LiteralPath $baseExe).LastWriteTimeUtc = $baseTime.AddMinutes(-7)
    Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Activation accepted a base interpreter that changed.'
    (Get-Item -LiteralPath $baseExe).LastWriteTimeUtc = $baseTime
    Assert ($null -ne (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp)) 'Restoring the base interpreter did not restore the receipt.'
    $env:CAELESTIA_TEST_CHECK_SECONDS = '30'
    try {
        $probeClock = [Diagnostics.Stopwatch]::StartNew()
        Assert (-not (Test-CaelestiaSchemeHealth $vGeneration 2)) 'A hung venv python was reported healthy.'
        Assert ($probeClock.Elapsed.TotalSeconds -lt 15) 'A hung interpreter was not bounded by its timeout.'
    } finally { $env:CAELESTIA_TEST_CHECK_SECONDS = $null }
    # One time budget covers all candidates, newest first, each probed for only
    # a slice of it; a healthy older generation is still reached.
    $bprofile = Join-Path $root 'bp'
    $bRuntimes = Join-Path $bprofile 'scheme\runtimes'
    foreach ($spec in @(@('4', -1), @('5', -2), @('6', -3))) {
        $hung = New-TestGeneration $bRuntimes ($spec[0] * 40) 'rev-h' $hid $now.AddMinutes($spec[1])
        'hang' | Set-Content -LiteralPath (Join-Path $hung 'venv\Scripts\hang.txt')
    }
    $null = New-TestGeneration $bRuntimes ('8' * 40) 'rev-h' $hid $now.AddMinutes(-30)
    $budgetClock = [Diagnostics.Stopwatch]::StartNew()
    $none = Update-SchemeRuntimeForRevision $bprofile 'rev-h' $hp -BudgetSeconds 6 -CandidateSeconds 2
    $budgetElapsed = $budgetClock.Elapsed.TotalSeconds
    Assert ($null -eq $none) 'Repoint returned a generation although the probe budget ran out on hung candidates.'
    Assert ($budgetElapsed -lt 12) "Three hung candidates cost $([Math]::Round($budgetElapsed, 1)) s; the budget was not enforced."
    Remove-Item -LiteralPath (Join-Path (Join-Path (Join-Path $bRuntimes ('5' * 40)) 'venv\Scripts') 'hang.txt'), (Join-Path (Join-Path (Join-Path $bRuntimes ('6' * 40)) 'venv\Scripts') 'hang.txt') -Force
    # Only the newest hangs now: the next candidate must still be tried.
    'hang' | Set-Content -LiteralPath (Join-Path (Join-Path (Join-Path $bRuntimes ('4' * 40)) 'venv\Scripts') 'hang.txt')
    $budgetClock.Restart()
    $fallback = Update-SchemeRuntimeForRevision $bprofile 'rev-h' $hp -BudgetSeconds 6 -CandidateSeconds 2
    Assert ($fallback -and $fallback.generation -eq ('5' * 40)) 'A hung newest generation starved a healthy fallback.'
    Assert ($budgetClock.Elapsed.TotalSeconds -lt 10) 'The hung newest generation cost more than its slice.'

    # A real venv records its base in pyvenv.cfg; losing that base must fail the check.
    $realPy = Get-Command py.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($realPy) {
        $launcherItem = Get-Item -LiteralPath $realPy.Source -Force
        if ($realPy.Source -match '(?i)[\\/]WindowsApps[\\/]' -or
            ($launcherItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $launcherItem.VersionInfo.FileDescription -ne 'Python Launcher' -or
            $env:PYLAUNCHER_ALLOW_INSTALL) { $realPy = $null }
    }
    if ($realPy) {
        $realRoot = Join-Path $root 'rv'
        New-Item -ItemType Directory -Force -Path $realRoot | Out-Null
        & $realPy.Source -3 -m venv (Join-Path $realRoot 'venv') 2>$null
        $realVenvOk = $LASTEXITCODE -eq 0
        if (-not $realVenvOk) { Write-Output 'SKIP real venv: py could not create a virtual environment.' }
        if ($realVenvOk) {
            'x' | Set-Content -LiteralPath (Join-Path $realRoot 'win_scheme.py') -Encoding UTF8
            '{}' | Set-Content -LiteralPath (Join-Path $realRoot 'generation.json') -Encoding UTF8
            Assert (Test-CaelestiaSchemeBase $realRoot) 'A real venv failed the base check.'
            $config = Join-Path $realRoot 'venv\pyvenv.cfg'
            $text = [IO.File]::ReadAllText($config) -replace '(?m)^home\s*=.*$', ('home = ' + (Join-Path $root 'gone-python'))
            [IO.File]::WriteAllText($config, $text)
            Assert (-not (Test-CaelestiaSchemeBase $realRoot)) 'A real venv with a lost base interpreter passed the base check.'
        }
        $global:LASTEXITCODE = 0
        if ($realVenvOk) { Write-Output 'PASS real venv: pyvenv.cfg home is honoured; a lost base interpreter fails the check.' }
    } else {
        Write-Output 'SKIP real venv: the Python launcher (py) is not available on this machine.'
    }
    Write-Output 'PASS health: lost or failing base interpreters are rejected; selection is verified and newest-first; activation starts no process.'

    # Every file copied into a generation is part of its identity, so a shim or
    # helper change invalidates cached generations everywhere they are compared.
    $hp2 = Join-Path $root 'hp2'
    Copy-Item -LiteralPath $hp -Destination $hp2 -Recurse
    $idBefore = Get-CaelestiaSchemeIdentity $hp2 'rev-h'
    'changed shim' | Set-Content -LiteralPath (Join-Path $hp2 'scheme\fcntl.py') -Encoding UTF8
    $idAfter = Get-CaelestiaSchemeIdentity $hp2 'rev-h'
    Assert ($idBefore.Id -ne $idAfter.Id -and $idBefore.ShimSha256 -ne $idAfter.ShimSha256 -and $idBefore.HelperSha256 -eq $idAfter.HelperSha256) 'The fcntl shim is not part of the generation identity.'
    Assert ($null -eq (Get-CaelestiaPreparedSchemeRuntime $vprofile 'rev-h' $hp2)) 'Activation accepted a generation built with a different shim.'
    Assert ($null -eq (Update-SchemeRuntimeForRevision $vprofile 'rev-h' $hp2)) 'Repoint accepted a generation built with a different shim.'
    Assert ($null -ne (Update-SchemeRuntimeForRevision $vprofile 'rev-h' $hp)) 'Repoint rejected a generation built with the current inputs.'
    Write-Output 'PASS identity: shim and helper changes invalidate prepared and repointed generations.'

    # Diagnostics are redacted by pattern, so custom install, Python and temp
    # paths cannot reach logs. Markers start with Zq so a leak is unmistakable.
    $redacted = Protect-CaelestiaText (@(
        'failed at D:\ZqCustom Tools\Py 3.12\Scripts\pip.exe with exit 1',
        'cannot read \\zqserver\ZqShare\Team Dir\cache\wheel.whl',
        'open \\?\E:\ZqOpt\caelestia\lib\site.py failed',
        'bad file:///F:/ZqFile%20Where/a.txt here',
        '{"path":"G:\\ZqApps\\Caelestia\\x.json"}',
        'temp C:/Users/ZqPerson/AppData/Local/Temp/pip-1/x',
        'fetching https://pypi.org/simple/pillow/ exit code 3'
    ) -join "`n")
    Assert ($redacted -notmatch 'Zq|Py 3\.12|Team Dir|Scripts|AppData') "Redaction leaked a path fragment: $redacted"
    Assert ($redacted -match 'failed at <path>' -and $redacted -match 'bad <file-url>' -and $redacted -match '<path>\.json') 'Redaction did not keep the surrounding text and leaf extension.'
    Assert ($redacted -match 'https://pypi\.org/simple/pillow/ exit code 3') 'Redaction altered a web URL.'
    # File names with spaces, quotes, UNC, forward slashes and file URLs must
    # not leak any part of the name; over-redacting is acceptable.
    $spaced = @(
        'D:\Example\Confidential Person.txt',
        'could not open D:\Example Dir\Confidential Person.txt: access denied',
        'cannot read "D:\Example Dir\Confidential Person.txt" now',
        "cannot read 'D:\Example Dir\Confidential Person.txt' now",
        '\\fileserver\Example Share\Confidential Person.txt',
        'open \\fileserver\Example Share\Confidential Person.txt, then retry',
        'C:/Users/Example Person/Confidential Person.txt',
        'wrote "C:/Users/Example Person/Confidential Person.txt"; done',
        'file:///D:/Example%20Dir/Confidential%20Person.txt',
        'file:///D:/Example Dir/Confidential Person.txt',
        'path=''C:\Users\Bob''s Files\Confidential Person.txt'' end',
        '{"file":"D:\\Example Dir\\Confidential Person.txt","n":1}',
        'seen D:\Example\Confidential Person.txt | next'
    )
    foreach ($sample in $spaced) {
        $cleaned = Protect-CaelestiaText $sample
        Assert ($cleaned -notmatch 'Example|Confidential|Person|Bob|fileserver') "Redaction leaked part of '$sample': $cleaned"
        Assert ($cleaned -match '<path>|<file-url>') "Redaction left no placeholder for '$sample': $cleaned"
    }
    Assert ((Protect-CaelestiaText 'cannot read "D:\Example Dir\Confidential Person.txt" now') -eq 'cannot read "<path>.txt" now') 'A quoted path was not replaced as one unit.'
    Assert ((Protect-CaelestiaText 'exit 1 after 3 retries') -eq 'exit 1 after 3 retries') 'Redaction changed text with no path.'
    Write-Output 'PASS redaction: any absolute Windows path or file URL is replaced, whatever the prefix.'

    # Concurrency and immutability: installer prepare and a normal start race
    # on a cold profile with a fake Python that records its pip steps. One
    # provisioner may run, and a forced repair must publish a new generation
    # without touching the published one.
    $generationProfile = Join-Path $root 'generation-profile'
    [IO.Directory]::CreateDirectory($generationProfile) | Out-Null
    $fakePython = Get-FakePythonFixture
    $fakeDirectory = Split-Path -Parent $fakePython
    $fakeLog = Join-Path $root 'fake-python.log'
    $oldPath = $env:PATH
    $oldProvisionLog = $env:CAELESTIA_TEST_PROVISION_LOG
    $oldPipSeconds = $env:CAELESTIA_TEST_PIP_SECONDS
    $oldPipIndex = $env:PIP_INDEX_URL
    $oldPipConfig = $env:PIP_CONFIG_FILE
    try {
        $env:PATH = "$fakeDirectory;$oldPath"
        $env:CAELESTIA_TEST_PROVISION_LOG = $fakeLog
        $env:CAELESTIA_TEST_PIP_SECONDS = '2'
        $env:PIP_INDEX_URL = 'https://example.invalid/simple'
        $env:PIP_CONFIG_FILE = 'fixture-pip.ini'
        # Both installer preparation and Start-Caelestia run this provisioning
        # step; drive it directly with the same lock waits they use.
        $calculator = Join-Path $PSScriptRoot 'Install-SchemeRuntime.ps1'
        $cliArchiveFixture = Join-Path $PSScriptRoot '..\tests\scheme\caelestia-cli-5e804b10c146c9f3278b2da37c8e4b5d8e9708d9.tar.gz'
        Assert ((Get-FileHash -LiteralPath $cliArchiveFixture -Algorithm SHA256).Hash -eq (Get-CaelestiaSchemeArchiveSha256 $PSScriptRoot)) 'The hermetic CLI archive fixture does not match its pin.'
        function Start-SchemeProvision([int]$LockWaitSeconds, [string]$Name, [string]$Profile = $generationProfile) {
            $stdout = Join-Path $root "$Name.out"
            $stderr = Join-Path $root "$Name.err"
            $arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $calculator +
                '" -ProfileRoot "' + $Profile + '" -LockWaitSeconds ' + $LockWaitSeconds +
                ' -Python "' + $fakePython + '" -CliArchive "' + $cliArchiveFixture + '"'
            $process = Start-Process -FilePath (Get-CaelestiaPowerShellPath) -ArgumentList $arguments `
                -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
            return [pscustomobject]@{ Process = $process; Stdout = $stdout }
        }
        $prepareJob = Start-SchemeProvision 30 'concurrent-prepare'
        # Wait for the installer's provisioner to reach the venv step while it
        # holds the lock, then start a normal start against the same profile.
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        $provisioning = $false
        while ([DateTime]::UtcNow -lt $deadline) {
            if (Test-Path -LiteralPath $fakeLog) {
                try {
                    if ((Get-Content -LiteralPath $fakeLog -Raw) -match 'venv') { $provisioning = $true; break }
                } catch { }
            }
            Start-Sleep -Milliseconds 50
        }
        Assert $provisioning 'Installer preparation did not start.'
        $startClock = [Diagnostics.Stopwatch]::StartNew()
        $startJob = Start-SchemeProvision 0 'concurrent-start'
        if (-not $startJob.Process.WaitForExit(10000)) {
            $startJob.Process.Kill()
            $startJob.Process.WaitForExit()
            throw 'A start waited for the provisioner.'
        }
        $startElapsed = $startClock.Elapsed.TotalSeconds
        if (-not $prepareJob.Process.WaitForExit(120000)) {
            $prepareJob.Process.Kill()
            $prepareJob.Process.WaitForExit()
            throw "Concurrent scheme provisioning timed out: $($prepareJob.Stdout)"
        }
        $startResult = Read-SchemeResult $startJob.Stdout
        $prepareResult = Read-SchemeResult $prepareJob.Stdout
        Assert ($null -ne $startResult -and $null -ne $prepareResult) 'A concurrent provisioning process produced no result.'
        Assert ($startResult.inProgress -eq $true -and $startResult.available -eq $false) 'A start did not report provisioning in progress.'
        Assert ($startElapsed -lt 5) "A start waited $([Math]::Round($startElapsed, 1)) s for the provisioner."
        Assert ($prepareResult.available -eq $true) 'Installer preparation did not publish a runtime.'
        $events = @(Get-Content -LiteralPath $fakeLog | ForEach-Object {
            $parts = $_ -split ','
            [pscustomobject]@{ Ticks = [long]$parts[0]; Event = $parts[2] }
        })
        $pipStarts = @($events | Where-Object Event -eq 'pip-start')
        $pipEnds = @($events | Where-Object Event -eq 'pip-end')
        Assert ($pipStarts.Count -eq 2 -and $pipEnds.Count -eq 2) "Expected one provisioner's two pip steps, saw $($pipStarts.Count) starts and $($pipEnds.Count) ends."
        $active = 0
        foreach ($event in @($events | Where-Object { $_.Event -in @('pip-start', 'pip-end') } | Sort-Object Ticks)) {
            if ($event.Event -eq 'pip-start') {
                $active++
                Assert ($active -le 1) 'Two provisioners ran pip at the same time.'
            } else {
                $active--
            }
        }
        $published = if ($startResult.available -eq $true) { [string]$startResult.generation } else { [string]$prepareResult.generation }
        Assert ($published) 'The concurrent run did not report its generation.'
        $generationRoot = Join-Path $generationProfile "scheme\runtimes\$published"
        $before = Get-DirectoryHash $generationRoot
        # A cache hit validates the published generation without touching it.
        $cacheOut = Join-Path $root 'cache.out'
        $cacheErr = Join-Path $root 'cache.err'
        $cacheArguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $calculator +
            '" -ProfileRoot "' + $generationProfile + '" -LockWaitSeconds 30' +
            ' -Python "' + $fakePython + '" -CliArchive "' + $cliArchiveFixture + '"'
        $cacheRun = Start-Process -FilePath (Get-CaelestiaPowerShellPath) -ArgumentList $cacheArguments `
            -WindowStyle Hidden -PassThru -RedirectStandardOutput $cacheOut -RedirectStandardError $cacheErr
        if (-not $cacheRun.WaitForExit(120000)) {
            $cacheRun.Kill()
            $cacheRun.WaitForExit()
            throw 'Cached scheme validation timed out.'
        }
        $cacheResult = Read-SchemeResult $cacheOut
        Assert ($cacheResult -and $cacheResult.available -eq $true -and $cacheResult.generation -eq $published) 'A cache hit did not reuse the published generation.'
        Assert ((Get-DirectoryHash $generationRoot) -eq $before) 'A cache hit modified the published generation.'
        $repairOut = Join-Path $root 'repair.out'
        $repairErr = Join-Path $root 'repair.err'
        $repairArguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $calculator +
            '" -ProfileRoot "' + $generationProfile + '" -Force -LockWaitSeconds 30' +
            ' -Python "' + $fakePython + '" -CliArchive "' + $cliArchiveFixture + '"'
        $repair = Start-Process -FilePath (Get-CaelestiaPowerShellPath) -ArgumentList $repairArguments `
            -WindowStyle Hidden -PassThru -RedirectStandardOutput $repairOut -RedirectStandardError $repairErr
        if (-not $repair.WaitForExit(120000)) {
            $repair.Kill()
            $repair.WaitForExit()
            throw 'Forced scheme repair timed out.'
        }
        $repairResult = Read-SchemeResult $repairOut
        Assert ($repairResult -and $repairResult.available -eq $true) 'Forced scheme repair did not publish a runtime.'
        Assert ($repairResult.generation -ne $published) 'Repair reused the published generation.'
        Assert ((Get-DirectoryHash $generationRoot) -eq $before) 'Repair modified a published runtime generation.'
        $history = Get-Content -LiteralPath (Join-Path $generationProfile 'scheme\provision.log') -Raw
        Assert ($history -notmatch [regex]::Escape($generationProfile)) 'Provisioning history exposed a profile path.'
        Write-Output 'PASS scheme generations: one provisioner at a time, repair publishes a new generation, published bytes stay unchanged.'

        # Every spelling of one profile path takes the same lock: a second
        # provisioner started with a different spelling must see it in progress
        # instead of running pip at the same time.
        $canonProfile = Join-Path $root 'cp'
        [IO.Directory]::CreateDirectory($canonProfile) | Out-Null
        $canonical = Get-CaelestiaCanonicalPath $canonProfile
        $spellings = @(
            ($canonProfile + '\'), ($canonProfile + '\\'), $canonProfile.ToUpperInvariant(), $canonProfile.Replace('\', '/'),
            ('\\?\' + $canonProfile), ($canonProfile + '\sub\..')
        )
        $shortPath = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($canonProfile).ShortPath
        if ($shortPath) { $spellings += $shortPath }
        foreach ($spelling in $spellings) {
            Assert ((Get-CaelestiaCanonicalPath $spelling) -eq $canonical) "A profile path spelling was not canonicalised: $spelling"
        }
        Assert ((Get-CaelestiaCanonicalPath 'C:\') -eq 'c:\' -and (Get-CaelestiaCanonicalPath 'C:\\') -eq 'c:\') 'A drive root lost its separator.'
        $canonLog = Join-Path $root 'canon.log'
        $env:CAELESTIA_TEST_PROVISION_LOG = $canonLog
        $env:CAELESTIA_TEST_PIP_SECONDS = '2'
        $first = Start-SchemeProvision 30 'canon-first' $canonProfile
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        # Script-scope name: Start-CaelestiaDetached counts into $script:started.
        $canonStarted = $false
        while ([DateTime]::UtcNow -lt $deadline -and -not $canonStarted) {
            if (Test-Path -LiteralPath $canonLog) { try { $canonStarted = (Get-Content -LiteralPath $canonLog -Raw) -match 'venv' } catch { } }
            if (-not $canonStarted) { Start-Sleep -Milliseconds 50 }
        }
        Assert $canonStarted 'The first provisioner did not start.'
        # A trailing separator reaches the script through the argument quoting.
        $second = Start-SchemeProvision 0 'canon-second' ($canonProfile.ToUpperInvariant() + '\\')
        if (-not $second.Process.WaitForExit(10000)) { $second.Process.Kill(); $second.Process.WaitForExit(); throw 'A second spelling waited for the provisioner.' }
        $secondResult = Read-SchemeResult $second.Stdout
        Assert ($secondResult -and $secondResult.inProgress -eq $true) 'A different spelling of the profile path took a different lock.'
        if (-not $first.Process.WaitForExit(120000)) { $first.Process.Kill(); $first.Process.WaitForExit(); throw 'The first provisioner timed out.' }
        $pipStarts = @((Get-Content -LiteralPath $canonLog) | Where-Object { $_ -match ',pip-start$' })
        Assert ($pipStarts.Count -eq 2) "Expected one provisioner's pip steps, saw $($pipStarts.Count)."
        Write-Output 'PASS lock identity: equivalent profile paths share one provisioning lock.'

        # A changed shim builds a new generation instead of reusing the cache,
        # and a lost base interpreter is repaired with a verified sibling that
        # activation then keeps.
        $env:CAELESTIA_TEST_PIP_SECONDS = '0'
        $ip = Join-Path $root 'ip'
        New-Item -ItemType Directory -Force -Path (Join-Path $ip 'scheme') | Out-Null
        foreach ($name in @('Install-SchemeRuntime.ps1', 'Caelestia-InstallCommon.ps1', 'Caelestia-Versions.ps1')) {
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $ip
        }
        foreach ($name in @('requirements.lock.txt', 'win_scheme.py', 'fcntl.py')) {
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot "scheme\$name") -Destination (Join-Path $ip 'scheme')
        }
        $ipProfile = Join-Path $root 'ipp'
        $ipRevision = Get-CaelestiaSchemeRevision $PSScriptRoot
        [ordered]@{ schemaVersion = 1; schemeCli = [ordered]@{
            repository = 'https://github.com/caelestia-dots/cli.git'; revision = $ipRevision
            archiveSha256 = Get-CaelestiaSchemeArchiveSha256 $PSScriptRoot
        } } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $root 'sources.lock.json') -Encoding UTF8
        function Invoke-Provisioner([string[]]$Extra = @()) {
            $out = Join-Path $root ('prov-' + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.out')
            $err = $out + '.err'
            $arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $ip 'Install-SchemeRuntime.ps1') +
                '" -ProfileRoot "' + $ipProfile + '" -CliRevision ' + $ipRevision + ' -LockWaitSeconds 30' +
                ' -Python "' + $fakePython + '" -CliArchive "' + $cliArchiveFixture + '" ' + ($Extra -join ' ')
            $run = Start-Process -FilePath (Get-CaelestiaPowerShellPath) -ArgumentList $arguments -WindowStyle Hidden -PassThru `
                -RedirectStandardOutput $out -RedirectStandardError $err
            if (-not $run.WaitForExit(120000)) { $run.Kill(); $run.WaitForExit(); throw 'The provisioner timed out.' }
            return [pscustomobject]@{ Result = (Read-SchemeResult $out); Stdout = $out; Stderr = $err }
        }
        $run1 = Invoke-Provisioner
        Assert ($run1.Result.available -eq $true -and $run1.Result.generation -and
            (Read-Pointer $ipProfile).generation -eq $run1.Result.generation) 'The first provision did not publish a generation.'
        $run2 = Invoke-Provisioner
        Assert ($run2.Result.available -eq $true -and $run2.Result.generation -eq $run1.Result.generation) 'An unchanged payload did not reuse its generation.'
        'a different shim' | Set-Content -LiteralPath (Join-Path $ip 'scheme\fcntl.py') -Encoding UTF8
        $run3 = Invoke-Provisioner
        Assert ($run3.Result.available -eq $true -and $run3.Result.generation -and
            $run3.Result.generation -ne $run1.Result.generation -and
            (Read-Pointer $ipProfile).generation -eq $run3.Result.generation) 'A changed shim did not publish a new generation.'
        $runtimes = Join-Path $ipProfile 'scheme\runtimes'
        Assert (Test-Path -LiteralPath (Join-Path $runtimes $run1.Result.generation)) 'A shim change removed the earlier generation.'
        $newShim = Join-Path $runtimes "$($run3.Result.generation)\venv\Lib\site-packages\fcntl.py"
        Assert ((Get-Content -LiteralPath $newShim -Raw).Trim() -eq 'a different shim') 'The new generation does not contain the new shim.'
        $newMeta = Get-Content -LiteralPath (Join-Path $runtimes "$($run3.Result.generation)\generation.json") -Raw | ConvertFrom-Json
        Assert ($newMeta.identity -eq (Get-CaelestiaSchemeIdentity $ip $ipRevision).Id -and $newMeta.shimSha256) 'The generation does not record the identity it was built from.'

        $pyvenvCfg = Join-Path $runtimes "$($run3.Result.generation)\venv\pyvenv.cfg"
        [IO.File]::WriteAllText($pyvenvCfg, "home = $(Join-Path $root 'gone-python')`r`n")
        $run4 = Invoke-Provisioner
        Assert ($run4.Result.available -eq $true -and $run4.Result.generation -ne $run3.Result.generation) 'A lost base interpreter was not repaired with a new generation.'
        $heldPointer = Read-Pointer $ipProfile
        Assert ($heldPointer.generation -eq $run4.Result.generation) 'The repaired generation was not published.'
        $kept = Update-SchemeRuntimeForRevision $ipProfile $ipRevision $ip
        Assert ($kept.generation -eq $run4.Result.generation -and (Read-Pointer $ipProfile).generation -eq $run4.Result.generation) 'Activation swapped the repaired generation back to the broken one.'
        Write-Output 'PASS identity: a shim change builds a new generation; a lost base interpreter is repaired and stays repaired.'

        # A failing provision reports no machine paths in its warning, record
        # or history, whatever the install, Python or temp location.
        $env:CAELESTIA_TEST_PIP_FAIL = 'Z:\ZqCustom Prefix\Py 3.12\site.py'
        try {
            'a failing shim' | Set-Content -LiteralPath (Join-Path $ip 'scheme\fcntl.py') -Encoding UTF8
            $run5 = Invoke-Provisioner -Extra @('-Force')
        } finally { $env:CAELESTIA_TEST_PIP_FAIL = $null }
        Assert ($run5.Result.available -eq $false) 'The injected provisioning failure was not reported.'
        $leakSources = @(
            (Get-Content -LiteralPath $run5.Stdout -Raw), (Get-Content -LiteralPath $run5.Stderr -Raw),
            (Get-Content -LiteralPath (Join-Path $ipProfile 'scheme\provision.log') -Raw),
            (Get-Content -LiteralPath (Join-Path $ipProfile 'scheme\provision-state.json') -Raw)
        ) -join "`n"
        Assert ($leakSources -match 'could not open <path>\.py') 'The failure record lost its redacted detail.'
        $failedState = Get-Content -LiteralPath (Join-Path $ipProfile 'scheme\provision-state.json') -Raw | ConvertFrom-Json
        Assert ($failedState.exitCode -eq '1' -and $failedState.step -eq 'installing locked Python wheels') 'The step and exit code are not recorded as fields of their own.'
        Assert ((Get-Content -LiteralPath (Join-Path $ipProfile 'scheme\provision.log') -Raw) -match 'FAILED step=installing locked Python wheels exit=1 :') 'The history line lost the step and exit code.'
        Assert ($leakSources -notmatch 'Zq|Py 3\.12') 'A custom-prefix path reached provisioning diagnostics.'
        Write-Output 'PASS diagnostics: a custom-prefix path is redacted from warnings, state and history.'
    } finally {
        $env:PATH = $oldPath
        $env:CAELESTIA_TEST_PROVISION_LOG = $oldProvisionLog
        $env:CAELESTIA_TEST_PIP_SECONDS = $oldPipSeconds
        $env:PIP_INDEX_URL = $oldPipIndex
        $env:PIP_CONFIG_FILE = $oldPipConfig
    }

    # The installer phase itself is non-throwing and reports its own elapsed
    # time, so a slow or failed provisioner cannot fail the install or hide
    # behind shell readiness.
    $provisionRoot = Join-Path $root 'provision-helper'
    [IO.Directory]::CreateDirectory($provisionRoot) | Out-Null
    @'
param([string]$ProfileRoot)
$phaseClock = [Diagnostics.Stopwatch]::StartNew()
Start-Sleep -Milliseconds 100
[IO.File]::WriteAllText((Join-Path $ProfileRoot 'fixture-phase-seconds.txt'),
    $phaseClock.Elapsed.TotalSeconds.ToString('R', [Globalization.CultureInfo]::InvariantCulture))
'{"available":true,"message":"ready"}'
'@ | Set-Content -LiteralPath (Join-Path $provisionRoot 'Install-SchemeRuntime.ps1') -Encoding UTF8
    $provisionProfile = Join-Path $root 'provision-profile'
    [IO.Directory]::CreateDirectory($provisionProfile) | Out-Null
    Write-CaelestiaProfileOwner $provisionProfile $provisionRoot 'provision-test' $true
    $prepared = Install-CaelestiaSchemeRuntime $provisionRoot $provisionProfile
    Assert $prepared.available "Provisioning phase did not complete: message=$($prepared.message), seconds=$($prepared.seconds)."
    $phaseSeconds = [double]::Parse([IO.File]::ReadAllText((Join-Path $provisionProfile 'fixture-phase-seconds.txt')),
        [Globalization.CultureInfo]::InvariantCulture)
    # Sleep may return around a timer boundary on virtualized runners. Compare
    # nested monotonic measurements, not an assumed one-second minimum.
    Assert ($phaseSeconds -gt 0 -and $prepared.seconds -ge $phaseSeconds) `
        "Provisioning duration omitted completed work: reported=$($prepared.seconds), inner=$phaseSeconds."
    @'
param([string]$ProfileRoot)
throw 'injected provisioning failure'
'@ | Set-Content -LiteralPath (Join-Path $provisionRoot 'Install-SchemeRuntime.ps1') -Encoding UTF8
    $failedProvision = Install-CaelestiaSchemeRuntime $provisionRoot $provisionProfile
    Assert ($failedProvision.available -eq $false) 'A provisioning failure escaped the installer phase.'
    Write-Output 'PASS scheme phase: installer preparation is timed separately and never throws.'

    }
    if (Test-VersionedInstallSection 'tail') {
    # Migration window: an installed copy from before the Global lock holds
    # only Local\CaelestiaInstall-<key>. The new lock must take both names so
    # installation and selector writes still serialize with that copy. The
    # legacy owner runs in a separate process; mutex ownership is per thread,
    # so an in-process holder would let this same thread re-enter recursively.
    New-CaelestiaTestExecutable (Join-Path $root 'legacy-install-lock.exe') @'
using System;
using System.IO;
using System.Threading;
public static class LegacyInstallLockFixture {
    public static int Main(string[] args) {
        using (var mutex = new Mutex(false, args[0])) {
            if (!mutex.WaitOne(0)) return 2;
            File.WriteAllText("held.txt", "held");
            var deadline = DateTime.UtcNow.AddSeconds(20);
            while (DateTime.UtcNow < deadline && !File.Exists("stop.txt")) Thread.Sleep(25);
            mutex.ReleaseMutex();
        }
        return 0;
    }
}
'@
    $lockPrefix = Join-Path $root 'legacy-lock-app'
    $null = Install-CaelestiaVersion $lockPrefix (New-Payload $lockPrefix 'lock-a')
    $lockRecordA = Read-CaelestiaInstall $lockPrefix
    $null = Install-CaelestiaVersion $lockPrefix (New-Payload $lockPrefix 'lock-b')
    Switch-CaelestiaVersion $lockPrefix $lockRecordA.current
    $lockExe = Join-Path $root 'legacy-install-lock.exe'
    $lockName = 'Local\CaelestiaInstall-' + (Get-CaelestiaInstallLockKey $lockPrefix)
    $heldFile = Join-Path $root 'held.txt'
    $stopFile = Join-Path $root 'stop.txt'
        $holder = Start-Process -FilePath $lockExe -ArgumentList $lockName -WorkingDirectory $root -WindowStyle Hidden -PassThru
    try {
        $deadline = [DateTime]::UtcNow.AddSeconds(10)
        while (-not (Test-Path -LiteralPath $heldFile) -and [DateTime]::UtcNow -lt $deadline -and -not $holder.HasExited) {
            Start-Sleep -Milliseconds 50
        }
        Assert (Test-Path -LiteralPath $heldFile) 'The legacy install lock holder did not start.'
        Assert ($null -eq (Enter-CaelestiaInstallLock $lockPrefix)) 'The new install lock ignored an old Local lock owner.'
        $refused = $false
        try { & (Join-Path $PSScriptRoot 'Manage-Caelestia.ps1') -Prefix $lockPrefix -Command Rollback -Wait }
        catch { $refused = $true }
        Assert $refused 'The manager did not refuse a rollback while an old install held the Local lock.'
        Assert ((Read-CaelestiaInstall $lockPrefix).current -eq $lockRecordA.current) 'A blocked rollback still changed the selector.'
    } finally {
        [IO.File]::WriteAllText($stopFile, '')
        if (-not $holder.WaitForExit(5000)) { $holder.Kill(); $holder.WaitForExit() }
    }
    $lock = Enter-CaelestiaInstallLock $lockPrefix
    Assert ($null -ne $lock) 'The new install lock stayed blocked after the old owner exited.'
    try {
        $oldOwner = Start-Process -FilePath $lockExe -ArgumentList $lockName -WorkingDirectory $root -WindowStyle Hidden -PassThru -Wait
        Assert ($oldOwner.ExitCode -eq 2) 'An old install could take the legacy Local lock while the new lock was held.'
    } finally { Exit-CaelestiaInstallLock $lock }
    $lock = Enter-CaelestiaInstallLock $lockPrefix
    Assert ($null -ne $lock) 'The new install lock did not release cleanly.'
    Exit-CaelestiaInstallLock $lock
    Write-Output 'PASS lock: a legacy Local owner blocks install/rollback, and the new Global+Local lock excludes it in turn.'

    # Uninstall renames the installation aside before deleting it, so a locked
    # file leaves the installation intact and still resolvable instead of
    # half-deleted. The same test then uninstalls cleanly and leaves no tombstone.
    $lockedApp = Join-Path $root 'locked-app'
    $null = Install-CaelestiaVersion $lockedApp (New-Payload $lockedApp 'locked')
    $selected = (Read-CaelestiaInstall $lockedApp).current
    $payloadDirectory = Join-Path $lockedApp ('versions\' + $selected)
    $selectorHash = (Get-FileHash -LiteralPath (Join-Path $lockedApp 'install.json')).Hash
    $payloadHash = (Get-FileHash -LiteralPath (Join-Path $payloadDirectory 'install.json')).Hash
    foreach ($explicitPrefix in @($false, $true)) {
        $refused = $false
        try {
            if ($explicitPrefix) {
                & (Join-Path $payloadDirectory 'Uninstall-Caelestia.ps1') -Prefix $payloadDirectory -NoDialogs
            } else {
                & (Join-Path $payloadDirectory 'Uninstall-Caelestia.ps1') -NoDialogs
            }
        } catch {
            $refused = $_.Exception.Message -like "*Run the stable-root copy: $lockedApp\Uninstall-Caelestia.ps1"
        }
        Assert $refused 'Payload uninstall did not refuse with the stable-root command.'
        Assert ((Get-FileHash -LiteralPath (Join-Path $payloadDirectory 'install.json')).Hash -eq $payloadHash) 'Payload uninstall damaged the payload.'
        Assert ((Get-FileHash -LiteralPath (Join-Path $lockedApp 'install.json')).Hash -eq $selectorHash) 'Payload uninstall changed the stable selector.'
        Assert (Test-Path -LiteralPath (Join-Path $payloadDirectory 'qs.exe')) 'Payload uninstall removed the selected executable.'
        Assert ((Read-CaelestiaInstall $lockedApp).current -eq $selected) 'Payload uninstall changed the selected version.'
    }
    Write-Output 'PASS payload uninstall: implicit and explicit payload prefixes refuse without changing the payload or selector.'
    $held = Join-Path $lockedApp 'held.bin'
    [IO.File]::WriteAllText($held, 'held')
    $heldStream = [IO.File]::Open($held, 'Open', 'Read', 'None')
    try {
        $refused = $false
        try { & (Join-Path $PSScriptRoot 'Uninstall-Caelestia.ps1') -Prefix $lockedApp -NoDialogs }
        catch { $refused = $true }
        Assert $refused 'Uninstall did not refuse an installation with an open file.'
        Assert (Test-Path -LiteralPath (Join-Path $lockedApp 'install.json')) 'A locked uninstall damaged the installation.'
        Assert (@(Get-ChildItem -LiteralPath $root -Directory -Filter 'locked-app.uninstall-*').Count -eq 0) 'A locked uninstall left a tombstone.'
    } finally { $heldStream.Dispose() }
    $null = & (Join-Path $PSScriptRoot 'Uninstall-Caelestia.ps1') -Prefix $lockedApp -NoDialogs
    Assert (-not (Test-Path -LiteralPath $lockedApp)) 'Uninstall left the prefix.'
    Assert (@(Get-ChildItem -LiteralPath $root -Directory -Filter 'locked-app.uninstall-*').Count -eq 0) 'Uninstall left a tombstone.'
    Write-Output 'PASS uninstall: a locked installation is unchanged; a clean run removes prefix and tombstone.'

    # PowerShell 7 discovery must not depend on PATH: the machine's verified
    # install is found through its registration, standard path or Store alias.
    $found7 = Find-CaelestiaPowerShell7
    Assert ($null -ne $found7) 'PowerShell 7 was not discovered without PATH.'
    Assert ((Split-Path -Leaf $found7.Path) -eq 'pwsh.exe') 'Discovery did not return a pwsh.exe path.'
    Assert ($found7.Kind -in @('msi', 'msix')) 'Discovery returned an unexpected install kind.'
    Assert ((Get-CaelestiaPowerShellPath) -eq $found7.Path) 'Get-CaelestiaPowerShellPath disagrees with discovery.'
    Write-Output ('PASS powershell discovery: {0} {1} at {2}.' -f $found7.Kind, $found7.Version, $found7.Path)

    # Legacy 5.1 -> PS 7 upgrade: a payload predating the migration keeps the
    # 5.1 host, and the next payload's integration entries move to pwsh.exe.
    $ps7Prefix = Join-Path $root 'ps7-upgrade'
    $legacyPayloadPath = New-Payload $ps7Prefix 'ps7-legacy'
    # A legacy payload still carries a .NET Framework supervisor source.
    [IO.File]::WriteAllText((Join-Path $legacyPayloadPath 'DesktopTakeover.cs'),
        'using System.Web.Script.Serialization; // legacy 5.1 payload marker')
    $legacyRuntime = Install-CaelestiaVersion $ps7Prefix $legacyPayloadPath
    Assert ((Get-CaelestiaPayloadPowerShellPath $legacyRuntime) -eq (Get-WindowsPowerShellPath)) `
        'A legacy 5.1 payload did not select the inbox Windows PowerShell host.'
    Assert ((Get-CaelestiaLaunchCommand $ps7Prefix 'start').Arguments -match '(?i)\\powershell\.exe') `
        'A legacy payload did not keep the 5.1 launch host.'
    $ps7Runtime = Install-CaelestiaVersion $ps7Prefix (New-Payload $ps7Prefix 'ps7-current')
    # Current payloads have no System.Web supervisor source, so they run on pwsh.
    Assert ((Get-CaelestiaPayloadPowerShellPath $ps7Runtime) -ceq (Get-CaelestiaPowerShellPath)) `
        'A current payload did not select PowerShell 7.'
    $ps7Command = Get-CaelestiaLaunchCommand $ps7Prefix 'start'
    Assert ($ps7Command.Arguments -match '(?i)\\pwsh\.exe') 'The upgraded launch command does not use pwsh.exe.'
    Assert ($ps7Command.Arguments -match '--headless') 'The upgraded launch command lost conhost --headless.'
    # Run/shortcuts refresh on activation, so an existing 5.1 entry moves too.
    $ps7RunValue = Get-CaelestiaAutostartValue $ps7Prefix
    Assert ($ps7RunValue -match '(?i)\\pwsh\.exe') 'The upgraded Run value does not use pwsh.exe.'
    Write-Output 'PASS powershell migration: legacy 5.1 payloads keep powershell.exe and current payloads launch on pwsh.exe through conhost.'

    # Rollback to the legacy payload selects 5.1 again for every entry.
    $null = Switch-CaelestiaVersion $ps7Prefix ([string](Read-CaelestiaInstall $ps7Prefix).previous)
    Assert ((Get-CaelestiaPayloadPowerShellPath $legacyRuntime) -eq (Get-WindowsPowerShellPath)) `
        'A rolled-back legacy payload did not select the inbox 5.1 host.'
    Assert ((Get-CaelestiaLaunchCommand $ps7Prefix 'start').Arguments -match '(?i)\\powershell\.exe') `
        'A rolled-back payload did not restore the 5.1 launch host.'
    Write-Output 'PASS powershell rollback: a rolled-back legacy payload launches on inbox powershell.exe.'

    # With -Restart the scheduled task and the outgoing Quit must both use the
    # host of the version actually being activated, not the host the
    # still-current selector names. Payloads below record which edition ran
    # their Quit, and the launch-task stub records every -Execute host.
    function New-HostRecordingPayload([string]$Prefix, [string]$Label, [string]$Marker, [switch]$Legacy) {
        $path = New-Payload $Prefix $Label
        if ($Legacy) {
            [IO.File]::WriteAllText((Join-Path $path 'DesktopTakeover.cs'),
                'using System.Web.Script.Serialization; // legacy 5.1 payload marker')
        }
        # 5.1-compatible: reads $Prefix\install.json and fails if given the v2
        # root instead of the resolved payload directory, mirroring a real
        # pre-migration v2 payload whose InstallCommon lacks Resolve-CaelestiaRuntimePrefix.
        $script = 'param([string]$Prefix, [string]$Command = "Start")' + "`n" +
            '$rec = Get-Content -LiteralPath (Join-Path $Prefix "install.json") -Raw -Encoding UTF8 | ConvertFrom-Json' + "`n" +
            'if ($rec.version -eq 2) { throw "Legacy payload received v2 root instead of version directory: $Prefix" }' + "`n" +
            'if ($Command -eq "Quit") { [IO.File]::WriteAllText("' + $Marker.Replace('\', '\\') + '", ([string]$PSVersionTable.PSEdition + "|" + $Prefix)) }'
        [IO.File]::WriteAllText((Join-Path $path 'Start-Caelestia.ps1'), $script, [Text.UTF8Encoding]::new($false))
        return $path
    }

    # Upgrade 5.1 -> PS7: the outgoing payload is legacy, so its Quit must be
    # dispatched to powershell.exe, while the scheduled launch task must run
    # the incoming PS7 payload on pwsh.exe. Seed the install root and legacy
    # payload with genuine pre-migration v2 scripts (a historical router that
    # sources its own pre-migration Caelestia-InstallCommon and invokes the
    # payload in-process, plus a legacy payload whose Quit loads
    # System.Web.Extensions). Add a call marker to the historical router so we
    # prove Install-CaelestiaVersion upgrades cleanly without invoking it.
    $upPrefix = Join-Path $root 'up-hosts'
    $upQuitMarker = Join-Path $root 'up-quit-host.txt'
    $upRouterMarker = Join-Path $root 'up-router-called.txt'
    $upLegacy = New-HostRecordingPayload $upPrefix 'up-legacy' $upQuitMarker -Legacy
    $upLegacyRuntime = Install-CaelestiaVersion $upPrefix $upLegacy
    # Historical pre-migration Caelestia-InstallCommon (no PS7 discovery, no
    # cross-host dispatch) and Caelestia-Versions at the install root, matching
    # the shipped v2 layout before #176.
    $historicalCommon = @'
$ErrorActionPreference = 'Stop'
function Get-WindowsPowerShellPath { return Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
function Resolve-CaelestiaDirectory([string]$Path) { return [IO.Path]::GetFullPath($Path).TrimEnd('\') }
function Test-CaelestiaSamePath([string]$Left, [string]$Right) {
    return [string]::Equals((Resolve-CaelestiaDirectory $Left), (Resolve-CaelestiaDirectory $Right), [StringComparison]::OrdinalIgnoreCase)
}
function Read-CaelestiaInstall([string]$Prefix) {
    return Get-Content -LiteralPath (Join-Path (Resolve-CaelestiaDirectory $Prefix) 'install.json') -Raw -Encoding UTF8 | ConvertFrom-Json
}
function Resolve-CaelestiaRuntimePrefix([string]$Prefix, [switch]$Running) {
    $root = Resolve-CaelestiaDirectory $Prefix
    $rec = Read-CaelestiaInstall $root
    if ($rec.version -eq 2 -and $rec.current) { return (Join-Path $root ('versions\' + $rec.current)) }
    return $root
}
'@
    # Historical pre-migration payload common file: provides Read-CaelestiaInstall
    # and Get-WindowsPowerShellPath, without Resolve-CaelestiaRuntimePrefix.
    $historicalPayloadCommon = @'
$ErrorActionPreference = 'Stop'
function Get-WindowsPowerShellPath { return Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
function Resolve-CaelestiaDirectory([string]$Path) { return [IO.Path]::GetFullPath($Path).TrimEnd('\') }
function Read-CaelestiaInstall([string]$Prefix) {
    return Get-Content -LiteralPath (Join-Path (Resolve-CaelestiaDirectory $Prefix) 'install.json') -Raw -Encoding UTF8 | ConvertFrom-Json
}
'@
    [IO.File]::WriteAllText((Join-Path $upPrefix 'Caelestia-InstallCommon.ps1'), $historicalCommon, [Text.UTF8Encoding]::new($false))
    # Historical pre-migration v2 root router (verbatim pre-#176 Start-CaelestiaEntry
    # dispatch shape with a call marker): sources its pre-migration common file,
    # resolves the runtime, and dispatches in-process with `&`.
    $historicalRouter = ('[CmdletBinding()]' + "`n" +
        'param([string]$Prefix, [ValidateSet("Start","State","Quit","Restart","Settings","NotifyTest","AutostartStatus")][string]$Command = "Start", [switch]$DisableAutostart, [switch]$Smoke, [switch]$SkipSchemeRuntime, [switch]$PreparedSchemeRuntime, [switch]$Wait)' + "`n" +
        '[IO.File]::WriteAllText(''' + $upRouterMarker.Replace("'", "''") + ''', [string]$PSVersionTable.PSEdition)' + "`n" +
        'if (-not $Prefix) { $Prefix = $PSScriptRoot }' + "`n" +
        '. (Join-Path $PSScriptRoot "Caelestia-InstallCommon.ps1")' + "`n" +
        '$Prefix = Resolve-CaelestiaDirectory $Prefix' + "`n" +
        '$runtime = Resolve-CaelestiaRuntimePrefix $Prefix -Running:($Command -notin @("Start", "NotifyTest"))' + "`n" +
        'if (Test-CaelestiaSamePath $runtime $PSScriptRoot) { throw "Installation migration is incomplete. Run the installer again." }' + "`n" +
        '$arguments = @{}' + "`n" +
        'foreach ($key in $PSBoundParameters.Keys) { if ($key -ne "DisableAutostart") { $arguments[$key] = $PSBoundParameters[$key] } }' + "`n" +
        '$arguments.Prefix = $runtime' + "`n" +
        '& (Join-Path $runtime "Start-Caelestia.ps1") @arguments')
    [IO.File]::WriteAllText((Join-Path $upPrefix 'Start-Caelestia.ps1'), $historicalRouter, [Text.UTF8Encoding]::new($false))
    # Legacy payload Quit script: sources its own pre-migration common file
    # (lacking Resolve-CaelestiaRuntimePrefix), validates $Prefix is the
    # version directory (not the v2 root), and exercises JavaScriptSerializer
    # (which succeeds on inbox 5.1 and throws TypeLoadException on PS 7).
    [IO.File]::WriteAllText((Join-Path $upLegacyRuntime 'Caelestia-InstallCommon.ps1'), $historicalPayloadCommon, [Text.UTF8Encoding]::new($false))
    $legacyPayloadStart = ('param([string]$Prefix, [string]$Command = "Start")' + "`n" +
        '. (Join-Path $PSScriptRoot "Caelestia-InstallCommon.ps1")' + "`n" +
        '$rec = Read-CaelestiaInstall $Prefix' + "`n" +
        'if ($rec.version -eq 2) { throw "Legacy payload received v2 root instead of version directory: $Prefix" }' + "`n" +
        'if ($Command -eq "Quit") {' + "`n" +
        '    Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop' + "`n" +
        '    $serialized = (New-Object Web.Script.Serialization.JavaScriptSerializer).Serialize(@{ ok = $true })' + "`n" +
        '    if ($serialized -notmatch ''"ok":true'') { throw "JavaScriptSerializer failed" }' + "`n" +
        '    [IO.File]::WriteAllText(''' + $upQuitMarker.Replace("'", "''") + ''', ([string]$PSVersionTable.PSEdition + "|" + $Prefix))' + "`n" +
        '}')
    [IO.File]::WriteAllText((Join-Path $upLegacyRuntime 'Start-Caelestia.ps1'), $legacyPayloadStart, [Text.UTF8Encoding]::new($false))
    $script:taskExecutes.Clear()
    $upNew = New-HostRecordingPayload $upPrefix 'up-ps7' (Join-Path $root 'up-quit2.txt')
    $null = Install-CaelestiaVersion $upPrefix $upNew -Restart
    Assert ($script:taskExecutes.Count -ge 1) 'The upgrade scheduled no launch task.'
    Assert ((Split-Path -Leaf $script:taskExecutes[$script:taskExecutes.Count - 1]) -ceq 'pwsh.exe') `
        ('An upgrade to a PS7 payload scheduled the task on ' + $script:taskExecutes[$script:taskExecutes.Count - 1])
    Assert (-not (Test-Path -LiteralPath $upRouterMarker)) 'First live upgrade invoked the pre-migration v2 root router.'
    Assert ((Get-Content -LiteralPath $upQuitMarker -Raw).Trim() -ceq ('Desktop|' + $upLegacyRuntime)) `
        ('Quitting the legacy v2 payload during upgrade did not pass the payload directory on powershell.exe: ' + (Get-Content -LiteralPath $upQuitMarker -Raw).Trim())
    Write-Output 'PASS host dispatch upgrade: Quit passed the resolved payload directory on powershell.exe without calling the pre-migration root router; the task runs the PS7 payload on pwsh.exe.'

    # Supervisor DLL contract validation: an incomplete assembly (only 4-arg Run,
    # missing 5-arg Run and MutexName) must be rejected, while a real compiled
    # DesktopTakeover.dll passes.
    $dllCheckDir = Join-Path $root 'dll-contract'
    [IO.Directory]::CreateDirectory($dllCheckDir) | Out-Null
    $incompleteDll = Join-Path $dllCheckDir 'IncompleteTakeover.dll'
    Add-Type -OutputAssembly $incompleteDll -TypeDefinition @'
namespace Caelestia.Takeover {
    public static class Supervisor {
        public static int Run(string a, bool b, bool c, bool d) { return 0; }
        public static void RecoverActive() {}
    }
    public static class SupervisorSafety {
        public static void Log(System.Action a) {}
        public static void Fail(System.Action a, System.Action b) {}
    }
    public static class Native {
        public static object Capture() { return null; }
    }
    public static class TakeoverJson {
        public static string Serialize(object v) { return null; }
        public static T Deserialize<T>(string s) where T : new() { return new T(); }
        public static object DeserializeObject(string s) { return null; }
    }
    public class Launch {}
    public class Snapshot {}
}
'@ -ErrorAction Stop
    Assert (-not (Test-CaelestiaDesktopTakeoverAssembly $incompleteDll)) 'DLL validation accepted an assembly missing 5-arg Run and MutexName.'
    $validDll = Join-Path $dllCheckDir 'DesktopTakeover.dll'
    Add-Type -Path (Join-Path $PSScriptRoot 'DesktopTakeover.cs') -OutputAssembly $validDll `
        -ReferencedAssemblies (Get-CaelestiaDesktopTakeoverReferences) -ErrorAction Stop
    Assert (Test-CaelestiaDesktopTakeoverAssembly $validDll) 'DLL validation rejected a valid compiled DesktopTakeover.dll.'
    Write-Output 'PASS supervisor DLL contract: incomplete assembly rejected; full DesktopTakeover.dll accepted.'

    # Scheme retry cooldown under PowerShell 7 outside UTC: a fresh UTC
    # Z-suffixed attemptedAt timestamp (which PS 7 ConvertFrom-Json parses as a
    # Utc DateTime) must suppress retries instead of reinterpreting as local
    # time.
    $cooldownProfile = Join-Path $root 'scheme-cooldown'
    $cooldownSchemeDir = Join-Path $cooldownProfile 'scheme'
    [IO.Directory]::CreateDirectory($cooldownSchemeDir) | Out-Null
    $cooldownPy = Join-Path $cooldownSchemeDir 'python.exe'
    [IO.File]::WriteAllText($cooldownPy, 'fixture')
    Set-CaelestiaSchemeInterpreter $cooldownProfile $cooldownPy
    $cooldownRev = Get-CaelestiaSchemeRevision $PSScriptRoot
    $cooldownIdentity = Get-CaelestiaSchemeIdentity $PSScriptRoot $cooldownRev
    $utcAttemptedAt = [DateTime]::UtcNow.AddMinutes(-1).ToString('o')
    Assert ($utcAttemptedAt.EndsWith('Z', [StringComparison]::Ordinal)) 'Cooldown fixture must use a Z-suffixed UTC timestamp.'
    [ordered]@{
        available = $false
        key = $cooldownIdentity.Id
        attemptedAt = $utcAttemptedAt
        message = 'synthetic failure'
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $cooldownSchemeDir 'provision-state.json') -Encoding UTF8
    $cooldownResult = & (Join-Path $PSScriptRoot 'Install-SchemeRuntime.ps1') -ProfileRoot $cooldownProfile -CliRevision $cooldownRev -RetryCooldownMinutes 360 |
        Select-Object -Last 1 | ConvertFrom-Json
    Assert ($cooldownResult.available -eq $false -and [string]$cooldownResult.message -match 'retry suppressed') `
        ('Scheme retry cooldown failed under PowerShell 7: ' + [string]$cooldownResult.message)
    Write-Output 'PASS scheme retry cooldown: UTC attemptedAt suppresses retries accurately outside UTC.'

    # Manifest powerShellMinimumVersion floor: a payload requiring a newer
    # PowerShell 7 version than installed must be refused rather than silently
    # falling back to 7.4.0.
    $floorRuntime = Join-Path $root 'floor-payload'
    [IO.Directory]::CreateDirectory($floorRuntime) | Out-Null
    [ordered]@{ product = 'caelestia-windows'; version = 1; powerShellMinimumVersion = '7.99.0' } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $floorRuntime 'install.json') -Encoding UTF8
    $floorRejected = $false
    try { $null = Get-CaelestiaPayloadPowerShellPath $floorRuntime } catch { $floorRejected = $true }
    Assert $floorRejected 'A payload requiring PowerShell 7.99.0 fell back to 7.4.0 instead of refusing.'
    [ordered]@{ product = 'caelestia-windows'; version = 1; powerShellMinimumVersion = '7.4.0' } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $floorRuntime 'install.json') -Encoding UTF8
    Assert ((Get-CaelestiaPayloadPowerShellPath $floorRuntime) -ceq (Get-CaelestiaPowerShellPath)) `
        'A payload declaring the 7.4.0 floor did not resolve PowerShell 7.'
    Write-Output 'PASS powershell minimum floor: payload powerShellMinimumVersion governs runtime selection.'

    # Rollback PS7 -> 5.1: the outgoing payload is current, so its Quit runs
    # on pwsh.exe in-process, while the relaunch task must schedule the
    # incoming legacy payload on powershell.exe.
    $downMarker = Join-Path $root 'down-quit-host.txt'
    [IO.File]::WriteAllText((Join-Path (Join-Path $upPrefix ('versions\' + (Read-CaelestiaInstall $upPrefix).current)) 'Start-Caelestia.ps1'),
        ('param([string]$Prefix, [string]$Command = "Start")' + "`n" +
         'if ($Command -eq "Quit") { [IO.File]::WriteAllText("' + $downMarker.Replace('\', '\\') + '", [string]$PSVersionTable.PSEdition) }'),
        [Text.UTF8Encoding]::new($false))
    $downTarget = [string](Read-CaelestiaInstall $upPrefix).previous
    $script:taskExecutes.Clear()
    $null = Switch-CaelestiaVersion $upPrefix $downTarget -Restart
    Assert ($script:taskExecutes.Count -ge 1) 'The rollback scheduled no launch task.'
    Assert ((Split-Path -Leaf $script:taskExecutes[$script:taskExecutes.Count - 1]) -ceq 'powershell.exe') `
        ('A rollback to a 5.1 payload scheduled the task on ' + $script:taskExecutes[$script:taskExecutes.Count - 1])
    Assert ((Get-Content -LiteralPath $downMarker -Raw).Trim() -ceq 'Core') `
        'Quitting the PS7 payload during rollback did not run on pwsh.exe.'
    Write-Output 'PASS host dispatch rollback: Quit ran the outgoing PS7 payload on pwsh.exe; the task runs the legacy payload on powershell.exe.'

    # The Run-value preflight measures the incoming payload's host path, not
    # the outgoing one. Upgrading 5.1 -> PS7 with a prefix whose PS7 command
    # cannot fit 260 characters refuses before activation and leaves the
    # existing 5.1 selector and Run entry untouched. 8.3 shortening is
    # disabled so the fixture runs on every volume.
    $savedShortPath2 = ${function:Get-CaelestiaShortPath}
    ${function:Get-CaelestiaShortPath} = { param([string]$Path) return '' }
    try {
        $candNameLength = 80 - $shortRoot.Length - 1
        Assert ($candNameLength -ge 4) 'TEMP is too deep for the candidate preflight fixture.'
        $candPrefix = Join-Path $shortRoot ('cd-' + ('c' * ($candNameLength - 3)))
        Assert ($candPrefix.Length -eq 80) 'The candidate fixture prefix has the wrong length.'
        [IO.Directory]::CreateDirectory($candPrefix) | Out-Null
        $candLegacy = New-HostRecordingPayload $candPrefix 'cand-legacy' (Join-Path $root 'cand-quit.txt') -Legacy
        $null = Install-CaelestiaVersion $candPrefix $candLegacy
        $candCurrent = (Read-CaelestiaInstall $candPrefix).current
        $candIntegration = Get-CaelestiaIntegration $candPrefix
        $candRunKey = Get-CaelestiaAutostartKey
        $candOldRun = '"' + (Get-WindowsPowerShellPath) +
            '" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' +
            (Join-Path $candPrefix 'Start-Caelestia.ps1') + '"'
        Assert ($candOldRun.Length -le 260) 'The candidate fixture''s existing Run value does not fit.'
        # The new PS7 command at this prefix exceeds 260 once shortening is off.
        # Pin the incoming host to the Store-length alias so the length
        # condition holds no matter which pwsh this machine resolved.
        $savedCandPwsh = ${function:Get-CaelestiaPowerShellPath}
        $storeHostPath = Join-Path (Get-CaelestiaOsLocalAppData) 'Microsoft\WindowsApps\Microsoft.PowerShell_8wekyb3d8bbwe\pwsh.exe'
        ${function:Get-CaelestiaPowerShellPath} = { param([version]$MinimumVersion = [version]'7.4.0') return $storeHostPath }
        try {
            Assert ((Get-CaelestiaLaunchCommand $candPrefix 'start' -RuntimePrefix (New-HostRecordingPayload $candPrefix 'cand-new' (Join-Path $root 'cand-quit2.txt'))).CommandLine.Length -gt 260) `
                'The candidate fixture''s PS7 Run command fits; the fixture cannot reproduce the refusal.'
        } finally { ${function:Get-CaelestiaPowerShellPath} = $savedCandPwsh }
        New-CaelestiaRegistryKey $candRunKey
        New-ItemProperty -Path $candRunKey -Name $candIntegration.RunName -PropertyType String `
            -Value $candOldRun -Force | Out-Null
        try {
            $beforeVersions = @(Get-ChildItem -LiteralPath (Join-Path $candPrefix 'versions') -Directory).Count
            $candNew = New-HostRecordingPayload $candPrefix 'cand-new' (Join-Path $root 'cand-quit3.txt')
            # The install must measure the incoming PS7 host (Store-length
            # here), not the outgoing 5.1 one, so pin the host during it.
            ${function:Get-CaelestiaPowerShellPath} = { param([version]$MinimumVersion = [version]'7.4.0') return $storeHostPath }
            try {
            $failed = $false
            try { $null = Install-CaelestiaVersion $candPrefix $candNew }
            catch { $failed = $true }
            } finally { ${function:Get-CaelestiaPowerShellPath} = $savedCandPwsh }
            Assert $failed 'An upgrade whose PS7 Run value exceeds 260 characters was accepted.'
            Assert ((Read-CaelestiaInstall $candPrefix).current -eq $candCurrent) 'A refused candidate upgrade changed the selected version.'
            Assert (@(Get-ChildItem -LiteralPath (Join-Path $candPrefix 'versions') -Directory).Count -eq $beforeVersions) 'A refused candidate upgrade published a version.'
            $candKept = Get-ItemProperty -LiteralPath $candRunKey -Name $candIntegration.RunName -ErrorAction SilentlyContinue
            Assert ($null -ne $candKept -and [string]$candKept.($candIntegration.RunName) -eq $candOldRun) 'A refused candidate upgrade changed the existing 5.1 Run value.'
        } finally {
            Remove-ItemProperty -LiteralPath $candRunKey -Name $candIntegration.RunName -ErrorAction SilentlyContinue
        }

        # A real default-length prefix with 8.3 unavailable: the Store alias
        # host path is long enough to refuse, while the short MSI path fits.
        # Both are measured against the incoming payload, and a refusal leaves
        # every existing entry untouched.
        $realPrefix = Join-Path $shortRoot ('df-' + ('d' * ($candNameLength - 3)))
        Assert ($realPrefix.Length -eq 80) 'The default-length fixture prefix has the wrong length.'
        [IO.Directory]::CreateDirectory($realPrefix) | Out-Null
        $realLegacy = New-HostRecordingPayload $realPrefix 'df-legacy' (Join-Path $root 'df-quit.txt') -Legacy
        $null = Install-CaelestiaVersion $realPrefix $realLegacy
        $realIntegration = Get-CaelestiaIntegration $realPrefix
        $realRunKey = Get-CaelestiaAutostartKey
        $realOldRun = '"' + (Get-WindowsPowerShellPath) +
            '" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' +
            (Join-Path $realPrefix 'Start-Caelestia.ps1') + '"'
        New-CaelestiaRegistryKey $realRunKey
        New-ItemProperty -Path $realRunKey -Name $realIntegration.RunName -PropertyType String `
            -Value $realOldRun -Force | Out-Null
        try {
            # Short MSI-length host: fits without any 8.3 name.
            $savedPwsh = ${function:Get-CaelestiaPowerShellPath}
            $msihost = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
            ${function:Get-CaelestiaPowerShellPath} = { param([version]$MinimumVersion = [version]'7.4.0') return $msihost }
            try {
                $null = Install-CaelestiaVersion $realPrefix (New-HostRecordingPayload $realPrefix 'df-new' (Join-Path $root 'df-quit2.txt'))
                Assert ((Get-CaelestiaAutostartValue $realPrefix -RuntimePrefix (Resolve-CaelestiaRuntimePrefix $realPrefix)).Length -le 260) `
                    'A default-length prefix Run value with the MSI host path exceeded 260 characters.'
            } finally { ${function:Get-CaelestiaPowerShellPath} = $savedPwsh }

            # Store-length host on a fresh prefix: the command cannot fit and
            # the install refuses before registering anything.
            $storeHost = Join-Path (Get-CaelestiaOsLocalAppData) 'Microsoft\WindowsApps\Microsoft.PowerShell_8wekyb3d8bbwe\pwsh.exe'
            $longStorePrefix = Join-Path $shortRoot ('st-' + ('s' * ($candNameLength - 3)))
            [IO.Directory]::CreateDirectory($longStorePrefix) | Out-Null
            $storeLegacy = New-HostRecordingPayload $longStorePrefix 'st-legacy' (Join-Path $root 'st-quit.txt') -Legacy
            $null = Install-CaelestiaVersion $longStorePrefix $storeLegacy
            $storeIntegration = Get-CaelestiaIntegration $longStorePrefix
            $storeOldRun = '"' + (Get-WindowsPowerShellPath) +
                '" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' +
                (Join-Path $longStorePrefix 'Start-Caelestia.ps1') + '"'
            New-ItemProperty -Path $realRunKey -Name $storeIntegration.RunName -PropertyType String `
                -Value $storeOldRun -Force | Out-Null
            ${function:Get-CaelestiaPowerShellPath} = { param([version]$MinimumVersion = [version]'7.4.0') return $storeHost }
            try {
                $storeFailed = $false
                try { $null = Install-CaelestiaVersion $longStorePrefix (New-HostRecordingPayload $longStorePrefix 'st-new' (Join-Path $root 'st-quit2.txt')) }
                catch { $storeFailed = $true }
                Assert $storeFailed 'A Store-length host Run value that cannot fit was accepted.'
                $storeKept = Get-ItemProperty -LiteralPath $realRunKey -Name $storeIntegration.RunName -ErrorAction SilentlyContinue
                Assert ($null -ne $storeKept -and [string]$storeKept.($storeIntegration.RunName) -eq $storeOldRun) 'A refused Store-length upgrade changed the existing Run value.'
            } finally {
                ${function:Get-CaelestiaPowerShellPath} = $savedPwsh
                Remove-ItemProperty -LiteralPath $realRunKey -Name $storeIntegration.RunName -ErrorAction SilentlyContinue
            }
        } finally {
            Remove-ItemProperty -LiteralPath $realRunKey -Name $realIntegration.RunName -ErrorAction SilentlyContinue
        }
        Write-Output 'PASS run-value preflight host: preflight measures the incoming payload host for upgrade and rollback; MSI-length fits, Store-length refuses cleanly.'
    } finally {
        Set-Item -Path function:Get-CaelestiaShortPath -Value $savedShortPath2
    }

    # Fallback ordering: legacy migration backups are never preferred over a
    # real timestamped or semantic-versioned payload merely because 'l' sorts
    # after digits in plain descending text order.
    $orderPrefix = Join-Path $root 'version-order'
    [IO.Directory]::CreateDirectory((Join-Path $orderPrefix 'versions')) | Out-Null
    foreach ($id in @('legacy-20200101', '0.9.9', '1.2.3', '20240101T000000Z-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-bbbbbbbb')) {
        $runtime = Join-Path $orderPrefix "versions\$id"
        [IO.Directory]::CreateDirectory($runtime) | Out-Null
        [IO.File]::WriteAllText((Join-Path $runtime 'qs.exe'), $id)
        [ordered]@{
            product = 'caelestia-windows'; version = 1; prefix = $runtime
            profile = (Join-Path $root 'profile'); installId = 'version-test'
            installRoot = $orderPrefix; versionId = $id
            executableSha256 = (Get-FileHash -LiteralPath (Join-Path $runtime 'qs.exe') -Algorithm SHA256).Hash
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $runtime 'install.json') -Encoding UTF8
    }
    $timestampedOrderId = '20240101T000000Z-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-bbbbbbbb'
    Assert ((Select-CaelestiaExistingVersion $orderPrefix) -eq $timestampedOrderId) 'Fallback ordering did not choose the newest timestamped payload.'
    Assert ((Select-CaelestiaExistingVersion $orderPrefix @($timestampedOrderId)) -eq '1.2.3') 'Fallback ordering chose legacy-* over a semantic version.'
    Assert ((Select-CaelestiaExistingVersion $orderPrefix @($timestampedOrderId, '1.2.3')) -eq '0.9.9') 'Fallback ordering skipped the next semantic version.'
    Assert ((Select-CaelestiaExistingVersion $orderPrefix @($timestampedOrderId, '1.2.3', '0.9.9')) -eq 'legacy-20200101') 'Fallback ordering did not retain legacy-* as the last resort.'
    Write-Output 'PASS version ordering: timestamped and SemVer payloads outrank legacy-* migration backups.'

    # BOM-less UTF-8 manifests under inbox Windows PowerShell 5.1. PowerShell
    # 5.1's default decoding is the ANSI code page, so every JSON read in the
    # release verifier must name -Encoding UTF8 explicitly. Prove it: write a
    # release.json without a BOM holding non-ASCII metadata, then have real
    # powershell.exe read it through the verifier's own AST.
    $utf8Manifest = Join-Path $root 'utf8-release.json'
    # Real non-ASCII bytes built from code points keep this script ASCII-safe
    # while still proving the decoder: without -Encoding UTF8, 5.1 reads the
    # multi-byte sequences as ANSI and mangles them.
    $nonAscii = 'C:\ZqApps\Ch' + [char]0x00E2 + 'telain ' + [char]0x03A9 + '\caelestia-' + [char]0x5237 + [char]0x6F06
    [IO.File]::WriteAllText($utf8Manifest,
        ('{"schema":"caelestia-windows-release","version":1,"releaseId":"' + $nonAscii.Replace('\', '\\') + '","files":[]}'),
        [Text.UTF8Encoding]::new($false))
    Assert (([IO.File]::ReadAllBytes($utf8Manifest))[0] -ne 0xEF) 'The fixture wrote a BOM.'
    $verifierSource = Join-Path $PSScriptRoot 'Install-CaelestiaRelease.ps1'
    $readUnder51 = @'
param([string]$Verifier, [string]$Manifest)
$ErrorActionPreference = 'Stop'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($Verifier, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'Verifier does not parse under 5.1.' }
# The verifier reads release.json with Get-Content -Encoding UTF8. Without the
# flag, 5.1 decodes BOM-less UTF-8 as ANSI and mangles non-ASCII metadata.
$source = Get-Content -LiteralPath $Verifier -Raw
if ($source -notmatch 'Get-Content -LiteralPath \(Join-Path \$Root ''release\.json''\) -Raw -Encoding UTF8') {
    throw 'The release.json read lost -Encoding UTF8.'
}
# Careful: the [string]$Manifest parameter's type constraint would coerce a
# PSCustomObject back to string; keep the parsed object in a fresh variable.
$parsed = Get-Content -LiteralPath $Manifest -Raw -Encoding UTF8 | ConvertFrom-Json
# Use ASCII transport so this tests JSON decoding, not the inherited console code page.
Write-Output ([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($parsed.releaseId)))
'@
    $readScriptPath = Join-Path $root 'read-utf8.ps1'
    [IO.File]::WriteAllText($readScriptPath, $readUnder51, [Text.UTF8Encoding]::new($false))
    $powershell51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $readOutput = & $powershell51 -NoProfile -NonInteractive -ExecutionPolicy Bypass `
        -File $readScriptPath -Verifier $verifierSource -Manifest $utf8Manifest 2>&1 | Out-String
    Assert ($LASTEXITCODE -eq 0) ('The 5.1 manifest read failed: ' + $readOutput)
    $decoded = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($readOutput.Trim()))
    Assert ($decoded -ceq $nonAscii) 'Inbox Windows PowerShell 5.1 mangled the BOM-less UTF-8 manifest metadata.'
    Write-Output 'PASS manifest encoding: a BOM-less UTF-8 release.json with non-ASCII metadata reads accurately under powershell.exe 5.1.'
    }
    if (Test-VersionedInstallSection 'edge-cases') {
        & (Join-Path $PSScriptRoot 'Test-InstallerUpdateEdgeCases.ps1')
    }
} finally {
    if (Test-Path -LiteralPath $script:registryTestRoot) {
        $registryItem = Get-Item -LiteralPath $script:registryTestRoot
        $expected = 'HKEY_CURRENT_USER\Software\CaelestiaWindowsTests\' + $script:registryTestId
        if ($registryItem.Name -ne $expected) { throw 'Unsafe test registry cleanup.' }
        Remove-Item -LiteralPath $script:registryTestRoot -Recurse -Force
    }
    $safe = Resolve-CaelestiaDirectory $root
    $shortSafe = Resolve-CaelestiaDirectory $shortRoot
    $tempRoot = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
    if ((Split-Path -Parent $safe) -ne $tempRoot -or
        (Split-Path -Leaf $safe) -notlike 'caelestia-version-test-*' -or
        (Split-Path -Parent $shortSafe) -ne $tempRoot -or
        (Split-Path -Leaf $shortSafe) -notlike 'cvt-*') { throw 'Unsafe test cleanup.' }
    Assert-CaelestiaNoReparsePoints $safe
    Assert-CaelestiaNoReparsePoints $shortSafe
    # A cleanup problem is reported, but must not hide the failure that got us here.
    foreach ($directory in @($safe, $shortSafe)) {
        try { Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction Stop }
        catch { Write-Warning "Test directory was not fully deleted: $directory" }
    }
}
exit 0
