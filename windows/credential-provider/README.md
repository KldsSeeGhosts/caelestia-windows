# Caelestia sign-in tile

Experimental, off by default, and separate from the Caelestia installer.
The unsigned DLL runs inside LogonUI and handles local account passwords.
Smart App Control or WDAC may block it. Do not weaken those policies.
A faulty DLL can crash LogonUI even though this provider does not filter,
disable or replace any Windows providers.

Tiles appear only for local accounts. Microsoft accounts get no Caelestia tile.

## Install

Before installing, know your Windows password and have a second way in,
such as another administrator account or Safe Mode.

Run `build.cmd` with the tools in [NATIVE-BUILD.md](../NATIVE-BUILD.md).
Copy both scripts and `out\CaelestiaCredentialProvider.dll` to the PC,
preserving that layout. In an elevated 64-bit PowerShell 7 session:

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
an administrator and run in an elevated 64-bit PowerShell 7 session:

```powershell
.\Uninstall-CaelestiaCredentialProvider.ps1 -Confirm
```

If the DLL is in use, removal unregisters the tile and schedules the DLL
for deletion at restart. Restart, then rerun removal if the file remains.

## Prototype verification

The prototype was verified in a Hyper-V VM:

- The tile displays.
- Unlock through the tile works.
- The Windows password tile still works.
- Uninstall removes the DLL and the registration.

Adapted from Microsoft's MIT-licensed
[SampleV2CredentialProvider](https://github.com/microsoft/Windows-classic-samples/tree/main/Samples/CredentialProvider/cpp).
See [Microsoft's license](LICENSE.microsoft).
