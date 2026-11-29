[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [Parameter(Mandatory)][string]$BuildRoot)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name launcher-generation -ShellFixture -UseQuickshell `
    -Sources @('windows/tests/LauncherModelGenerationTest.qml') -FixtureFile 'windows/tests/LauncherModelGenerationTest.qml' `
    -Marker CAELESTIA_LAUNCHER_GENERATION -MinimumAssertions 14 -TimeoutMs 60000
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Launcher model generation fixture failed. See $($result.stdout)." }
