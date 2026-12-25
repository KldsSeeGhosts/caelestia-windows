[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [string]$BuildRoot)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name engine-wallpaper-preview -ShellFixture -UseQuickshell `
    -FakeDirectories @('windows/tests/fakes/engine-preview') `
    -Sources @('windows/tests/EngineWallpaperPreviewTest.qml', 'windows/tests/WallpaperPickerScreens.json') `
    -FixtureFile 'windows/tests/EngineWallpaperPreviewTest.qml' `
    -Environment @{ QT_QPA_PLATFORM = 'offscreen:configfile=WallpaperPickerScreens.json'; QT_SCALE_FACTOR = '1.25' } `
    -Marker CAELESTIA_ENGINE_PREVIEW -MinimumAssertions 9
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Engine wallpaper preview fixture failed. See $($result.stdout) and $($result.stderr)." }
