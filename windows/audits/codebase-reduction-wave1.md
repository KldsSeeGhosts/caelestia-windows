# Codebase reduction, wave 1

- Removed the byte-identical Windows workflow mirror. Tests now inspect the active
  workflow directly. The active workflow and pinned backend are unchanged.
- Shared the matching PowerShell assertions and temporary-directory creation.
  Left test counters, refusal messages, and cleanup checks in their existing roles.
