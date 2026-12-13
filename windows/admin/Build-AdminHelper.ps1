#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputDirectory,
    [switch]$IncludeCoreLibrary
)

$ErrorActionPreference = 'Stop'
$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc -PathType Leaf)) {
    throw "Inbox .NET Framework C# compiler not found: $csc"
}

$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

$coreCs = Join-Path $PSScriptRoot 'AdminCore.cs'
$cardCs = Join-Path $PSScriptRoot 'ApprovalCardForm.cs'
$helperCs = Join-Path $PSScriptRoot 'AdminHelperMain.cs'
$cliCs = Join-Path $PSScriptRoot 'AdminCliMain.cs'

$helperOut = Join-Path $OutputDirectory 'caelestia-admin-helper.exe'
$cliOut = Join-Path $OutputDirectory 'caelestia-admin.exe'
$commonFlags = @('/nologo', '/optimize+', '/platform:x64', '/utf8output', '/warn:4')

& $csc @commonFlags /target:winexe "/out:$helperOut" `
    /reference:System.dll /reference:System.Core.dll /reference:System.Drawing.dll `
    /reference:System.Windows.Forms.dll /reference:System.Web.Extensions.dll `
    $coreCs $cardCs $helperCs
if ($LASTEXITCODE -ne 0) { throw 'caelestia-admin-helper.exe compilation failed.' }

& $csc @commonFlags /target:exe "/out:$cliOut" `
    /reference:System.dll /reference:System.Core.dll /reference:System.Web.Extensions.dll `
    $coreCs $cliCs
if ($LASTEXITCODE -ne 0) { throw 'caelestia-admin.exe compilation failed.' }

$result = [ordered]@{
    helper = $helperOut
    cli = $cliOut
}

if ($IncludeCoreLibrary) {
    $coreDll = Join-Path $OutputDirectory 'CaelestiaAdminCore.dll'
    & $csc @commonFlags /target:library "/out:$coreDll" `
        /reference:System.dll /reference:System.Core.dll /reference:System.Web.Extensions.dll `
        $coreCs
    if ($LASTEXITCODE -ne 0) { throw 'CaelestiaAdminCore.dll compilation failed.' }
    $result['coreLibrary'] = $coreDll
}

return [pscustomobject]$result
