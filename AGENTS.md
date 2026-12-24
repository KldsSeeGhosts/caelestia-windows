# Agent guidelines

These rules apply to every coding agent in this repository.
[CONTRIBUTING.md](CONTRIBUTING.md) is the authority on builds, tests, branches,
pull request titles and dependency pins. Read it before your first change.

## Choose checks by what changed

Run the matching checks once after the change is ready. Don't re-run passing
tests or run every suite for a small change. Installer, update, rollback and
settings-migration work deserves as much checking as it needs.

| Change | Check |
| --- | --- |
| Documentation | `windows/scripts/Test-PublicDocs.ps1` |
| PowerShell, JavaScript logic, settings import, quota providers | `Test-Validation.ps1 -Suite Unit` |
| Installer, updates, rollback, uninstall | `-Suite Unit` and `-Suite Packaging` |
| Service adapters and their QML | `-Suite Services` |
| Drawers, launcher, bar and other UI | `-Suite Shell`, then `Test-Smoke.ps1` |
| Colour generation | `-Suite Scheme` |
| Native plugin code | `Build-Prototype.ps1 -PluginTests`, then CTest |

[The test guide](windows/tests/README.md) has the arguments and prerequisites.
Some packaging tests refuse to run where a real `Caelestia-AdminHelper` task is
registered. Leave the task alone, say so in the pull request and rely on CI.

## Evidence

- **UI changes:** attach before and after screenshots to the pull request, taken
  at the same size and scale. Keep personal data out of frame and don't commit
  the images.
- **Performance changes:** measure first, fix the biggest cause, and report the
  numbers before and after with how you measured them.
- Say what you did not verify. Offscreen tests do not prove live input, mixed-DPI
  behavior or hardware control.

## Live desktop

- Only one agent at a time may install, restart or test the live shell. If
  someone else is using it, wait or hand the check back.
- Desktop takeover, autostart, taskbar and tiling changes need the owner's
  explicit opt-in. Keep one tiler active.
- Follow [the live checklist](windows/docs/LIVE-CHECKLIST.md).

## Reviews

Verify each finding before acting on it. These block a merge: data loss, crashes
or hangs, security or privacy leaks, and anything broken in normal use. List
theoretical or cosmetic findings as follow-ups instead of starting another
review round.

## Privacy and scope

- Logs must never contain monitor names or keys, clipboard contents,
  notification text or account data. Wrap identifiers with the existing
  `logId()` helpers.
- Backend changes merge in
  [caelestia-quickshell-windows](https://github.com/KldsSeeGhosts/caelestia-quickshell-windows)
  first. Then move the gitlink and `windows/sources.lock.json` together here.
- Do what was asked. List other work worth doing at the end and leave it alone.
