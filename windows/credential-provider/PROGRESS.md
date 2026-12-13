# Prototype verification

1. Confirmed base `507e6ea95`, reviewed the Hyper-V kit and Microsoft's
   SampleV2CredentialProvider, and located the native x64 tools and repository icon.
   The Enterprise Evaluation VM is for exploratory tests only.
2. Built the standalone Release DLL with clang-cl and the x64 VC 14.44
   environment. `llvm-readobj --coff-exports` reported COFF-x86-64 and only
   `DllCanUnloadNow` and `DllGetClassObject`. No host activation.
