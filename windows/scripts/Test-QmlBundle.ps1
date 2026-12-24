#requires -Version 5.1
# Packaging contract for the precompiled QML bundle, with a fake generator. The
# backend repository tests the real generator and the loader's fallbacks.
[CmdletBinding()]
param([string]$Python = 'python')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Test-Common.ps1')
. (Join-Path $PSScriptRoot 'Caelestia-SourceAssets.ps1')
$script:count = 0
$root = New-TestTempDirectory 'caelestia-qml-bundle-'
$oldMode = $env:CAELESTIA_TEST_QML_BUNDLE
try {
    $shell = Join-Path $root 'shell'
    $qt = Join-Path $root 'qt'
    $generator = Join-Path $root 'generator.py'
    $bundle = Join-Path $shell '.qmlcache\bundle.bin'
    New-Item -ItemType Directory -Path $shell, (Join-Path $qt 'bin') | Out-Null
    'fixture' | Set-Content -LiteralPath (Join-Path $qt 'bin\qmlcachegen.exe')
    @'
import json, os, pathlib, sys
mode = os.environ["CAELESTIA_TEST_QML_BUNDLE"]
root = pathlib.Path(sys.argv[1])
(root.parent / "arguments.json").write_text(json.dumps(sys.argv[1:]))
(root / ".qmlcache").mkdir()
(root / ".qmlcache" / "bundle.bin").write_bytes(b"partial")
if mode == "fail":
    sys.exit("a.qml: unknown unit layout")
if mode == "skip":
    print("qmlcache: skipped a.qml: error", file=sys.stderr)
print(f"qmlcache: 2 units, {int(mode == 'skip')} skipped, 7 bytes -> bundle.bin")
'@ | Set-Content -LiteralPath $generator -Encoding ASCII
    $arguments = @{ ShellRoot = $shell; QtPrefix = $qt; Generator = $generator; Python = $Python }

    foreach ($mode in @('fail', 'skip')) {
        $env:CAELESTIA_TEST_QML_BUNDLE = $mode
        Assert-TestThrows { & "$PSScriptRoot\New-CaelestiaQmlBundle.ps1" @arguments } "generator mode $mode"
        Assert-TestPassed (-not (Test-Path -LiteralPath (Split-Path -Parent $bundle))) "A failed run left a bundle ($mode)."
    }
    $env:CAELESTIA_TEST_QML_BUNDLE = 'pass'
    & "$PSScriptRoot\New-CaelestiaQmlBundle.ps1" @arguments
    Assert-TestPassed (Test-Path -LiteralPath $bundle -PathType Leaf) 'The bundle is missing.'
    $passed = (Get-Content -LiteralPath (Join-Path $root 'arguments.json') -Raw | ConvertFrom-Json) -join '|'
    Assert-TestPassed ($passed.EndsWith('|--exclude|shell.qml')) 'shell.qml is rewritten at install time and must not be bundled.'
    Assert-TestThrows { & "$PSScriptRoot\New-CaelestiaQmlBundle.ps1" @arguments } 'an existing bundle'

    # Source coverage owns exactly this generated file, not other unknown files.
    Assert-TestPassed ((Get-SourcePayloadOwner 'payload/shell/.qmlcache/bundle.bin' @{} @{}) -ceq 'shell') 'The bundle has no source owner.'
    Assert-TestThrows { Get-SourcePayloadOwner 'payload/shell/.qmlcache/other.bin' @{} @{} } 'an unknown cache file'
    Write-Output "QML_BUNDLE_TEST_PASS checks=$script:count"
} finally {
    $env:CAELESTIA_TEST_QML_BUNDLE = $oldMode
    Remove-Item -LiteralPath $root -Recurse -Force
}
