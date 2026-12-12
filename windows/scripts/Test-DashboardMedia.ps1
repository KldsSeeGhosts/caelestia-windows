[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [string]$BuildRoot,
    [string]$ScreenshotDirectory,
    # 800 is the scaled-down drawer the suite gates on; 1920 is the wide
    # control at content scale 1 (DashboardMediaWideScreen.json).
    [ValidateSet(800, 1920)][int]$ScreenWidth = 800
)
$ErrorActionPreference = 'Stop'
# Real staged dashboard Media tab and LyricsAndSelector, offscreen only. The
# dashboard-media fake replaces the native GSMTC facade; synthetic players
# never reach Windows media sessions, artwork or transport commands.
# The component fixture covers the selector states, keyboard and themes. The
# drawer fixture opens the same tab in the production ContentWindow on the
# default 800 px offscreen screen and drives the menu with pointer events.
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$environment = @{ CAELESTIA_WINDOWS_MEDIA = '1' }
if ($ScreenshotDirectory) {
    $ScreenshotDirectory = [IO.Path]::GetFullPath($ScreenshotDirectory)
    New-Item -ItemType Directory -Force -Path $ScreenshotDirectory | Out-Null
    $environment.CAELESTIA_DASHBOARD_MEDIA_SCREENSHOTS = $ScreenshotDirectory
}
$drawerSources = @('windows/tests/DashboardMediaDrawerTest.qml')
$drawerEnvironment = $environment.Clone()
$drawerEnvironment.CAELESTIA_DASHBOARD_MEDIA_SCREEN_WIDTH = [string]$ScreenWidth
if ($ScreenWidth -ne 800) {
    $drawerSources += 'windows/tests/DashboardMediaWideScreen.json'
    $drawerEnvironment.QT_QPA_PLATFORM = 'offscreen:configfile=DashboardMediaWideScreen.json'
}
$sharedStage = Enter-QmlSharedStage
try {
    $component = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name dashboard-media -ShellFixture -UseQuickshell `
        -FakeDirectories @('windows/tests/fakes/dashboard-media') `
        -Sources @('windows/tests/DashboardMediaTest.qml') -FixtureFile 'windows/tests/DashboardMediaTest.qml' `
        -Marker CAELESTIA_DASHBOARD_MEDIA -MinimumAssertions 60 -TimeoutMs 30000 `
        -Environment $environment -Render:([bool]$ScreenshotDirectory)
    # The drawer always uses the software scene graph: its frames are grabbed
    # from the interaction wrapper, and render mode would count the
    # dashboard's paused-animation scene warnings as failures.
    $drawer = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name dashboard-media-drawer -ShellFixture -UseQuickshell `
        -FakeDirectories @('windows/tests/fakes/dashboard-media') `
        -Sources $drawerSources -FixtureFile 'windows/tests/DashboardMediaDrawerTest.qml' `
        -Marker CAELESTIA_DASHBOARD_MEDIA_DRAWER -MinimumAssertions 150 -TimeoutMs 60000 `
        -Environment $drawerEnvironment
} finally {
    Exit-QmlSharedStage $sharedStage
}
if ($ScreenshotDirectory) {
    # The drawer surface is a blob shader outside the grabbed wrapper, so
    # flatten the transparent frames onto the dark surface colour to read them.
    Add-Type -AssemblyName System.Drawing
    # Frames are taken before their checks, so a failed run keeps its evidence.
    foreach ($path in @(Get-ChildItem -LiteralPath $ScreenshotDirectory -Filter 'drawer-*.png' -File | ForEach-Object FullName)) {
        $source = [Drawing.Image]::FromFile($path)
        try {
            $flat = New-Object Drawing.Bitmap $source.Width, $source.Height
            $graphics = [Drawing.Graphics]::FromImage($flat)
            $graphics.Clear([Drawing.Color]::FromArgb(255, 0x14, 0x12, 0x18))
            $graphics.DrawImage($source, 0, 0, $source.Width, $source.Height)
            $graphics.Dispose()
        } finally {
            $source.Dispose()
        }
        $flat.Save($path, [Drawing.Imaging.ImageFormat]::Png)
        $flat.Dispose()
    }
}
$result = [ordered]@{
    passed = $component.passed -and $drawer.passed
    fixture = [ordered]@{ assertions = [int]$component.fixture.assertions + [int]$drawer.fixture.assertions }
    component = $component
    drawer = $drawer
}
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) {
    throw "Dashboard media fixtures failed. See $($component.stderr) and $($drawer.stderr)."
}
