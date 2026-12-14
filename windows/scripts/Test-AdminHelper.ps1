#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..").Path
$script:assertions = 0
. "$PSScriptRoot\Test-Common.ps1"
Set-Alias -Name Assert -Value Assert-TestAttempted

# 1. Compile admin helper binaries + core library and run deterministic C# unit tests.
$outDir = Join-Path ([IO.Path]::GetTempPath()) ('caelestia-admin-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
try {
    $built = & (Join-Path $repoRoot 'windows\admin\Build-AdminHelper.ps1') -OutputDirectory $outDir -IncludeCoreLibrary
    Assert (Test-Path -LiteralPath $built.helper -PathType Leaf) 'caelestia-admin-helper.exe was not built.'
    Assert (Test-Path -LiteralPath $built.cli -PathType Leaf) 'caelestia-admin.exe was not built.'
    Assert (Test-Path -LiteralPath $built.coreLibrary -PathType Leaf) 'CaelestiaAdminCore.dll was not built.'

    $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $testExe = Join-Path $outDir 'AdminHelperTests.exe'
    & $csc /nologo /optimize+ /platform:x64 /utf8output /warn:4 /target:exe "/out:$testExe" `
        /reference:System.dll /reference:System.Core.dll /reference:System.Web.Extensions.dll `
        "/reference:$($built.coreLibrary)" (Join-Path $repoRoot 'windows\admin\AdminHelperTests.cs')
    Assert ($LASTEXITCODE -eq 0) 'AdminHelperTests.cs compilation failed.'

    $testOutput = & $testExe
    Assert ($LASTEXITCODE -eq 0) ("AdminHelperTests.exe failed: " + ($testOutput -join "`n"))
    Write-Output ($testOutput -join "`n")

    # Verify CLI --help exits 0 without launching helper.
    $helpOut = & $built.cli --help
    Assert ($LASTEXITCODE -eq 0 -and ($helpOut -join "`n") -match '--status' -and ($helpOut -join "`n") -match '--revoke') `
        'caelestia-admin --help did not print expected usage.'

    # Verify compiled binaries pass the release privacy scanner (no embedded drive paths or private roots).
    $releaseScriptText = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'New-CaelestiaRelease.ps1') -Raw
    $privacyMatch = [regex]::Match($releaseScriptText, '(?s)function Get-ReleaseFilePrivacy.*?return \[pscustomobject\]@\{ Sensitive = \$sensitive; GenericPath = \$genericPath \}\r?\n\}')
    Assert ($privacyMatch.Success) 'Could not locate Get-ReleaseFilePrivacy in New-CaelestiaRelease.ps1.'
    Invoke-Expression $privacyMatch.Value
    $privateRoots = @($repoRoot, $env:USERPROFILE) | Where-Object { $_ }
    foreach ($binPath in @($built.helper, $built.cli)) {
        $binItem = Get-Item -LiteralPath $binPath
        $scan = Get-ReleaseFilePrivacy ([IO.File]::ReadAllBytes($binItem.FullName)) $binItem.Extension $privateRoots
        Assert (-not $scan.Sensitive -and -not $scan.GenericPath) `
            "Release privacy scanner flagged $($binItem.Name) (Sensitive=$($scan.Sensitive), GenericPath=$($scan.GenericPath))."
    }
} finally {
    Remove-Item -LiteralPath $outDir -Recurse -Force -ErrorAction SilentlyContinue
}

# 2. Verify Caelestia-AdminHelper.ps1 parser safety, module-path lock, and task XML contract.
$adminScript = Join-Path $PSScriptRoot 'Caelestia-AdminHelper.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($adminScript, [ref]$tokens, [ref]$errors)
Assert ($errors.Count -eq 0) 'Caelestia-AdminHelper.ps1 did not parse.'
$paramCode = $ast.ParamBlock.Find({
    param($node)
    $node -is [Management.Automation.Language.CommandAst] -or
        $node -is [Management.Automation.Language.ScriptBlockExpressionAst]
}, $true)
Assert ($null -eq $paramCode) 'Caelestia-AdminHelper.ps1 can run a command during parameter binding.'
$modulePathLock = '$env:PSModulePath = [IO.Path]::Combine($PSHOME, ''Modules'')'
Assert ($ast.EndBlock.Statements[0].Extent.Text -ceq $modulePathLock) `
    'Caelestia-AdminHelper.ps1 must restrict module autoload in its first statement.'

$origModulePath = $env:PSModulePath
try { . $adminScript } finally { $env:PSModulePath = $origModulePath }

$sid = 'S-1-5-21-1-2-3-1001'
$otherSid = 'S-1-5-21-1-2-3-1002'
$protected = 'C:\ProgramData\Caelestia\admin-helper'
$xmlText = New-CaelestiaAdminTaskXml $protected $sid
$xml = [xml]$xmlText
Assert ($xml.Task.Principals.Principal.RunLevel -ceq 'HighestAvailable') 'Task must use RunLevel HighestAvailable.'
Assert ($xml.Task.Principals.Principal.UserId -ceq $sid) 'Task principal must target owner SID.'
Assert ($xml.Task.Triggers.LogonTrigger.UserId -ceq $sid) 'Task must have per-user LogonTrigger.'
Assert ($xml.Task.Actions.Exec.Command -eq (Join-Path $protected 'caelestia-admin-helper.exe')) 'Task action command mismatch.'

$fakeTask = [pscustomobject]@{ Xml = $xmlText; Enabled = $true; State = 3 }
Assert (Test-CaelestiaAdminTask $fakeTask $protected $sid) 'Valid admin task was rejected.'
Assert (-not (Test-CaelestiaAdminTask $fakeTask $protected $otherSid)) 'Task for different SID was accepted.'
Assert (-not (Test-CaelestiaAdminTask $fakeTask 'C:\Other' $sid)) 'Task for different protected path was accepted.'

# 3. Verify Ensure-CaelestiaProtectedDirectory refuses pre-existing non-admin-owned or writable directories.
$preDir = Join-Path ([IO.Path]::GetTempPath()) ('caelestia-preexisting-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $preDir | Out-Null
try {
    $refused = $false
    try { Ensure-CaelestiaProtectedDirectory $preDir $sid $true }
    catch { $refused = ($_.Exception.Message -match 'Refusing pre-existing|grants write/modify|not owned by SYSTEM or Administrators') }
    Assert $refused 'Ensure-CaelestiaProtectedDirectory must refuse a pre-existing user-owned or user-writable directory.'
} finally {
    Remove-Item -LiteralPath $preDir -Recurse -Force -ErrorAction SilentlyContinue
}

# 4. Verify Uninstall-Caelestia.ps1 removes Caelestia-AdminHelper before deleting files.
$uninstallText = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Uninstall-Caelestia.ps1') -Raw
Assert ($uninstallText -match 'Caelestia-AdminHelper\.ps1' -and $uninstallText -match '-Action Uninstall') `
    'Uninstall-Caelestia.ps1 must invoke Caelestia-AdminHelper.ps1 -Action Uninstall.'

Write-Output "PASS Test-AdminHelper ($($script:assertions) PowerShell assertions + C# suite)."
