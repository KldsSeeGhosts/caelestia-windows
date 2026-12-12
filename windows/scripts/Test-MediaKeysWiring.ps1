#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [string]$BuildRoot
)

# The fixture uses the SDK's qml.exe and fake native services, not the built shell.
$ErrorActionPreference = 'Stop'
$outputRoot = if ($env:CAELESTIA_TEST_OUTPUT_ROOT) {
    Join-Path $env:CAELESTIA_TEST_OUTPUT_ROOT 'media-keys-wiring'
}
& "$PSScriptRoot\..\tests\Test-MediaKeysWiring.ps1" -QtPrefix $QtPrefix -OutputRoot $outputRoot
if ($LASTEXITCODE -ne 0) { throw 'Media key wiring regression failed.' }
