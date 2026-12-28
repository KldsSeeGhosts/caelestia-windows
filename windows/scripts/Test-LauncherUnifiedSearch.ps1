[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [Parameter(Mandatory)][string]$BuildRoot)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name launcher-unified -ShellFixture -UseQuickshell `
    -Sources @('windows/tests/LauncherUnifiedSearchTest.qml') -FixtureFile 'windows/tests/LauncherUnifiedSearchTest.qml' `
    -Marker CAELESTIA_LAUNCHER_UNIFIED -MinimumAssertions 12 -TimeoutMs 60000
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Unified launcher search fixture failed. See $($result.stdout)." }
