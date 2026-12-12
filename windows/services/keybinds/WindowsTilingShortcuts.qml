pragma Singleton

import QtQuick
import Quickshell
import Caelestia.Config
import Quickshell.Windows as Native
import qs.services
import "SurfacePolicyController.js" as Controller
import "TilingShortcutPreset.js" as Preset

// Nexus tiling shortcut preset facade (read-only preview).
//
// Ownership comes from Hotkeys.loadedBinds() (keybinds.json without the
// overlay) and from Hotkeys.binds (the overlay the backend actually applied).
// The activation choice, the live tiling state and the refusal flag come from
// WindowsSurfaces, the single overlay writer: this facade never calls
// Hotkeys.setPolicyBinds or clearPolicyBinds, never edits keybinds.json, grabs
// no chord by itself and never constructs the native tiler. Before the user
// opts in, the same resolution previews who owns every chord; after opt-in,
// free chords the backend reports in Hotkeys.binds read "Active". Nothing
// here survives teardown except the saved choice in shell.json.
QtObject {
    id: root

    readonly property bool supported: typeof Native.Hotkeys?.loadedBinds === "function"
    readonly property bool tilingSupported: Native.Hotkeys["supportsTilingShortcutPreset"] === true
    readonly property bool activationEnabled: WindowsSurfaces.tilingActivation === true
    readonly property bool effective: WindowsSurfaces.tilingScrollingActive === true
    readonly property string tilingStatus: WindowsSurfaces.tilingStatus ?? ""
    readonly property string tilingLayout: WindowsSurfaces.tilingLayout ?? ""
    readonly property bool refused: WindowsSurfaces.tilingRefused === true

    property var resolution: null
    property string status: "idle"
    property bool stopped: false
    property bool pending: false

    readonly property var entries: root.resolution?.entries ?? []
    readonly property string summaryText: (root.resolution?.summary ?? []).join("\n\n")

    // Plain copies of the Hotkeys.binds rows the active check reads.
    // Loaded binds never pass through here: they use the controller's
    // all-or-nothing validation in refresh(), so a malformed entry makes
    // the whole table unreadable instead of being silently skipped.
    // Entries that are not plain objects can never be routed tiling rows
    // and are skipped here.
    function plainBinds(value) {
        if (!value || typeof value.length !== "number")
            return [];
        const binds = [];
        for (let i = 0; i < value.length; ++i) {
            const bind = value[i];
            if (!bind || typeof bind !== "object" || Array.isArray(bind))
                continue;
            const copy = JSON.parse(JSON.stringify(bind));
            if (copy && typeof copy === "object" && !Array.isArray(copy))
                binds.push(copy);
        }
        return binds;
    }

    function refresh(): void {
        root.pending = false;
        if (root.stopped)
            return;
        let available = root.supported;
        let binds = [];
        if (available) {
            // Reuse the controller's validation exactly: a throwing hook
            // or a malformed list (bad length, or a null, non-object or
            // array entry) reads as unavailable here too, so unknown
            // ownership can never look free or active in this preview
            // while the controller applies nothing.
            binds = Controller.tryLoadedBinds(Native.Hotkeys);
            if (binds === null) {
                available = false;
                binds = [];
            }
        }
        let actualBinds = [];
        try {
            actualBinds = root.plainBinds(Native.Hotkeys["binds"]);
        } catch (error) {
            actualBinds = [];
        }
        root.resolution = Preset.resolvePreset({
            binds: binds,
            available: available,
            actualBinds: actualBinds,
            supported: root.tilingSupported,
            optIn: root.activationEnabled,
            effective: root.effective,
            refused: root.refused,
            tilingStatus: root.tilingStatus,
            tilingLayout: root.tilingLayout
        });
        root.status = available ? "ready" : "unavailable";
    }

    function schedule(): void {
        if (root.pending || root.stopped)
            return;
        root.pending = true;
        Qt.callLater(root.refresh);
    }

    // Teardown and quit drop only the in-memory report. The overlay itself
    // is owned and cleared by WindowsSurfaces.
    function stop(): void {
        if (root.stopped)
            return;
        root.stopped = true;
        root.resolution = null;
        root.status = "stopped";
    }

    onActivationEnabledChanged: root.schedule()
    onEffectiveChanged: root.schedule()
    onRefusedChanged: root.schedule()
    onTilingSupportedChanged: root.schedule()

    readonly property Connections surfacesSignals: Connections {
        target: WindowsSurfaces
        // The controller reapplies the overlay after binds and tiling state
        // changes; re-read Hotkeys.binds so rows turn Active only once the
        // backend reports them.
        function onResolutionChanged(): void { root.schedule(); }
    }

    readonly property Connections hotkeySignals: Connections {
        target: Native.Hotkeys
        // Fires on keybinds.json reload; ownership moved, so resolve again.
        function onBindsChanged(): void { root.schedule(); }
    }

    readonly property Connections quitSignals: Connections {
        target: Qt.application
        function onAboutToQuit(): void { root.stop(); }
    }

    Component.onCompleted: root.schedule()
    Component.onDestruction: root.stop()
}
