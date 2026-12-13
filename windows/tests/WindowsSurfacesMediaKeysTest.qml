pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Caelestia.Config
import Quickshell.Windows as Native
import qs.services
import "services/SurfacePolicy.js" as Policy

// Staged Qt offscreen wiring test for WindowsSurfaces.qml + Audio.qml +
// AudioService.qml + Players.qml + PlayersService.qml.
// Never references Audio or Players directly so singleton creation and native
// backend activation are driven solely by the real WindowsSurfaces.qml facade.
QtObject {
    id: test

    readonly property string caseName: Quickshell.env("CAELESTIA_TEST_CASE")
    property int assertions: 0
    property int stepIndex: 0
    property var steps: []
    property int baselineSetCalls: 0

    function check(condition, message): void {
        assertions++;
        if (!condition)
            throw new Error("[" + caseName + "] " + message);
    }

    function policyAllows(bind, releases): bool {
        if (typeof bind.identity !== "string" || bind.identity === "")
            return true;
        const chord = Policy.normalizeChord(bind.keys);
        return !releases.some(spec => Policy.normalizeChord(spec.keys) === chord
            && (spec.identity === "" || spec.identity === undefined || spec.identity === bind.identity));
    }

    function activeMediaChords(): var {
        const releases = Native.Hotkeys.policyRelease ?? [];
        const tracked = [
            "XF86AudioPlay", "XF86AudioNext", "XF86AudioPrev", "XF86AudioStop",
            "XF86AudioRaiseVolume", "XF86AudioLowerVolume", "XF86AudioMute",
            "Ctrl+Super+Space", "Ctrl+Super+Equal", "Ctrl+Super+Minus",
            "Ctrl+Super+Backspace", "Shift+Super+M"
        ];
        return Native.Hotkeys.loadedBinds()
            .filter(bind => tracked.indexOf(Policy.normalizeChord(bind.keys)) >= 0
                && policyAllows(bind, releases))
            .map(bind => Policy.normalizeChord(bind.keys))
            .sort();
    }

    function checkListEqual(actual, expected, message): void {
        const a = JSON.stringify(actual);
        const b = JSON.stringify(expected);
        check(a === b, message + ": actual=" + a + " expected=" + b);
    }

    readonly property var nonHardware: [
        "Ctrl+Super+Backspace",
        "Ctrl+Super+Equal",
        "Ctrl+Super+Minus",
        "Ctrl+Super+Space",
        "Shift+Super+M"
    ]

    function enqueueSteps(): void {
        if (caseName === "disabled-no-construction" || caseName === "observation-only-no-construction") {
            steps = [
                () => {
                    check(WindowsSurfaces.supported === true, "backend policy support detected");
                    check(WindowsSurfaces.audioControlsOptIn === false, "audio controls opt-in is false");
                    check(WindowsSurfaces.mediaControlsOptIn === false, "media controls opt-in is false");
                    check(Probe.audioCreated === 0 && Probe.playersCreated === 0,
                        "no service created before shell runs");
                    WindowsSurfaces.running = true;
                    WindowsSurfaces.shellReady = true;
                    WindowsSurfaces.panelsReady = true;
                },
                () => {
                    check(WindowsSurfaces.status === "active" && WindowsSurfaces.applied === true,
                        "surface policy active while controls disabled");
                    check(Probe.audioCreated === 0 && Probe.playersCreated === 0,
                        "disabled or observation-only opt-in never instantiates Audio or Players");
                    checkListEqual(activeMediaChords(), nonHardware,
                        "all 7 shipped hardware media keys released while non-hardware chords stay active");
                    check(Native.Hotkeys.policyBinds.map(b => b.keys).sort().join(",") === "Ctrl+Escape,Super,Super+N",
                        "surface policy binds stay intact");
                    baselineSetCalls = Native.Hotkeys.setCalls;
                    check(baselineSetCalls <= 3,
                        "no startup loop (setCalls=" + baselineSetCalls + ")");
                },
                () => {
                    check(Native.Hotkeys.setCalls === baselineSetCalls,
                        "settled overlay emits zero extra setPolicyBinds calls");
                    WindowsSurfaces.stop();
                },
                () => {
                    check(WindowsSurfaces.status === "stopped" && WindowsSurfaces.applied === false,
                        "stop clears policy state");
                    check(Native.Hotkeys.clearCalls === 1, "clearPolicyBinds called once on stop");
                }
            ];
            return;
        }

        if (caseName === "unsupported-legacy-backend") {
            steps = [
                () => {
                    check(WindowsSurfaces.supported === false, "legacy backend reports unsupported");
                    WindowsSurfaces.running = true;
                    WindowsSurfaces.shellReady = true;
                    WindowsSurfaces.panelsReady = true;
                },
                () => {
                    check(WindowsSurfaces.status === "unsupported" && WindowsSurfaces.applied === false,
                        "legacy backend degrades cleanly");
                    check(Probe.audioCreated === 0 && Probe.playersCreated === 0,
                        "unsupported backend never instantiates Audio or Players");
                    WindowsSurfaces.stop();
                },
                () => {
                    check(WindowsSurfaces.status === "unsupported", "stop preserves unsupported status");
                }
            ];
            return;
        }

        if (caseName === "live-wired-services") {
            steps = [
                // 1. Stopped / smoke state: no overlay, no native backend created yet.
                () => {
                    check(WindowsSurfaces.supported === true, "backend supported");
                    check(WindowsSurfaces.audioControlsOptIn === true && WindowsSurfaces.mediaControlsOptIn === true,
                        "controls opt-ins enabled");
                    check(Native.Hotkeys.setCalls === 0, "stopped shell makes no setPolicyBinds calls");
                    check(Probe.nativeAudioCreated === 0 && Probe.nativeMediaCreated === 0,
                        "stopped shell does not instantiate Audio or Players");
                    // Starting state (running=true, shellReady=false).
                    WindowsSurfaces.running = true;
                },
                // 2. Starting state: all 7 hardware keys released, services still deferred until shellReady.
                () => {
                    check(WindowsSurfaces.status === "waiting", "starting shell status is waiting");
                    checkListEqual(activeMediaChords(), nonHardware,
                        "starting shell releases all 7 hardware keys");
                    check(Probe.nativeAudioCreated === 0 && Probe.nativeMediaCreated === 0,
                        "starting shell defers service observation until shellReady");
                    WindowsSurfaces.shellReady = true;
                    WindowsSurfaces.panelsReady = true;
                },
                // 3. Ready shell with unready audio + unready media: real Audio & Players instantiated,
                //    shortcuts registered (including mediaStop), all 7 hardware keys still released.
                () => {
                    check(WindowsSurfaces.status === "active", "shell policy active");
                    check(Probe.nativeAudioCreated === 1 && Probe.nativeMediaCreated === 1,
                        "WindowsSurfaces activated real Audio and Players services");
                    for (const shortcut of ["volumeUp", "volumeDown", "volumeMute",
                        "mediaToggle", "mediaPrev", "mediaNext", "mediaStop"]) {
                        check(Probe.shortcuts.indexOf(shortcut) >= 0,
                            "real service registered shortcut " + shortcut);
                    }
                    checkListEqual(activeMediaChords(), nonHardware,
                        "unready backends release all 7 hardware keys");
                    baselineSetCalls = Native.Hotkeys.setCalls;
                    // Bring audio backend online with a ready controllable speaker.
                    Probe.audioBackend.nodes.values = [Probe.speaker];
                    Probe.audioBackend.defaultAudioSink = Probe.speaker;
                    Probe.audioBackend.ready = true;
                },
                // 4. Audio ready: volumeUp/Down/Mute reclaimed; media keys still released.
                () => {
                    checkListEqual(activeMediaChords(),
                        nonHardware.concat(["XF86AudioLowerVolume", "XF86AudioMute", "XF86AudioRaiseVolume"]).sort(),
                        "ready audio reclaims volume hardware keys");
                    baselineSetCalls = Native.Hotkeys.setCalls;
                    // 15 volume ticks and mute toggles must NOT re-register policy binds!
                    for (let i = 0; i < 15; ++i) {
                        Probe.speaker.audio.volume = 0.2 + (i % 10) * 0.05;
                        Probe.speaker.audio.muted = (i % 2) === 0;
                    }
                },
                // 5. Verify zero extra setPolicyBinds during volume ticks, then test NaN volume.
                () => {
                    check(Native.Hotkeys.setCalls === baselineSetCalls,
                        "volume ticks and mute toggles trigger zero setPolicyBinds calls");
                    Probe.speaker.audio.volume = NaN;
                },
                // 6. NaN volume releases volumeUp/Down while keeping volumeMute.
                () => {
                    checkListEqual(activeMediaChords(),
                        nonHardware.concat(["XF86AudioMute"]).sort(),
                        "NaN volume releases volume step keys while keeping mute");
                    Probe.speaker.audio.volume = 0.5;
                },
                // 7. Repaired volume reclaims volumeUp/Down; test zero audioIncrement.
                () => {
                    checkListEqual(activeMediaChords(),
                        nonHardware.concat(["XF86AudioLowerVolume", "XF86AudioMute", "XF86AudioRaiseVolume"]).sort(),
                        "finite volume reclaims volume step keys");
                    GlobalConfig.services.audioIncrement = 0;
                },
                // 8. Zero audioIncrement releases volumeUp/Down while keeping mute; restore & test controlAvailable=false.
                () => {
                    checkListEqual(activeMediaChords(),
                        nonHardware.concat(["XF86AudioMute"]).sort(),
                        "zero audioIncrement releases volume step keys while keeping mute");
                    GlobalConfig.services.audioIncrement = 0.05;
                    Probe.speaker.audio.controlAvailable = false;
                },
                // 9. controlAvailable=false releases all 3 volume keys; restore and bring media online with no sessions.
                () => {
                    checkListEqual(activeMediaChords(), nonHardware,
                        "controlAvailable=false releases all 3 volume keys");
                    Probe.speaker.audio.controlAvailable = true;
                    Probe.mediaBackend.players.values = [];
                    Probe.mediaBackend.ready = true;
                },
                // 10. Media healthy no-sessions keeps all 4 media keys released; add partial-capability player.
                () => {
                    checkListEqual(activeMediaChords(),
                        nonHardware.concat(["XF86AudioLowerVolume", "XF86AudioMute", "XF86AudioRaiseVolume"]).sort(),
                        "no-sessions keeps all 4 media keys released");
                    Probe.player.canControl = true;
                    Probe.player.canTogglePlaying = true;
                    Probe.player.canGoNext = false;
                    Probe.player.canGoPrevious = false;
                    Probe.mediaBackend.players.values = [Probe.player];
                },
                // 11. Partial player reclaims ONLY XF86AudioPlay; position/metadata ticks emit zero policy updates.
                () => {
                    checkListEqual(activeMediaChords(),
                        nonHardware.concat([
                            "XF86AudioLowerVolume", "XF86AudioMute",
                            "XF86AudioPlay", "XF86AudioRaiseVolume"
                        ]).sort(),
                        "partial player reclaims only XF86AudioPlay");
                    baselineSetCalls = Native.Hotkeys.setCalls;
                    for (let i = 0; i < 15; ++i) {
                        Probe.player.position = 10 + i;
                        Probe.player.trackTitle = "Song " + i;
                        Probe.player.isPlaying = (i % 2) === 0;
                    }
                },
                // 12. Zero policy updates on player ticks; flip next/prev on and verify Stop stays released.
                () => {
                    check(Native.Hotkeys.setCalls === baselineSetCalls,
                        "player position and metadata ticks trigger zero setPolicyBinds calls");
                    Probe.player.canGoNext = true;
                    Probe.player.canGoPrevious = true;
                },
                // 13. Next/prev reclaimed while XF86AudioStop stays released; remove sessions.
                () => {
                    checkListEqual(activeMediaChords(),
                        nonHardware.concat([
                            "XF86AudioLowerVolume", "XF86AudioMute",
                            "XF86AudioNext", "XF86AudioPlay",
                            "XF86AudioPrev", "XF86AudioRaiseVolume"
                        ]).sort(),
                        "capable player reclaims play/next/prev while XF86AudioStop stays released");
                    Probe.mediaBackend.players.values = [];
                },
                // 14. Removing sessions releases all media keys again; simulate reload with explicit user overrides.
                () => {
                    checkListEqual(activeMediaChords(),
                        nonHardware.concat(["XF86AudioLowerVolume", "XF86AudioMute", "XF86AudioRaiseVolume"]).sort(),
                        "session removal releases all media hardware keys");
                    const reloaded = Native.Hotkeys.loadedBinds()
                        .map(bind => bind.keys === "XF86AudioPlay"
                            ? {keys: "XF86AudioPlay", action: "exec", command: "user-play.exe"}
                            : bind)
                        .concat([{keys: "XF86AudioStop", action: "exec", command: "user-stop.exe"}]);
                    Native.Hotkeys.simulateReload(reloaded);
                },
                // 15. Reload preserves explicit user overrides on XF86AudioPlay & XF86AudioStop while still releasing shipped defaults.
                () => {
                    checkListEqual(activeMediaChords(),
                        nonHardware.concat([
                            "XF86AudioLowerVolume", "XF86AudioMute",
                            "XF86AudioPlay", "XF86AudioRaiseVolume", "XF86AudioStop"
                        ]).sort(),
                        "reload preserves explicit user overrides on XF86AudioPlay and XF86AudioStop");
                    check(Native.Hotkeys.policyRelease.some(spec => spec.keys === "XF86AudioStop"
                        && spec.identity === "global:caelestia:mediaStop@XF86AudioStop"),
                        "shipped XF86AudioStop default is still released by identity");
                    check(!Native.Hotkeys.policyRelease.some(spec => spec.keys === "XF86AudioPlay"),
                        "overridden XF86AudioPlay has no release selector");
                    WindowsSurfaces.stop();
                },
                // 16. Teardown clears overlay cleanly once.
                () => {
                    check(WindowsSurfaces.status === "stopped" && WindowsSurfaces.applied === false,
                        "teardown stops policy");
                    check(Native.Hotkeys.clearCalls === 1, "clearPolicyBinds called once");
                    WindowsSurfaces.stop();
                    check(Native.Hotkeys.clearCalls === 1, "second stop is a no-op");
                }
            ];
            return;
        }

        throw new Error("Unknown CAELESTIA_TEST_CASE: " + caseName);
    }

    readonly property Timer driver: Timer {
        property int pendingTicks: 0

        interval: 20
        repeat: true
        running: false
        onTriggered: {
            try {
                // Applying changed binds schedules a second update via bindsChanged.
                // Drain it before sampling counts, but fail if policy keeps looping.
                if (WindowsSurfaces.pending) {
                    if (++pendingTicks > 10)
                        throw new Error("policy still pending before step " + (test.stepIndex + 1)
                            + " in " + test.caseName + ", setCalls=" + Native.Hotkeys.setCalls);
                    return;
                }
                pendingTicks = 0;
                if (test.stepIndex >= test.steps.length) {
                    stop();
                    console.log("CAELESTIA_MEDIA_KEYS_WIRING_PASS " + JSON.stringify({
                        caseName: test.caseName,
                        assertions: test.assertions,
                        setCalls: Native.Hotkeys.setCalls ?? 0,
                        clearCalls: Native.Hotkeys.clearCalls ?? 0
                    }));
                    Qt.quit();
                    return;
                }
                const fn = test.steps[test.stepIndex++];
                fn();
            } catch (error) {
                stop();
                console.error("CAELESTIA_MEDIA_KEYS_WIRING_FAIL " + error.message);
                Qt.exit(1);
            }
        }
    }

    Component.onCompleted: {
        try {
            enqueueSteps();
            driver.start();
        } catch (error) {
            console.error("CAELESTIA_MEDIA_KEYS_WIRING_FAIL " + error.message);
            Qt.exit(1);
        }
    }
}
