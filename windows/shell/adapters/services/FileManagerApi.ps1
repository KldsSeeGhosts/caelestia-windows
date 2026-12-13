#requires -Version 5.1
# Detached because attached Quickshell helpers join the shell's kill-on-close
# job, while startDetached cannot pipe Arke's stdin/stdout back to QML.
$ErrorActionPreference = 'Stop'
$temp = [IO.Path]::GetTempPath()
$utf8 = New-Object System.Text.UTF8Encoding($false, $true)
$resultPath = [Environment]::GetEnvironmentVariable('CAELESTIA_ARKE_RESULT')
$requestId = [Environment]::GetEnvironmentVariable('CAELESTIA_ARKE_ID')
function Trace-Fixture([string]$Event) {
    if (!$env:ARKE_FAKE_BROKER_LOG) { return }
    try {
        [IO.File]::AppendAllText($env:ARKE_FAKE_BROKER_LOG, "$([DateTime]::UtcNow.ToString('o')) $Event $resultPath`n")
    } catch { }
}
Trace-Fixture 'started'
function Write-Result([hashtable]$Result) {
    if ([string]::IsNullOrEmpty($resultPath)) { return }
    $Result.v = 1
    $Result.id = $requestId
    $temporary = "$resultPath.tmp$PID"
    try {
        $parent = Split-Path -Parent $resultPath
        if ($parent) { [IO.Directory]::CreateDirectory($parent) | Out-Null }
        [IO.File]::WriteAllText($temporary, (ConvertTo-Json $Result -Compress -Depth 4), $utf8)
        Move-Item -LiteralPath $temporary -Destination $resultPath -Force
        Trace-Fixture 'published'
    } catch { Trace-Fixture "write failed: $($_.Exception.Message)" }
}
$executable = [Environment]::GetEnvironmentVariable('CAELESTIA_ARKE_EXE')
$payload = [Environment]::GetEnvironmentVariable('CAELESTIA_ARKE_PAYLOAD')
$timeoutMs = 5000
try { $timeoutMs = [Math]::Max(100, [Math]::Min(30000, [int][Environment]::GetEnvironmentVariable('CAELESTIA_ARKE_TIMEOUT'))) } catch { }
if ([string]::IsNullOrEmpty($executable) -or [string]::IsNullOrEmpty($payload) -or -not (Test-Path -LiteralPath $executable -PathType Leaf)) {
    Write-Result @{ state = 'start-failed'; stdout = ''; exitCode = -1; complete = $false; timedOut = $false; truncated = $false; writeFailed = $false }
    return
}
$startInfo = New-Object System.Diagnostics.ProcessStartInfo -Property @{
    FileName = $executable; Arguments = '--api -'; UseShellExecute = $false; WorkingDirectory = $temp; CreateNoWindow = $true
    RedirectStandardInput = $true; RedirectStandardOutput = $true; StandardOutputEncoding = $utf8
}
foreach ($name in @('CAELESTIA_ARKE_EXE', 'CAELESTIA_ARKE_PAYLOAD', 'CAELESTIA_ARKE_RESULT', 'CAELESTIA_ARKE_ID', 'CAELESTIA_ARKE_TIMEOUT')) {
    [void]$startInfo.EnvironmentVariables.Remove($name)
}
$process = New-Object System.Diagnostics.Process
$process.StartInfo = $startInfo
try { $started = $process.Start() } catch { $started = $false }
if (-not $started) {
    try { $process.Dispose() } catch { }
    Write-Result @{ state = 'start-failed'; stdout = ''; exitCode = -1; complete = $false; timedOut = $false; truncated = $false; writeFailed = $false }
    return
}
$writeFailed = $false
try {
    $bytes = $utf8.GetBytes($payload + "`n")
    $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $process.StandardInput.Close()
} catch { $writeFailed = $true }
$maxOutput = 16384
$text = New-Object System.Text.StringBuilder
$buffer = New-Object char[] 4096
$readTask = $process.StandardOutput.ReadAsync($buffer, 0, $buffer.Length)
$complete = $false
$truncated = $false
$timedOut = $false
$watch = [Diagnostics.Stopwatch]::StartNew()
while ($true) {
    if ($readTask.IsCompleted) {
        if ($readTask.IsFaulted -or $readTask.IsCanceled) { break }
        $count = [int]$readTask.Result
        if ($count -eq 0) { $complete = $true; break }
        $take = [Math]::Max(0, [Math]::Min($count, $maxOutput - $text.Length))
        if ($take -gt 0) { [void]$text.Append($buffer, 0, $take) }
        if ($take -lt $count) { $truncated = $true; break }
        $readTask = $process.StandardOutput.ReadAsync($buffer, 0, $buffer.Length)
    }
    if ($watch.ElapsedMilliseconds -ge $timeoutMs) { $timedOut = $true; break }
    Start-Sleep -Milliseconds 10
}
if (($timedOut -or $truncated) -and -not $process.HasExited) { try { $process.Kill() } catch { } }
try { [void]$process.WaitForExit(500) } catch { }
$exitCode = -1
try { if ($process.HasExited) { $exitCode = $process.ExitCode } } catch { }
try { $process.Dispose() } catch { }
Write-Result @{ state = 'done'; stdout = $text.ToString(); exitCode = $exitCode; complete = $complete; timedOut = $timedOut; truncated = $truncated; writeFailed = $writeFailed }
