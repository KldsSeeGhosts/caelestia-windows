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
if ((Test-Path -LiteralPath $class) -and
    (Test-Path -LiteralPath "$class\InprocServer32") -and
    (Get-Item -LiteralPath "$class\InprocServer32").GetValue('') -ne $dll) {
    throw 'Unexpected COM server path.'
}
foreach ($path in $provider, "$class\InprocServer32", $class) {
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
}
try {
    if (Test-Path -LiteralPath $dll) { Remove-Item -LiteralPath $dll }
} catch {
    $moveFileEx = @'
using System;
using System.Runtime.InteropServices;
public static class CaelestiaCredentialProviderNativeMethods {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool MoveFileEx(string lpExistingFileName, IntPtr lpNewFileName, uint dwFlags);
}
'@
    Add-Type -TypeDefinition $moveFileEx -ErrorAction Stop
    $MOVEFILE_DELAY_UNTIL_REBOOT = 0x4
    $scheduled = [CaelestiaCredentialProviderNativeMethods]::MoveFileEx($dll, [IntPtr]::Zero, $MOVEFILE_DELAY_UNTIL_REBOOT)
    if (!$scheduled) { Write-Warning 'Could not schedule the DLL for deletion at restart.' }
    Write-Host 'Registration removed; the Caelestia tile will no longer load. Restart, then rerun this script to delete the DLL.'
    exit 0
}
