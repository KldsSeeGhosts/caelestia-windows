[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [Parameter(Mandatory)][string]$BuildRoot)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
# The activation contract holds for the unified view and for the original list.
foreach ($unified in $true, $false) {
    $name = if ($unified) { 'launcher-generation' } else { 'launcher-generation-original' }
    $result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name $name -ShellFixture -UseQuickshell `
        -Sources @('windows/tests/LauncherModelGenerationTest.qml') -FixtureFile 'windows/tests/LauncherModelGenerationTest.qml' `
        -Marker CAELESTIA_LAUNCHER_GENERATION -MinimumAssertions 14 -TimeoutMs 60000 `
        -ShellConfig (@{ windows = @{ launcher = @{ unifiedSearch = $unified } } } | ConvertTo-Json -Compress -Depth 5)
    $result | ConvertTo-Json -Depth 8
    if (-not $result.passed) { throw "Launcher model generation fixture failed ($name). See $($result.stdout)." }
}
