# Dot-source in each test. Counted assertions use that test's existing counter.
function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Assert-TestPassed($Value, [string]$Message) {
    if (-not $Value) { throw $Message }
    $script:count++
}

function Assert-TestAttempted($Condition, [string]$Message) {
    $script:assertions++
    if (-not $Condition) { throw $Message }
}

function Assert-TestThrows([scriptblock]$Action, [string]$Name) {
    $rejected = $false
    try { $null = & $Action } catch { $rejected = $true }
    Assert-TestPassed $rejected "Accepted negative control: $Name"
}

function New-TestTempDirectory([string]$Prefix) {
    $path = Join-Path ([IO.Path]::GetTempPath()) ($Prefix + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $path | Out-Null
    return $path
}
