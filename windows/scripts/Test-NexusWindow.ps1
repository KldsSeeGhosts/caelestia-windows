[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [Parameter(Mandatory)][string]$BuildRoot, [string]$ScreenshotPath, [string]$WifiScreenshotDir, [string]$LayoutScreenshotPath, [string]$SearchScreenshotDir)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name nexus-window -ShellFixture -UseQuickshell `
    -Sources @('windows/tests/NexusWindowTest.qml') -FixtureFile 'windows/tests/NexusWindowTest.qml' `
    -Marker CAELESTIA_NEXUS_WINDOW -MinimumAssertions 69 -TimeoutMs 60000 `
    -Environment @{ CAELESTIA_NEXUS_CAPTURE = $LayoutScreenshotPath; QT_QPA_FONTDIR = "$env:SystemRoot\Fonts"
        CAELESTIA_NEXUS_SEARCH_CAPTURE = ($SearchScreenshotDir -replace '\\', '/') }
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Nexus window fixture failed. See $($result.stderr)." }
# Bar popout Open settings routing into Nexus (Network, Connected devices, Audio).
# A screenshot run renders the wireless popout and skips the click phase.
$routing = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name popout-settings-routing -ShellFixture -UseQuickshell `
    -Sources @('windows/tests/PopoutSettingsRoutingTest.qml') -FixtureFile 'windows/tests/PopoutSettingsRoutingTest.qml' `
    -Marker CAELESTIA_POPOUT_SETTINGS -MinimumAssertions $(if ($ScreenshotPath) { 19 } else { 33 }) -TimeoutMs 30000 `
    -Environment @{ CAELESTIA_POPOUT_SETTINGS_SCREENSHOT = $ScreenshotPath } -Render:([bool]$ScreenshotPath)
$routing | ConvertTo-Json -Depth 8
if (-not $routing.passed) { throw "Popout settings routing fixture failed. See $($routing.stderr)." }
# Wi-Fi radio feedback in the popout, Nexus Network and the utilities toggle.
# The fake backend replaces the native facade, so the network opt-ins below only
# reach counted fake writes. A screenshot directory renders the key states.
$wifi = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name wifi-radio-feedback -ShellFixture -UseQuickshell `
    -FakeDirectories @('windows/tests/fakes/wifi-radio') `
    -Sources @('windows/tests/WifiRadioFeedbackTest.qml') -FixtureFile 'windows/tests/WifiRadioFeedbackTest.qml' `
    -Marker CAELESTIA_WIFI_RADIO -MinimumAssertions 73 -TimeoutMs 30000 `
    -Environment @{ CAELESTIA_WINDOWS_NETWORK = '1'; CAELESTIA_WINDOWS_NETWORK_CONTROLS = '1'
        CAELESTIA_WIFI_RADIO_SCREENSHOTS = ($WifiScreenshotDir -replace '\\', '/') } -Render:([bool]$WifiScreenshotDir)
$wifi | ConvertTo-Json -Depth 8
if (-not $wifi.passed) { throw "Wi-Fi radio feedback fixture failed. See $($wifi.stderr)." }
