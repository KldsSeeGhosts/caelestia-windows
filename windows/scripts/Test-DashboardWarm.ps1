[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [string]$BuildRoot,
    # How long each closed state is counted. Use 60000 for measurements.
    [ValidateRange(2500, 120000)][int]$ClosedMs = 2500
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
# The production drawer window, offscreen, with a synthetic player and a
# weather service that only counts requests.
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name dashboard-warm -ShellFixture -UseQuickshell `
    -FakeDirectories @('windows/tests/fakes/dashboard-media', 'windows/tests/fakes/dashboard-warm') `
    -Sources @('windows/tests/DashboardWarmTest.qml') -FixtureFile 'windows/tests/DashboardWarmTest.qml' `
    -Marker CAELESTIA_DASHBOARD_WARM -MinimumAssertions 120 -TimeoutMs (90000 + 5 * $ClosedMs) `
    -Environment @{ CAELESTIA_WINDOWS_MEDIA = '1'; CAELESTIA_DASHBOARD_WARM_CLOSED_MS = [string]$ClosedMs }
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Dashboard warm-up fixture failed. See $($result.stdout) and $($result.stderr)." }
