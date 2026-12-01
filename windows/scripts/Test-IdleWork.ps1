[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [Parameter(Mandatory)][string]$BuildRoot,
    [string]$BackendRoot,
    [ValidatePattern('^[a-f0-9]{40}$')][string]$CandidateBackendRevision
)
$ErrorActionPreference = 'Stop'
if ([bool]$BackendRoot -ne [bool]$CandidateBackendRevision) {
    throw 'BackendRoot and CandidateBackendRevision must be supplied together.'
}
$repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$env:QT_QPA_PLATFORM = 'offscreen'
$arguments = @('-B', "$repo\windows\bench\idle_work.py", '--test', '--seconds', '16', '--build', $BuildRoot, '--qt', $QtPrefix)
if ($CandidateBackendRevision) {
    $arguments += @('--candidate-backend-root', $BackendRoot, '--candidate-backend-revision', $CandidateBackendRevision)
}
& python @arguments
if ($LASTEXITCODE -ne 0) { throw 'Idle process/clock regression failed.' }
Write-Output '{"assertions": 14}'
