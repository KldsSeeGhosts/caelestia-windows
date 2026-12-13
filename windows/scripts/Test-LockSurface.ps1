[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [string]$BuildRoot,
    [string]$ScreenshotDirectory,
    [ValidateSet('1920x1080', '3840x2160')][string]$Size = '1920x1080',
    [string]$Wallpaper
)
$ErrorActionPreference = 'Stop'
# Real staged lock surface, offscreen only. The lock-surface fake replaces
# CaelestiaLock, so no fixture reaches WindowsSessionLock, the keyboard hook,
# password verification or the Windows lock.
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$width, $height = $Size -split 'x'
$environment = @{
    CAELESTIA_LOCK_SURFACE_WIDTH = $width
    CAELESTIA_LOCK_SURFACE_HEIGHT = $height
}
if ($Wallpaper) { $environment.CAELESTIA_LOCK_SURFACE_WALLPAPER = [IO.Path]::GetFullPath($Wallpaper) }
if ($ScreenshotDirectory) {
    $ScreenshotDirectory = [IO.Path]::GetFullPath($ScreenshotDirectory)
    New-Item -ItemType Directory -Force -Path $ScreenshotDirectory | Out-Null
    $environment.CAELESTIA_LOCK_SURFACE_SCREENSHOTS = $ScreenshotDirectory
}
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name lock-surface -ShellFixture -UseQuickshell `
    -FakeDirectories @('windows/tests/fakes/lock-surface') `
    -Sources @('windows/tests/LockSurfaceTest.qml') -FixtureFile 'windows/tests/LockSurfaceTest.qml' `
    -Marker CAELESTIA_LOCK_SURFACE -MinimumAssertions 60 -TimeoutMs 60000 `
    -Environment $environment -Render:([bool]$ScreenshotDirectory)
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Lock surface fixture failed. See $($result.stdout) and $($result.stderr)." }
