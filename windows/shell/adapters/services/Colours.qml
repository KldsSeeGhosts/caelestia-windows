pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia.Config
import qs.services
import qs.utils
import "ThemeModeLogic.js" as ThemeLogic
import "DisplayPaletteLogic.js" as DisplayLogic

// Windows adaptation of the upstream Colours singleton. It keeps the upstream
// palette contract and JSON schema but drops the Linux-only Hyprland rules and
// native ImageAnalyser. The profile-local scheme bridge writes scheme.json;
// this service watches that file and recolours the live shell.
//
// With no scheme file the palette stays at the upstream fixed defaults, so the
// shell remains usable when the generator could not be provisioned.
Singleton {
    id: root

    property string scheme: ""
    property string flavour: ""
    property bool currentLight: false
    readonly property bool light: showPreview ? previewLight : currentLight
    readonly property real wallLuminance: 0

    property int shownPreviewRevision: -1
    readonly property bool showPreview: scheme === "dynamic" && Wallpapers.showPreview
        && shownPreviewRevision === Wallpapers.previewRevision
    property bool previewLight: false
    readonly property M3Palette palette: showPreview ? preview : current
    readonly property bool tintWallpaperSurfaces: GlobalConfig.windows?.wallpaperSurfaceTint === true
    // Faithful takes accents and surface tint from the picture itself; a
    // palette without Faithful roles (a grey picture, a static scheme) shows
    // its Material colours. Settings: ThemeModeLogic.js.
    readonly property var themeSettings: ThemeLogic.settings(GlobalConfig.windows?.colours)
    readonly property bool faithfulStyle: themeSettings.style === "faithful"
    property var currentPaletteData: null
    property var previewPaletteData: null

    // Per-display colours (windows.colours.perDisplay). Shell components ask
    // paletteFor(Config.screen) and tPaletteFor(Config.screen) instead of
    // palette and tPalette; with the setting off, or for an item whose display
    // is unknown, those return palette and tPalette unchanged.
    readonly property bool perDisplay: themeSettings.perDisplay
    readonly property bool perDisplayActive: perDisplay && scheme === "dynamic" && SchemeGenerator.available
    // Target id -> {image, key, ready, data, palette, transparent}. The
    // palette objects stay for as long as the display needs them, so a
    // regenerated palette recolours the display in place.
    property var displayPalettes: ({})
    readonly property TransparentPalette currentTransparency: TransparentPalette {
        palette: root.current
        light: root.currentLight
        wallLuminance: root.wallLuminance
    }
    readonly property TransparentPalette previewTransparency: TransparentPalette {
        palette: root.preview
        light: root.previewLight
        wallLuminance: root.wallLuminance
    }

    function displayChoice(screenName: string): var {
        const targetId = root.perDisplayActive && screenName ? String(Wallpapers.screenTargetIds[screenName] ?? "") : "";
        const entry = targetId ? root.displayPalettes[targetId] : undefined;
        const choice = DisplayLogic.choose({
            enabled: root.perDisplayActive,
            targetId: targetId,
            showPreview: root.showPreview,
            previewTargetId: Wallpapers.activePreview?.screenId ?? "",
            // A palette made for the other mode waits for its replacement;
            // until then the display shows the shell palette.
            ready: entry?.ready === true && (entry.data?.mode === "light") === root.currentLight
        });
        return {choice: choice, entry: entry};
    }

    function paletteFor(screenName: string): var {
        const shown = displayChoice(screenName);
        return shown.choice === "own" ? shown.entry.palette
            : shown.choice === "preview" ? root.preview
            : shown.choice === "shared" ? root.current : root.palette;
    }

    function tPaletteFor(screenName: string): var {
        const shown = displayChoice(screenName);
        return shown.choice === "own" ? shown.entry.transparent
            : shown.choice === "preview" ? root.previewTransparency
            : shown.choice === "shared" ? root.currentTransparency : root.tPalette;
    }

    function rewriteDisplayPalettes(): void {
        for (const id of Object.keys(root.displayPalettes)) {
            const entry = root.displayPalettes[id];
            if (entry.data)
                writePalette(entry.palette, entry.data);
        }
    }

    // Ask for a palette for every display that shows another image than the
    // shell palette, in the shell palette's light or dark mode. A display
    // keeps its last colours while a new palette for a new image is made.
    function refreshDisplayPalettes(): void {
        const wanted = root.perDisplayActive ? DisplayLogic.wanted(Wallpapers.displayPaletteImages, Wallpapers.paletteImage) : {};
        const smart = GlobalConfig.services.smartScheme;
        const mode = root.currentLight ? "light" : "dark";
        const next = {};
        let changed = false;
        for (const id of Object.keys(root.displayPalettes)) {
            if (id in wanted)
                continue;
            const old = root.displayPalettes[id];
            SchemeGenerator.cancelDisplay(id);
            old.transparent.destroy();
            old.palette.destroy();
            changed = true;
        }
        for (const id of Object.keys(wanted)) {
            const image = wanted[id];
            const key = DisplayLogic.requestKey(image, smart, mode);
            let entry = root.displayPalettes[id];
            if (!entry) {
                const palette = paletteFactory.createObject(root);
                entry = {image: image, key: "", ready: false, data: null, palette: palette,
                    transparent: transparentFactory.createObject(root, {palette: palette})};
                changed = true;
            }
            if (entry.key !== key) {
                entry = Object.assign({}, entry, {image: image, key: key});
                SchemeGenerator.generateDisplay(id, key, image, smart, mode);
                changed = true;
            }
            next[id] = entry;
        }
        if (changed)
            root.displayPalettes = next;
    }

    onTintWallpaperSurfacesChanged: {
        writePalette(current, currentPaletteData);
        writePalette(preview, previewPaletteData);
        rewriteDisplayPalettes();
    }
    onFaithfulStyleChanged: {
        writePalette(current, currentPaletteData);
        writePalette(preview, previewPaletteData);
        rewriteDisplayPalettes();
    }
    onPerDisplayActiveChanged: displayRefresh.restart()
    onCurrentLightChanged: displayRefresh.restart()
    readonly property TransparentPalette tPalette: TransparentPalette {
        palette: root.palette
        light: root.light
        wallLuminance: root.wallLuminance
    }
    readonly property M3Palette current: M3Palette {}
    readonly property M3Palette preview: M3Palette {}

    Component {
        id: paletteFactory
        M3Palette {}
    }

    Component {
        id: transparentFactory
        TransparentPalette {
            light: root.currentLight
            wallLuminance: root.wallLuminance
        }
    }

    // Wallpaper, display and setting changes arrive in bursts; settle first.
    Timer {
        id: displayRefresh
        interval: 150
        onTriggered: root.refreshDisplayPalettes()
    }

    Connections {
        target: Wallpapers
        function onDisplayPaletteImagesChanged(): void { displayRefresh.restart(); }
        function onPaletteImageChanged(): void { displayRefresh.restart(); }
    }

    Connections {
        target: GlobalConfig.services
        function onSmartSchemeChanged(): void { displayRefresh.restart(); }
    }
    readonly property TransparentPalette transparency: tPalette

    function getLuminance(c: color): real {
        if (c.r == 0 && c.g == 0 && c.b == 0)
            return 0;
        return Math.sqrt(0.299 * (c.r ** 2) + 0.587 * (c.g ** 2) + 0.114 * (c.b ** 2));
    }

    function alterColour(c: color, a: real, layer: int): color {
        const luminance = getLuminance(c);
        const offset = (!root.light || layer == 1 ? 1 : -layer / 2) * (root.light ? 0.2 : 0.3);
        const scale = luminance == 0 ? 1 : (luminance + offset) / luminance;
        return Qt.rgba(Math.max(0, Math.min(1, c.r * scale)), Math.max(0, Math.min(1, c.g * scale)), Math.max(0, Math.min(1, c.b * scale)), a);
    }

    function layer(c: color, layer: var): color {
        return transparency.layer(c, layer);
    }

    function on(c: color): color {
        if (c.hslLightness < 0.5)
            return Qt.hsla(c.hslHue, c.hslSaturation, 0.9, 1);
        return Qt.hsla(c.hslHue, c.hslSaturation, 0.1, 1);
    }

    function load(data: string, isPreview: bool): void {
        let parsed;
        try {
            parsed = JSON.parse(data);
        } catch (error) {
            console.warn("CAELESTIA_SCHEME_INVALID " + String(error));
            return;
        }
        usePalette(parsed, isPreview);
    }

    function usePalette(parsed, isPreview: bool): void {
        if (!parsed || !parsed.colours)
            return;
        if (isPreview) {
            root.previewPaletteData = parsed;
            root.previewLight = parsed.mode === "light";
            writePalette(preview, parsed);
            return;
        }
        const started = Date.now();
        console.debug("CAELESTIA_PALETTE_TIMING stage=scheme_load_begin ts=" + started);
        root.currentPaletteData = parsed;
        root.scheme = String(parsed.name ?? "");
        root.flavour = String(parsed.flavour ?? "");
        root.currentLight = parsed.mode === "light";
        const applied = writePalette(current, parsed);
        console.log(`CAELESTIA_SCHEME_LOADED name=${root.scheme || "fixed"} flavour=${root.flavour || "-"} mode=${root.currentLight ? "light" : "dark"} applied=${applied} primary=${root.current.m3primary}`);
        console.debug("CAELESTIA_PALETTE_TIMING stage=colours_applied ts=" + Date.now() + " elapsed_ms=" + (Date.now() - started) + " applied=" + applied);
    }

    function writePalette(colours, parsed): int {
        if (!parsed?.colours)
            return 0;
        const faithful = root.faithfulStyle && Object.keys(parsed.windowsFaithful ?? {}).length > 0;
        const overrides = faithful ? parsed.windowsFaithful
            : root.tintWallpaperSurfaces ? parsed.windowsSurfaceTint : null;
        let applied = 0;
        for (const [name, colour] of Object.entries(parsed.colours)) {
            const propName = name.startsWith("term") ? name : `m3${name}`;
            // QML objects expose known properties through lookup; unknown keys
            // from the scheme JSON (terminal, catppuccin aliases) are ignored.
            if (colours[propName] !== undefined) {
                colours[propName] = `#${overrides?.[name] ?? colour}`;
                applied++;
            }
        }
        return applied;
    }

    function setWallpaperSurfaceTint(enabled: bool): void {
        const windows = JSON.parse(JSON.stringify(GlobalConfig.windows ?? {}));
        windows.wallpaperSurfaceTint = enabled;
        GlobalConfig.windows = windows;
    }

    // GlobalConfig.windows is one QVariantMap: copy it and write it back whole.
    function setThemeSetting(key: string, value: var): void {
        const windows = JSON.parse(JSON.stringify(GlobalConfig.windows ?? {}));
        windows.colours = ThemeLogic.withSetting(windows.colours, key, value);
        GlobalConfig.windows = windows;
    }

    function setPerDisplay(enabled: bool): void {
        if (themeSettings.perDisplay !== enabled)
            setThemeSetting("perDisplay", enabled);
    }

    function setColourStyle(style: string): void {
        if (themeSettings.style !== style)
            setThemeSetting("style", style);
    }

    // A light or dark choice from the launcher or settings is a fixed mode:
    // it turns Auto off, like a manual switch on macOS or iOS.
    function setMode(mode: string): void {
        if (themeSettings.mode !== mode)
            setThemeSetting("mode", mode);
        SchemeGenerator.setMode(mode, Wallpapers.paletteImage);
    }

    // Kept for API compatibility with staged components; Hyprland is absent.
    function reloadHyprRules(): void {}
    function requestReloadHyprRules(): void {}

    FileView {
        id: schemeFile

        path: `${Paths.state}/scheme.json`
        watchChanges: true
        printErrors: false

        onLoaded: root.load(text(), false)
        onFileChanged: reload()
    }

    Connections {
        target: SchemeGenerator

        function onSchemeChanged(data): void {
            // The worker has already saved this palette. Apply its response
            // immediately instead of waiting for a second disk read.
            root.usePalette(data, false);
        }

        function onDisplayReady(targetId: string, key: string, data): void {
            const entry = root.displayPalettes[targetId];
            if (!entry || entry.key !== key || !data?.colours)
                return;
            root.writePalette(entry.palette, data);
            root.displayPalettes = Object.assign({}, root.displayPalettes,
                {[targetId]: Object.assign({}, entry, {ready: true, data: data})});
        }

        function onPreviewReady(request: int, data): void {
            if (!Wallpapers.showPreview || request !== Wallpapers.previewRevision || root.scheme !== "dynamic"
                || !data?.colours)
                return;
            root.usePalette(data, true);
            root.shownPreviewRevision = request;
        }

        // The first list call may create the default scheme file on a fresh
        // profile, so reload after it too.
        function onSchemeListChanged(): void {
            schemeFile.reload();
        }
    }

    Component.onCompleted: {
        if (SchemeGenerator.available)
            SchemeGenerator.refresh();
    }

    // Fixed defaults mirror the upstream M3Palette so every staged component
    // resolves before (or without) a generated scheme.
    component M3Palette: QtObject {
        property color m3primary_paletteKeyColor: "#a8627b"
        property color m3secondary_paletteKeyColor: "#8e6f78"
        property color m3tertiary_paletteKeyColor: "#986e4c"
        property color m3neutral_paletteKeyColor: "#807477"
        property color m3neutral_variant_paletteKeyColor: "#837377"
        property color m3background: "#191114"
        property color m3onBackground: "#efdfe2"
        property color m3surface: "#191114"
        property color m3surfaceDim: "#191114"
        property color m3surfaceBright: "#403739"
        property color m3surfaceContainerLowest: "#130c0e"
        property color m3surfaceContainerLow: "#22191c"
        property color m3surfaceContainer: "#261d20"
        property color m3surfaceContainerHigh: "#31282a"
        property color m3surfaceContainerHighest: "#3c3235"
        property color m3onSurface: "#efdfe2"
        property color m3surfaceVariant: "#514347"
        property color m3onSurfaceVariant: "#d5c2c6"
        property color m3inverseSurface: "#efdfe2"
        property color m3inverseOnSurface: "#372e30"
        property color m3outline: "#9e8c91"
        property color m3outlineVariant: "#514347"
        property color m3shadow: "#000000"
        property color m3scrim: "#000000"
        property color m3surfaceTint: "#ffb0ca"
        property color m3primary: "#ffb0ca"
        property color m3onPrimary: "#541d34"
        property color m3primaryContainer: "#6f334a"
        property color m3onPrimaryContainer: "#ffd9e3"
        property color m3inversePrimary: "#8b4a62"
        property color m3secondary: "#e2bdc7"
        property color m3onSecondary: "#422932"
        property color m3secondaryContainer: "#5a3f48"
        property color m3onSecondaryContainer: "#ffd9e3"
        property color m3tertiary: "#f0bc95"
        property color m3onTertiary: "#48290c"
        property color m3tertiaryContainer: "#b58763"
        property color m3onTertiaryContainer: "#000000"
        property color m3error: "#ffb4ab"
        property color m3onError: "#690005"
        property color m3errorContainer: "#93000a"
        property color m3onErrorContainer: "#ffdad6"
        property color m3success: "#B5CCBA"
        property color m3onSuccess: "#213528"
        property color m3successContainer: "#374B3E"
        property color m3onSuccessContainer: "#D1E9D6"
        property color m3primaryFixed: "#ffd9e3"
        property color m3primaryFixedDim: "#ffb0ca"
        property color m3onPrimaryFixed: "#39071f"
        property color m3onPrimaryFixedVariant: "#6f334a"
        property color m3secondaryFixed: "#ffd9e3"
        property color m3secondaryFixedDim: "#e2bdc7"
        property color m3onSecondaryFixed: "#2b151d"
        property color m3onSecondaryFixedVariant: "#5a3f48"
        property color m3tertiaryFixed: "#ffdcc3"
        property color m3tertiaryFixedDim: "#f0bc95"
        property color m3onTertiaryFixed: "#2f1500"
        property color m3onTertiaryFixedVariant: "#623f21"
        property color term0: "#353434"
        property color term1: "#ff4c8a"
        property color term2: "#ffbbb7"
        property color term3: "#ffdedf"
        property color term4: "#b3a2d5"
        property color term5: "#e98fb0"
        property color term6: "#ffba93"
        property color term7: "#eed1d2"
        property color term8: "#b39e9e"
        property color term9: "#ff80a3"
        property color term10: "#ffd3d0"
        property color term11: "#fff1f0"
        property color term12: "#dcbc93"
        property color term13: "#f9a8c2"
        property color term14: "#ffd1c0"
        property color term15: "#ffffff"
    }
}
