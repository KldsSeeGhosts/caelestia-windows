[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [Parameter(Mandatory)][string]$BuildRoot,
    # Optional: where to copy the fixture screenshots (breakdown, resets, menu).
    [string]$CaptureDir,
    # Optional shell.json for the fixture; the drawer is appearance-independent.
    [string]$ShellConfig,
    # Optional folder of provider marks for the screenshots (none are shipped).
    [string]$ProviderIcons
)
# Offscreen: the real quota Content with synthetic spend and reset credits.
# Drives the hover details, the "…" menu and the drawer's open and close
# lifecycle. It saves fixture screenshots, calls no endpoint and opens nothing
# on the desktop.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
# A fixture entry must not leave a per-run folder in the real Quickshell state
# directory: the harness routes its directory pragmas into the disposable profile.
$stateRoot = Join-Path $env:LOCALAPPDATA 'quickshell\State\by-shell'
$stateBefore = @(if (Test-Path -LiteralPath $stateRoot) {
    Get-ChildItem -LiteralPath $stateRoot -Directory | ForEach-Object Name
})
$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name quota-popovers -ShellFixture -UseQuickshell `
    -FakeDirectories @('windows/tests/fakes/quota-popovers') `
    -Sources @('windows/tests/QuotaPopoverTest.qml') -FixtureFile 'windows/tests/QuotaPopoverTest.qml' `
    -Marker CAELESTIA_QUOTA_POPOVER -MinimumAssertions 120 -TimeoutMs 40000 -Keep -ShellConfig $ShellConfig `
    -Environment $(if ($ProviderIcons) { @{ CAELESTIA_PROVIDER_ICONS = [IO.Path]::GetFullPath($ProviderIcons) } } else { @{} })
$stateAfter = @(if (Test-Path -LiteralPath $stateRoot) {
    Get-ChildItem -LiteralPath $stateRoot -Directory | ForEach-Object Name
})
$leakedState = @($stateAfter | Where-Object { $stateBefore -notcontains $_ })
$result.leakedState = $leakedState
$result.passed = $result.passed -and $leakedState.Count -eq 0
try {
    if ($CaptureDir -and $result.stage) {
        $state = Join-Path (Split-Path -Parent (Split-Path -Parent $result.stage)) 'profile\state'
        New-Item -ItemType Directory -Force -Path $CaptureDir | Out-Null
        Get-ChildItem -LiteralPath $state -Filter 'quota-*.png' | Copy-Item -Destination $CaptureDir
    }
} finally {
    if ($result.stage) {
        Remove-Item -LiteralPath (Split-Path -Parent (Split-Path -Parent $result.stage)) -Recurse -Force -ErrorAction SilentlyContinue
    }
}
$result.stage = $null
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Quota popover fixture failed. See $($result.stderr)." }
