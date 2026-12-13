pragma Singleton

import QtQuick
import Quickshell
import Caelestia.Config
import Quickshell.Windows as Native
import qs.services
import "SurfacePolicy.js" as Policy
import "SurfacePolicyController.js" as Controller
import "TilingShortcutPreset.js" as Preset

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
//
// This facade is also the single overlay writer for the tiling shortcut
// preset. The saved opt-in is windows.tilingShortcuts.activate (only an
// explicit true counts; the legacy copy-preview choice never activates).
// shell.qml binds the live Tiling status and layout into `tilingStatus` and
// `tilingLayout`, so the preset applies only while effective interactive
// Scrolling tiling runs in a ready shell, never from saved config alone, and
// this facade never constructs the native tiler.
QtObject {
    id: root

    property bool running: false
    property bool shellReady: false
    property bool panelsReady: false
    property bool lockActivation: false

    readonly property var policy: JSON.parse(JSON.stringify(GlobalConfig.windows?.surfaces ?? ({})))
    readonly property var surfaceDefinitions: Policy.SURFACES
    readonly property string elevatedNote: Policy.ELEVATED_NOTE
    readonly property bool supported: Controller.supported(Native.Hotkeys)
    readonly property bool tilingSupported: Controller.tilingSupported(Native.Hotkeys)
    readonly property bool supervisorTakeover: Native.Supervisor?.taskbarTakenOver ?? false
    readonly property string fileManagerReadiness: {
        if (!FileManager.arkeReady)
            return "arke-unavailable";
        if (!root.supervisorTakeover)
            return "takeover-off";
        return "ready";
    }

    // Tiling preset inputs. shell.qml binds the live values; the defaults
    // keep every consumer (including staged tests) inert until bound.
    property string tilingStatus: ""
    property string tilingLayout: ""
    readonly property bool tilingScrollingActive: root.tilingStatus === "tiling" && root.tilingLayout === "scrolling"
    readonly property var windowsPlain: JSON.parse(JSON.stringify(GlobalConfig.windows ?? {}))
    readonly property bool tilingActivation: Preset.normalizeActivation(root.windowsPlain.tilingShortcuts)
    property bool tilingRefused: false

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
            fileManagerReadiness: root.fileManagerReadiness,
            mediaCapabilities: root.mediaCapabilities,
            lockActivation: root.lockActivation,
            tilingActivation: root.tilingActivation,
            tilingEffective: root.tilingScrollingActive
        });
        root.status = root.controller.status;
        root.applied = root.controller.applied;
        root.tilingRefused = root.controller.tilingRefused === true;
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
        root.tilingRefused = false;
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

    // Persist the tiling preset activation choice. Only the fresh `activate`
    // key counts; writing it drops the legacy copy-preview `enabled` key so
    // the two choices can never be confused again. The choice alone applies
    // nothing: the controller also needs backend support, a ready running
    // shell and effective interactive Scrolling tiling.
    function setTilingActivate(value: bool): void {
        const windows = JSON.parse(JSON.stringify(GlobalConfig.windows ?? {}));
        const current = windows.tilingShortcuts && typeof windows.tilingShortcuts === "object"
            && !Array.isArray(windows.tilingShortcuts) ? windows.tilingShortcuts : {};
        delete current.enabled;
        current.activate = value === true;
        windows.tilingShortcuts = current;
        GlobalConfig.windows = windows;
    }

    onPolicyChanged: root.schedule()
    onRunningChanged: root.schedule()
    onShellReadyChanged: root.schedule()
    onPanelsReadyChanged: root.schedule()
    onLockActivationChanged: root.schedule()
    onFileManagerReadinessChanged: root.schedule()
    onMediaCapabilitiesChanged: root.schedule()
    onTilingStatusChanged: root.schedule()
    onTilingLayoutChanged: root.schedule()
    onWindowsPlainChanged: root.schedule()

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
