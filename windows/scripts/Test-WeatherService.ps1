[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [string]$BuildRoot)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name weather `
    -FakeDirectories @('windows/tests/fakes/staged-models', 'windows/tests/fakes/weather') `
    -Sources @('services/Weather.qml', 'windows/tests/WeatherServiceTest.qml') `
    -FixtureFile 'windows/tests/WeatherServiceTest.qml' -Marker CAELESTIA_WEATHER_FIXTURE -MinimumAssertions 14
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Weather fixture failed. See $($result.stderr)." }
