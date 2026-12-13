#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [string]$BuildRoot, [int]$TimeoutMs = 50000)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
. "$PSScriptRoot\Caelestia-InstallCommon.ps1"
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$root = Join-Path $tempRoot ('caelestia-file-manager-fixture-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
$ownedStage = Enter-QmlSharedStage
$residentProcess = $null
$brokerLog = Join-Path $root 'broker.log'
$result = $null
try {
    # A space- and Unicode-bearing executable path proves direct process launch.
    # The fake implements only Arke's one-shot stdin/stdout protocol.
    $fakeDirectory = Join-Path $root ('Arke ' + [char]0x00dc + 'nicode Dir')
    New-Item -ItemType Directory -Path $fakeDirectory | Out-Null
    $fake = Join-Path $fakeDirectory 'arke.exe'
    New-CaelestiaTestExecutable $fake @'
using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;
public static class FakeArke {
    private static void WriteJson(string text) { Console.WriteLine(text); Console.Out.Flush(); }
    private static int Resident() {
        string pidPath = Environment.GetEnvironmentVariable("ARKE_FAKE_RESIDENT_PID");
        if (!string.IsNullOrEmpty(pidPath)) File.WriteAllText(pidPath, Process.GetCurrentProcess().Id.ToString());
        Thread.Sleep(TimeSpan.FromMinutes(2));
        return 0;
    }
    private static void StartResident() {
        ProcessStartInfo start = new ProcessStartInfo();
        start.FileName = Process.GetCurrentProcess().MainModule.FileName;
        start.Arguments = "--resident";
        start.UseShellExecute = true;
        start.WindowStyle = ProcessWindowStyle.Hidden;
        Process.Start(start);
    }
    public static int Main(string[] args) {
        try {
            if (args.Length == 1 && args[0] == "--resident") return Resident();
            string commandLineLog = Environment.GetEnvironmentVariable("ARKE_FAKE_COMMAND_LINE_LOG");
            if (!string.IsNullOrEmpty(commandLineLog)) File.AppendAllText(commandLineLog, args.Length + ":" + string.Join("|", args) + "\n");
            if (args.Length != 2 || args[0] != "--api" || args[1] != "-") return 3;
            Console.InputEncoding = new UTF8Encoding(false);
            Console.OutputEncoding = new UTF8Encoding(false);
            string input = Console.In.ReadToEnd();
            string log = Environment.GetEnvironmentVariable("ARKE_FAKE_LOG");
            if (!string.IsNullOrEmpty(log)) File.AppendAllText(log, input.TrimEnd() + "\n");
            if (input.Contains("reject-marker")) { WriteJson("{\"v\":1,\"error\":{\"code\":\"not_found\",\"message\":\"missing\"}}"); return 1; }
            if (input.Contains("malformed-marker")) { WriteJson("not json"); return 0; }
            if (input.Contains("resident-marker")) StartResident();
            if (input.Contains("hang-marker")) {
                string survival = Environment.GetEnvironmentVariable("ARKE_FAKE_SURVIVAL");
                if (!string.IsNullOrEmpty(survival)) {
                    Thread writer = new Thread(delegate() {
                        try { Thread.Sleep(700); File.AppendAllText(survival, "alive\n"); } catch { }
                    });
                    writer.IsBackground = true;
                    writer.Start();
                }
                Thread.Sleep(Timeout.Infinite);
            }
            WriteJson("{\"v\":1,\"ok\":true}");
            return 0;
        } catch { return 4; }
    }
}
'@
    $log = Join-Path $root 'requests.jsonl'
    $commandLineLog = Join-Path $root 'command-lines.txt'
    $survival = Join-Path $root 'hang-survived.txt'
    $residentPid = Join-Path $root 'resident.pid'
    $shellConfig = @{ windows = @{ fileManager = @{
        preferred = 'windows'
        arkePath = ($fake -replace '\\', '/')
    } } } | ConvertTo-Json -Compress -Depth 5
    $result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name file-manager -ShellFixture -UseQuickshell `
        -Sources @('windows/tests/FileManagerTest.qml') -FixtureFile 'windows/tests/FileManagerTest.qml' `
        -Marker CAELESTIA_FILE_MANAGER -MinimumAssertions 45 -TimeoutMs $TimeoutMs -ShellConfig $shellConfig `
        -Environment @{
            CAELESTIA_SHELL_LIVE = '1'
            ARKE_FAKE_LOG = $log
            ARKE_FAKE_BROKER_LOG = $brokerLog
            ARKE_FAKE_COMMAND_LINE_LOG = $commandLineLog
            ARKE_FAKE_SURVIVAL = $survival
            ARKE_FAKE_RESIDENT_PID = $residentPid
        }
    $result | ConvertTo-Json -Depth 8
    if (-not $result.passed) { throw "File manager fixture failed. See $($result.stdout) and $($result.stderr)." }
    $deadline = [DateTime]::UtcNow.AddSeconds(5)
    while (-not (Test-Path -LiteralPath (Join-Path $root 'resident.pid') -PathType Leaf) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 50 }
    if (-not (Test-Path -LiteralPath (Join-Path $root 'resident.pid') -PathType Leaf)) { throw 'The fake resident did not report its process id after shell exit.' }
    $residentId = [int](Get-Content -LiteralPath (Join-Path $root 'resident.pid') -Raw).Trim()
    $residentProcess = Get-Process -Id $residentId -ErrorAction SilentlyContinue
    if ($null -eq $residentProcess) { throw 'The fake resident descendant was not alive after the fixture shell exited.' }
    if ($residentProcess.Path -and ([IO.Path]::GetFullPath($residentProcess.Path) -ne [IO.Path]::GetFullPath($fake))) {
        throw 'The surviving process id belongs to a different executable; refusing cleanup.'
    }
    $residentProcess.Kill()
    if (-not $residentProcess.WaitForExit(5000)) { throw 'The fake resident did not exit during explicit cleanup.' }
    if (Test-Path -LiteralPath $survival -PathType Leaf) { throw 'The timed-out fake API client survived long enough to write its marker.' }
    if (-not (Test-Path -LiteralPath $commandLineLog -PathType Leaf)) { throw 'The fake Arke command-line journal is missing.' }
    $commandLines = @((Get-Content -LiteralPath $commandLineLog))
    if ($commandLines.Count -ne 7) { throw "The fake Arke executable launched $($commandLines.Count) times instead of 7." }
    foreach ($line in $commandLines) {
        if ($line -cne '2:--api|-') { throw "Fake Arke was not launched with exactly '--api -': $line" }
        if ($line -match 'Work Dir|snowman|marker|server\\share') { throw "A target path appeared on the fake Arke command line: $line" }
    }
} catch {
    if ($result) {
        Select-String -LiteralPath $result.stdout,$result.stderr -SimpleMatch 'ARKE_EXPECTED_RESULT' |
            ForEach-Object { Write-Host $_.Line }
    }
    if (Test-Path -LiteralPath $brokerLog) {
        Write-Host ([IO.File]::ReadAllText($brokerLog))
    } else {
        Write-Host 'No broker startup recorded.'
    }
    throw
} finally {
    if ($null -ne $residentProcess) {
        try {
            if (-not $residentProcess.HasExited) { $residentProcess.Kill(); $null = $residentProcess.WaitForExit(2000) }
        } catch { }
    } elseif (Test-Path -LiteralPath (Join-Path $root 'resident.pid') -PathType Leaf) {
        try {
            $leftover = Get-Process -Id ([int](Get-Content -LiteralPath (Join-Path $root 'resident.pid') -Raw).Trim()) -ErrorAction SilentlyContinue
            if ($null -ne $leftover -and (-not $leftover.Path -or $leftover.Path -like '*caelestia-file-manager-fixture-*')) {
                $leftover.Kill()
                $null = $leftover.WaitForExit(2000)
            }
        } catch { }
    }
    Exit-QmlSharedStage $ownedStage
    $resolved = [IO.Path]::GetFullPath($root)
    if ($resolved.StartsWith($tempRoot + '\', [StringComparison]::OrdinalIgnoreCase) -and (Split-Path -Leaf $resolved) -like 'caelestia-file-manager-fixture-*') {
        Remove-QmlFixtureTree $resolved
        if (Test-Path -LiteralPath $resolved) { throw "The disposable file-manager fixture tree remains at $resolved." }
    }
}
