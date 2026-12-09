pragma Singleton

import QtQuick
import Quickshell
import Caelestia.Config
import qs.services
import "ThemeModeLogic.js" as Logic

// Keeps the shell's light or dark mode in step with the Light, Dark and Auto
// setting (GlobalConfig.windows.colours; see ThemeModeLogic.js).
//
// Light and Dark fix the mode. Auto follows one of: sunrise and sunset at the
// weather location, set times, Windows' own app mode, or the wallpaper (the
// smart scheme's brightness check, today's behaviour). The chosen mode is
// handed to SchemeGenerator, so every wallpaper palette and preview is made
// in it, and a change of mode while the wallpaper stays is applied here.
//
// Only a dynamic (wallpaper) scheme follows Auto: a named scheme keeps the
// mode the user picked for it. shell.qml turns this on; smoke keeps the
// saved mode and never looks up a location.
Singleton {
    id: root

    property bool active: false
    readonly property var settings: Colours.themeSettings
    readonly property bool followsSun: settings.mode === "auto" && settings.source === "sun"
    // Weather owns the location (a set location, or its IP lookup). It is
    // only read when Auto follows the sun.
    readonly property var location: followsSun ? Logic.parseLocation(Weather.loc) : null
    // Qt follows Windows' "Choose your app mode": 0 unknown, 1 light, 2 dark.
    readonly property int windowsScheme: Number(Qt.styleHints.colorScheme ?? 0)
    property date now: new Date()
    readonly property var lightWindow: Logic.lightWindow(settings, now, {location})
    readonly property string desired: active
        ? Logic.desiredMode(settings, now, {location, windowsScheme}) : ""
    // The mode already asked of the generator for the current wish, so a
    // failed or slow change is not requested again every minute.
    property string requested: ""
    property string previousDesired: ""

    function sync(): void {
        const wasForced = previousDesired !== "";
        previousDesired = desired;
        if (!active || !SchemeGenerator.available || Colours.scheme !== "dynamic") {
            requested = "";
            return;
        }
        if (desired === "") {
            requested = "";
            // The saved palette may still use the old mode even though the
            // generator no longer forces it. Let brightness decide again.
            if (wasForced && settings.source === "wallpaper" && GlobalConfig.services.smartScheme)
                Wallpapers.applyPalette(true);
            return;
        }
        if (Colours.currentLight === (desired === "light")) {
            requested = desired;
            return;
        }
        const pending = SchemeGenerator.wallpaperRequest();
        if (requested === desired || (pending && pending.mode === desired))
            return;
        requested = desired;
        console.log(`CAELESTIA_THEME_MODE mode=${desired} source=${settings.mode === "auto" ? settings.source : "fixed"}`);
        SchemeGenerator.setMode(desired, Wallpapers.paletteImage);
    }

    function findLocation(): void {
        if (active && followsSun && Weather.loc === "")
            Weather.reload();
    }

    onDesiredChanged: Qt.callLater(sync)
    onActiveChanged: {
        findLocation();
        Qt.callLater(sync);
    }
    onFollowsSunChanged: findLocation()

    Binding {
        target: SchemeGenerator
        property: "forcedMode"
        value: root.desired
    }

    Connections {
        target: Colours

        function onSchemeChanged(): void {
            Qt.callLater(root.sync);
        }
        function onCurrentLightChanged(): void {
            Qt.callLater(root.sync);
        }
    }

    // Auto by the clock is checked each minute; a resumed or re-clocked PC
    // catches up on the next tick.
    Timer {
        interval: 60000
        running: root.active && root.settings.mode === "auto"
            && (root.settings.source === "sun" || root.settings.source === "schedule")
        repeat: true
        triggeredOnStart: true
        onTriggered: root.now = new Date()
    }
}
