[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [Parameter(Mandatory)][string]$BuildRoot,
    [string]$ScreenshotDir
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name tiling-rules -ShellFixture -UseQuickshell `
    -Sources @('windows/tests/TilingRulesTest.qml') -FixtureFile 'windows/tests/TilingRulesTest.qml' `
    -Marker CAELESTIA_TILING_RULES -MinimumAssertions 30 -TimeoutMs 30000 `
    -Environment @{ CAELESTIA_RULE_CAPTURE = ($ScreenshotDir -replace '\\', '/'); QT_QPA_FONTDIR = "$env:SystemRoot\Fonts" } `
    -ShellConfig '{"windows":{"restartFrozenShell":false,"tiling":{"enabled":false,"mode":"interactive","gapsIn":0,"include":["title:*Private*","exe:notepad.exe",{"future":1},"class:Editor*"],"exclude":"exe:KeePassXC.exe; title:*Secret*;;Calculator","float":["exe:Vault.exe"],"monitors":{"HDMI*":false}}}}'
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Tiling rules fixture failed. See $($result.stderr)." }
