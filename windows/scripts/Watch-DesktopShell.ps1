[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Run')][string]$LaunchSpec,
    # Only shows the message below, in a process of its own.
    [Parameter(Mandatory, ParameterSetName = 'Notice')][string]$FailureNoticeLogs
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Caelestia-InstallCommon.ps1')
if ($FailureNoticeLogs) {
    . (Join-Path $PSScriptRoot 'Caelestia-Versions.ps1')
    Show-CaelestiaHandoffDialog ("Caelestia stopped unexpectedly and will not restart by itself. " +
        "You are back on the normal Windows desktop.`r`n`r`nTo use it again, start Caelestia from the Start menu.`r`n`r`n" +
        "Details are in $FailureNoticeLogs") 'Caelestia'
    return
}
# A separate process shows the message, so an unanswered box never keeps the
# supervisor, its assembly or its session ownership alive.
function Start-CaelestiaFailureNotice([string]$Logs) {
    try {
        Start-Process -FilePath (Get-CaelestiaPayloadPowerShellPath $PSScriptRoot) -WindowStyle Hidden -ArgumentList (
            '-NoProfile -Sta -File "' + $PSCommandPath + '" -FailureNoticeLogs "' + $Logs.TrimEnd('\') + '"')
    } catch { Write-Warning "Could not show the failure notice: $($_.Exception.Message)" }
}
Import-CaelestiaDesktopTakeover -ScriptRoot $PSScriptRoot
$spec = Get-Content -LiteralPath $LaunchSpec -Raw | ConvertFrom-Json
$hideTaskbar = $false
$restartOnCrash = $true
$suppression = 'hide'
$restartFrozenShell = $true
if ($spec.ConfigPath -and (Test-Path -LiteralPath $spec.ConfigPath)) {
    $config = Get-Content -LiteralPath $spec.ConfigPath -Raw | ConvertFrom-Json
    foreach ($setting in @('hideTaskbar', 'restartOnCrash')) {
        if ($config.windows -and $config.windows.PSObject.Properties[$setting]) {
            if ($config.windows.$setting -isnot [bool]) { throw "windows.$setting must be a JSON boolean." }
            if ($setting -eq 'hideTaskbar') { $hideTaskbar = $config.windows.$setting }
            else { $restartOnCrash = $config.windows.$setting }
        }
    }
    if ($config.windows -and $config.windows.PSObject.Properties['taskbarSuppression']) {
        $suppression = $config.windows.taskbarSuppression
        if ($suppression -isnot [string] -or $suppression -cnotin @('hide', 'invisible')) {
            throw 'windows.taskbarSuppression must be "hide" or "invisible".'
        }
    }
}
if ($spec.ConfigPath) {
    $shellConfigPath = Join-Path (Split-Path -Parent $spec.ConfigPath) 'shell.json'
    if (Test-Path -LiteralPath $shellConfigPath) {
        $shellConfig = Get-Content -LiteralPath $shellConfigPath -Raw | ConvertFrom-Json
        if ($shellConfig.windows -and $shellConfig.windows.PSObject.Properties['restartFrozenShell']) {
            if ($shellConfig.windows.restartFrozenShell -isnot [bool]) { throw 'windows.restartFrozenShell must be a JSON boolean.' }
            $restartFrozenShell = $shellConfig.windows.restartFrozenShell
        }
    }
}
$exitCode = 1
try {
    $exitCode = [Caelestia.Takeover.Supervisor]::Run([IO.Path]::GetFullPath($LaunchSpec), $hideTaskbar, $restartOnCrash, ($suppression -ceq 'invisible'), $restartFrozenShell)
} finally {
    # The installer reports its own failed activation and rolls back, so a quiet
    # start stays silent until the shell has proved itself.
    if ($spec.NotifyFailure -and [Caelestia.Takeover.Supervisor]::StoppedUnexpectedly -and
        ([Caelestia.Takeover.Supervisor]::HadHealthyRun -or -not $spec.QuietStartup)) {
        Start-CaelestiaFailureNotice $spec.StateDirectory
    }
}
exit $exitCode
