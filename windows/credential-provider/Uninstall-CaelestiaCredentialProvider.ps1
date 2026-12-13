#Requires -RunAsAdministrator
param([switch]$Confirm)

$ErrorActionPreference = 'Stop'
if (!$Confirm) { throw 'Explicit -Confirm required.' }
if (![Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell.' }

$id = '{2D47CC95-F054-4423-A30A-24824ECCFA91}'
$provider = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\$id"
$class = "HKLM:\SOFTWARE\Classes\CLSID\$id"
$dll = Join-Path ([Environment]::SystemDirectory) 'CaelestiaCredentialProvider.dll'
foreach ($path in $provider, $class) {
    if ((Test-Path -LiteralPath $path) -and (Get-Item -LiteralPath $path).GetValue('') -ne 'Caelestia') {
        throw "Unexpected registration at $path"
    }
}
if ((Test-Path -LiteralPath $class) -and (Get-Item -LiteralPath "$class\InprocServer32").GetValue('') -ne $dll) {
    throw 'Unexpected COM server path.'
}
foreach ($path in $provider, "$class\InprocServer32", $class, $dll) {
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
}
