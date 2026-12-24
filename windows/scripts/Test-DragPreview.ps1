[CmdletBinding()]
param([Parameter(Mandatory)][string]$QtPrefix, [Parameter(Mandatory)][string]$BuildRoot)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$ownedStage = Enter-QmlSharedStage
try {
    $result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name drag-preview -ShellFixture -UseQuickshell `
        -Sources @('windows/tests/DragPreviewTest.qml') -FixtureFile 'windows/tests/DragPreviewTest.qml' `
        -Marker CAELESTIA_DRAG_PREVIEW -MinimumAssertions 62 -TimeoutMs 30000
    $result | ConvertTo-Json -Depth 8
    if (-not $result.passed) { throw "Drag preview fixture failed. See $($result.stderr)." }

    $reduced = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name drag-preview-reduced-motion -ShellFixture -UseQuickshell `
        -Sources @('windows/tests/DragPreviewTest.qml') -FixtureFile 'windows/tests/DragPreviewTest.qml' `
        -ShellConfig '{"appearance":{"anim":{"durations":{"scale":0}}}}' `
        -Marker CAELESTIA_DRAG_PREVIEW -MinimumAssertions 61 -TimeoutMs 30000
    $reduced | ConvertTo-Json -Depth 8
    if (-not $reduced.passed) { throw "Drag preview reduced-motion fixture failed. See $($reduced.stderr)." }
} finally {
    Exit-QmlSharedStage $ownedStage
}
