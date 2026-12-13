# Caelestia sign-in tile

Experimental, off by default, and separate from the Caelestia installer.
Use only in a disposable x64 Windows 11 test VM with a checkpoint and a
working recovery administrator. The unsigned DLL runs inside LogonUI and
handles local account passwords. Smart App Control or WDAC may block it.
Do not weaken those policies. A faulty DLL can crash LogonUI even though
this provider does not filter, disable or replace any Windows providers.

Run `build.cmd` with the tools in [NATIVE-BUILD.md](../NATIVE-BUILD.md).
Copy both scripts and `out\CaelestiaCredentialProvider.dll` to the VM,
preserving that layout. In elevated 64-bit PowerShell 7 **inside the VM**:

```powershell
.\Install-CaelestiaCredentialProvider.ps1 -Confirm
```

Lock Windows and choose Caelestia under Sign-in options. Windows controls
the layout and may remember the last successful option. Only local password
sign-in and unlock are supported.

## Removal and recovery

Select the Windows password option or use a separate administrator session.
If normal sign-in fails, use Windows Recovery Environment, Troubleshoot,
Advanced options, Startup Settings, Restart, then Safe Mode. Sign in as
an administrator and run in elevated 64-bit PowerShell:

```powershell
.\Uninstall-CaelestiaCredentialProvider.ps1 -Confirm
```

If the DLL is in use, restart and rerun removal. Restore the pre-install
checkpoint if the guest is inaccessible.

Adapted from Microsoft's MIT-licensed
[SampleV2CredentialProvider](https://github.com/microsoft/Windows-classic-samples/tree/main/Samples/CredentialProvider/cpp).
See [Microsoft's license](LICENSE.microsoft).
