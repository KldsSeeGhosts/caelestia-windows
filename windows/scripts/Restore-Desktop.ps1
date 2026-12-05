[CmdletBinding()]
param(
    # Optional exact snapshot, when the supervisor itself was terminated.
    [string]$SnapshotPath,
    # Profile-scoped Quit already stopped its verified supervisor. Never signal
    # a different profile that may have acquired the session in the meantime.
    [switch]$InactiveOnly,
    [switch]$RestartExplorer,
    # Override profile discovery for a custom installation.
    [string]$ProfileRoot
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Caelestia-InstallCommon.ps1')
Import-CaelestiaDesktopTakeover -ScriptRoot $PSScriptRoot
$ownership = $null
$acquired = $false
try {
    if (-not $InactiveOnly) {
        [Caelestia.Takeover.Supervisor]::RecoverActive()
    }
    # Keep another supervisor from acquiring the desktop during recovery.
    $ownership = [Threading.Mutex]::new($false, [Caelestia.Takeover.Supervisor]::MutexName)
    try { $acquired = $ownership.WaitOne(0) } catch [Threading.AbandonedMutexException] { $acquired = $true }
    if (-not $acquired) { throw 'Another desktop supervisor owns this session; leaving its desktop untouched.' }
    if ($RestartExplorer) {
        # Explicit opt-in only, and only for this logon session. Fast user
        # switching and remote sessions can each own an explorer.exe with the
        # same image name; killing all of them would sign another user out of
        # their shell. AccessDenied from another session is filtered before
        # Stop-Process rather than treated as this session's failure.
        $sessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId
        foreach ($explorer in @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $sessionId })) {
            try { Stop-Process -InputObject $explorer -Force -ErrorAction Stop }
            catch { Write-Warning "Could not stop Explorer PID $($explorer.Id): $($_.Exception.Message)" }
        }
        Start-Process explorer.exe
        Start-Sleep -Seconds 3
    }
    $discoveredSnapshot = -not $SnapshotPath
    if ($discoveredSnapshot) {
        if (-not $ProfileRoot) { $ProfileRoot = $env:CAELESTIA_PROFILE_ROOT }
        if (-not $ProfileRoot) {
            $prefix = if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'install.json') -PathType Leaf) {
                $PSScriptRoot
            } else { Join-Path $env:LOCALAPPDATA 'Programs\caelestia-windows' }
            if (Test-Path -LiteralPath (Join-Path $prefix 'install.json') -PathType Leaf) {
                $ProfileRoot = (Read-CaelestiaInstall $prefix).profile
            }
            if (-not $ProfileRoot) { $ProfileRoot = Join-Path $env:LOCALAPPDATA 'caelestia-windows' }
        }
        $SnapshotPath = [Caelestia.Takeover.Supervisor]::FindUnrestoredSnapshot((Join-Path $ProfileRoot 'runtime'))
    }
    $snapshot = $null
    if ($SnapshotPath) {
        $snapshot = [Caelestia.Takeover.Native]::LoadSnapshot($SnapshotPath)
    }
    [Caelestia.Takeover.Native]::Restore($snapshot, 0)
    if ($discoveredSnapshot -and $SnapshotPath -and -not [Caelestia.Takeover.Native]::ExplorerWorkDeferred) {
        Move-Item -LiteralPath $SnapshotPath -Destination ($SnapshotPath + '.restored')
    }
    [Caelestia.Takeover.Native]::Capture() | ConvertTo-Json -Depth 6
} finally {
    if ($acquired) { $ownership.ReleaseMutex() }
    if ($ownership) { $ownership.Dispose() }
}
