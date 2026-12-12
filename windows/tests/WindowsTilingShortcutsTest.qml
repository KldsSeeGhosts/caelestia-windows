pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Caelestia.Config
import Quickshell.Windows as Native
import qs.services

// Staged Qt offscreen wiring test for the tiling shortcut preset activation.
// Stages the real WindowsSurfaces + SurfacePolicyController + preset JS +
// preview facade against a fake implementing the new native contract
// (supportsTilingShortcutPreset, exact tiling overlay pairs, collision
// skipping, loadedBinds excluding the overlay, binds including it). The
// preview facade itself must never call the overlay; WindowsSurfaces is the
// only writer.
QtObject {
    id: test

    readonly property string caseName: Quickshell.env("CAELESTIA_TEST_CASE")
    property int assertions: 0
    property int stepIndex: 0
    property var steps: []

    function check(condition, message): void {
        assertions++;
        if (!condition)
            throw new Error("[" + caseName + "] " + message);
    }

    function entryStatus(keys): string {
        const wanted = keys.toLowerCase();
        for (const entry of WindowsTilingShortcuts.entries) {
            if (String(entry.keys).toLowerCase() === wanted)
                return entry.status;
        }
        return "";
    }

    // Routed rows only: describeBinds(true) also lists policy rows the
    // backend cannot route (mechanism "unavailable" or "none"), which must
    // never count as active.
    function tilingActiveCount(): int {
        return Native.Hotkeys.binds.filter(bind => bind.surface === "tiling" && bind.policy === true
            && (bind.mechanism === "hook" || bind.mechanism === "hotkey")).length;
    }

    function tilingListedCount(): int {
        return Native.Hotkeys.binds.filter(bind => bind.surface === "tiling").length;
    }

    function tilingPolicyCount(): int {
        return Native.Hotkeys.policyBinds.filter(bind => bind.surface === "tiling").length;
    }

    function combinedAttempts(): int {
        return Native.Hotkeys.calls.filter(call => call.op === "set"
            && call.binds.some(bind => bind.surface === "tiling")).length;
    }

    function armShell(): void {
        WindowsSurfaces.running = true;
        WindowsSurfaces.shellReady = true;
        WindowsSurfaces.panelsReady = true;
        WindowsSurfaces.tilingStatus = "tiling";
        WindowsSurfaces.tilingLayout = "scrolling";
    }

    function checkStopped(): void {
        WindowsTilingShortcuts.stop();
        check(WindowsTilingShortcuts.status === "stopped", "teardown stops the preset facade");
        check(WindowsTilingShortcuts.entries.length === 0, "teardown drops the resolution");
        WindowsSurfaces.stop();
        check(WindowsSurfaces.status === "stopped", "teardown stops the surface controller");
        check(Native.Hotkeys.clearCalls >= 1, "teardown clears the overlay");
        check(tilingActiveCount() === 0, "teardown removes every tiling overlay bind");
        WindowsTilingShortcuts.stop();
    }

    function enqueueSteps(): void {
        if (caseName === "preview-and-activate") {
            steps = [
                () => { const warm = WindowsTilingShortcuts.status; armShell(); },
                () => {},
                () => {
                    check(WindowsTilingShortcuts.supported === true, "loadedBinds support detected");
                    check(WindowsTilingShortcuts.tilingSupported === true, "tiling preset support detected");
                    check(WindowsTilingShortcuts.activationEnabled === false, "preset starts opted out");
                    check(WindowsTilingShortcuts.entries.length === 10, "ten preset rows resolve");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "free"),
                        "preview before opt-in grabs nothing and every chord reads free");
                    check(tilingPolicyCount() === 0 && tilingActiveCount() === 0,
                        "no tiling bind is applied before opt-in");
                    check(WindowsTilingShortcuts.summaryText.indexOf("preset is off") >= 0,
                        "summary explains the off state");
                },
                () => {
                    WindowsSurfaces.setTilingActivate(true);
                    check(GlobalConfig.windows.tilingShortcuts.activate === true,
                        "activation persists windows.tilingShortcuts.activate");
                    check(GlobalConfig.windows.tilingShortcuts.enabled === undefined,
                        "legacy preview choice is dropped on activation write");
                },
                () => {},
                () => {
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "every free chord reads Active once the backend reports it");
                    check(tilingPolicyCount() === 10, "overlay carries all ten tiling binds");
                    check(tilingActiveCount() === 10, "actual binds carry all ten tiling binds");
                    check(Native.Hotkeys.policyBinds.some(bind => bind.keys === "Super+BracketLeft"
                        && bind.action === "dispatch" && bind.dispatch === "movefocus l"
                        && bind.surface === "tiling"), "overlay entries keep the exact contract shape");
                    check(Native.Hotkeys.policyBinds.some(bind => bind.surface === "start"),
                        "surface binds share the same single overlay call");
                    check(WindowsTilingShortcuts.summaryText.indexOf("preset is off") < 0,
                        "off explanation clears once active");
                },
                () => { WindowsSurfaces.tilingLayout = "dwindle"; },
                () => {},
                () => {
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "free"),
                        "leaving Scrolling unapplies every preset chord");
                    check(tilingActiveCount() === 0, "no tiling bind survives outside Scrolling");
                    check(WindowsTilingShortcuts.summaryText.indexOf("not Scrolling") >= 0,
                        "summary names the layout blocker");
                },
                () => { WindowsSurfaces.tilingLayout = "scrolling"; },
                () => {},
                () => {
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "returning to Scrolling reactivates the preset");
                },
                () => { WindowsSurfaces.setTilingActivate(false); },
                () => {},
                () => {
                    check(tilingActiveCount() === 0, "turning the preset off unapplies every chord");
                    check(WindowsTilingShortcuts.activationEnabled === false, "opt-out reads back");
                },
                () => {
                    WindowsSurfaces.setTilingActivate(true);
                    const pasted = Native.Hotkeys.loadedBinds().concat([
                        {keys: "win+bracketleft", action: "dispatch", dispatch: "movefocus  l"}
                    ]);
                    Native.Hotkeys.simulateReload(pasted);
                },
                () => {},
                () => {},
                () => {
                    check(entryStatus("Super+BracketLeft") === "preset",
                        "hand-written preset entry in keybinds.json keeps ownership after reload");
                    check(entryStatus("Super+BracketRight") === "active",
                        "remaining free chords reactivate after reload");
                    check(tilingActiveCount() === 9, "overlay reapplies only the nine free chords after reload");
                },
                () => checkStopped()
            ];
            return;
        }

        if (caseName === "restart-activation") {
            steps = [
                () => { const warm = WindowsTilingShortcuts.status; armShell(); },
                () => {},
                () => {},
                () => {
                    check(WindowsTilingShortcuts.activationEnabled === true,
                        "saved activation is read on restart without opening settings");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "preset applies on restart from the saved choice alone");
                    check(tilingActiveCount() === 10, "all ten chords active after restart");
                },
                () => checkStopped()
            ];
            return;
        }

        if (caseName === "legacy-choice-no-activate") {
            steps = [
                () => { const warm = WindowsTilingShortcuts.status; armShell(); },
                () => {},
                () => {
                    check(GlobalConfig.windows.tilingShortcuts.enabled === true,
                        "legacy preview choice is staged");
                    check(WindowsTilingShortcuts.activationEnabled === false,
                        "legacy preview choice never activates");
                    check(tilingActiveCount() === 0, "nothing applies from the legacy choice");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "free"),
                        "rows stay free under the legacy choice");
                },
                () => {
                    WindowsSurfaces.setTilingActivate(true);
                    check(GlobalConfig.windows.tilingShortcuts.enabled === undefined,
                        "activation write drops the legacy key");
                    check(GlobalConfig.windows.tilingShortcuts.activate === true,
                        "fresh activation key persisted");
                },
                () => {},
                () => {
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "explicit activation applies after the legacy choice");
                },
                () => checkStopped()
            ];
            return;
        }

        if (caseName === "user-conflict") {
            steps = [
                () => { const warm = WindowsTilingShortcuts.status; armShell(); },
                () => { WindowsSurfaces.setTilingActivate(true); },
                () => {},
                () => {
                    check(entryStatus("Super+BracketRight") === "yours", "user exec owns its chord");
                    check(entryStatus("Super+Backslash") === "shipped", "inherited default owns its chord");
                    check(entryStatus("Super+BracketLeft") === "active", "free chords still activate");
                    check(tilingActiveCount() === 8, "taken chords are skipped by the overlay");
                    check(WindowsTilingShortcuts.summaryText.indexOf("stay exactly as they are") >= 0,
                        "summary explains the skipped chords");
                },
                () => checkStopped()
            ];
            return;
        }

        if (caseName === "refusal-fallback") {
            steps = [
                () => { const warm = WindowsTilingShortcuts.status; armShell(); },
                () => { WindowsSurfaces.setTilingActivate(true); },
                () => {},
                () => {
                    check(WindowsSurfaces.tilingRefused === true, "controller records the tiling refusal");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "withheld"),
                        "free chords read Not applied after refusal");
                    check(tilingActiveCount() === 0, "no tiling bind is active after refusal");
                    check(tilingPolicyCount() === 0, "fallback overlay is surface-only");
                    check(Native.Hotkeys.policyBinds.some(bind => bind.surface === "start"),
                        "surface policy survives the tiling refusal");
                    check(WindowsTilingShortcuts.summaryText.indexOf("backend refused the tiling shortcut binds") >= 0,
                        "summary explains the refusal");
                },
                () => {
                    testRefusalAttempts = combinedAttempts();
                    testRefusalSets = Native.Hotkeys.setCalls;
                    WindowsSurfaces.update();
                },
                () => {},
                () => {
                    check(combinedAttempts() === testRefusalAttempts,
                        "steady state does not retry the refused combined overlay");
                    check(Native.Hotkeys.setCalls <= testRefusalSets + 1,
                        "steady state reapply is bounded to the surface-only call");
                },
                () => checkStopped()
            ];
            return;
        }

        if (caseName === "hook-unavailable") {
            steps = [
                () => { const warm = WindowsTilingShortcuts.status; armShell(); },
                () => { WindowsSurfaces.setTilingActivate(true); },
                () => {},
                () => {
                    check(WindowsTilingShortcuts.status === "unavailable",
                        "facade unavailable when loadedBinds throws");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "unknown"),
                        "ownership unchecked while the hook cannot report binds");
                    check(WindowsSurfaces.status === "unavailable",
                        "controller claims nothing while binds are unreadable");
                    check(tilingActiveCount() === 0, "nothing applies while binds are unreadable");
                    check(WindowsTilingShortcuts.summaryText.indexOf("could not read the active keybinds") >= 0,
                        "summary explains the unavailable hook");
                },
                () => {
                    WindowsTilingShortcuts.stop();
                    check(WindowsTilingShortcuts.status === "stopped", "teardown stops the preset facade");
                    WindowsSurfaces.stop();
                    check(WindowsSurfaces.status === "stopped", "teardown stops the surface controller");
                }
            ];
            return;
        }

        if (caseName === "hook-inactive-then-recover") {
            steps = [
                () => { const warm = WindowsTilingShortcuts.status; armShell(); },
                () => { WindowsSurfaces.setTilingActivate(true); },
                () => {},
                () => {
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "preset active while the hook routes its rows");
                    check(tilingActiveCount() === 10, "ten routed tiling binds with a live hook");
                },
                () => { Native.Hotkeys.hookActive = false; },
                () => {},
                () => {
                    check(tilingListedCount() === 10,
                        "backend still lists the ten policy rows while the hook is down");
                    check(Native.Hotkeys.binds.filter(bind => bind.surface === "tiling")
                        .every(bind => bind.policy === true && bind.submap === ""
                            && bind.mechanism === "unavailable"),
                        "rows report unavailable, never a routing mechanism, while the hook is down");
                    check(tilingActiveCount() === 0, "no tiling bind routes while the hook is down");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "withheld"),
                        "unrouted rows read Not applied, never Active");
                    check(WindowsSurfaces.status === "active",
                        "loaded binds stay readable while the hook is down");
                },
                () => { Native.Hotkeys.hookActive = true; },
                () => {},
                () => {
                    check(tilingActiveCount() === 10, "rows route again once the hook returns");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "preset reads Active again after hook recovery");
                },
                () => { WindowsSurfaces.setTilingActivate(false); },
                () => {},
                () => {
                    check(tilingListedCount() === 0, "disable removes the listed rows entirely");
                },
                () => checkStopped()
            ];
            return;
        }

        if (caseName === "read-failure-releases-and-recovers") {
            steps = [
                () => { const warm = WindowsTilingShortcuts.status; armShell(); },
                () => { WindowsSurfaces.setTilingActivate(true); },
                () => {},
                () => {
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "preset active before the read failure");
                    check(tilingActiveCount() === 10, "ten routed tiling binds before the failure");
                    testClearBaseline = Native.Hotkeys.clearCalls;
                    testSetBaseline = Native.Hotkeys.setCalls;
                },
                () => {
                    Native.Hotkeys.loadedThrows = true;
                    WindowsSurfaces.setTilingActivate(false);
                    WindowsSurfaces.update();
                },
                () => {},
                () => {
                    check(WindowsSurfaces.status === "unavailable",
                        "controller reports unavailable when the read fails on disable");
                    check(tilingListedCount() === 0,
                        "owned tiling routes are released, not left listed, after the failed read");
                    check(tilingPolicyCount() === 0, "overlay carries no tiling bind after release");
                    check(Native.Hotkeys.clearCalls === testClearBaseline + 1,
                        "owned overlay cleared exactly once on the failed read");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "unknown"),
                        "ownership unchecked while binds are unreadable");
                },
                () => {
                    WindowsSurfaces.update();
                },
                () => {},
                () => {
                    check(Native.Hotkeys.clearCalls === testClearBaseline + 1,
                        "a steady unreadable state makes no repeated clear");
                    check(Native.Hotkeys.setCalls === testSetBaseline,
                        "a steady unreadable state makes no blind reapply");
                },
                () => {
                    Native.Hotkeys.loadedThrows = false;
                    WindowsSurfaces.setTilingActivate(true);
                    WindowsSurfaces.update();
                },
                () => {},
                () => {
                    check(WindowsSurfaces.status === "active", "controller recovers when reads return");
                    check(tilingActiveCount() === 10, "tiling routes restore after recovery");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "preset reads Active again after recovery");
                    testClearBaseline = Native.Hotkeys.clearCalls;
                },
                () => {
                    Native.Hotkeys.loadedMalformed = true;
                    WindowsSurfaces.update();
                },
                () => {},
                () => {
                    check(WindowsSurfaces.status === "unavailable",
                        "controller reports unavailable on a malformed list");
                    check(tilingListedCount() === 0,
                        "owned tiling routes are released on a malformed list");
                    check(Native.Hotkeys.clearCalls === testClearBaseline + 1,
                        "malformed release clears exactly once");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "unknown"),
                        "ownership unchecked on a malformed list");
                },
                () => {
                    Native.Hotkeys.loadedMalformed = false;
                    WindowsSurfaces.update();
                },
                () => {},
                () => {
                    check(tilingActiveCount() === 10, "tiling routes restore after malformed recovery");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "preset reads Active again after malformed recovery");
                },
                () => checkStopped()
            ];
            return;
        }

        if (caseName === "mixed-malformed-loaded-binds") {
            steps = [
                () => { const warm = WindowsTilingShortcuts.status; armShell(); },
                () => { WindowsSurfaces.setTilingActivate(true); },
                () => {},
                () => {
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "preset active with well-formed loaded binds before the mixed list");
                    check(tilingActiveCount() === 10, "ten routed tiling binds before the mixed list");
                    testClearBaseline = Native.Hotkeys.clearCalls;
                    testSetBaseline = Native.Hotkeys.setCalls;
                },
                () => {
                    Native.Hotkeys.loadedMixedMalformed = true;
                    WindowsSurfaces.update();
                },
                () => {},
                () => {
                    check(WindowsSurfaces.status === "unavailable",
                        "controller reports unavailable on a mixed valid and malformed list");
                    check(WindowsTilingShortcuts.status === "unavailable",
                        "preview reports unavailable on a mixed valid and malformed list");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "unknown"),
                        "unknown ownership never reads free, withheld or active on a mixed list");
                    check(WindowsTilingShortcuts.summaryText.indexOf("could not read the active keybinds") >= 0,
                        "summary explains the unreadable mixed list");
                    check(tilingListedCount() === 0,
                        "owned tiling routes are released on a mixed list");
                    check(Native.Hotkeys.clearCalls === testClearBaseline + 1,
                        "mixed-list release clears exactly once");
                    check(Native.Hotkeys.setCalls === testSetBaseline,
                        "no blind reapply over a mixed list");
                },
                () => {
                    Native.Hotkeys.loadedMixedMalformed = false;
                    WindowsSurfaces.update();
                },
                () => {},
                () => {
                    check(tilingActiveCount() === 10, "tiling routes restore after the mixed list clears");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "active"),
                        "preset reads Active again after recovery from the mixed list");
                },
                () => checkStopped()
            ];
            return;
        }

        if (caseName === "unsupported-legacy-backend") {
            steps = [
                () => { const warm = WindowsTilingShortcuts.status; armShell(); },
                () => {},
                () => {
                    check(WindowsSurfaces.supported === false, "legacy backend reports unsupported surfaces");
                    check(WindowsTilingShortcuts.supported === false, "legacy backend reports unsupported preview");
                    check(WindowsTilingShortcuts.tilingSupported === false, "legacy backend cannot apply tiling binds");
                    check(WindowsTilingShortcuts.status === "unavailable", "facade unavailable without loadedBinds");
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "unknown"),
                        "ownership is unchecked on a legacy backend");
                },
                () => {
                    WindowsSurfaces.setTilingActivate(true);
                    check(GlobalConfig.windows.tilingShortcuts.activate === true,
                        "activation choice still persists on a legacy backend");
                },
                () => {},
                () => {
                    check(WindowsTilingShortcuts.entries.every(entry => entry.status === "unknown"),
                        "saved activation applies nothing on a legacy backend");
                    WindowsTilingShortcuts.stop();
                    check(WindowsTilingShortcuts.status === "stopped", "teardown stops the preset facade");
                    WindowsTilingShortcuts.stop();
                    check(WindowsTilingShortcuts.status === "stopped", "second stop is a no-op");
                }
            ];
            return;
        }

        throw new Error("Unknown CAELESTIA_TEST_CASE: " + caseName);
    }

    property int testRefusalAttempts: 0
    property int testRefusalSets: 0
    property int testClearBaseline: 0
    property int testSetBaseline: 0

    readonly property Timer driver: Timer {
        interval: 20
        repeat: true
        running: false
        onTriggered: {
            try {
                if (test.stepIndex >= test.steps.length) {
                    stop();
                    console.log("CAELESTIA_TILING_PRESET_PASS " + JSON.stringify({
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
                console.error("CAELESTIA_TILING_PRESET_FAIL " + error.message);
                Qt.exit(1);
            }
        }
    }

    Component.onCompleted: {
        try {
            enqueueSteps();
            driver.start();
        } catch (error) {
            console.error("CAELESTIA_TILING_PRESET_FAIL " + error.message);
            Qt.exit(1);
        }
    }
}
