pragma Singleton

import QtQuick
import Caelestia.Config

// Windows focus-follows-mouse facade for the Caelestia shell.
//
// The option lives in the free-form Windows extension map and is validated
// here, like windows.tiling:
//
//   { "windows": { "focusFollowsMouse": {
//       "enabled": false, "delay": 100, "raise": false } } }
//
// Resolve the backend only while the option is enabled.
QtObject {
    id: root

    readonly property var profileSettings: JSON.parse(JSON.stringify(
        GlobalConfig.windows.focusFollowsMouse ?? ({})))

    property bool enabled: false
    property int delay: 100
    property bool raise: false
    property bool configReady: false
    property bool startupLogged: false

    readonly property var backend: loader.item
    readonly property bool applied: root.backend?.applied ?? false
    readonly property string status: {
        if (!root.enabled)
            return "disabled";
        if (loader.status === Loader.Error)
            return "error";
        if (!root.backend)
            return "loading";
        if (!root.backend.supported)
            return "unavailable";
        return root.applied ? "applied" : "error";
    }
    readonly property string lastError: {
        if (root.status === "unavailable")
            return "The Windows backend does not support managed focus-follows-mouse.";
        if (root.status !== "error")
            return "";
        if (loader.status === Loader.Error)
            return "The Windows focus-follows-mouse component failed to load.";
        return "The Windows backend refused to enable managed focus-follows-mouse.";
    }

    function normalizeDelay(value): int {
        if (typeof value !== "number" || !isFinite(value))
            return 100;
        return Math.max(0, Math.min(5000, Math.round(value)));
    }

    function applyNative(): void {
        const backend = root.backend;
        if (!root.enabled || !backend)
            return;
        if (backend.apply(root.delay, root.raise)) {
            console.log("CAELESTIA_FOCUS_FOLLOWS_MOUSE enabled=1 delay=" + root.delay
                + " raise=" + (root.raise ? 1 : 0) + " status=" + root.status);
        } else {
            console.warn("CAELESTIA_FOCUS_FOLLOWS_MOUSE_ERROR " + root.lastError);
        }
    }

    function applyConfiguration(): void {
        const settings = root.profileSettings;
        const enabled = settings.enabled === true;
        const delay = root.normalizeDelay(settings.delay);
        const raise = settings.raise === true;
        const wasEnabled = root.enabled;
        const changed = delay !== root.delay || raise !== root.raise;

        // Release before deactivating the Loader, which can defer destruction.
        if (wasEnabled && !enabled)
            root.backend?.release();
        root.delay = delay;
        root.raise = raise;
        root.enabled = enabled;

        if (wasEnabled && !enabled)
            console.log("CAELESTIA_FOCUS_FOLLOWS_MOUSE enabled=0 status=disabled");
        else if (wasEnabled && changed)
            root.applyNative();
    }

    onProfileSettingsChanged: if (root.configReady) root.applyConfiguration()

    readonly property Loader nativeLoader: Loader {
        id: loader

        active: root.enabled
        source: Qt.resolvedUrl("NativeFocusFollowsMouse.qml")

        onLoaded: root.applyNative()
        onStatusChanged: {
            if (loader.status === Loader.Error)
                console.warn("CAELESTIA_FOCUS_FOLLOWS_MOUSE_ERROR " + root.lastError);
        }
    }

    Component.onCompleted: {
        root.configReady = true;
        root.applyConfiguration();
    }

    function logStartupStatus(): void {
        if (root.startupLogged)
            return;
        root.startupLogged = true;
        console.log("CAELESTIA_FOCUS_FOLLOWS_MOUSE_STARTUP enabled="
            + (root.enabled ? 1 : 0) + " delay=" + root.delay
            + " raise=" + (root.raise ? 1 : 0) + " status=" + root.status);
    }
}
