# Prototype verification

1. Confirmed base `507e6ea95`, reviewed the Hyper-V kit and Microsoft's
   SampleV2CredentialProvider, and located the native x64 tools and repository icon.
   The Enterprise Evaluation VM is for exploratory tests only.
2. Built the standalone Release DLL with clang-cl and the x64 VC 14.44
   environment. `llvm-readobj --coff-exports` reported COFF-x86-64 and only
   `DllCanUnloadNow` and `DllGetClassObject`. No host activation.
3. Created `pre-credprov` before staging. In elevated guest PowerShell 7,
   both scripts refused to run without `-Confirm`. Confirmed install, matching
   SHA-256 and HKCR path. The selected tile showed the local username, logo,
   password box and Windows password alternative. An empty submission while
   navigating the Windows tile was rejected. Stopped console authentication
   attempts. Both post-install unlock tests remain outstanding.
4. Removal while locked unregistered both keys but the loaded DLL remained
   in use. Restarted the guest, reran removal and checked that both keys
   and the file were absent. Only the Windows password prompt remained.
   Restored `pre-credprov` and verified the running VM's parent checkpoint ID.
