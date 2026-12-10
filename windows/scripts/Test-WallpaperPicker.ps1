[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [string]$BuildRoot)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name wallpaper-picker -ShellFixture -UseQuickshell `
    -FakeDirectories @('windows/tests/fakes/wallpaper-picker') `
    -Sources @('windows/tests/WallpaperPickerTest.qml', 'windows/tests/WallpaperPickerScreens.json') `
    -FixtureFile 'windows/tests/WallpaperPickerTest.qml' `
    -Environment @{ QT_QPA_PLATFORM = 'offscreen:configfile=WallpaperPickerScreens.json'; QT_SCALE_FACTOR = '1.25' } `
    -Marker CAELESTIA_WALLPAPER_PICKER -MinimumAssertions 57
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Wallpaper picker fixture failed. See $($result.stdout) and $($result.stderr)." }
