# Wallpaper displays in Nexus

Wallpaper & style has an "Apply next wallpaper to" selector below its preview
and picker buttons. It starts on "All displays". The same selector appears
above the wallpaper grid. Its choice survives navigation into categories and
back within that Nexus window. Browse captures the choice before opening its
asynchronous dialog.

"All displays" replaces every local display's wallpaper and clears individual
overrides. A specific display changes only that display. The selector uses
Quickshell's unique display names and captures the native physical target ID.
Disconnecting a display or reusing its name cannot redirect an outstanding pick
to a different display. Each display row names its current image or Wallpaper
Engine project. Engine summaries describe saved selections, not proof of a
rendered frame.

Fresh profiles reuse `state/wallpaper/desktop.json` version 1, with the existing
shared `wallpaper` field and physical-ID-keyed `monitors` map. A display without
an override falls back to the shared pick, then the bundled image. Existing
profiles keep their released behavior and persist choices through Windows,
while ignoring Explorer's virtual-desktop switch wallpaper broadcasts so
Caelestia picks survive workspace switches. There is no new config key or
migration.

Launcher mouse, keyboard and Choose wallpaper actions apply to all displays
when there are no individual choices. Once individual images or different
Wallpaper Engine projects exist, launcher picks target the launcher's display
to preserve the other choices. Use Nexus's explicit "All displays" option to
return to a shared wallpaper. Launcher previews remain local to its display
and do not change a committed wallpaper.

## Wallpaper Engine

The existing integration toggle and status group now sit below the appearance
controls in Wallpaper & style. Services no longer includes them. Search routes
for Wallpaper Engine and wallpaper displays lead to Wallpaper & style. The
toggle still calls the same facade, preserves `windows.wallpaperEngine` keys,
and stops or resumes desktop playback on all displays without quitting the
engine.

If integration is off at startup and Wallpaper Engine is already idle, the
shell can restore an existing profile's Windows images without waiting for a
wallpaper window to close. It requires a successful stop request and an active
desktop host with no active external underlay or embed refusal. This uses
Windows' current per-display images, not the cached palette image.

Picker previews also appear on the desktop while Wallpaper Engine plays. A
temporary window above the engine and below the icons shows the picture, or a
still of a project; it goes away when the preview ends and never changes what
the engine plays. The project a display already plays is not covered.

A Nexus project pick follows the selector, including "All displays". The bridge
resolves all connected physical displays against Wallpaper Engine's saved
mapping before dispatching any `openWallpaper -location` commands. An absent
or ambiguous mapping rejects the request without guessing a `MonitorN`.
`--monitor` remains available to existing bridge callers. A process failure
after dispatch can leave a partial result; the error reports failure to apply
to every display. There is no automatic retry or rollback of engine selections.

## Dynamic colours

The shell has one colour scheme, made from one display's wallpaper; see
[Colours for each display](#colours-for-each-display) to give every display its
own. Applying a local
wallpaper updates dynamic colours without a shell reload, including a pick for
just one display. Existing profiles also follow wallpaper changes made in Windows.
At startup or when the selected display disconnects, the shell falls back to
the first connected display with a usable saved pick on fresh profiles, or to
Windows' default wallpaper on existing profiles. If no image is available,
the bundled wallpaper supplies it. When Wallpaper Engine integration is on
and the engine owns the desktop, or the shell sees its wallpaper beneath the
icons, the configured `windows.wallpaperEngine.monitor` project preview supplies
the colours. An idle engine process with integration off does not change the
colour source. Changing the picker target does not change the palette-monitor key.

Fixed colour schemes stay fixed. In the launcher wallpaper picker, highlighting
a wallpaper previews its dynamic colours without changing the saved wallpaper,
palette, or colours exported to other apps. Closing the picker restores the
applied colours. Cloud placeholders do not preview until opened.

## Colour style

**Colour style** under **Wallpaper & style** picks how a wallpaper becomes
colours. It is `windows.colours.style` in `shell.json`.

- **Faithful** (the default) takes up to three distinct accents from the picture
  and tints backgrounds with its most common hue, so a teal and orange wallpaper
  gives teal and orange accents, not one pastel. Text keeps at least 4.5:1
  contrast. Grey or nearly grey wallpapers, the monochrome and neutral variants,
  and the hard flavour fall back to Material.
- **Material** is the upstream palette from one seed colour. Picking a variant
  in the launcher switches to Material, since the variant only shapes Material
  colours. **Tint backgrounds** (`windows.wallpaperSurfaceTint`) then puts more
  wallpaper colour in backgrounds and containers without changing accent or
  text colours.

Both styles are written to the saved palette, so switching style repaints at
once without regenerating. Palettes saved before this change gain Faithful
colours the next time the scheme list is read.

## Colours for each display

**Colours for each display** under **Wallpaper & style**
(`windows.colours.perDisplay`, off by default) gives each display's bar, frame,
panels and popouts the colours of the wallpaper on that display. The display
that supplies the shell colour scheme, and any display showing the same image,
keep the shell colours; each other display gets a palette made from its own
wallpaper or Wallpaper Engine project preview. Every display keeps the shell
scheme's light or dark mode, and the colour style applies to all of them.

These palettes are made like a picker preview, so nothing extra is saved, and
a display keeps its previous colours until its new palette is ready. A picker
preview for one display recolours only that display. Colours exported to
other apps (`theme-tokens.json`) and tiling window borders stay on the shell
scheme. The setting needs the wallpaper (dynamic) scheme; named schemes have
one palette.

## Light, dark and auto

**Theme** under **Wallpaper & style** is Light, Dark or Auto
(`windows.colours.mode`). Picking Light or Dark there or with `> light` and
`> dark` in the launcher turns Auto off. Auto switches by
(`windows.colours.source`):

- **Wallpaper brightness** (`wallpaper`, the default): the smart scheme decides
  from the picture, as before. This needs **Smart colour scheme** under Services.
- **Sunrise and sunset** (`sun`): uses the weather location, or the IP lookup
  weather uses when none is set. Without a location it uses the set times.
- **Set times** (`schedule`): light from `windows.colours.light` until
  `windows.colours.dark`, `"07:00"` and `"19:00"` by default. The page steps
  whole hours and shows the saved time; `shell.json` takes any `HH:MM`. The
  window may cross midnight, and equal times mean light all day.
- **Windows app mode** (`windows`): follows the app mode in Windows Settings.

Auto checks the clock every minute and only changes wallpaper (dynamic)
colours. Named schemes keep their own mode.

## Owner acceptance

Local verification uses offscreen QPA, disposable profiles and recording
wallpaper/process boundaries. It does not change the live shell, Windows
wallpaper or Wallpaper Engine.

On the owner's desktop, check:

- A fresh shared pick from Nexus, launcher mouse, launcher keyboard and Choose
  wallpaper changes every connected display.
- Selecting a named display changes only it. Restart preserves both choices.
  The display rows agree with the desktop, and "All displays" replaces them.
- Browse retains its target if Nexus moves while the dialog is open. Removing
  or replacing that display rejects the pick instead of changing another one.
- Wallpaper Engine search opens Wallpaper & style. Toggle, status and playback
  behavior match the old Services controls. A project pick respects both an
  individual target and "All displays", including managed display mappings.
- With distinct images, dynamic colours follow the source policy above.
  Launcher highlights preview colours without saving them. Fixed schemes stay
  fixed. Reconnect, handback and launcher preview do not overwrite unrelated
  display choices.
- With **Colours for each display** on and a different image on each display,
  each display's bar, frame and open panels take its own wallpaper's colours,
  and the display that supplies the shell scheme keeps them. Changing one
  display's wallpaper recolours only that display. Light, Dark and Auto change
  every display together. A picker preview for one display recolours only it.
  Turning the setting off returns every display to the shell colours.
