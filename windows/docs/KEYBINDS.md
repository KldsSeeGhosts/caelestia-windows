# Keybinds reference

Back to the [Caelestia for Windows user guide](USER-GUIDE.md).

On Linux, Caelestia relies on Hyprland (`hyprland.conf` or `keybinds.lua`) to capture global shortcuts and run window/workspace dispatchers. On Windows, the Quickshell backend provides a built-in `HotkeyManager` (`Quickshell.Windows.Hotkeys`) that registers chords without the Windows key through `RegisterHotKey` and runs every chord with the Windows key, and every lone-modifier tap or hold, through a low-level keyboard hook (`WH_KEYBOARD_LL`). A `Win+<Key>` bind can opt in to `RegisterHotKey` with `"register": true`; see [Routing](#routing-registerhotkey-or-the-keyboard-hook).

Defaults are staged from `defaults/windows/keybinds.json`. Production seeds `config/keybinds.json` under the recorded profile on first launch only.

---

## Where `keybinds.json` lives

1. **Built-in defaults:** Shipped in the repository at `defaults/windows/keybinds.json`.
2. **User overrides:** `CAELESTIA_WINDOWS_KEYBINDS` selects an explicit file first. Otherwise `"configFile":"keybinds.json"` resolves under `CAELESTIA_CONFIG_DIR` when that file exists, so production uses `%LOCALAPPDATA%\caelestia-windows\config\keybinds.json`. The legacy fallback `"userFile":"caelestia/windows/keybinds.json"` resolves under Qt GenericDataLocation.

`HotkeyManager` watches your `keybinds.json` file and reloads bindings automatically within 200 ms whenever you save changes. It also re-evaluates punctuation keys automatically when your active Windows keyboard layout changes.

---

## Extending vs replacing defaults

First launch copies the complete `keybinds.json` into your profile. Updates leave that file alone. How Caelestia handles the shortcuts depends on the file it loads:

- **Matching copy.** Without `"extends"`, a complete copy of the current defaults keeps the default identity of every binding. Formatting and JSON object field order do not matter. All top-level fields, the order of the `"binds"` array and every binding field must match.
- **Different standalone file.** Adding even one shortcut, changing a description or reordering the array makes every entry in the file explicit, including unchanged ones. The same applies to an untouched older copy if the shipped defaults have changed. Your list replaces the defaults. The backend can still add global shortcuts and named `exec` commands introduced with `"since"` if neither the chord nor the name is taken in the same submap. Those additions keep their default identities.
- **Extended file.** With `"extends": "defaults"`, the backend loads the current defaults on each reload, then applies your overrides and additions. Untouched defaults follow updates and keep their default identities. Your additions and overrides are explicit.

Default identities let Caelestia release shortcuts to Windows and reclaim them as needed. For example, the Start and Notifications settings can return `Super` and `Super+N` to Windows, and Windows can handle them while the launcher or sidebar is unavailable. Explicit bindings take priority over these settings and [hardware media key fallback](#hardware-media-key-fallback).

To add shortcuts and keep fallback, back up `config/keybinds.json` first. If you have an untouched current copy, replace it with a file like this one. If you already extend defaults, add only the entries you want to your existing `"binds"` array.

```json
{
    "extends": "defaults",
    "binds": [
        {
            "keys": "Ctrl+Alt+F9",
            "action": "global",
            "name": "caelestia:launcher",
            "description": "Toggle launcher"
        },
        {
            "keys": "Ctrl+Alt+F10",
            "action": "dispatch",
            "dispatch": "closewindow",
            "description": "Close focused window"
        }
    ]
}
```

To convert an edited or older standalone file, compare your backup with the current [shipped defaults](../../defaults/windows/keybinds.json). Start with `{"extends":"defaults","binds":[]}` and carry over your changes:

- Keep your custom entries. Entries without `"base"` append, so copying the full list duplicates defaults. Check for conflicts with newer defaults, since two actions on the same chord can both run.
- For a remap, use the current default's identity and the new key, for example `{"base":"global:caelestia:mediaToggle@XF86AudioPlay","keys":"Ctrl+Alt+F11"}`. For a `global` bind, use `global:<appid>:<name>`; for `exec`, use `exec:<command>`. If several defaults share that identity, append `@` and the exact shipped `"keys"` string.
- To keep a default off, use `"disabled": true` with its `"base"`, for example `{"base":"global:caelestia:sidebar","disabled":true}`. To change the action or other fields, disable the default and add your custom entry separately. A `"base"` override only changes the keys or disables the binding. The backend ignores unknown identities.

Even an override that repeats the original chord blocks policy control of that binding. Omit the override to restore fallback. A disabled default also prevents surface policy from taking over that chord.

---

## Key combo syntax (`keys`)

Write key combinations as `Modifier+Modifier+Key` (case-insensitive):

- **Modifiers:**
  - `Super`, `Win`, `Meta`, `Logo` (Windows key)
  - `Ctrl`, `Control`
  - `Alt`, `Menu` (Alt key)
  - `Shift`
- **Lone modifier tap:** A single modifier by itself (for example `"Super"`) fires as a tap when pressed and released without another key (`onRelease`). Combinations of multiple modifiers without a regular key are rejected.
- **Letters and digits:** `A`–`Z`, `0`–`9`
- **Function keys:** `F1`–`F24`
- **Navigation and editing:** `Return` / `Enter`, `Space`, `Tab`, `Escape` / `Esc`, `Backspace`, `Delete` / `Del`, `Insert` / `Ins`, `Home`, `End`, `PageUp` / `Page_Up` / `Prior`, `PageDown` / `Page_Down` / `Next`, `Left`, `Right`, `Up`, `Down`, `Print` / `PrintScreen` / `SysRq`, `Pause`, `ScrollLock`, `CapsLock`, `Apps`
- **Punctuation:** `Slash` (`/`), `Period` (`.`), `Comma` (`,`), `Minus` (`-`), `Equal` / `Plus` (`=`), `BracketLeft` (`[`), `BracketRight` (`]`), `Semicolon` (`;`), `Apostrophe` (`'`), `Grave` (`` ` ``), `Backslash` (`\`)
- **Numpad:** `KP_0`–`KP_9` (or `Numpad0`–`Numpad9`), `KP_Add`, `KP_Subtract`, `KP_Multiply`, `KP_Divide`, `KP_Decimal`
- **Media and hardware keys:** `VolumeUp` / `AudioRaiseVolume`, `VolumeDown` / `AudioLowerVolume`, `VolumeMute` / `AudioMute`, `MediaNext` / `AudioNext`, `MediaPrev` / `AudioPrev`, `MediaPlayPause` / `AudioPlay` / `AudioPause`, `MediaStop` / `AudioStop`, `Mail`, `Calculator`
- **Raw virtual key codes:** `vk:0xNN` or `0xNN` (`0x01`–`0xFE`)

> [!NOTE]
> `Ctrl+Alt+Delete` is reserved by the Windows kernel (`Winlogon`) and cannot be bound.

---

## Bind actions (`action`)

Each object in `"binds"` supports `"keys"`, `"action"`, `"description"`, `"onRelease"` (`bool`), `"repeat"` (`bool`) and `"register"` (`bool`, see [Routing](#routing-registerhotkey-or-the-keyboard-hook)), plus action-specific fields. `"exec"` binds also support `"id"`/`"name"` and `"elevate"` (`bool`).

### 1. `"global"` — trigger a Caelestia `CustomShortcut`

Fires a QML `GlobalShortcut` (`CustomShortcut`) registered with `appid: "caelestia"`:

```json
{
    "keys": "Super+D",
    "action": "global",
    "name": "caelestia:dashboard",
    "description": "Toggle dashboard"
}
```

Available Caelestia global shortcut names:

| Shortcut `name` | Description | Source component |
| --- | --- | --- |
| `caelestia:nexus` | Open the Nexus settings window | `daemons/Shortcuts.qml` |
| `caelestia:screenshot` | Shell screenshot picker and editor | `daemons/Shortcuts.qml` |
| `caelestia:screenshotFreeze` | Shell screenshot picker | `daemons/Shortcuts.qml` |
| `caelestia:record` | Start or stop a recording | `daemons/Shortcuts.qml` |
| `caelestia:launcher` | Toggle launcher (fires on release unless interrupted) | `daemons/Shortcuts.qml` |
| `caelestia:launcherInterrupt` | Interrupt lone-Super launcher tap | `daemons/Shortcuts.qml` |
| `caelestia:dashboard` | Toggle top dashboard drawer | `daemons/Shortcuts.qml` |
| `caelestia:session` | Toggle session power menu | `daemons/Shortcuts.qml` |
| `caelestia:sidebar` | Toggle right notification & sidebar drawer | `daemons/Shortcuts.qml` |
| `caelestia:utilities` | Toggle utilities quick-toggles drawer | `daemons/Shortcuts.qml` |
| `caelestia:showall` | Toggle launcher, dashboard, OSD, and utilities together | `daemons/Shortcuts.qml` |
| `caelestia:clearNotifs` | Close all active notifications | `services/Notifs.qml` |
| `caelestia:clipboard` | Open or close the Windows clipboard history picker | `modules/clipboard/ClipboardOverlay.qml` |
| `caelestia:wallpaperPicker` | Open or close the full-screen wallpaper picker | `modules/wallpaperpicker/WallpaperPicker.qml` |
| `caelestia:toggleDnd` | Toggle Do Not Disturb | `services/Notifs.qml` |
| `caelestia:mediaToggle` | Play/pause active GSMTC media player | `services/Players.qml` |
| `caelestia:mediaPrev` | Previous track | `services/Players.qml` |
| `caelestia:mediaNext` | Next track | `services/Players.qml` |
| `caelestia:mediaStop` | Registered for compatibility. The Windows player adapter does not support Stop. | `services/Players.qml` |
| `caelestia:volumeUp` | Raise the default output volume | `services/Audio.qml` |
| `caelestia:volumeDown` | Lower the default output volume | `services/Audio.qml` |
| `caelestia:volumeMute` | Toggle mute on the default output | `services/Audio.qml` |
| `caelestia:brightnessUp` | Increase monitor brightness | `services/Brightness.qml` |
| `caelestia:brightnessDown` | Decrease monitor brightness | `services/Brightness.qml` |

Service actions require their controls to be enabled. Production targets the focused monitor; bounded previews target their selected screen.

### Hardware media key fallback

On backends with shortcut policy support, Caelestia releases only the seven inherited `XF86Audio*` defaults in the [default keys table](#shipped-default-keys) when it cannot perform the corresponding action. Windows or another application can then handle that key. This does not guarantee that anything will respond.

Play/pause, Next and Previous depend on the active player's controls. Stop stays released. Mute requires a controllable default output. Volume Up and Down also require a finite volume reading and a positive, finite volume step. Caelestia reclaims each inherited key when its action becomes available.

Fallback works with a complete matching first-launch copy and with untouched hardware defaults under [`"extends": "defaults"`](#extending-vs-replacing-defaults). Explicit bindings and combinations such as `Ctrl+Super+Space` and `Super+Shift+M` can still consume a key when the action is unavailable. On older backends that do not recognize matching copies, use `"extends": "defaults"` for inherited bindings.

### Screenshots and recording

The shell draws the screenshot picker, editor and region recording controls.
The bundled Caelestia Capture helper, maintained from Glazier, encodes recordings.
The installer places `caelestia-capture.exe`
beside `qs.exe` in the versioned payload, so an update or rollback keeps the
matching shell and helper together. The shell starts the helper with the profile's
`state\caelestia\theme-tokens.json`. The helper registers no capture hotkeys.

The shell binds the same chords Glazier used:

| Action | Default keys | Shortcut |
| --- | --- | --- |
| Screenshot | `PrintScreen` and `Win+Shift+S` | `caelestia:screenshot`, `caelestia:screenshotFreeze` |
| Start or stop recording | `Win+Shift+R` | `caelestia:record` |

These binds deliberately do not set `"register": true`: the shell's keyboard
hook owns them and Glazier's own hotkeys are disabled. To use a different
chord and keep fallback for other keys, [remap the default with `"base"`](#extending-vs-replacing-defaults)
in `keybinds.json`. The three entries carry
`since`, so a legacy profile that replaces the defaults without
`"extends": "defaults"` receives them unless that chord or the
`caelestia:screenshot`, `caelestia:screenshotFreeze` or `caelestia:record`
name is already used.

The launcher also offers **Screenshot**, **Screenshot history**, and **Record screen**. IPC callers can
use `screenshot capture` or the upstream `picker open`, `openFreeze`,
`openClip`, and `openFreezeClip` functions. All open the shell's frozen picker.
Use `screenshot history` to open the history window.

#### Shell screenshot picker

The separate Rust picker and editor are retired. Saved `windows.capture.ui`
values are ignored, and a `glazier.exe` override cannot intercept screenshots.
Launcher Record, the recording shortcut and the Utilities region modes all use
the shell picker.

The picker freezes every screen first, then lets you drag a region, click a
window to select it, or click where no window is to select the whole monitor.
Open shell panels, such as the quota drawer, stay in the image and can be
clicked like a window. They may close behind the frozen image. The launcher's
**Screenshot** action closes the launcher and any other open panel first, and so
does a recording.
Esc or a right click cancels. Releasing the mouse copies the image and shows a
thumbnail by default. The selection cannot span monitors. To change the
automatic action, open **Screenshot history** and choose **Quick Capture**.
It can copy the image, save it, do both, save and copy the path, or leave it
in the thumbnail and history without exporting.

The editor has Pencil (`P`), Highlighter (`H`), Line (`L`), Arrow (`A`),
Rectangle (`R`) and Circle (`C`), a colour and size popover (nine colours, S, M
and L), Undo (`Ctrl+Z`), Redo (`Ctrl+Y` or `Ctrl+Shift+Z`), Clear (press twice),
Copy (`Ctrl+C`), Save (`Ctrl+S`), Done (`Enter`), and Close (`Esc`, which
first closes an open popover). The toolbar sits below the selection, above it when there is no room,
or inside it, and it can be dragged. Text, Blur, numbered steps, the ruler, the
eraser and zoom are not there yet.

**Done** updates the same capture, with its editable strokes, and returns to
the thumbnail. It does not change the clipboard or write an exported file.
**Copy** copies the edited image. **Save** exports a PNG and shows its path.
Neither closes the reopened editor. A later Save makes a new copy instead of
overwriting an earlier export. Canceling discards changes made since the last
Done, Copy, or Save.

The default export folder is the Windows Pictures known folder's
`Screenshots` subfolder. If that folder cannot be written, the default falls
back to Pictures. Files are named `annotate-%Y-%m-%d_%H-%M-%S.png`, adding
` (2)`, ` (3)` for collisions. **Change folder** in Screenshot history
sets the export location. **Save as…** lets you choose a name and location
for a single export.

After a capture the picker shows a rounded thumbnail at the bottom right of
the work area. The image fills the frame by default. The crop only affects the
preview, not the full image sent to the clipboard, editor, or saved file.
Up to five thumbnails exist in total, across all monitors.
Each monitor stacks its own upward with the newest at the bottom, and a sixth
removes the oldest one wherever it is. The pencil opens the editor. Canceling the
editor leaves the last committed thumbnail intact. Hovering pauses the timeout
and shows Copy and Save in the center, plus Close, Pin, Edit, and the folder
action in the corners. Copy and Save dismiss the thumbnail after success.
Click the image to dismiss it, or right-click for options such as **Open image**
and **Save as…**. A short swipe toward the screen edge also dismisses it.
Drag away from the edge to drop the full image into another app. A saved
capture drags its saved file. An unsaved
capture drags a temporary copy with a normal
screenshot name, removed once its card has closed and 5 minutes have passed since the last drag. Dragging never saves to
the screenshots folder.
Thumbnail options in `shell.json` include:

```json
{"windows":{"capture":{"thumbnail":true,"thumbnailSeconds":5,"thumbnailCorner":"bottom-right","thumbnailScale":1,"thumbnailStacking":true,"thumbnailLetterbox":false}}}
```

`thumbnail: false` hides the card without disabling automatic output or
history. A `thumbnailSeconds` value of `0` keeps cards until closed. Set
`thumbnailStacking: false` to replace older cards and `thumbnailLetterbox: true`
to show the whole image with letterboxing. `quickCaptureOpenEditor` and
`closeEditorAfterCopy` are both off unless enabled.

Screenshot history is a private cache under
`<profile>\state\caelestia\screenshot-history`. It keeps the latest 10 captures
by default, with a conservative 256 MiB storage budget. Set **Keep** to `0`
to turn it off. **Clear history** deletes the cache entries, not exported
PNGs. A thumbnail can have its own temporary PNG while visible. Startup
cleanup removes Caelestia scratch files and drag copies older than 24 hours.

A development or recovery build can be pointed at another Glazier with an
absolute path in `%LOCALAPPDATA%\caelestia-windows\config\glazier.json`:

```json
{"executable": "D:\\Apps\\Glazier\\glazier.exe"}
```

The bundled executable is preferred when present; there is no separate
`%LOCALAPPDATA%\Programs\Glazier` install location. If the bundled executable is
missing, screenshots still work. Region recording requires a helper that
supports explicit regions and `--no-ui`.

Standalone Glazier still reads `%APPDATA%\Glazier\config.toml`. The shell's
launch options do not modify that file.

`caelestia:nexus` opens the upstream Nexus settings window as a detached top-level window (`modules/nexus/WindowFactory.qml`). **No default key is shipped for it**; add a `global` bind with `"name": "caelestia:nexus"` to use it. If the chord includes the Windows key, add `"register": true` so the window comes to the front instead of opening behind the focused application:

```json
{
    "extends": "defaults",
    "binds": [
        {
            "keys": "Super+Comma",
            "action": "global",
            "name": "caelestia:nexus",
            "register": true,
            "description": "Open Nexus settings"
        }
    ]
}
```

The utilities drawer's "settings" quick toggle opens the same window. The bar popout wrapper also maps a popout's detached mode to this window on the requested page, although no staged Windows popout requests it yet. See [the Nexus page support table](USER-GUIDE.md#nexus-settings-windows) for what each page can change on Windows.

`caelestia:clipboard` ships with **no default key**. Add a bind in your own
`keybinds.json`; the picker reads Windows' native clipboard history, so it
needs no capture daemon. Binding `Super+V` replaces Windows' own Win+V panel for
that chord (Caelestia registers it through `HotkeyManager`, so the shell sees it
first while it runs). The feature is also gated by
`windows.clipboard.enabled` in `shell.json`; see
[the clipboard notes](../services/clipboard/README.md).

The picker also has an IPC target, so it can be opened without a key bind:

```powershell
$prefix = "$env:LOCALAPPDATA\Programs\caelestia-windows"
# The shell runs from the selected version, not the prefix root.
$runtime = Join-Path $prefix ("versions\" + (Get-Content "$prefix\install.json" -Raw | ConvertFrom-Json).current)
& "$runtime\qs.exe" -p "$runtime\shell" ipc call clipboard toggle
& "$runtime\qs.exe" -p "$runtime\shell" ipc call clipboard open
& "$runtime\qs.exe" -p "$runtime\shell" ipc call clipboard close
& "$runtime\qs.exe" -p "$runtime\shell" ipc call clipboard state
```

Calling the prefix root's `qs.exe -p "$prefix\shell"` instead reports "No running
instances", because the running shell's path is the version directory.

`caelestia:wallpaperPicker` also ships with **no default key**. The launcher's
Wallpaper action opens the same picker, and the `> wallpaper` strip has a
**Browse all** button that opens it with the strip's search text. The picker
lists local images and Wallpaper Engine projects together, previews the
highlighted wallpaper and its shell colours, and, with more than one display,
lets you choose which display the next pick applies to (Tab and Shift+Tab step
through the displays). It applies through the same wallpaper service as the
launcher and Nexus. Its IPC target works like the clipboard's:

```powershell
& "$runtime\qs.exe" -p "$runtime\shell" ipc call wallpaperPicker toggle
& "$runtime\qs.exe" -p "$runtime\shell" ipc call wallpaperPicker open
& "$runtime\qs.exe" -p "$runtime\shell" ipc call wallpaperPicker close
& "$runtime\qs.exe" -p "$runtime\shell" ipc call wallpaperPicker state
```

## Routing: RegisterHotKey or the keyboard hook

| Chord | Delivered by |
| --- | --- |
| No Windows key, for example `Ctrl+Alt+C` | `RegisterHotKey`, falling back to the hook if Windows refuses it |
| With the Windows key (default) | The keyboard hook. Over elevated windows, this needs connected [Elevated window support](INSTALL-RELEASE.md#elevated-window-support) |
| With the Windows key and `"register": true` | `RegisterHotKey`, falling back to the hook if Windows refuses it |
| Lone modifier tap or hold | The keyboard hook |

Only a `WM_HOTKEY` delivery gives the shell permission to take the foreground, so a bind that opens a window (Nexus, a picker) needs `"register": true` when its chord has the Windows key; without it the window can open behind the focused application. Leave it off for everything else.

A hook-backed Win chord also swallows the Windows key release and replays a masked one, so Explorer's own Win+<key> handling (including its Win+V clipboard flyout) cannot run after the chord. Binding `Super+V` to `caelestia:clipboard` therefore opens only the Caelestia picker.

`"register": true` has these consequences:

- The hook still injects a masking key tap while the Windows key is down, so the Start menu stays closed when the key is released.
- The bind also fires while an elevated app has the foreground, as chords without the Windows key already do.
- For the taskbar shortcuts in the note below, `"register": true` is ignored while `windows.hideTaskbar` is off: the hook delivers the bind instead, so it cannot raise its window, and the log records `Ignoring register for ...`. With `windows.hideTaskbar` on, the shell owns the filter for those chords, so a bind on one of them wins and `register: true` is honoured as usual.
- If several binds share one chord, the chord is registered when any of them sets it.

## Shipped default keys

| Action | Default keys | Target |
| --- | --- | --- |
| Toggle the launcher (lone Super tap) | `Super` (tap on release) | `caelestia:launcher` |
| Toggle the launcher over elevated windows | `Super+Shift+Space` (registered) | `caelestia:launcher` |
| Open Windows Terminal | `Super+T` (hook-backed while `windows.hideTaskbar` is off; registered while it is on) | `wt.exe` |
| Open Windows Terminal as administrator | `Ctrl+Super+Shift+T` (registered, elevated) | `wt.exe` |
| Screenshot | `PrintScreen`, `Win+Shift+S` | `caelestia:screenshot`, `caelestia:screenshotFreeze` |
| Start or stop a recording | `Win+Shift+R` | `caelestia:record` |
| Toggle the launcher, dashboard, OSD and utilities together | `Super+K` | `caelestia:showall` |
| Toggle the dashboard | `Super+Shift+D` | `caelestia:dashboard` |
| Toggle the notification sidebar | `Super+N` | `caelestia:sidebar` |
| Toggle utilities | `Super+Shift+U` | `caelestia:utilities` |
| Toggle the session menu (Ctrl+Alt+Delete is reserved by Windows) | `Ctrl+Alt+End` | `caelestia:session` |
| Clear all notifications | `Ctrl+Alt+C` | `caelestia:clearNotifs` |
| Toggle do not disturb | `Super+Shift+N` | `caelestia:toggleDnd` |
| Play or pause the active player | `Ctrl+Super+Space` | `caelestia:mediaToggle` |
| Play or pause the active player | `XF86AudioPlay` | `caelestia:mediaToggle` |
| Next track | `Ctrl+Super+Equal` | `caelestia:mediaNext` |
| Next track | `XF86AudioNext` | `caelestia:mediaNext` |
| Previous track | `Ctrl+Super+Minus` | `caelestia:mediaPrev` |
| Previous track | `XF86AudioPrev` | `caelestia:mediaPrev` |
| Stop the active player when it supports stop | `Ctrl+Super+Backspace` | `caelestia:mediaStop` |
| Stop the active player when it supports stop | `XF86AudioStop` | `caelestia:mediaStop` |
| Raise the default output volume | `XF86AudioRaiseVolume` | `caelestia:volumeUp` |
| Lower the default output volume | `XF86AudioLowerVolume` | `caelestia:volumeDown` |
| Mute or unmute the default output | `XF86AudioMute` | `caelestia:volumeMute` |
| Mute or unmute the default output | `Super+Shift+M` | `caelestia:volumeMute` |
| Raise the active display brightness | `Ctrl+Alt+Page_Up` | `caelestia:brightnessUp` |
| Lower the active display brightness | `Ctrl+Alt+Page_Down` | `caelestia:brightnessDown` |


When `windows.lockScreen.caelestiaLock` is on for a local account, the shell
adds `Super+Shift+L` at runtime as a registered policy bind for
`caelestia:lock`. When the feature is off or unavailable, the shell adds no
global lock shortcut. With the opt-in on, the shortcut shows the in-session
Caelestia lock. Windows keeps Win+L for its own secure lock; the shell does
not rebind or intercept it.

The launcher uses `Super+Shift+Space` rather than `Super+Space` because Windows
reserves Win+Space for keyboard layout switching. The elevated terminal uses
`Ctrl+Super+Shift+T` rather than `Super+Shift+T` because Win+Shift+T is a
taskbar shortcut owned by the desktop supervisor while `windows.hideTaskbar`
is off. Adding Ctrl keeps the chord outside that supervisor filter, so Windows
delivers it through `RegisterHotKey` even when an elevated window owns the
foreground. `Super+T` remains the unelevated terminal chord: with the default
`windows.hideTaskbar` off it is hook-backed because the same taskbar filter
owns Win+T, while turning `windows.hideTaskbar` on lets its `"register": true`
preference use `RegisterHotKey`.

> [!NOTE]
> While `windows.hideTaskbar` is true, the shell's keyboard hook consumes
> Explorer's taskbar shortcuts Win+T, Win+Shift+T, Win+B, Win+digit,
> Win+Shift+digit, Win+Ctrl+digit, Win+Alt+digit and Win+Alt+Enter with a
> low-level hook so they cannot reveal the hidden taskbar. A lone Super tap and
> Win+L are unchanged. Injected or remapped versions of these chords are
> consumed too, unless they carry the shell's mask signature. The filter needs
> no keybind entry, but a bind on one of these chords still wins over it.


### 2. `"dispatch"` — run a window or workspace dispatcher

Sends a Hyprland-style dispatcher string to the Windows backend:

```json
{
    "keys": "Super+1",
    "action": "dispatch",
    "dispatch": "workspace 1",
    "description": "Switch to workspace 1"
}
```

Hotkey `dispatch` actions invoke the backend `Hyprland.dispatch` directly, bypassing the QML HyprService allowlist. No dispatch bindings ship by default. Configure your workspaces or tiling first. For [Scrolling navigation](USER-GUIDE.md#switching-to-scrolling-navigating-and-reverting), [extend defaults](#extending-vs-replacing-defaults) and add only the dispatch entries you want alongside your custom bindings. Appending to the full first-launch copy instead turns every copied binding into an explicit one and stops surface and hardware fallback for those keys. Avoid reserved and shipped chords such as `Super+L`, `Super+H`, and `Super+K`.

Every `dispatch` bind is captured globally across all applications while the shell runs, even when tiling is disabled, the focused window is floating or excluded, or a `layoutmsg` does not apply to the active layout. Captured chords are consumed by the shell with no automatic passthrough to the focused application. The following backend dispatchers exist:

| Dispatcher | Description |
| --- | --- |
| `workspace <n>` | Switch to numbered virtual desktop `n`, creating it if needed up to the configured limit |
| `workspace +1` / `-1` / `r+1` / `r-1` / `e+1` / `e-1` | Switch to the next or previous virtual desktop. `r` and `e` resolve the same way on Windows; there is no empty-desktop search |
| `workspace name:<name>` | Switch to an existing named virtual desktop |
| `workspace empty` | Switch to the first empty virtual desktop, creating one if needed |
| `workspace previous` | Switch to previously focused virtual desktop |
| `movetoworkspace <target>` | Move a window to the target and follow it; the target accepts every `workspace` form except `special:` |
| `movetoworkspacesilent <target>` | Move a window to the target without switching |
| `centerwindow` | Center the active floating window on its monitor's work area; a scrolling-layout tile centers its column, a dwindle/master tile is unchanged |
| `pin` / `pin on` / `pin off` | Toggle or force an all-desktop pin; the native desktop provider has no pin support, so it logs an unsupported reason and does nothing |
| `resizeactive <width> <height>` | Resize the active window by pixels or `%` of its current size; `0` keeps an axis unchanged |
| `resizeactive exact <width> <height>` | Set the size, using the monitor size for `%` values; a `0` axis keeps its current size |
| `closewindow` / `killactive` | Close active window (`WM_CLOSE`) |
| `togglefloating` | Float or retile the active window |
| `fullscreen` | Toggle fullscreen (`0`) or maximize (`1`); on a tiled `scrolling` window, `fullscreen 1` toggles full column width instead, and otherwise (in `dwindle`/`master`, on floating or excluded windows, or with tiling off) toggles Win32 maximize |
| `movefocus l` / `r` / `u` / `d` | Move focus to the tiled neighbor on the left, right, top, or bottom; in `scrolling`, moves across columns/rows without wrapping and falls through to adjacent monitors at strip edges (falls back to directional focus across visible windows when tiling is inactive or no tiled neighbor exists) |
| `movewindow l` / `r` / `u` / `d` | Move or swap the active tiled window in the given direction; in `scrolling`, swaps rows (`u`/`d`), pops a stacked window into a new column (`l`/`r`), or swaps single-window columns (moving across monitors at strip edges; falls back to Windows Snap when tiling is inactive) |
| `swapwindow l` / `r` / `u` / `d` | Swap the active tiled window with its neighbor (keeps column positions/widths in `scrolling`) |
| `togglesplit` | Toggle split direction (`dwindle` layout) |
| `splitratio +0.1` / `-0.1` | Adjust split ratio, master factor, or scrolling column width; `layoutmsg splitratio [exact] <value>` is equivalent |
| `layoutmsg swapsplit` / `togglesplit` | Swap or toggle split axes (`dwindle`) |
| `layoutmsg mfact [exact] <value>`, `swapwithmaster`, `focusmaster` | Adjust master ratio, swap active window with master, or focus master (`master`) |
| `layoutmsg move +col` / `-col` / `<px>` | Scroll the strip by one column right/left (no wrap) or pan by logical pixels (`scrolling`) |
| `layoutmsg focus l` / `r` / `u` / `d` | Move focus across columns or rows with wrapping at strip/column ends (`scrolling`) |
| `layoutmsg swapcol l` / `r` | Swap the active column with the adjacent column, wrapping at strip ends (`scrolling`) |
| `layoutmsg movewindowto l` / `r` / `u` / `d` | In `scrolling`, stack the active window into the adjacent column (`l`/`r`, or split a stacked window out at the strip edge) and swap rows (`u`/`d`); outside `scrolling`, falls back to `movewindow <dir>` |
| `layoutmsg promote` | Move a stacked window out into its own new column to the right (`scrolling`) |
| `layoutmsg center` / `centercolumn` | Center the active column in the viewport (`scrolling`) |
| `layoutmsg colresize +conf` / `-conf` / `<value>` / `all <value>` | Cycle column width presets (`1/3`, `1/2`, `2/3`, `1.0`), resize the active column by fraction/percent (relative with `+`/`-`), or resize all columns (`scrolling`) |
| `layoutmsg fit active` / `visible` / `all` / `toend` / `tobeg` | Fit the chosen columns to the viewport width (`scrolling`) |
| `layoutmsg togglefit` | Toggle scrolling centering between `always` and the configured `scrollingCenter` mode (or `overflow` when `always` is configured) (`scrolling`) |
| `togglespecialworkspace <name>`, `togglegroup`, `changegroupactive` | Refused with a named warning; see the mapping note below |

There is no dispatcher to switch layouts (`dwindle`, `master`, `scrolling`);
switch layouts in Nexus (**Window management**) or through `windows.tiling.layout`
in `config/shell.json`.

#### Hyprland bind mapping

The ported Linux binds use Hyprland's Lua dispatcher names. `Hyprland.dispatch`
accepts those as well as the classic names above, for example
`hl.dsp.focus({workspace="+1"})`,
`hl.dsp.window.move({workspace="r-1",follow=false})`,
`hl.dsp.window.center()`, `hl.dsp.window.pin({action="on"})`,
`hl.dsp.window.resize({x=0,y=100,relative=true})` and
`hl.dsp.layout("splitratio 0.6")`.

**Maps:** workspace selection and relative moves; `movetoworkspace` and
`movetoworkspacesilent` with numeric, relative or `previous` targets;
`centerwindow`; `pin` with `on`/`off`; relative and exact `resizeactive` with a
pixel or percent axis; focus/move/swap by direction; floating,
fullscreen/maximize, split and layout messages; `exec`, `global` and `no_op`.

**Does not map:**

- *Special/scratchpad workspaces.* Windows virtual desktops are exclusive and
  user-visible, so there is no hidden scratchpad that can be layered over the
  current desktop. `workspace special:<name>`,
  `movetoworkspace special:<name>`, `togglespecialworkspace <name>`,
  `hl.dsp.workspace.toggle_special(<name>)` and
  `hl.dsp.focus({workspace="special:<name>"})` log a named refusal and do
  nothing. A faithful mapping would need a separate named-desktop or overlay
  subsystem.
- *Window groups/tabs.* DWM has no group stack to add to, cycle or lock, so
  `togglegroup`, `changegroupactive`, `hl.dsp.group.*`,
  `hl.dsp.window.cycle_next` and `hl.dsp.window.move({out_of_group=true})` log
  a named refusal. Use the native Alt+Tab switcher for window cycling.
- *Monitor dispatch.* `focusmonitor` and
  `movecurrentworkspacetomonitor` assume per-monitor workspaces; the Windows
  virtual-desktop model is global across monitors.
- *`swapnext` / `cyclenext`.* Use `swapwindow <direction>` for a directional
  swap and the native task switcher for cycling.

#### Tiling shortcut preset (Nexus)

**Nexus > Window management > Tiling shortcuts** offers the scrolling
navigation chords from the [user guide](USER-GUIDE.md#switching-to-scrolling-navigating-and-reverting)
as an opt-in preset. The toggle saves your choice as
`windows.tilingShortcuts.activate` in `config/shell.json`. Only an explicit
`true` counts. The older copy-preview choice at
`windows.tilingShortcuts.enabled` never activates the preset, and writing
the activation choice removes that legacy key.

On a backend that reports `Hotkeys.supportsTilingShortcutPreset === true`,
the toggle applies the free preset chords in memory through the same
`Hotkeys.setPolicyBinds` overlay as the Windows surfaces. Nothing is written
to `keybinds.json`, and no dispatcher is called from settings. The preset
applies only while all of these hold: the shell is running and ready,
interactive tiling is actually running (not Observe, not refused, not off,
and never during smoke), and the layout is Scrolling. Saved tiling config
alone never activates it, and the preset has no fallback in Dwindle, Master
or with tiling off. Turning the toggle off, leaving interactive Scrolling,
or quitting Caelestia removes the overlay entries at once. If Caelestia
temporarily cannot read its binds, it releases the overlay entries it owns
instead of leaving them applied, and reapplies the wanted preset when
reads recover. If the backend
refuses the combined overlay, Caelestia keeps the valid surface-only policy
and the preset chords stay unapplied; the page says so. On a backend without
tiling preset support, the page previews chord ownership only and applies
nothing.

Each row reports who owns the chord now:

- **Active.** The backend reports this preset entry among its routed policy
  binds in the global submap. That is Caelestia ownership while the shell
  runs, not a claim that Windows or the focused app cannot also handle the
  chord. A policy row the backend lists but cannot route (the keyboard hook
  is down, or the row is inactive) is not Active, and neither is a bind you
  wrote in `keybinds.json` yourself.
- **Not applied.** The chord is free and the preset wants it, but the backend
  has not routed it, for example after a refusal or while the keyboard hook
  is unavailable.
- **In keybinds.json.** The preset entry is already there with the same
  dispatch. The preset does not duplicate it.
- **Your bind wins.** Another bind in your file uses the chord. The preset
  leaves it alone. This includes a bind that repeats a shipped chord, which
  counts as yours.
- **Shipped default.** An untouched inherited default uses the chord. Remap
  or disable that default with `"base"` in `keybinds.json` first, as in
  [Extending vs replacing defaults](#extending-vs-replacing-defaults), before
  the preset can apply this chord.
- **Not bound in Caelestia.** No Caelestia bind uses the chord. Windows or the
  focused app may still handle it; the page does not claim otherwise.
- **Not checked.** The backend cannot report the active binds, so ownership
  is unknown and nothing is applied from settings.

Binds in a named submap do not block a preset chord, because submap binds
only fire while that submap is active. Reserved Windows chords (see
`SurfacePolicy.js`) are never preset chords.

You can still bind the same chords by hand in `keybinds.json` (see the
[user guide example](USER-GUIDE.md#switching-to-scrolling-navigating-and-reverting)).
Hand-written entries stay in the file until you remove them. Follow the same
[extends guidance](#extending-vs-replacing-defaults) as for manual entries:
append to an `"extends": "defaults"` file, or replace a matching first-launch
copy, instead of appending to the full copied defaults.

Applied preset binds capture their chords globally while the shell runs and
the preset is active. Hand-written `dispatch` binds capture their chords
globally even with tiling off, in Observe mode, or on floating and excluded
windows. That is backend behavior for every file `dispatch` bind. Promote,
Center and Column width apply in Scrolling only. The other entries keep the
fallback behavior listed in the [dispatcher table](#2-dispatch--run-a-window-or-workspace-dispatcher).
Like every hook-backed Super chord, preset chords do not reach the shell
while an elevated window has the foreground, unless
[elevated window support](INSTALL-RELEASE.md#elevated-window-support) is
connected and relays the chord.

### 3. `"ipc"` — call a Caelestia `IpcHandler`

Calls a QML `IpcHandler` target and function inside the running shell:

```json
{
    "keys": "Super+N",
    "action": "ipc",
    "target": "drawers",
    "function": "toggle",
    "args": ["sidebar"],
    "description": "Toggle notification sidebar"
}
```

The core upstream targets keep upstream's return contracts on Windows:
`drawers.toggle`, the MPRIS transport methods, `audio.cycleOutput` and
`nexus.open` return no value, while the upstream query methods keep their
string, boolean or number results. The Windows drawer list follows the live
screen state and includes `bar` and `quota` when those drawers are staged.
Windows-only extensions are explicit: `drawers.open` and `drawers.close`,
notification drawer open/close/list helpers, `toaster.toast`, audio volume
and mute helpers, brightness up/down helpers, Nexus page/close/toggle helpers,
and `shell.panel` report whether Windows accepted dispatch. The `windowinfo`
target exposes `open`, `close` and `isOpen` for the floating window inspector.
Smoke fixtures disable parity mutations rather than reporting success for them.

`mpris.getActive` exposes playback, track and capability fields. It omits raw app
and session identifiers, artwork URLs, and metadata maps because they can contain
local paths or private identifiers.

Windows AppsFolder entries do not say whether an app needs a terminal, so the
launcher's `@t` filter does not match native apps. `general.apps.terminal` still
defaults to `wt.exe`, and a keybind can launch Windows Terminal directly.

The installed shell also exposes the explicit
panel-off action `displays off`. It asks the shell's own window to process
Windows display power (`WM_SYSCOMMAND` / `SC_MONITORPOWER = 2`). A keybind call
waits until the keyboard hook has seen every key of the triggering chord come
up, so holding the chord cannot switch the panels off under your fingers; any
other key or mouse button pressed first cancels the request. A direct
`ipc call` has no chord and sends at once. The action changes no topology,
resolution, scale or window position and writes no setting. Normal input wakes
the panels; keep-awake, remote input or background activity can wake them. No
default key is shipped; add this bind to opt in:

```json
{
    "keys": "Super+Shift+O",
    "action": "ipc",
    "target": "displays",
    "function": "off",
    "description": "Turn the panels off (wake with input)"
}
```

The action is also callable without a key:

```powershell
$prefix = "$env:LOCALAPPDATA\Programs\caelestia-windows"
$runtime = Join-Path $prefix ("versions\" + (Get-Content "$prefix\install.json" -Raw | ConvertFrom-Json).current)
& "$runtime\qs.exe" -p "$runtime\shell" ipc call displays off
```

Live-checked on two monitors: the panels go dark, and the monitor
topology, scale and window placement are kept. Prefer it over a monitor's power
button: on DisplayPort the button is a hot-unplug, so Windows removes the
monitor and rearranges the desktop (see ).

### 4. `"exec"` — launch an external command

Runs a command line in a detached process:

```json
{
    "keys": "Super+Return",
    "action": "exec",
    "command": "wt.exe",
    "description": "Open Windows Terminal"
}
```

`"id"` (or the older `"name"` alias) gives the exec bind a stable identity for default merging. `"command"` may contain `|` alternatives; the backend tries them in order.

Set `"elevate": true` to start the command through Windows User Account Control:

```json
{
    "keys": "Super+Shift+Return",
    "action": "exec",
    "id": "terminalAdmin",
    "command": "wt.exe",
    "elevate": true,
    "register": true,
    "description": "Open Windows Terminal as administrator"
}
```

Windows shows its consent prompt unless policy forbids elevation. Cancelling the prompt starts nothing. An elevated bind does not need `"register": true` to reach UAC, but registration is useful for a Win chord because the low-level keyboard hook does not fire while an elevated window owns the foreground.

### 5. `"key"` — synthesize a virtual key tap

Sends a synthetic key press (`sendVk`) to the foreground window:

```json
{
    "keys": "CapsLock",
    "action": "key",
    "key": "Escape",
    "description": "Map CapsLock to Escape"
}
```

### 6. `"reload"` — reload the shell configuration

Triggers a live Quickshell reload:

```json
{
    "keys": "Super+Shift+R",
    "action": "reload",
    "description": "Reload Caelestia shell"
}
```
