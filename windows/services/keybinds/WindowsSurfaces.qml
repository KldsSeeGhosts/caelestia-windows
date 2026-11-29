pragma Singleton

import QtQuick
import Caelestia.Config
import Quickshell.Windows as Native
import "SurfacePolicy.js" as Policy
import "SurfacePolicyController.js" as Controller

// Native Windows surface policy facade (issue #199).
//
// The per-surface modes live in the free-form Windows extension map:
//
//   { "windows": { "surfaces": {
//       "start": "caelestia", "search": "windows", "notifications": "caelestia",
//       "quickSettings": "windows", "widgets": "windows", "powerMenu": "windows" } } }
//
// Missing or invalid entries use SurfacePolicy.SURFACES defaults. The resolved
// chords go to the backend's in-memory Hotkeys.setPolicyBinds overlay and are
// cleared on teardown and quit; nothing is written to keybinds.json, the
// registry or Explorer. shell.qml binds `running`, `shellReady` and
// `panelsReady`; the backend additionally holds each policy chord back until
// its CustomShortcut listener is registered.
QtObject {
    id: root

    property bool running: false
    property bool shellReady: false
    property bool panelsReady: false

    readonly property var policy: JSON.parse(JSON.stringify(GlobalConfig.windows?.surfaces ?? ({})))
    readonly property var surfaceDefinitions: Policy.SURFACES
    readonly property string elevatedNote: Policy.ELEVATED_NOTE
    readonly property bool supported: Controller.supported(Native.Hotkeys)

    property var resolution: Policy.resolve({policy: root.policy, readiness: {shell: "starting"}})
    readonly property var surfaces: root.resolution?.surfaces ?? []
    property string status: "idle"
    property bool applied: false

    property var controller: null
    property bool pending: false
    property bool stopped: false

    function surface(id: string): var {
        return root.surfaces.find(entry => entry.id === id) ?? null;
    }

    function update(): void {
        root.pending = false;
        if (root.stopped || !root.controller)
            return;
        root.resolution = root.controller.update({
            policy: root.policy,
            running: root.running,
            shellReady: root.shellReady,
            panelsReady: root.panelsReady
        });
        root.status = root.controller.status;
        root.applied = root.controller.applied;
    }

    function schedule(): void {
        if (root.pending || root.stopped)
            return;
        root.pending = true;
        Qt.callLater(root.update);
    }

    function stop(): void {
        if (root.stopped)
            return;
        root.stopped = true;
        root.controller?.stop();
        root.status = root.controller?.status ?? "stopped";
        root.applied = false;
    }

    // GlobalConfig.windows is one QVariantMap: copy it and write it back whole.
    function setMode(id: string, mode: string): void {
        const entry = Policy.surface(id);
        if (!entry || !entry.modes.includes(mode))
            return;
        const windows = JSON.parse(JSON.stringify(GlobalConfig.windows ?? {}));
        windows.surfaces = Object.assign(windows.surfaces ?? {}, { [id]: mode });
        GlobalConfig.windows = windows;
    }

    onPolicyChanged: root.schedule()
    onRunningChanged: root.schedule()
    onShellReadyChanged: root.schedule()
    onPanelsReadyChanged: root.schedule()

    readonly property Connections hotkeySignals: Connections {
        target: Native.Hotkeys
        // Fires on keybinds.json reload; a reload drops the overlay, so apply again.
        function onBindsChanged(): void { root.schedule(); }
    }

    readonly property Connections quitSignals: Connections {
        target: Qt.application
        function onAboutToQuit(): void { root.stop(); }
    }

    Component.onCompleted: {
        root.controller = Controller.create(Native.Hotkeys, message => console.info(message));
        root.schedule();
    }
    Component.onDestruction: root.stop()
}
