[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [Parameter(Mandatory)][string]$BuildRoot)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$ownedStage = Enter-QmlSharedStage
try {
    $result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name per-monitor-fullscreen -ShellFixture -UseQuickshell `
        -FakeDirectories @('windows/tests/fakes/fullscreen') `
        -Sources @('windows/tests/PerMonitorFullscreenTest.qml') -FixtureFile 'windows/tests/PerMonitorFullscreenTest.qml' `
        -Marker CAELESTIA_PER_MONITOR_FULLSCREEN -MinimumAssertions 23 -TimeoutMs 30000
    $result | ConvertTo-Json -Depth 8
    if (-not $result.passed) { throw "Per-monitor fullscreen fixture failed. See $($result.stderr)." }

    $drawerInput = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name fullscreen-drawer-input -ShellFixture -UseQuickshell `
        -FakeDirectories @('windows/tests/fakes/fullscreen') `
        -Sources @('windows/tests/FullscreenDrawerInputTest.qml', 'windows/tests/FullscreenDrawerScreens.json') `
        -FixtureFile 'windows/tests/FullscreenDrawerInputTest.qml' `
        -Environment @{ QT_QPA_PLATFORM = 'offscreen:configfile=FullscreenDrawerScreens.json' } `
        -Marker CAELESTIA_FULLSCREEN_DRAWER_INPUT -MinimumAssertions 58 -TimeoutMs 30000
    $drawerInput | ConvertTo-Json -Depth 8
    if (-not $drawerInput.passed) { throw "Fullscreen drawer input fixture failed. See $($drawerInput.stderr)." }
} finally {
    Exit-QmlSharedStage $ownedStage
}
