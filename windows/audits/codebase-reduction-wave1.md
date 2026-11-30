# Codebase reduction, wave 1

- Removed the byte-identical Windows workflow mirror. Tests now inspect the active
  workflow directly. The active workflow and pinned backend are unchanged.
- Shared the matching PowerShell assertions and temporary-directory creation.
  Left test counters, refusal messages, and cleanup checks in their existing roles.
- Audited throw-only entry points in the Windows scripts and CI. Kept the retired
  preview launcher because the Windows user guide still promises an explicit
  refusal. It is the only throw-only entry point found.
- Passed all requested checks. Pair Contract skipped its Windows symlink case,
  and Versioned Install skipped its optional real-venv case. Nexus passed with
  the installed CTest added to the test process's PATH.
