# Windows tiling service

M3-2 stages 4/5 groundwork: constructing the backend's `Tiling` controller
behind bounded opt-ins, applying its options without enabling it, and
explaining fitting failures on Caelestia's original toast surface. The M3-1
audit's one-active-tiler and construction-side-effect rules apply.

| file | role |
| --- | --- |
| `TilingService.qml` | pure state object: opt-in policy, interactive gating, backend projection, bounded failure list and toast decisions |
| `NativeTilingBackend.qml` | thin wrapper that imports `Quickshell.Windows` and feature-detects the allowlist/telemetry members; loaded by URL only for observe/interactive |
| `Tiling.qml` | singleton facade staged at `services/Tiling.qml`; owns the environment opt-ins, the native `Loader` and the `Toaster.toast` bridge |

## Profile configuration

`shell.json` is loaded and watched by `Caelestia.Config.GlobalConfig`.
The Windows-only `windows` map holds service extensions; the facade validates
`windows.tiling` on each change.

```json
{
  "windows": {
    "tiling": {
      "enabled": true,
      "mode": "observe",
      "layout": "dwindle",
      "masterOrientation": "left",
      "masterFactor": 0.55,
      "scrollingColumnWidth": 0.5,
      "scrollingCenter": "overflow",
      "gapsIn": 5,
      "gapsOut": 10,
      "singleWindowGapsOut": 20,
      "borderColours": true,
      "include": ["exe:editor.exe", "class:Chrome_WidgetWin_*"],
      "exclude": ["title:*Private*"],
      "float": ["title:*Dialog*"],
      "monitors": {"\\\\.\\DISPLAY2": false}
    }
  }
}
```

- Defaults: disabled, Observe mode when enabled, `dwindle` layout, empty rules,
  all monitors enabled. Modes are `observe` and `interactive`; disabled selects
  `off`. Invalid modes stay off. Gaps are finite numbers, rounded and clamped
  to 0..100 integer DIPs; invalid/missing gaps use their defaults below.
- `layout`: `"dwindle"` (default), `"master"`, or `"scrolling"` (case-insensitive).
  Invalid values fall back to `"dwindle"`. Omitting `layout` leaves the backend's
  saved runtime layout in `state/tiling-layout.json`
  (`$CAELESTIA_STATE_DIR/tiling-layout.json`) untouched; explicitly setting it
  overrides the saved choice, and removing a previously configured key reverts
  live to `"dwindle"`.
- `masterOrientation`: `"left"` (default), `"right"`, `"top"`, `"bottom"`, or
  `"center"` (case-insensitive; invalid values fall back to `"left"`). `"center"`
  uses a left-master layout visually until at least two stack windows are open.
- `masterFactor`: finite number clamped to `0.05..0.95`, default `0.55` (invalid
  values fall back to `0.55`).
- `scrollingColumnWidth`: finite number clamped to `0.1..1.0`, default `0.5`
  (invalid values fall back to `0.5`). Sets the default width for new columns
  (and the `toggleFullWidth` restore fallback); existing open columns keep their
  widths until resized (for example with `layoutmsg colresize`).
- `scrollingCenter`: `"overflow"` (default; `"on-overflow"` is accepted as an
  alias and normalized to `"overflow"`), `"always"`, or `"never"` (invalid
  values fall back to `"overflow"`).
- Omitted layout fields (`layout`, `masterFactor`, `masterOrientation`,
  `scrollingColumnWidth`, `scrollingCenter`) are never written to the native
  backend, so existing profiles and saved `state/tiling-layout.json` layout state
  (including `layoutmsg togglefit`) are not clobbered.
- `gapsIn`: default 5 DIPs per window side, giving 10 DIPs total between two
  tiled windows. Existing explicit values retain their per-side meaning.
- `gapsOut`: default 10 DIPs between tiled windows and the monitor work area.
- `singleWindowGapsOut`: default 20 DIPs, replacing `gapsOut` when exactly
  one window is tiled on that monitor and workspace. Minimized and maximized
  windows do not count as tiled. Maximized windows keep Windows semantics and
  fill the work area; the Hyprland maximized-window gap rule is not applied.
- `borderColours`: default true. On Windows 11 build 22000+, managed windows
  use the scheme primary when focused and a dim onSurfaceVariant otherwise.
  The upstream 0xe6/0x11 alpha values are blended against the scheme surface
  because DWM accepts opaque colours. Focus and scheme changes update live.
  Every touched border returns to `DWMWA_COLOR_DEFAULT` when the window leaves
  management, the option or tiler is disabled, or the shell exits normally.
  Older Windows builds skip colouring. DWM owns border width and rounding.
- `include`, `exclude`, `float`: arrays of wildcard strings or
  semicolon-separated strings. Case-insensitive whole-value wildcard matching
  (`*`, `?`, character classes), not regular expressions. `exe:` matches
  executable filename/basename of the process that owns the window (for example
  `exe:WindowsTerminal.exe` rather than the `wt.exe` launcher alias), `class:`
  matches Win32 class, `title:` matches
  title. Unprefixed rules retain the shared app ID/exe/class match. A selector
  that does not compile is ignored and logged by index, never by pattern text.
- `float` is an exclusion alias: matching windows stay unmanaged. Exclude,
  float and disabled-monitor rules win over every inclusion.
- `monitors` maps Qt screen-name wildcard patterns to booleans. All monitors
  default enabled; `false` adds a native `screen:` exclusion, `true` leaves
  the monitor enabled. A blanket false wildcard also excludes true exceptions.
- Live changes keep a running session: the effective rules/gaps/colours/layout
  options are diffed against the last applied set and only the changed fields are
  written through the native incremental setters (`gapsIn`, `gapsOut`,
  `singleWindowGapsOut`, `borderColours`, `included`, `excluded`, `layout`,
  `masterFactor`, `masterOrientation`, `scrollingColumnWidth`,
  `scrollingCenter`), so explicit floats, split ratios and the window tree
  survive (switching `layout` rebuilds layout trees in place without stopping
  the session). An identical config is a no-op. Only a real switch to
  Observe/disabled or a config that can no longer sustain the session (for
  example an allowlist that validates to nothing) stops the tiler. A backend
  without the needed setter aborts that update before any write, reports
  `lastIncrementalError`, and keeps the session running. Enables still go through
  the existing native mutex gate. A held mutex produces the existing
  `Another tiling manager is already running.` toast. Invalid JSON uses
  Caelestia's ordinary config error handling. Interactive requires a non-empty
  effective include list and is downgraded to Observe during smoke.

The bounded launcher accepts `-TilingConfigFile <shell.json>` and copies only
this section into its isolated profile. Edit the profile's `config/shell.json`
for live reload. `-ProfileRoot` and `-RunRoot` select output paths;
`-BuildRoot` supplies binaries read-only. Existing profile tiling settings
survive another prototype launch.

## Overrides

Explicit launcher switches override environment variables, which override
corresponding profile values. With no override, profile settings apply.

- `CAELESTIA_WINDOWS_TILING=off|observe|interactive`.
  `off` never imports or constructs the backend `Tiling` singleton: the
  facade's `Loader` is bound to the service's `nativeRequested` flag, which
  is false only for `off`. `observe` constructs the wrapper (which runs
  `TilingManager::instance()` and `rescueParked()`), applies `excluded` and
  `included`, and keeps `enabled` false. `interactive` additionally requests
  `enabled = true`, but only when the parsed inclusion list is non-empty AND
  the backend supports `included` (typeof feature detection); otherwise the
  status is `refused` with the reason and the tiler stays disabled. Smoke
  runs force interactive down to observe before anything loads.
- `CAELESTIA_WINDOWS_TILING_INCLUDED`, semicolon-separated wildcards in the
  backend's shared dialect (`title:` prefix selects titles; anything else
  matches app id, executable name/basename and window class). An empty list
  means "all eligible windows" on the backend, which is exactly why
  interactive refuses to enable without one: enabling would immediately lay
  out every eligible window on the desktop. An allowlist whose entries all fail
  the backend's validation (for example an unterminated `[`) is not "empty": it
  matches nothing, and interactive refuses it using the backend's validated
  `includedRuleCount`, not the raw list length. A `title:` selector that would
  match an empty title is rejected the same way.
- `CAELESTIA_WINDOWS_TILING_EXCLUDED`, same dialect, always applied.
  Exclusions win over inclusions; the host process is never managed by the
  backend itself.

`-Tiling -TilingMode Disabled|Observe|Interactive` overrides mode.
`-TilingIncluded` and `-TilingExcluded` override corresponding lists; an explicit
empty string clears the list. Profile float/monitor exclusions still apply.
For direct QML launches, an empty environment value means absent; set the
corresponding variable's `_OVERRIDE=1` companion to explicitly clear it.

The pin includes the M3 allowlist, telemetry and typed exe/class/screen
selectors (`supportsScopedRules`). Older builds refuse Interactive when unable
to enforce inclusion or typed rules. Gap-only Observe runs remain compatible.

`CAELESTIA_WINDOWS_HYPR=1` observation is not required, but with it the
facade resolves each failure's `appClass`/`title` through the Hypr
toplevels; without it the toast says "a window".

## Status

`disabled` (`off`), `observing` (constructed, options applied, `enabled`
false — including interactive still waiting for or denied an enable),
`refused` (interactive blocked by policy, or the backend refused enabling:
`tiler-mutex-held`, `no-screen`), `tiling` (backend `enabled` true). The
facade prints one `CAELESTIA_TILING_STATUS tiling=<mode> layout=<layout>
included=<n> excluded=<n> gapsIn=<dip> gapsOut=<dip> status=<status>` line at
startup. `CAELESTIA_TILING_CONFIG` reports each effective config change and
`CAELESTIA_TILING_OPTIONS` reports gaps and layout read back from the backend.

## Fitting-failure explanation

The backend emits `windowTilingFailed(address, reason)` with the address as
lowercase hex without `0x`, matching `HyprlandToplevel`. The service
records `{address, appClass, title, reason, time}` in a 20-entry list and
decides toasts on the original surface (`Toaster.toast` with `Toast.Warning`
or `Toast.Error`, icon `view_quilt`, copy through `Tr.tr`):

`<App>` is the app class, else the title, else `a window`. A min-size
conflict stays tiled at its larger size and a slow app keeps its
tile; only off-target and refused placements float.

| reason | title | message |
| --- | --- | --- |
| `min-size` | `<App> doesn't fit its tile` | `It can't shrink enough, so it overlaps its neighbour until there's room.` |
| `unresponsive` | `<App> is slow to respond` | `It keeps its tile and moves there when it catches up.` |
| `off-target` | `Couldn't tile <App>` | `It kept moving away from its tile; it was left floating.` |
| `correction-limit` | `Couldn't tile <App>` | `It didn't fit its tile exactly, so it may leave a gap.` |
| `placement-denied`, `placement-failed` | `Couldn't tile <App>` | `It could not be placed in its tile.` |
| `target-vanished` | No toast | The window closed before placement finished. The service still records it. |
| unknown | `Couldn't tile <App>` | `It could not be placed in its tile.` |

The native backend waits for a newly shown legacy console to take focus
before automatically tiling it. A new Windows Terminal window must stay
visible for 300 ms before it gets a tile, even if it takes focus sooner.
If it closes during that wait, neighboring tiles do not move. This wait
does not apply to explicit tile requests, windows already open when
tiling starts, or other apps.

If a window hides, minimizes, or becomes app-cloaked during placement,
the backend cancels the in-flight attempt without recording a failure.
Other virtual desktops keep their normal tiling behavior.

Rate limits: at most one toast per window address per reason per enabled
session, and at most three toasts per ten seconds. The third toast of a
burst is the summary `Some windows couldn't be tiled`. Closed targets do not
count toward the limit or trigger a summary. Later failures in
that window are recorded without a toast. Each refused enable attempt emits
exactly one `Tiling is off` error toast: `Add apps to the tiling list to
turn it on.` (empty allowlist), `This version can't limit tiling to chosen
apps.` (backend without `included`), `Another tiling manager is already
running.` or `No screen is available to tile on.`

The allowlist is parsed like the backend does: a `title:` rule with nothing
after the prefix is dropped, so it cannot turn into an empty, unrestricted
backend allowlist.

## Dragging tiled windows

What a release does depends only on where the cursor is. A title-bar drag
and a Super+drag follow the same rule:

| cursor over | release |
| --- | --- |
| another tile's centre | the two windows swap (all layouts) |
| another tile's edge band (dwindle) | the window splits that tile and goes on that side |
| another tile's edge band (master) | the window inserts before (`left`/`top`) or after (`right`/`bottom`) that tile in layout order |
| another tile's edge band (scrolling) | `left`/`right` inserts a new column before or after that column; `top`/`bottom` stacks the window above or below that tile in the same column |
| its own slot, a gap or the bar | back home |
| another monitor's empty area | moves to that monitor |

Each insert band extends a quarter of the target tile inward along that axis,
with a minimum of 4 DIPs at the target monitor's scale (capped at a third of
the tile on very narrow tiles). Aim at the middle to swap. Near a corner, the
edge you're deeper into relative to its band width wins. On a fresh drop, an
exact tie goes to the left or right edge. The preview holds its choice across
small movements at a boundary, up to 8 DIPs, so slight pointer jitter doesn't
switch an insert back to a swap.

The release does what the preview last showed. Windows reports the end of
a drag late, and the cursor may have moved on without a new preview, so the
release re-checks the shown drop at the cursor position it was planned from
and never swaps a shown split for a swap or the other way round. If the
target closed, minimized or reflowed so that the shown drop no longer holds,
the window goes home, and the preview stays home until the cursor moves on.
Esc returns the window home. Resizing a tile by its border moves its split
edges as before, even when Snap changes the frame during a title-bar move.

The keyboard equivalents are `swapwindow` (or `movewindow` inside a layout)
for a swap and `movewindow` into another layout for an insert.

While a tiled window moves, the backend plans the drop on copies of the
layout trees and publishes it on the `Tiling` facade (`dragActive`,
`dragMode`, `dragScreen`, `dragLanding`, `dragDisplaced`; logical rectangles
local to that screen). `NativeTilingBackend.qml` and `TilingService.qml`
forward it, feature-detected, and `modules/tiling/DragPreview.qml` draws it:
a primary-tinted plate where the window lands, including on another monitor
for a move, with a marker for what the release does (a swap glyph, an insert
glyph that switches to a directional split glyph when the displaced tile is
outlined, or a move glyph; clamped to the on-screen portion of partially
visible scrolling columns). In dwindle, when exactly one other tiled window
moves and stays on that screen, `dragDisplaced` is also published and drawn as
a thin outline where that window goes; master and scrolling reflow the layout
and never publish a displaced outline. A drop that changes nothing draws
nothing. The preview only
reads the plan; it decides nothing. The preview needs window contents shown
while dragging (the Windows default); with outline dragging there are no
location events and no preview, and the release plans once by the same rule
at the release cursor.

## Validation

The [public production smoke](../../NATIVE-BUILD.md#smoke) checks loading
with tiling disabled; it does not establish native tiling correctness.
Use the [live checklist](../../docs/LIVE-CHECKLIST.md) with one active tiler
to verify rules, watched gap/mode changes, drag/drop placement, minimum-size
failures, monitor transfer, disable and recovery. Observe mode is not a
zero-effect dry run: it may rescue previously parked windows.
