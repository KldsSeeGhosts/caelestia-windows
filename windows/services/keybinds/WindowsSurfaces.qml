pragma Singleton

import QtQuick
import Quickshell
import Caelestia.Config
import Quickshell.Windows as Native
import qs.services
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

    // Guard Audio and Players singleton access behind backend policy support,
    // a ready running generation and the explicit controls opt-ins so disabled,
    // starting or smoke runs never instantiate either service.
    readonly property bool audioControlsOptIn: Quickshell.env("CAELESTIA_WINDOWS_AUDIO") === "1"
        && Quickshell.env("CAELESTIA_WINDOWS_AUDIO_CONTROLS") === "1"
    readonly property bool mediaControlsOptIn: Quickshell.env("CAELESTIA_WINDOWS_MEDIA") === "1"
        && Quickshell.env("CAELESTIA_WINDOWS_MEDIA_CONTROLS") === "1"
    readonly property bool _observeAudio: root.supported && root.running && root.shellReady && root.audioControlsOptIn
    readonly property bool _observeMedia: root.supported && root.running && root.shellReady && root.mediaControlsOptIn

    readonly property bool canVolumeUp: root._observeAudio && Audio.outputVolumeControlsAvailable
    readonly property bool canVolumeDown: root._observeAudio && Audio.outputVolumeControlsAvailable
    readonly property bool canVolumeMute: root._observeAudio && Audio.outputControlsAvailable
    readonly property bool canMediaToggle: root._observeMedia && Players.activeCanTogglePlaying === true
    readonly property bool canMediaNext: root._observeMedia && Players.activeCanGoNext === true
    readonly property bool canMediaPrev: root._observeMedia && Players.activeCanGoPrevious === true
    readonly property bool canMediaStop: root._observeMedia && Players.activeCanStop === true

    readonly property var mediaCapabilities: ({
        mediaToggle: root.canMediaToggle,
        mediaNext: root.canMediaNext,
        mediaPrev: root.canMediaPrev,
        mediaStop: root.canMediaStop,
        volumeUp: root.canVolumeUp,
        volumeDown: root.canVolumeDown,
        volumeMute: root.canVolumeMute
    })

    property var resolution: Policy.resolve({policy: root.policy, readiness: {shell: "starting"}})
    readonly property var surfaces: root.resolution?.surfaces ?? []
    readonly property var mediaKeys: root.resolution?.mediaKeys ?? []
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
            panelsReady: root.panelsReady,
            mediaCapabilities: root.mediaCapabilities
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
    onMediaCapabilitiesChanged: root.schedule()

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
