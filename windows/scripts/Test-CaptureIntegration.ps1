#requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..").Path
. "$repo\windows\capture\Source.ps1"
$script:assertions = 0
function Assert-True([bool]$Value, [string]$Message) {
    if (-not $Value) { throw $Message }
    $script:assertions++
}
function Assert-Rejected([scriptblock]$Action, [string]$Pattern) {
    $message = ''
    try { & $Action } catch { $message = $_.Exception.Message }
    Assert-True ($message -match $Pattern) "Expected capture refusal: $Pattern"
}
$source = Get-CaelestiaCaptureSource $repo
Assert-True ($source.sourceRevision -ceq (& git -C $repo rev-parse HEAD).Trim()) 'Capture revision must be actual shell HEAD.'
Assert-True ($source.originRevision -cne $source.sourceRevision) 'Origin is not maintained capture revision.'
Assert-True ($source.cargoLockSha256 -ceq 'd0a51e4a3b8167b06c6e09018f3a6339de2aa57a8d87d1e28c32e462e9eb9ad0') 'Capture must use the reviewed shell lock.'
foreach ($inputPath in @('windows/capture/src/main.rs', 'windows/capture/assets/tabler-icons.ttf',
    'windows/capture/Source.ps1', 'windows/capture/docs/control-protocol.md', 'windows/deps/quickshell',
    'windows/sources.lock.json', 'elsewhere/implementation.rs', 'windows/toolchain.json',
    'windows/scripts/Build-Prototype.ps1', 'windows/ci/history_version.py')) {
    Assert-True (Test-CaelestiaCaptureNativeInput $inputPath) "Native reuse must refuse: $inputPath"
    Assert-True (Test-CaelestiaCiNativeInput $inputPath) "CI native reuse must refuse: $inputPath"
}
# The installer/release override still permits local script edits; CI does not.
foreach ($inputPath in @('windows/scripts/Test-Validation.ps1', '.github/ISSUE_TEMPLATE/bug_report.yml',
    'windows/ci/README.md', 'windows/tests/pair_contract/test_pair_contract.py', 'unknown-input.txt',
    'windows/shell/undeclared.qml', 'windows/shell/../shell.qml')) {
    Assert-True (Test-CaelestiaCiNativeInput $inputPath) "CI native reuse must refuse: $inputPath"
}
Assert-True (-not (Test-CaelestiaCaptureNativeInput 'windows/scripts/Test-Validation.ps1')) 'Installer QML/script override unchanged.'
Assert-True (-not (Test-CaelestiaCiNativeInput 'windows/shell/shell.qml')) 'Declared QML may reuse in CI.'
Assert-True (-not (Test-CaelestiaCaptureNativeInput 'windows/shell/shell.qml')) 'QML-only reuse remains possible.'
Assert-True (Test-CaelestiaCaptureNativeInput 'assets/caelestia.ico') 'The embedded Windows icon requires a new native build.'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('caelestia-capture-contract-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path "$fixture\windows\capture" -Force | Out-Null
# Kept as a small owned evidence fixture. No recursive cleanup or user files.
$exe = "$fixture\caelestia-capture.exe"
[IO.File]::WriteAllText($exe, 'synthetic capture payload, never executable')
function New-BuildReceipt {
    return [pscustomobject]@{
        sourceRevision = $source.sourceRevision
        captureSourceRevision = $source.sourceRevision; captureSourcePath = $source.relativePath
        captureOriginRevision = $source.originRevision; captureCargoLockSha256 = $source.cargoLockSha256
        captureExecutable = $source.executable; captureBundled = $true
        captureSha256 = (Get-FileHash -LiteralPath $exe).Hash.ToLowerInvariant()
    }
}
Assert-CaelestiaCaptureBuild (New-BuildReceipt) $source $exe
$script:assertions++
foreach ($field in @('captureSourceRevision', 'captureSourcePath', 'captureOriginRevision',
    'captureCargoLockSha256', 'captureExecutable', 'captureSha256')) {
    $bad = New-BuildReceipt
    $bad.$field = 'not-the-built-input'
    Assert-Rejected { Assert-CaelestiaCaptureBuild $bad $source $exe } 'exact first-party capture'
}
$bad = New-BuildReceipt
$bad.captureBundled = $false
Assert-Rejected { Assert-CaelestiaCaptureBuild $bad $source $exe } 'exact first-party capture'
$bad = New-BuildReceipt
[IO.File]::WriteAllText($exe, 'changed bytes')
Assert-Rejected { Assert-CaelestiaCaptureBuild $bad $source $exe } 'does not match'
Copy-Item -LiteralPath "$repo\windows\sources.lock.json" -Destination "$fixture\windows\sources.lock.json"
Copy-Item -LiteralPath "$repo\windows\capture\Cargo.lock" -Destination "$fixture\windows\capture\Cargo.lock"
Add-Content -LiteralPath "$fixture\windows\capture\Cargo.lock" -Value '# corruption negative control'
Assert-Rejected { Get-CaelestiaCaptureSource $fixture } 'Cargo.lock does not match'
$workflow = Get-Content -LiteralPath "$repo\.github\workflows\windows-build.yml" -Raw
Assert-True ($workflow.Contains('name: native-reuse-${{ github.sha }}') -and
    $workflow.Contains('retention-days: 14')) 'Trusted native reuse artifact must be retained.'
Assert-True ($workflow.Contains('Test-CaptureRust.ps1') -and $workflow.Contains('C:/ci-capture/capture-rust.json')) 'Public gate and sanitized receipt upload required.'
$nativeJob = ($workflow -split '(?m)^  build:\r?$')[1] -split '(?m)^  pair:\r?$' | Select-Object -First 1
$fixturesJob = ($workflow -split '(?m)^  fixtures:\r?$')[1] -split '(?m)^  build:\r?$' | Select-Object -First 1
Assert-True ($nativeJob.Contains('Invoke-PairIntegration.ps1" -ProductionOnly')) 'The native build job must run production-only pair integration.'
Assert-True ($fixturesJob.Contains('Test-CaptureRust.ps1') -and $fixturesJob.Contains('C:/ci-capture/capture-rust.json') -and
    $fixturesJob.Contains('-OutputRoot C:\ci-capture -Jobs $env:BUILD_JOBS')) 'Fixtures must run capture with measured parallelism and retain its receipt.'
Assert-True (-not $nativeJob.Contains('Test-CaptureRust.ps1') -and -not $nativeJob.Contains('ci-capture')) 'Capture regressions must not delay production integration.'
Assert-True (-not $fixturesJob.Contains('New-NexusCandidate.ps1') -and -not $fixturesJob.Contains(' finalize ')) 'Capture validation must not wait for candidate assembly or receipt finalization.'
Assert-True (-not $nativeJob.Contains('Invoke-WindowsFixtureGate.ps1') -and -not $nativeJob.Contains(' finalize ')) 'Production integration runs independently of fixtures and finalization.'
Assert-True ((Get-Content "$PSScriptRoot\New-CaelestiaRelease.ps1" -Raw).Contains("if (`$build.backendMode -cne 'pinned')")) 'Candidate-release refusal guard must remain.'
# CaptureIntegration.test.js and GlazierRecorderLogic.test.js run once in the
# Unit suite's javascript lane; rerunning them here only repeated the work.
Write-Output "PASS capture source/provenance contract ($script:assertions assertions)"
