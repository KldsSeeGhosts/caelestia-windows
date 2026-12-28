# Configuration reference

Back to the [Caelestia for Windows user guide](USER-GUIDE.md).

Caelestia reads its main configuration from:

```text
%LOCALAPPDATA%\caelestia-windows\config\shell.json
```

Like upstream Linux Caelestia, **only add the options you want to customize**. Any omitted option uses its built-in default, which keeps your configuration forward-compatible when defaults are tuned across updates. Do not add unknown top-level keys (such as `tiling` or `keybinds`) to `shell.json`: `Caelestia.Config` validates the schema strictly and quarantines unrecognized fields.

---

## Per-monitor overrides

You can override layout and panel options for a specific monitor by placing a `shell.json` file at:

```text
%LOCALAPPDATA%\caelestia-windows\config\monitors\<monitor_name>\shell.json
```

Use the exact Qt `ShellScreen.name` returned in `windows[].screen` by the installed `Start-Caelestia.ps1 -Command State`. This avoids confusing native device identifiers with Qt display names.

For example, to auto-hide the bar on a secondary monitor:

```json
{
    "bar": {
        "persistent": false
    }
}
```

### Options that ignore per-monitor overrides

The following global options are read only from the root `%LOCALAPPDATA%\caelestia-windows\config\shell.json` and ignored in per-monitor files:

- `appearance`: `anim.*`, `transparency.*`
- `bar.tray`: `hiddenIcons`, `iconSubs`
- `bar.workspaces`: `ignoredTags`, `specialWorkspaceIcons`, `windowIcons`, `workspaceIcons`
- `dashboard`: `mediaUpdateInterval`, `resourceUpdateInterval`
- `general`: `apps.*`, `battery.*`, `idle.*`, `logo`
- `launcher`: `actionPrefix`, `actions`, `enableDangerousActions`, `favouriteApps`, `hiddenApps`, `specialPrefix`, `useFuzzy.*`, `vimKeybinds`
- `nexus`: `networkRescanInterval`
- `notifs`: `actionOnClick`, `defaultExpireTimeout`, `expire`, `fullscreen`, `fullscreenExpireTimeout`
- `paths`: `lyricsDir`, `wallpaperDir`
- `services`: `audioIncrement`, `brightnessIncrement`, `clockFormat`, `dataUnits`, `defaultPlayer`, `gpuType`, `lyricsBackend`, `maxVolume`, `playerAliases`, `sensorUnits`, `smartScheme`, `visualiserBars`, `weatherLocation`, `weatherUnits`
- `utilities`: `toasts.*`, `vpn.*`
- `windows`: `capture.thumbnail` (default `true`) and `capture.thumbnailSeconds` (default `6`, `0` never closes), `clipboard.*`, `fileManager.*`, `focusFollowsMouse.*`, `launcher.unifiedSearch`, `launcher.fileSearch`, `surfaces.*`, `tiling.*` (Windows extensions). The retired `capture.ui` setting is ignored; saved profiles are not rewritten.

---

## Key sections in `shell.json` and Windows differences

### `appearance` and `border`

Controls scaling, rounding, spacing, padding, fonts, animation durations, transparency, and the outer screen frame border.

- **Bundled fonts:** `GoogleSansFlex` (headline, title, body, label), `Rubik` (clock, workspaces), and `Material Symbols Rounded` (icons) are bundled and loaded into the Caelestia process automatically—you do not need to install them into `C:\Windows\Fonts`.
- **Monospace font (`appearance.font.mono`):** Defaults to `"CaskaydiaCove NF"`. Install Cascadia Code Nerd Font in Windows or change `appearance.font.mono.family` to `"Cascadia Mono"` or `"Consolas"`.
- **Transparency (`appearance.transparency`):** Set `"enabled": true` to use semi-transparent surfaces (`base`: `0.85`, `layers`: `0.4`). Works whether Windows system transparency effects are on or off.
- **Dynamic color schemes:** The profile-local pinned Caelestia CLI generates Material You palettes. `services.smartScheme` selects smart mode/variant. `windows.wallpaperSurfaceTint` is off by default. Turn on **Tint backgrounds** in **Wallpaper & style** to add more wallpaper colour to dynamic backgrounds and containers. Python and a first-launch download are required; failure retains the fixed palette. Wallpaper Engine previews drive the same generator.
- **Expressive Material 3 shapes:** The native `M3Shapes` QML plugin (`windows/deps/m3shapes`) is compiled and staged on Windows, providing authentic `M3Shapes.MaterialShape` ambient media shapes, cover-art masking, loading indicators, and morph animations.

### `bar`

Controls the left vertical bar, workspaces indicator, active window title, system tray, clock, and status icons.

```json
{
    "bar": {
        "persistent": true,
        "showOnHover": true,
        "dragThreshold": 20,
        "scrollActions": {
            "workspaces": true,
            "volume": true,
            "brightness": true
        },
        "popouts": {
            "activeWindow": true,
            "tray": false,
            "statusIcons": true
        },
        "workspaces": {
            "shown": 5,
            "activeIndicator": true,
            "occupiedBg": false,
            "showUnoccupied": true,
            "perMonitor": true,
            "showWindows": true,
            "maxWindowIcons": 5,
            "activeTrail": false,
            "displayType": "shapes",
            "label": "  ",
            "occupiedLabel": "󰮯",
            "activeLabel": "󰮯",
            "capitalisation": "preserve",
            "workspaceIcons": [],
            "windowIcons": [
                {
                    "regex": "steam(_app_(default|[0-9]+))?",
                    "icon": "sports_esports"
                }
            ]
        },
        "activeWindow": {
            "compact": false,
            "inverted": false,
            "showOnHover": true
        },
        "tray": {
            "background": false,
            "recolour": false,
            "compact": true,
            "iconSubs": [],
            "hiddenIcons": []
        },
        "clock": {
            "background": false,
            "showDate": false,
            "showIcon": true
        },
        "statusIcons": [
            { "id": "lockStatus", "enabled": false },
            { "id": "audio", "enabled": true },
            { "id": "microphone", "enabled": false },
            { "id": "kbLayout", "enabled": false },
            { "id": "network", "enabled": true },
            { "id": "bluetooth", "enabled": true },
            { "id": "battery", "enabled": true }
        ],
        "entries": [
            { "id": "logo", "enabled": true },
            { "id": "workspaces", "enabled": true },
            { "id": "spacer", "enabled": true },
            { "id": "activeWindow", "enabled": true },
            { "id": "spacer", "enabled": true },
            { "id": "tray", "enabled": true },
            { "id": "clock", "enabled": true },
            { "id": "statusIcons", "enabled": true },
            { "id": "power", "enabled": true }
        ],
        "excludedScreens": []
    }
}
```

**Windows differences:**

- `bar.workspaces.shown` (clamped `1..20`) also sets `Hyprland.workspaceLimit` on the Windows backend: numeric workspace switches and relative scrolling create missing virtual desktops up to this count, while any existing virtual desktops above `shown` remain addressable and are never deleted automatically.
- `bar.workspaces.specialWorkspaceIcons` and `showWindowsOnSpecialWorkspaces` have no effect because Windows virtual desktops do not have Hyprland `special:` scratchpads.
- `bar.entries` `tray`: enabled in the shipped Windows defaults. Set `enabled` to `false` to hide the tray.
- `bar.tray.compact`: `true` in the shipped Windows defaults. The compact tray shows a chevron that expands the icon list. Set it to `false` to keep the icons inline.
- `bar.popouts.tray`: `false` in the shipped Windows defaults because Windows tray menus belong to their applications. Right-clicking asks the application to open its native Win32 menu. Caelestia does not build an inline QML `TrayMenu`, and the application decides whether and where to show its menu.
- `bar.statusIcons`: `"audio"`, `"network"`, `"bluetooth"`, and `"battery"` are supported out of the box. `"lockStatus"`, `"microphone"`, and `"kbLayout"` default to disabled because the Windows backend does not provide Hyprland keyboard/lock state.

### `launcher` and `paths`

Controls the bottom application and action launcher drawer.

```json
{
    "launcher": {
        "enabled": true,
        "showOnHover": false,
        "maxShown": 7,
        "maxWallpapers": 9,
        "specialPrefix": "@",
        "actionPrefix": ">",
        "enableDangerousActions": false,
        "dragThreshold": 50,
        "vimKeybinds": false,
        "favouriteApps": [],
        "hiddenApps": [],
        "useFuzzy": {
            "apps": false,
            "actions": false,
            "schemes": false,
            "variants": false,
            "wallpapers": false
        }
    },
    "paths": {
        "wallpaperDir": "~/Pictures/Wallpapers",
        "lyricsDir": "~/Music/lyrics/",
        "sessionGif": "root:/assets/kurukuru.gif",
        "mediaGif": "root:/assets/bongocat.gif",
        "noNotifsPic": "root:/assets/dino.png"
    }
}
```

**Windows differences:**

- **Search (`windows.launcher`):** `unifiedSearch` (default `true`) searches apps, files, open windows and commands in one list with a preview. Set it to `false` for the original app list. `fileSearch` (default `true`) adds files from Arke. It needs Arke running with its search index turned on, and uses the executable described under [Preferred file manager configuration](#preferred-file-manager-configuration) even when `preferred` is `windows`. Without Arke the rest of the search still works. Both are under **Nexus > Panels > Launcher**. Clipboard history is searched only in the Clipboard scope.
- **App catalog:** Enumerates Windows `shell:AppsFolder` and Start menu shortcuts. Launch counts are stored in `%LOCALAPPDATA%\caelestia-windows\state\apps-frequencies.json`.
- **Wallpapers:** `paths.wallpaperDir` defaults to the `Wallpapers` subfolder of the Windows Pictures known folder (for example `%USERPROFILE%\Pictures\Wallpapers`, or a Pictures folder redirected to OneDrive). An explicit `paths.wallpaperDir` or the `CAELESTIA_WALLPAPER_DIR` environment variable still wins. Known Folders are resolved once at startup, so a folder redirection changed while the shell is running takes effect after a restart. When Pictures is redirected, the shell checks the new `Wallpapers` folder and the old `<profile>\Pictures\Wallpapers` folder for images in the background, so an unavailable share or an unpopulated OneDrive folder cannot stall startup; the old folder is used only when the new one has no images. "No images" means no locally available images were found: a remote or cloud folder that is offline, or not yet downloaded, counts as empty, which does not confirm that the remote folder really is. Selecting a wallpaper in `> wallpaper` applies it to the Windows desktop via `Quickshell.Windows.Wallpaper`.
  The launcher's `> wallpaper` picker and Nexus **Wallpaper & style > Wallpapers** both show the resolved folder path. **Open wallpapers folder** creates the folder if it is missing and opens it in File Explorer. **Add wallpaper…** opens the native file picker for PNG, JPEG, BMP and WebP images; the chosen file is copied into the scanned folder. An existing file is never replaced: a numbered suffix is added (for example `Photo (2).png`). Folder creation, copies and the collision check run in a background PowerShell process, so a large image or an unavailable network folder cannot freeze the shell. Both actions are disabled until the job finishes, a failure notification names its category, and a running job can be cancelled; a job that reports nothing is stopped after five minutes. The copy writes a `.caelestia-import-<32-hex>.partial` temporary in a hidden `.caelestia-import-staging` subfolder and publishes it with a rename only when it is complete, so a killed shell leaves no truncated image under the final name and a retry still gets the plain name. The scan lists only top-level image files, so the staging folder and its temporaries never appear as wallpapers. Abandoned temporaries older than an hour are removed by the next copy, only inside that staging subfolder and only when their name is an exact service pattern with a real 32-hex GUID; files in the wallpapers folder itself are never deleted. The picker rescans after a successful copy, so the new image appears without restarting the shell. An image that is copied into the folder outside the shell (for example in File Explorer) appears when the picker is opened again or when **Refresh wallpapers** is pressed. While Wallpaper Engine's own picker hides the local folder, a successful import switches the displayed source to the folder and a **Show Wallpaper Engine** / **Show local wallpapers** button switches it back; this does not change the configured Wallpaper Engine picker. With the `both` picker the local folder is always listed, so an import or **Refresh wallpapers** keeps the Wallpaper Engine entries visible. The empty-folder message names the path and explains both ways to add images.
- **Actions (`launcher.actions`):** Session actions in the launcher (`Shutdown`, `Reboot`, `Logout`, `Lock`, `Sleep`) route through the Windows session service allowlist; arbitrary Linux shell commands (`systemctl`, `loginctl`, `caelestia` CLI) are translated if they match the session allowlist or refused without running a detached process.

### `dashboard` and `services`

Controls the top dashboard drawer and platform service intervals/units.

```json
{
    "dashboard": {
        "enabled": true,
        "showOnHover": true,
        "showDashboard": true,
        "showMedia": true,
        "showPerformance": true,
        "showWeather": true,
        "mediaUpdateInterval": 500,
        "resourceUpdateInterval": 1000,
        "dragThreshold": 50,
        "performance": {
            "showBattery": true,
            "showGpu": true,
            "showCpu": true,
            "showMemory": true,
            "showStorage": true,
            "showNetwork": true
        }
    },
    "services": {
        "weatherLocation": "",
        "weatherUnits": "Auto",
        "sensorUnits": "Celsius",
        "dataUnits": "Binary",
        "clockFormat": "Auto",
        "gpuType": "Auto",
        "visualiserBars": 60,
        "audioIncrement": 0.05,
        "brightnessIncrement": 0.1,
        "maxVolume": 1.0,
        "smartScheme": true,
        "defaultPlayer": "Spotify",
        "playerAliases": [
            { "from": "com.github.th_ch.youtube_music", "to": "YT Music" }
        ]
    }
}
```

**Windows differences:**

- **Media (`Players`):** Backed by Windows GSMTC (`GlobalSystemMediaTransportControlsSessionManager`). Per-player volume, window raise/quit, and URI opening are not part of GSMTC.
- **Audio (`maxVolume`):** Capped at `1.0` (100%) by Windows Core Audio.
- **Volume step (`audioIncrement`):** Defaults to `0.05` (5%) for scrolling and shell-owned volume keys, including microphone and app-volume sliders. Set `services.audioIncrement` or use Settings > Services > Volume step to override it; existing explicit values are preserved.
- **Audio visualizer:** `Caelestia.Windows.Audio` supplies WASAPI loopback analysis to the original `Audio.cava` and `Audio.beatTracker` contracts. Lyrics remain unavailable.
- **Profile picture:** Clicking the avatar in the dashboard opens a file picker. The image is copied to `profile-picture` in the shell's state folder (not `~/.face`) and shown ahead of the Windows account picture, which is never changed.
- **CPU temperature:** Windows exposes no unprivileged CPU die temperature. The dashboard reads it from [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) when it is running elevated with its remote web server on `127.0.0.1:8085`, using the signed [PawnIO](https://pawnio.eu/) driver. Without it the card shows "Unavailable". Setup, once: `winget install namazso.PawnIO` and `winget install LibreHardwareMonitor.LibreHardwareMonitor`, enable Options > Remote Web Server, and start it at sign-in with a scheduled task that runs with highest privileges. LibreHardwareMonitor 0.9.6 ignores its `listenerIp` setting and listens on all interfaces, so add an inbound Windows Firewall block rule for TCP 8085. Loopback traffic is not filtered, so the shell still reads it. Nothing here is installed or configured by the shell.

### `notifs`, `sidebar`, `osd`, and `utilities`

```json
{
    "notifs": {
        "expire": true,
        "fullscreen": "On",
        "defaultExpireTimeout": 5000,
        "fullscreenExpireTimeout": 2000,
        "clearThreshold": 0.3,
        "expandThreshold": 20,
        "actionOnClick": false,
        "groupPreviewNum": 3,
        "openExpanded": false
    },
    "osd": {
        "enabled": true,
        "hideDelay": 2000,
        "enableBrightness": true,
        "enableMicrophone": false
    },
    "sidebar": {
        "enabled": true,
        "showOnHover": false,
        "minHoverThreshold": 200,
        "dragThreshold": 80
    },
    "utilities": {
        "enabled": true,
        "maxToasts": 4,
        "quickToggles": [
            { "id": "wifi", "enabled": true },
            { "id": "bluetooth", "enabled": true },
            { "id": "dnd", "enabled": true }
        ]
    }
}
```

**Windows differences:**

- **Notification mirroring:** Local notifications are persisted to `state\notifs.json`. Mirrored Windows system toasts require one-time user consent in the notification center and are not written to disk (Windows owns their lifetime).
- **Utilities cards and quick toggles:**
  - Quick toggles are limited to `wifi`, `bluetooth`, and `dnd` (Linux `vpn` and quick-toggle `recorder` are hidden).
  - The **Keep-awake (Idle inhibit)** card holds a native `PowerCreateRequest` for display and system availability while enabled. The request is owned by the shell process, so it cannot outlive the shell.
  - The **Screen recorder** card uses `ffmpeg` (`gdigrab`) when `ffmpeg.exe` is on `PATH` and writes fullscreen recordings to `%USERPROFILE%\Videos\Caelestia\recording_<timestamp>.mp4`.

### `session`, `general`, and `lock`

- `session.commands`: Accepts canonical action names (`["logout"]`, `["poweroff"]` / `["shutdown"]`, `["hibernate"]`, `["reboot"]`, `["lock"]`, `["suspend"]`, `["firmware"]`). Only allowlisted session actions execute; arbitrary commands are ignored for safety.
- `general.apps` and `general.idle`: Linux terminal/explorer app arrays (`foot`, `thunar`) and Linux `dpms`/`idle` command arrays are not used on Windows.
- `lock`: The upstream Linux lock configuration is ignored on Windows. Windows lock behavior is configured under `windows.lockScreen` instead.
- `windows.lockScreen.syncWallpaper` in `config/shell.json` defaults to `false`. Turn on **Sync lock screen wallpaper** in **Nexus > Wallpaper & style** to copy the current wallpaper to your Windows lock screen and follow changes. Animated wallpapers use a still preview or the bundled wallpaper. Turning sync off leaves the last image in place. Choose another image or Windows Spotlight in **Windows Settings > Personalization > Lock screen**. Windows still handles sign-in and Windows Hello.
- `windows.lockScreen.caelestiaLock` in `config/shell.json` defaults to `false`. Turn on **Use Caelestia lock screen** in **Nexus > Wallpaper & style** to route the session menu Lock action, the `lock` IPC command, and a runtime `Super+Shift+L` shortcut to a full-screen Caelestia overlay on every monitor. The shortcut exists only while the feature is available. The toggle is available only for a local Windows account. Microsoft and domain accounts show **Requires a local account**, and every explicit lock trigger uses the normal Windows lock there.
- The Caelestia overlay verifies the typed password for the current local user with `LogonUserW` on a native worker thread. The password never enters a command line, environment variable or log. Ordinary wrong attempts keep the overlay locked and add a short exponential backoff. A correct password releases the keyboard hook and dismisses the overlay before crash-marker cleanup is retried. If verification is unavailable, reports account lockout or stalls, the overlay hands off to the real Windows lock.
- While the overlay is active, the shell writes a small crash marker in the runtime directory, installs a low-level keyboard filter for Win keys, Alt+Tab, Alt+Esc, Ctrl+Esc, Alt+F4 and Ctrl+Shift+Esc, and keeps the overlay topmost on each monitor. Normal typing still reaches the password field. Ctrl+Alt+Del cannot be filtered by an application.
- The lock needs no administrator rights and writes no Task Manager policy. While locked, it polls about every 250 ms for `taskmgr.exe`. If Task Manager starts, Caelestia immediately calls `LockWorkStation()`, so the real Windows lock protects the session before Task Manager can be used to kill the shell. The same handoff happens after the overlay loses the foreground to another process for about 1 second without regaining it.
- `windows.lockScreen.idleSeconds` defaults to `0`, which means the Caelestia lock never falls back by itself. A positive value calls `LockWorkStation()` after that many seconds while the overlay remains up. The real Windows lock then protects the session beneath it.
- If the shell exits or crashes while the overlay is active, the desktop supervisor finds the crash marker and calls `LockWorkStation()`. If Windows reports a session unlock after Win+L or Ctrl+Alt+Del -> Lock, the overlay dismisses itself so the user does not unlock twice.
- When preparation succeeds, this protects a signed-in desktop against ordinary application switching, task switching, closing the overlay with keyboard shortcuts, and a casual attempt to use Task Manager against the shell. It is not a credential provider and does not replace LogonUI. Win+L and Ctrl+Alt+Del still reach Windows' secure lock and security options. Sign out, switch user, booting another operating system, or using administrative access outside the signed-in session are outside its boundary.

Wallpaper Engine settings live in `config/windows.json` under
`windows.wallpaperEngine`. `enabled` defaults to `false` when the key is absent,
so a fresh install and a profile that never opted in keep the bundled Caelestia
wallpaper. Set it to `true` (or use the Nexus toggle) to opt in. The old
`"auto"` value is still accepted for existing profiles and enables automatic
activation when Wallpaper Engine is detected and running; a saved `"auto"` is a
value, not the new default, so no upgrade rewrites it. Nexus writes `true` or
`false` only when the user changes the toggle. `picker` accepts `"engine"`,
`"files"` or `"both"`, and `monitor` defaults to `"Monitor0"`.
After a successful settings save, the Nexus toggle sends Wallpaper Engine's
documented `-control stop` when switched off and `-control play` when switched
on. These commands affect all displays without quitting WE or replacing its
selected wallpapers. Startup sends stop once if the saved setting is off and
WE is running. Later discovery polls, settings-file notifications and wallpaper
changes inside WE do not repeat the command. The existing Live/non-smoke gate
and Python bridge are required. Nexus reports dispatch errors. Actual desktop
release and restoration on every monitor still require an owner live check.

The picker targets its owning display, for both images and Wallpaper Engine
projects. `monitor` remains the default palette source and the target for
requests without a display. Explicit display requests never fall back to it.
Wallpaper Engine targeting requires a unique active device-path selection or
managed monitor-map entry; an unavailable mapping is reported without changing
another display. The shell retains its own image beneath the external output,
and an enabled but missing or stopped Wallpaper Engine leaves that image
visible instead of blanking the desktop.

The shell records the wallpaper picks a fresh profile made in Caelestia in
`state/caelestia/wallpaper/desktop.json`:

```json
{
  "version": 1,
  "wallpaper": "D:\\Wallpapers\\space.jpg",
  "monitors": {"<display-target-id>": "D:\\Wallpapers\\other.jpg"}
}
```

`wallpaper` is the profile-wide pick. `monitors` stores per-display picks, so a
pick on one monitor leaves the other monitors on their own pick or on the
profile-wide one. The record is only written when the user picks a wallpaper in
Caelestia (the launcher picker or Nexus). A fresh profile shows the bundled
`assets/wallpaper.webp` until the first pick and only Caelestia picks after
that. It does not follow the Windows desktop wallpaper: a change made in
Windows Settings, by Wallpaper Engine, by another application or by an older
Caelestia build is not adopted. A pick may still also apply the image to the
Windows wallpaper, but the shell's source of truth is the recorded pick, not
the Windows setting. On a fresh install, change the wallpaper in Caelestia, not
in Windows Settings.

The `wallpaper` IPC target is available on Windows with upstream's functions:
`get` returns the current path, `list` returns the scanned paths separated by
newlines, and `set <path>` applies a pick through the launcher and Nexus path,
including the fresh-profile pick record. The target is gated like those
pickers, so it refuses while `CAELESTIA_COMBINED_LIVE` is not `1` or smoke mode
is on.

```powershell
qs ipc call wallpaper set "D:\Wallpapers\space.jpg"
```

A profile upgrading from an older build behaves exactly as before this change.
The shell follows the Windows wallpaper, including per-display images and
changes made in Windows Settings. It does not consult or write the pick record.

The shell classifies a profile once through
`state/caelestia/wallpaper/profile.json`, written synchronously at startup
before theme tokens, palette state or the wallpaper record can be created. When
that marker is missing, the presence of the Caelestia state directory
`state/caelestia` means an earlier build ran: the installer's empty `state`
directory is not used because every start, fresh or upgrade, creates it. The
result is recorded in the marker, so a first start that crashes after writing
`theme-tokens.json` is still treated as the same fresh profile on the next
start. A record with malformed JSON or an unknown `version` is never
reinterpreted or rewritten on load: a fresh profile keeps showing the bundled
asset until an explicit pick replaces the record.

A rollback is safe by design. An older Caelestia build may change the Windows
wallpaper without updating the pick record. When the newer build runs again,
the fresh profile keeps its recorded Caelestia pick, or the bundled asset when
it has none, and ignores that change. This is intended, not a migration
failure; the old build cannot know the newer record.

Deleting `desktop.json` removes the saved fresh-profile picks. A fresh profile
then returns to the bundled asset. An existing profile is unaffected because it
follows Windows.

An acknowledged Wallpaper Engine handback returns the desktop to Caelestia even
while the engine process keeps running. A Wallpaper Engine process that is
running but not enabled, or has not handed the desktop back, still owns a
visible wallpaper window. The pinned backend places marked backgrounds below
every visible foreign child and refuses an above-icons embed while one exists,
so the bundled background is mounted and ready but the engine's window covers
it until the process quits or hands the desktop back. Covering a running engine
before a handback would need a backend change.

Windows banner replacement is also configured in `config/windows.json`:

```json
{
  "windows": {
    "notifications": {
      "replaceSystemBanners": true,
      "keepSystemBanners": ["Example.App_123!App"]
    }
  }
}
```

`replaceSystemBanners` defaults to `true`; set it to `false` to leave Windows
banners alone. It takes effect only while system mirroring is active and
Windows has granted access. `keepSystemBanners` defaults to an empty list and
contains exact, case-insensitive Windows app user model IDs (AUMIDs), not app
display names. Windows system toasts matching `Windows.SystemToast.*` and
`Windows.Defender.SecurityCenter` are always excluded. Changes are watched.
For an app not yet present in Windows notification settings, the first
notification can still produce a native banner before its setting is changed.
The journal in `state\banner-suppression.json` records previous `ShowBanner`
values for recovery; user changes made while suppression is active are kept.
The setting does not turn on Focus or remove notifications from Action Center.
Actual immediate Windows banner behavior still needs live verification.

### `background`

Controls the desktop wallpaper surface, desktop clock, and desktop audio visualizer:

```json
{
    "background": {
        "enabled": true,
        "wallpaperEnabled": true,
        "desktopClock": {
            "enabled": false,
            "scale": 1.0,
            "position": "bottom-right",
            "invertColors": false,
            "background": {
                "enabled": false,
                "opacity": 0.7,
                "blur": true
            },
            "shadow": {
                "enabled": true,
                "opacity": 0.7,
                "blur": 0.4
            }
        },
        "visualiser": {
            "enabled": false,
            "autoHide": true,
            "blur": false,
            "rounding": 1,
            "spacing": 1
        }
    }
}
```

**Windows differences:**

- Embedded into the Windows desktop (`Progman` / `WorkerW`, including the Windows 11 24H2 child `WorkerW` hierarchy) via `Quickshell.Windows.DesktopLayer`.
- Supports placing the surface either behind desktop icons (`Behind`, default) or above desktop icons (`Replace`) without altering Explorer's persistent icon settings.
- Supports static wallpaper images with original shader transitions; video wallpapers are not supported because the portable build excludes Qt Multimedia.
- `background.visualiser` loads when an `Audio.cava` provider is present from the native WASAPI analysis plugin.

---

## Tiling and gaps configuration

The Windows extension `windows.tiling` is validated by the tiling facade and
watched through `GlobalConfig`. Defaults are disabled, Observe mode when enabled,
`dwindle` layout, 5 DIP inner gaps per window side (10 total), 10 DIP outer gaps,
20 DIP outer gaps for a single tiled window, and `borderColours: true`. Example:

```json
{"windows":{"tiling":{"enabled":false,"mode":"observe","layout":"scrolling","scrollingColumnWidth":0.5,"scrollingCenter":"overflow","gapsIn":5,"gapsOut":10,"singleWindowGapsOut":20,"borderColours":true,"include":["exe:notepad.exe"],"exclude":[],"float":["title:*Dialog*"],"monitors":{"*DISPLAY2":false}}}}
```

Rules are wildcard arrays or semicolon-separated strings. `exe:`, `class:` and
`title:` select individual window facts (`exe:` matches the executable that owns
the window, for example `exe:WindowsTerminal.exe` rather than the `wt.exe`
launcher alias). `float` and disabled-monitor patterns
are exclusions and win over inclusions. Interactive requires a non-empty include
list. Live changes apply incrementally without stopping an active session
(switching `layout` rebuilds layout trees in place while preserving allowlists,
explicit floats, and single-owner protection); only disabling tiling, switching
to Observe, or removing all valid include rules stops the session. Omitted
layout keys (`layout`, `masterFactor`, `masterOrientation`,
`scrollingColumnWidth`, `scrollingCenter`) are not written to the backend, so
saved runtime layout choices in
`%LOCALAPPDATA%\caelestia-windows\state\tiling-layout.json` are preserved;
removing a previously configured layout key from `shell.json` reverts that
field live to its default. A malformed
selector is ignored and logged by index, never by pattern text.
`singleWindowGapsOut` replaces `gapsOut` when exactly one window is tiled on a
monitor/workspace, excluding minimized and maximized windows. Maximized windows
continue to fill the Windows work area. `borderColours` applies scheme primary
and dim onSurfaceVariant borders on Windows 11 build 22000+, following focus
and scheme changes. Colours use upstream 0xe6/0x11 alpha blended against surface.
Disabling colouring/tiling, leaving management or normal shell exit restores
the system default border. Older Windows skips colouring.
See [the full schema](../services/tiling/README.md). Nexus exposes these tiling,
layout, gap, and focus-follows-mouse options on its **Window management** page.

Explicit launcher switches override environment variables, which override profile
values. `CAELESTIA_WINDOWS_TILING=off|observe|interactive`,
`CAELESTIA_WINDOWS_TILING_INCLUDED` and `CAELESTIA_WINDOWS_TILING_EXCLUDED`
remain available. Production accepts `-TilingMode`, `-TilingIncluded` and
`-TilingExcluded`; omitted switches allow the profile to apply. Smoke forces off.

The underlying `Quickshell.Windows.Tiling` singleton exposes the following layout and gap properties:

- `enabled` (`bool`, default `false`)
- `layout` (`string`, default `"dwindle"`, in `windows.tiling` and Nexus): `"dwindle"`, `"master"`, or `"scrolling"`
- `gapsIn` (`int`, default `5`, in `windows.tiling` and Nexus): Inner inset per tiled window side in DIPs, 10 total between windows
- `gapsOut` (`int`, default `10`, in `windows.tiling` and Nexus): Outer gap to the monitor work area in DIPs
- `singleWindowGapsOut` (`int`, default `20`, in `windows.tiling` and Nexus): Outer gap with exactly one tiled window
- `borderColours` (`bool`, default `true`, in `windows.tiling` and Nexus): Enable managed-window DWM border colours
- `activeBorderColour`, `inactiveBorderColour` (`color`): Supplied live by the facade from the scheme; unset native colours use the system default
- `preserveSplit` (`bool`, default `true`)
- `smartSplit` (`bool`, default `false`)
- `forceSplit` (`int`, default `0`): `0` (follow cursor/auto), `1` (left/top), `2` (right/bottom)
- `defaultSplitRatio` (`double`, default `1.0`, range `0.1`–`1.9`)
- `masterNewStatus` (`string`, default `"slave"`): `"master"`, `"slave"`, or `"inherit"`
- `masterNewOnTop` (`bool`, default `false`)
- `masterOrientation` (`string`, default `"left"`, in `windows.tiling` and Nexus): `"left"`, `"right"`, `"top"`, `"bottom"`, `"center"`
- `masterFactor` (`double`, default `0.55`, range `0.05`–`0.95`, in `windows.tiling` and Nexus)
- `scrollingColumnWidth` (`double`, default `0.5`, range `0.1`–`1.0`, in `windows.tiling` and Nexus): default width for new columns
- `scrollingCenter` (`string`, default `"overflow"`, in `windows.tiling` and Nexus): `"overflow"` (`"on-overflow"` alias normalized to `"overflow"`), `"always"`, `"never"`

The table above lists native backend defaults, also used by the Windows facade.
`layout`, `masterOrientation`, `masterFactor`, `scrollingColumnWidth`, and
`scrollingCenter` persist through `windows.tiling` and Nexus **Window
management**; the remaining split/master options stay backend-only defaults.

### Shell-surface selectors

The window tracker follows the taskbar's own style contract: `WS_EX_APPWINDOW`
forces a task-list entry, while a tool window, a no-activate
(`WS_EX_NOACTIVATE`) window or an owned popup has none. That is separate from
positive shell identity, which is only a known shell class or host process,
`CoreWindow` under a shell host, and the optional list below. A tool-window
fullscreen video is therefore still an occlusion surface even though it is not
in the task list.

A third-party shell can create an activatable, taskbar-hidden popup that exposes
none of those properties. Add typed selectors for those windows under
`windows.shellSurfaces.extra` in `config/shell.json`; the list is empty by
default and changes apply live:

```json
{"windows":{"shellSurfaces":{"extra":["exe:some-shell.exe","title:Task Switcher"]}}}
```

Selectors use the same wildcard dialect as tiling: `exe:` matches the executable
file name or basename, `class:` the Win32 class, `title:` the title, and an
unprefixed pattern the executable or class. Matching is case-insensitive and
whole-value; arrays and semicolon-separated strings are accepted. Non-string
elements are ignored and only counted in the log. `screen:` rules are rejected
here because a shell surface is not monitor-scoped. A malformed selector is
ignored and logged by index, never by pattern text. Marking a window here
excludes it from the task model, the active-window fallback and tiling, and
prevents it from seeding AppBar fullscreen.

---

## Clipboard history configuration

The `caelestia:clipboard` picker is backed by Windows' native clipboard history.
`windows.clipboard` in `shell.json` gates it; defaults are enabled with no key
bound.

```json
{"windows":{"clipboard":{"enabled":true}}}
```

| Field | Type | Default | Meaning |
| --- | --- | --- | --- |
| `enabled` | bool | `true` | Construct the native clipboard service and allow the picker to open. |

Disabling the option shuts the native backend down and destroys it instead of
merely hiding the picker: the worker thread stops, the WinRT event
subscriptions are revoked, a pending paste is cancelled, retained history and
preview ownership are cleared, no clipboard history is read and the global
shortcut is a no-op. Changes reload live. The shell never enables Windows
clipboard history or changes its settings; when Windows has it off, the picker
offers a button that opens `ms-settings:clipboard`. Password-manager
exclusions, pinned items, size limits and sync remain Windows' decisions.
Preview images and explicitly opened text files are written only inside the
instance's own directory, `<cacheRoot>\clipboard\<pid>-<random>` under the
Quickshell cache directory, and that one directory is deleted on shutdown. See
[the clipboard notes](../services/clipboard/README.md) for the shortcut, IPC
target and remaining live verification.

Add the key bind separately; binding `Super+V` replaces Windows' own Win+V panel
for that chord. See [KEYBINDS.md](KEYBINDS.md).

---

## Preferred file manager configuration

`windows.fileManager` is opt-in and defaults to Windows Explorer. When
`preferred` is `arke`, Caelestia's own folder and reveal actions use Arke's
`arke.exe --api -` JSON interface: recording reveal, screenshot thumbnail
reveal, wallpaper folder opening, launcher and Nexus "open file location", and
capture tray or thumbnail reveal. Opening a file still uses its normal application.

```json
{"windows":{"fileManager":{"preferred":"arke","arkePath":"C:\\Tools\\Arke\\arke.exe"}}}
```

`arkePath` is optional. Without it, Caelestia checks only
`%LOCALAPPDATA%\Programs\Arke\arke.exe`,
`%USERPROFILE%\scoop\apps\arke\current\arke.exe`, and
`%ProgramFiles%\Arke\arke.exe`, in that order. It never searches PATH.

A configured path must be an absolute local-drive file whose leaf is exactly
`arke.exe`. An invalid or missing configured executable makes Arke unavailable;
it does not fall through to another copy. Requests are UTF-8 JSON on stdin, the
reply is capped at about 16 KB, and target paths never appear on the command line.

Explorer fallback happens only for a clear failure: Arke is missing, the client
cannot start, or Arke returns a documented v1 rejection (`bad_request`,
`unknown_command`, `unsupported_version`, `not_allowed`, or `not_found`). A
timeout, malformed reply, unrecognized reply, or other ambiguous failure logs a
warning and does nothing, so the same folder is not opened twice. `open_settings`
has no Explorer equivalent and reports failure instead.

Caelestia does not install Arke or write registry, COM, policy, browser, or
file-association settings. Settings > Window management > File manager shows the
preference, optional path, detection status, and a button for Arke's own settings.

Win+E remains Windows behavior by default. Set `windows.surfaces.fileManager` to
`caelestia` to route it to the preferred manager once Arke is ready.
That route is in memory only, yields to an explicit Win+E bind, and is separate
from Arke's own optional Win+E hook, which Caelestia cannot detect or manage.

## Windows surfaces configuration

`windows.surfaces` chooses whether Caelestia or Windows answers the shortcuts
for each native surface. Settings > Window management > Windows surfaces edits
the same values.

```json
{"windows":{"surfaces":{"start":"caelestia","search":"windows","notifications":"caelestia","quickSettings":"windows","widgets":"windows","fileManager":"windows","powerMenu":"windows"}}}
```

| Field | Values | Default | Shortcuts |
| --- | --- | --- | --- |
| `start` | `caelestia`, `windows` | `caelestia` | Win, Ctrl+Esc |
| `search` | `caelestia`, `windows` | `windows` | Win+S, Win+Q |
| `notifications` | `caelestia`, `windows` | `caelestia` | Win+N |
| `quickSettings` | `caelestia`, `windows` | `windows` | Win+A |
| `widgets` | `windows`, `off` | `windows` | Win+W |
| `fileManager` | `caelestia`, `windows` | `windows` | Win+E |
| `powerMenu` | `caelestia`, `windows` | `windows` | Win+X |

A missing or invalid value uses the default. The shell applies the choice as an
in-memory shortcut overlay in the backend and never writes `keybinds.json`, the
registry or Explorer settings. A Caelestia surface stays on Windows until its
panel is ready, and Windows gets every native shortcut back when Caelestia stops.
An explicit bind in `keybinds.json` on one of these chords wins, and Settings
names the bind that overrides the surface. The `fileManager` surface also
requires `windows.fileManager.preferred` to be `arke`, a detected or configured
Arke executable. While an elevated app has the
foreground, Windows handles these shortcuts; use Win+Shift+Space to open the
Caelestia launcher there.

## Focus follows mouse configuration

`windows.focusFollowsMouse` enables Caelestia's managed hover focus while the
shell runs. Hovering skips elevated windows. An explicit click can still focus
them. The option is off by default.

While managed hover focus is active, launcher shortcuts and new tiled windows
use the monitor under the pointer when they open. Without focus tracking,
they use the focused monitor.

```json
{"windows":{"focusFollowsMouse":{"enabled":true,"delay":100,"raise":false}}}
```

| Field | Type | Default | Meaning |
| --- | --- | --- | --- |
| `enabled` | bool | `false` | Use managed hover focus while the shell runs. |
| `delay` | int | `100` | Milliseconds before focus changes, clamped to 0-5000. |
| `raise` | bool | `false` | Bring the focused window to the top. |

Changes reload live. The managed backend temporarily turns off Windows X-Mouse
if it was on and restores it on disable or a clean shell exit. It does not
change the stored Windows preference. If the runtime lacks managed hover focus,
the option is unavailable and the shell leaves the Windows setting alone.

---

## Admin helper files and CLI options

The opt-in admin helper does not add keys to `shell.json`. Its state lives in the scheduled task, named pipe, and per-user audit log:

| Component | Location or name | Notes |
| --- | --- | --- |
| Scheduled task | `Caelestia-AdminHelper` | Per-user logon trigger, `RunLevel: HighestAvailable`. Managed by `Caelestia-AdminHelper.ps1` and **Nexus > Services > Admin helper**. Removed automatically by `Uninstall-Caelestia.ps1`. |
| Elevated helper | `%ProgramData%\Caelestia\admin-helper\caelestia-admin-helper.exe` | Copied from the installation payload on enable with `SYSTEM`/`Administrators` Full Control and owner Read & Execute. Re-enabling refreshes the copy after an update. |
| CLI | `<Prefix>\caelestia-admin.exe` | Runs commands elevated under `%ProgramFiles%\PowerShell\7\pwsh.exe` (`pwsh -NoProfile -NonInteractive`, with `PSModulePath` reset), never Windows PowerShell 5.1. |
| Named pipe | `\\.\pipe\caelestia-admin-helper-<owner-sid>` | DACL grants Full Control to `SYSTEM` and Read/Write only (`0x12019b`) to the owner's SID, with `PIPE_REJECT_REMOTE_CLIENTS`. |
| Audit log | `%ProgramData%\Caelestia\admin-helper\logs\admin-helper.jsonl` | Admin-owned, user-readable directory. One JSON line per request (`time`, `requester`, `clientPid`, `clientPath`, `command`, `cwd`, `decision`, `exitCode`, `durationMs`). Command output is never logged. |

CLI flags:

- `caelestia-admin <command>` runs `<command>` elevated under `pwsh -NoProfile -Command`, streams stdout and stderr back, and exits with the command's exit code.
- `caelestia-admin --status` prints JSON reporting whether the helper is running and lists active grants with remaining seconds.
- `caelestia-admin --revoke` ends the current requester's active grant (`--revoke --key <grantKey>` revokes a specific grant, used by Nexus).
- `caelestia-admin --timeout <seconds> <command>` caps execution wait time (clamped to `1..3600`, default `300`).

Security note: on Windows, a same-user process can spoof its parent using `PROC_THREAD_ATTRIBUTE_PARENT_PROCESS`, so requester scoping stops honest mistakes rather than determined same-user malware. The grant is effectively as strong as Linux `sudo`'s timestamp cache, and Microsoft does not treat UAC as a security boundary for administrator accounts.

---

## Advanced token configuration (`shell-tokens.json`)

> [!CAUTION]
> Only edit `shell-tokens.json` if you want to customize internal base dimensions, corner radii, font sizes, or animation bezier curves. Invalid token values can break panel layout calculations.

You can place overrides in `%LOCALAPPDATA%\caelestia-windows\config\shell-tokens.json` (or per-monitor in `config\monitors\<monitor_name>\shell-tokens.json`). The scale multipliers in `shell.json` (`appearance.rounding.scale`, `appearance.spacing.scale`, `appearance.padding.scale`, `appearance.font.scale`, `appearance.anim.durations.scale`) multiply against these base token values.
