# Using `caelestia-admin` from AI agents

When the user has enabled the opt-in Caelestia admin helper (**Nexus > Services > Admin helper**), agents can run elevated PowerShell 7 commands through `caelestia-admin.exe` instead of triggering a UAC prompt for every command.

## Binary location

```powershell
$admin = Join-Path $env:LOCALAPPDATA 'Programs\caelestia-windows\caelestia-admin.exe'
```

## Common commands

```powershell
# Check whether the helper is running and whether this agent host has an active grant
& $admin --status

# Run an elevated command under PowerShell 7 (pwsh -NoProfile -Command)
& $admin "Get-Service -Name Spooler"

# Run with an explicit execution timeout (seconds)
& $admin --timeout 120 "Restart-Service -Name Spooler"

# End this agent host's 15-minute grant early
& $admin --revoke
```

## Behavior to expect

- Commands run under PowerShell 7 (`pwsh -NoProfile -Command`), never Windows PowerShell 5.1.
- Stdout and stderr stream back to the caller and the process exits with the command's exit code.
- If no grant is active for the agent host process (`PID + creation time + image path`), the elevated helper shows a topmost approval card. The user can **Allow once**, **Allow \<app\> for 15 min**, or **Deny**. Unanswered prompts time out after 60 seconds (exit code `124`).
- While the Caelestia lock screen, Windows lock, or secure desktop is active, requests are automatically denied (exit code `126`) and are not queued.
- If the helper is not enabled or not running, `caelestia-admin` exits with code `125` and prints a message on stderr. Do not register the scheduled task or elevate on the user's behalf.

## Security model reminder

Requester scoping stops honest mistakes across unrelated apps, not determined same-user malware (on Windows, a same-user process can fake its parent with `PROC_THREAD_ATTRIBUTE_PARENT_PROCESS`). The 15-minute grant is effectively as strong as Linux `sudo`'s timestamp cache, and Microsoft does not treat UAC as a security boundary for administrator accounts.
