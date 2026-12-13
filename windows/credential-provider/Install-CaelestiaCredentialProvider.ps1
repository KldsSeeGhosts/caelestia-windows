#Requires -RunAsAdministrator
param([switch]$Confirm)

$ErrorActionPreference = 'Stop'
if (!$Confirm) { throw 'Explicit -Confirm required.' }
if (![Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell.' }

$id = '{2D47CC95-F054-4423-A30A-24824ECCFA91}'
$provider = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\$id"
# Machine-wide backing store of HKCR. Never register in a per-user hive.
$class = "HKLM:\SOFTWARE\Classes\CLSID\$id"
$dll = Join-Path ([Environment]::SystemDirectory) 'CaelestiaCredentialProvider.dll'
$source = Join-Path $PSScriptRoot 'out\CaelestiaCredentialProvider.dll'
foreach ($path in $provider, $class, $dll) {
    if (Test-Path -LiteralPath $path) { throw "Refusing to replace $path" }
}

[IO.File]::Copy($source, $dll, $false)
try {
    New-Item -Path $class -Value 'Caelestia' | Out-Null
    New-Item -Path "$class\InprocServer32" -Value $dll | Out-Null
    New-ItemProperty -Path "$class\InprocServer32" -Name ThreadingModel -Value Apartment | Out-Null
    New-Item -Path $provider -Value 'Caelestia' | Out-Null
} catch {
    if (Test-Path -LiteralPath $class) { Remove-Item -LiteralPath $class -Recurse }
    Remove-Item -LiteralPath $dll
    throw
}
