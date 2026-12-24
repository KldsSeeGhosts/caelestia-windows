[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [string]$BuildRoot
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name lock-screen `
    -Sources @('windows/services/lock/LockScreenService.qml',
        'windows/services/lock/LockScreenServiceTest.qml') `
    -FixtureFile 'windows/services/lock/LockScreenServiceTest.qml' -Marker CAELESTIA_LOCK_FIXTURE -MinimumAssertions 70

# The asynchronous QML fixture covers state transitions. These structural
# checks pin the native and supervisor boundaries it cannot execute offscreen.
$nativeSource = Get-Content -LiteralPath (Join-Path $repoRoot 'plugin\src\Caelestia\Windows\Lock\windowslock.cpp') -Raw
$inputHeader = Get-Content -LiteralPath (Join-Path $repoRoot 'plugin\src\Caelestia\Windows\Lock\lockinput.hpp') -Raw
$serviceSource = Get-Content -LiteralPath (Join-Path $repoRoot 'windows\services\lock\LockScreenService.qml') -Raw
$supervisorSource = Get-Content -LiteralPath (Join-Path $repoRoot 'windows\scripts\DesktopTakeover.cs') -Raw
$structural = [ordered]@{
    nativeVerifiesInteractively = $nativeSource -match 'LOGON32_LOGON_INTERACTIVE'
    nativeZeroesPassword = $nativeSource -match 'SecureZeroMemory'
    hookSwallowsWin = $inputHeader -match 'VK_LWIN' -and $inputHeader -match 'VK_RWIN'
    hookSwallowsTaskSwitch = $inputHeader -match 'VK_TAB' -and $inputHeader -match 'VK_ESCAPE' -and $inputHeader -match 'VK_F4'
    nativeScansTaskManager = $nativeSource -match 'CreateToolhelp32Snapshot' -and $nativeSource -match 'taskmgr\.exe'
    nativeChecksForegroundOwner = $nativeSource -match 'GetForegroundWindow' -and $nativeSource -match 'lockWindowHandles' -and $nativeSource -match 'GetAncestor' -and $nativeSource -match 'caelestia-lock-surface' -and $nativeSource -match 'contentItem\(\)' -and $nativeSource -match 'childItems\(\)'
    nativeSeparatesMarkerCleanup = $nativeSource -match 'removeRecoveryMarker' -and $nativeSource -match 'bool WindowsSessionLock::endLock\(\)'
    serviceUsesShortWatchdog = $serviceSource -match 'watchdogIntervalMilliseconds:\s*250' -and $serviceSource -match 'foregroundLossMilliseconds:\s*1000'
    serviceHandsOffTaskManager = $serviceSource -match 'secureHandoff\("task-manager"\)'
    serviceHandsOffForegroundLoss = $serviceSource -match 'secureHandoff\("foreground"\)'
    serviceVerificationFailsClosed = $serviceSource -match 'verificationTimeoutMilliseconds:\s*10000' -and $serviceSource -match 'verification-timeout' -and $serviceSource -match 'secureHandoff\("verification"\)'
    serviceRetriesMarkerCleanup = $serviceSource -match 'markerRetryTimer' -and $serviceSource -match 'removeRecoveryMarker\(\)'
    nativeHasNoTaskManagerPolicy = $nativeSource -notmatch 'DisableTaskMgr' -and $nativeSource -notmatch 'Policies\\System'
    supervisorHasNoTaskManagerPolicy = $supervisorSource -notmatch 'DisableTaskMgr'
    supervisorRecoversOnChildExit = $supervisorSource -match 'LockRecovery\.RecoverForStateDirectory\(launch\.StateDirectory\)'
    supervisorRecoversOnEveryFinish = $supervisorSource -match 'void Finish\(string phase, int code\) \{\s*LockRecovery\.RecoverForStateDirectory\(launch\.StateDirectory\);'
    supervisorCallsRealLock = $supervisorSource -match 'LockWorkStation\(\)'
    supervisorConsumesCrashMarker = $supervisorSource -match 'markerRemoved'
}
$failures = @($structural.Keys | Where-Object { -not $structural[$_] })
$result.structural = $structural
$result.structuralFailures = $failures
$result.passed = $result.passed -and $failures.Count -eq 0
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Lock fixture failed. See $($result.stdout) and $($result.stderr)." }
