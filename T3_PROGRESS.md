# Surface hotkey investigation progress

- 2026-12-13: updated this worktree from stale local main to origin/main 02fc859ea (Caelestia 0.10.14). No source changes yet.
- Host evidence gathered read-only: shell.stdout.log shows `CAELESTIA_SURFACE_POLICY status=active` with binds increasing to 6 as surface settings changed, lone Super often firing, and repeated backend warnings `Own-foreground panel received Win ... without a matching low-level hook arrival` plus `Keyboard input bypassed the low-level hook with own-window foreground`. This points to the backend own-foreground hook fallback for bug 1.
- Host config confirms `windows.surfaces.fileManager="caelestia"` and `windows.fileManager.preferred="arke"`. No `start` key is present, so Start uses its default `caelestia` mode.
- Next: inspect the pinned backend hotkey implementation and tests in a scratch clone, prove the file-manager readiness gate with focused policy tests, then implement the smallest fix.

- Focused regression tests now characterize the shell-side defect: Win+E must depend on the file-manager surface opt-in and Arke readiness only, not on the supervisor's taskbar takeover state.
ode --test windows/tests/SurfacePolicy.test.js windows/tests/SurfacePolicyController.test.js fails only on the two facade assertions that still reference Native.Supervisor.

- Implemented the shell policy decision: taskbar takeover is not a technical prerequisite for Win+E. The surface overlay is in-memory and per-surface; visibility or suppression of the taskbar does not affect the backend's ability to route a chord. ileManagerReadiness now depends only on Arke preference/detection, and the stale takeover fallback text was removed. Focused SurfacePolicy tests pass 52/52.

- windows/scripts/Test-PairContract.ps1 passes locally: 116 tests in 58.141s.
