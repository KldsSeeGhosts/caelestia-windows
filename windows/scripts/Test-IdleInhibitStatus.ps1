[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [Parameter(Mandatory)][string]$BuildRoot)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name idle-status -ShellFixture -UseQuickshell `
    -FakeDirectories @('windows/tests/fakes/idle') `
    -Sources @('windows/tests/IdleInhibitStatusTest.qml') -FixtureFile 'windows/tests/IdleInhibitStatusTest.qml' `
    -Marker CAELESTIA_IDLE_STATUS -MinimumAssertions 10

if (-not $result.passed) {
    $resultState = if ($null -eq $result.fixture) { 'absent' } else { 'present' }
    Write-Output "Idle status fixture failed. exitCode=$($result.exitCode) timedOut=$($result.timedOut) result=$resultState"

    if ($null -eq $result.fixture) {
        # Quickshell's --log-times prefix touches bare messages but adds " ERROR: "
        # before default-category critical messages. Also accept unformatted text.
        $bare = '(?m)^(?:[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3})?'
        $critical = $bare + '(?: ERROR: )?'
        $startupPatterns = [ordered]@{
            'config-path-missing' = $bare + 'Could not open config file at "'
            'config-open-failed' = $critical + 'Could not open config file "'
            'invalid-env-pragma' = $critical + 'Env pragma "[^\r\n]+" not in the form ''VAR = VALUE''[ \t]*\r?$'
            'runtime-bookkeeping-failed' = $critical + 'Cannot launch: required runtime bookkeeping could not be created\.[ \t]*\r?$'
            'qml-config-load-failed' = $critical + 'Failed to load configuration[ \t]*\r?$'
            'qml-scan-error' = $critical + '  error in [^\r\n]+\[-?[0-9]+:0\]: '
            'qml-component-error' = $critical + '  caused by [^\r\n]*\[-?[0-9]+:-?[0-9]+\]: '
        }
        foreach ($stream in @('stdout', 'stderr')) {
            try {
                # Drop the final newline Set-Content adds to each capture file.
                $text = [IO.File]::ReadAllText($result[$stream]) -creplace '\r?\n\z', ''
                $labels = @(foreach ($label in $startupPatterns.Keys) {
                    if ([regex]::IsMatch($text, $startupPatterns[$label])) { $label }
                })
                if (-not $labels.Count) { $labels = @('no-known-startup-diagnostic') }
                Write-Output "Idle status capture: stream=$stream chars=$($text.Length) labels=$($labels -join ',')"
            } catch {
                Write-Output "Idle status capture: stream=$stream unavailable"
            }
        }
    }

    # CI runs this script with -File. Avoid exception formatting that prints paths.
    exit 1
}

$result | ConvertTo-Json -Depth 8
