// Runtime and Settings wiring of the native surface policy (issue #199).
// Run: node --test windows/tests/SurfacePolicyController.test.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const repo = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(repo, file), "utf8").replace(/\r\n/g, "\n");
const plain = value => JSON.parse(JSON.stringify(value));

function library(file) {
    return read(file).replace(/^\.pragma library\s*/m, "").replace(/^\.import .*$/gm, "");
}

const P = vm.runInNewContext(library("windows/services/keybinds/SurfacePolicy.js")
    + "\n;({SURFACES, MEDIA_KEYS, ELEVATED_NOTE, normalizeChord, reservedReason, describeBind, isGlobalSubmap, resolve, applyToBinds})");
const T = vm.runInNewContext(library("windows/services/keybinds/TilingShortcutPreset.js")
    + "\n;({PRESET_ENTRIES, overlayBind, resolvePreset})", {Policy: P});
const C = vm.runInNewContext(library("windows/services/keybinds/SurfacePolicyController.js")
    + "\n;({supported, tilingSupported, readiness, lockPolicyBinds, create, tryLoadedBinds})", {Policy: P, Preset: T});

const shipped = JSON.parse(read("defaults/windows/keybinds.json")).binds;
const facade = read("windows/services/keybinds/WindowsSurfaces.qml");
const controllerSource = read("windows/services/keybinds/SurfacePolicyController.js");
const page = read("windows/shell/adapters/modules/nexus/pages/WindowManagementPage.qml");
const shell = read("windows/shell/shell.qml");
const shortcuts = read("windows/shell/adapters/daemons/Shortcuts.qml");
const sources = JSON.parse(read("windows/shell/sources.json"));

// Hotkeys.loadedBinds() as the backend describes the shipped table: globals
// carry "appid:name", inherited defaults carry the default identity
// (deduplicated with "@keys"), and policy overlay entries are excluded.
function backendIdentity(bind) {
    if (bind.action === "global") {
        const [appid, name] = bind.name.split(":");
        return `global:${appid}:${name}`;
    }
    if (bind.action === "exec")
        return `exec:${bind.command}`;
    return bind.action;
}
function loadedFrom(table) {
    const ids = table.map(backendIdentity);
    return table.map((bind, i) => {
        const copy = Object.assign({}, bind);
        const id = ids[i];
        copy.identity = ids.filter(other => other === id).length > 1 ? `${id}@${bind.keys}` : id;
        return copy;
    });
}

// Fake backend mirroring describeBinds(true) at the pinned backend: loaded
// binds exclude the policy overlay, binds includes it, and every row carries
// submap plus a mechanism. Policy rows carry policy:true. A policy row is
// routed ("hook", or "unavailable" while the hook is down) only in the global
// submap and only when no explicit loaded bind claims the chord; otherwise
// it is present but inactive ("none"). A missing hook never makes
// loadedBinds throw; only the explicit loadedThrows switch does.
function fakeHotkeys(options = {}) {
    const calls = [];
    let loaded = options.loaded ?? loadedFrom(shipped);
    const state = {
        loadedThrows: options.loadedThrows === true,
        loadedMalformed: options.loadedMalformed === true,
        hookActive: options.hookActive !== false
    };
    const hotkeys = {
        calls,
        supportsTilingShortcutPreset: options.tilingSupported !== false,
        policyBinds: [],
        policyRelease: [],
        binds: [],
        setLoaded(value) { loaded = value; recompute(); },
        setLoadedThrows(value) { state.loadedThrows = value === true; },
        setLoadedMalformed(value) { state.loadedMalformed = value === true; },
        setHookActive(value) { state.hookActive = value === true; recompute(); },
        loadedBinds() {
            if (state.loadedThrows)
                throw new Error("keyboard hook unavailable");
            if (state.loadedMalformed)
                return {not: "a bind list"};
            return loaded.map(bind => describe(bind, false));
        },
        clearPolicyBinds() {
            calls.push({op: "clear"});
            hotkeys.policyBinds = [];
            hotkeys.policyRelease = [];
            recompute();
        },
        setPolicyBinds(binds, release) {
            calls.push({op: "set", binds: plain(binds), release: plain(release)});
            if (options.refuse)
                return false;
            if (options.refuseTiling && binds.some(bind => bind.surface === "tiling"))
                return false;
            hotkeys.policyBinds = plain(binds);
            hotkeys.policyRelease = plain(release);
            recompute();
            return true;
        }
    };
    function globalSubmap(bind) {
        return bind.submap === undefined || bind.submap === "" || bind.submap === "reset";
    }
    function describe(bind, isPolicy) {
        const copy = Object.assign({}, bind);
        copy.submap = copy.submap === "reset" ? "" : (copy.submap ?? "");
        if (isPolicy)
            copy.policy = true;
        else
            delete copy.policy;
        let routed = globalSubmap(copy) && copy.action !== "native";
        if (routed && isPolicy) {
            routed = !loaded.some(other => !(typeof other.identity === "string" && other.identity !== "")
                && globalSubmap(other) && P.normalizeChord(other.keys) === P.normalizeChord(copy.keys));
        }
        if (routed && !isPolicy) {
            const chord = P.normalizeChord(copy.keys);
            const released = hotkeys.policyRelease.some(spec => P.normalizeChord(spec.keys) === chord
                && (spec.identity === "" || spec.identity === undefined || spec.identity === copy.identity));
            const replaced = typeof copy.identity === "string" && copy.identity !== ""
                && hotkeys.policyBinds.some(bind => P.normalizeChord(bind.keys) === chord);
            routed = !released && !replaced;
        }
        copy.mechanism = !routed ? "none" : (state.hookActive ? "hook" : "unavailable");
        return copy;
    }
    function recompute() {
        hotkeys.binds = loaded.map(bind => describe(bind, false))
            .concat(hotkeys.policyBinds.map(bind => describe(bind, true)));
    }
    recompute();
    if (options.legacy) {
        delete hotkeys.setPolicyBinds;
        delete hotkeys.clearPolicyBinds;
    }
    return hotkeys;
}

function tilingRows(hotkeys) {
    return hotkeys.binds.filter(bind => bind.surface === "tiling");
}
function routedTilingRows(hotkeys) {
    return tilingRows(hotkeys).filter(bind => bind.policy === true
        && (bind.mechanism === "hook" || bind.mechanism === "hotkey"));
}
function clearCalls(hotkeys) {
    return hotkeys.calls.filter(call => call.op === "clear").length;
}

const TILING_ON = {tilingActivation: true, tilingEffective: true};

const READY = {running: true, shellReady: true, panelsReady: true, fileManagerReadiness: "ready"};
const ALL_WINDOWS = {start: "windows", search: "windows", notifications: "windows",
    quickSettings: "windows", widgets: "windows", fileManager: "windows", powerMenu: "windows"};
const lastSet = hotkeys => hotkeys.calls.filter(call => call.op === "set").at(-1);
const chords = call => call.binds.map(bind => bind.keys).sort();

test("readiness maps the shell state onto SurfacePolicy readiness keys", () => {
    assert.deepEqual(plain(C.readiness({running: false})), {shell: "stopped"});
    assert.deepEqual(plain(C.readiness({running: true, shellReady: false})), {shell: "starting"});
    assert.deepEqual(plain(C.readiness(READY)),
        {shell: "running", launcher: "ready", sidebar: "ready", utilities: "ready", session: "ready", fileManager: "ready"});
    assert.equal(C.readiness({running: true, shellReady: true, panelsReady: false}).launcher, "starting");
    assert.equal(C.readiness({running: true, shellReady: true, panelsReady: true}).fileManager, "starting");
});

test("the facade gates Win+E only on Arke readiness", () => {
    assert.ok(!facade.includes("Native.Supervisor"),
        "WindowsSurfaces does not make Win+E depend on taskbar takeover");
    assert.ok(facade.includes("if (!FileManager.arkeReady)"),
        "Win+E readiness still requires the preferred Arke executable");
});

test("a ready shell applies the default policy with backend release identities", () => {
    const hotkeys = fakeHotkeys();
    const controller = C.create(hotkeys);
    const result = controller.update(Object.assign({policy: {}}, READY));
    const call = lastSet(hotkeys);
    assert.deepEqual(chords(call), ["Ctrl+Escape", "Super", "Super+N"]);
    const superBind = call.binds.find(bind => bind.keys === "Super");
    assert.equal(superBind.onRelease, true);
    assert.equal(superBind.name, "caelestia:launcher");
    assert.equal(superBind.surface, "start");
    // The inherited Super tap launcher is released by the exact backend identity.
    assert.deepEqual(call.release.find(item => item.keys === "Super"),
        {keys: "Super", identity: "global:caelestia:launcher@Super", surface: "start"});
    assert.deepEqual(call.release.find(item => item.keys === "Super+N"),
        {keys: "Super+N", identity: "global:caelestia:sidebar", surface: "notifications"});
    assert.equal(controller.status, "active");
    assert.equal(controller.applied, true);
    assert.deepEqual(plain(result.surfaces.map(entry => entry.id)), plain(P.SURFACES.map(entry => entry.id)));
});

test("the Caelestia lock chord is absent while the feature is off and injected while available", () => {
    assert.equal(shipped.some(bind => bind.action === "global" && bind.name === "caelestia:lock"), false,
        "the shipped keybind table has no lock shortcut while the opt-in feature is off");

    const hotkeys = fakeHotkeys();
    const controller = C.create(hotkeys);
    controller.update(Object.assign({policy: {}, lockActivation: false}, READY));
    assert.equal(lastSet(hotkeys).binds.some(bind => bind.name === "caelestia:lock"), false,
        "feature off adds no global lock shortcut");

    controller.update(Object.assign({policy: {}, lockActivation: true}, READY));
    const lock = lastSet(hotkeys).binds.find(bind => bind.name === "caelestia:lock");
    assert.ok(lock, "feature on injects the runtime lock shortcut");
    assert.equal(lock.keys, "Super+Shift+L");
    assert.equal(lock.surface, "lock");
    assert.equal(lock.register, true);
    assert.equal(lock.policy, undefined, "the controller sends policy rows before the backend marks them");

    controller.update(Object.assign({policy: {}, lockActivation: false}, READY));
    assert.equal(lastSet(hotkeys).binds.some(bind => bind.name === "caelestia:lock"), false,
        "turning the feature back off removes the runtime lock shortcut");
});

test("an explicit user lock bind or chord owner suppresses the default runtime lock injection", () => {
    assert.equal(C.lockPolicyBinds([{keys: "Ctrl+Alt+L", action: "global", name: "caelestia:lock"}], true, {shell: "running"}).length, 0);
    assert.equal(C.lockPolicyBinds([{keys: "Super+Shift+L", action: "exec", command: "other.exe"}], true, {shell: "running"}).length, 0);
    assert.equal(C.lockPolicyBinds([], true, {shell: "running"}).length, 1);
    assert.equal(C.lockPolicyBinds([], true, {shell: "stopped"}).length, 0);
    assert.equal(C.lockPolicyBinds([], true, {shell: "starting"}).length, 0);
    assert.equal(C.lockPolicyBinds([], true, undefined).length, 0);
    assert.equal(C.lockPolicyBinds([], false, {shell: "running"}).length, 0);
});

test("Win+E routing joins the overlay only for the ready opt-in and switch-back is idempotent", () => {
    const hotkeys = fakeHotkeys();
    const controller = C.create(hotkeys);

    const active = controller.update(Object.assign({policy: {fileManager: "caelestia"}}, READY));
    let call = lastSet(hotkeys);
    const fileManager = call.binds.find(bind => bind.surface === "fileManager");
    assert.equal(fileManager.keys, "Super+E");
    assert.equal(fileManager.action, "global");
    assert.equal(fileManager.name, "caelestia:fileManager");
    assert.equal(fileManager.onRelease, undefined, "Win+E fires on press like Explorer");
    assert.equal(active.surfaces.find(entry => entry.id === "fileManager").effectiveMode, "caelestia");

    controller.update(Object.assign({policy: {fileManager: "caelestia"}}, READY, {fileManagerReadiness: "arke-unavailable"}));
    assert.equal(lastSet(hotkeys).binds.some(bind => bind.surface === "fileManager"), false,
        "without Arke Win+E stays with Windows");

    controller.update(Object.assign({policy: {}}, READY));
    assert.equal(lastSet(hotkeys).binds.some(bind => bind.surface === "fileManager"), false,
        "default policy removes the managed Win+E route");
    const switchedBack = plain(lastSet(hotkeys));
    controller.update(Object.assign({policy: {}}, READY));
    assert.deepEqual(plain(lastSet(hotkeys)), switchedBack,
        "repeating the same switch-back resolves the same overlay");
});

test("readiness and policy changes re-apply the overlay", () => {
    const hotkeys = fakeHotkeys();
    const controller = C.create(hotkeys);

    controller.update({policy: {}, running: true, shellReady: false});
    let call = lastSet(hotkeys);
    assert.deepEqual(call.binds, [], "a starting shell claims nothing");
    assert.ok(call.release.some(item => item.keys === "Super"), "Start goes native while the launcher is not ready");
    assert.equal(controller.status, "waiting");

    controller.update(Object.assign({policy: {}}, READY));
    assert.deepEqual(chords(lastSet(hotkeys)), ["Ctrl+Escape", "Super", "Super+N"]);

    controller.update(Object.assign({policy: {search: "caelestia", widgets: "off"}}, READY));
    call = lastSet(hotkeys);
    assert.deepEqual(chords(call), ["Ctrl+Escape", "Super", "Super+N", "Super+Q", "Super+S", "Super+W"]);
    assert.equal(call.binds.find(bind => bind.keys === "Super+W").name, "caelestia:surfaceOff");

    controller.update(Object.assign({policy: ALL_WINDOWS}, READY));
    call = lastSet(hotkeys);
    assert.deepEqual(call.binds, []);
    assert.equal(controller.applied, true, "released defaults still count as applied overlay state");
});

test("a Hotkeys reload re-applies the overlay from the new loaded binds", () => {
    const hotkeys = fakeHotkeys();
    const controller = C.create(hotkeys);
    controller.update(Object.assign({policy: {}}, READY));
    const before = hotkeys.calls.length;
    hotkeys.setLoaded(loadedFrom(shipped).concat([{keys: "Super+N", action: "exec", command: "notepad.exe"}]));
    const result = controller.update(Object.assign({policy: {}}, READY));
    assert.equal(hotkeys.calls.length, before + 1);
    assert.deepEqual(chords(lastSet(hotkeys)), ["Ctrl+Escape", "Super"]);
    const notifications = result.surfaces.find(entry => entry.id === "notifications");
    assert.equal(notifications.collisions[0].kind, "user");
    assert.match(notifications.collisions[0].message, /Super\+N runs run notepad\.exe/);
});

test("stop, quit and a stopped shell clear the overlay exactly once", () => {
    const hotkeys = fakeHotkeys();
    const controller = C.create(hotkeys);
    controller.update(Object.assign({policy: {}}, READY));
    controller.stop();
    assert.deepEqual(hotkeys.calls.at(-1), {op: "clear"});
    assert.equal(controller.status, "stopped");
    assert.equal(controller.applied, false);
    const count = hotkeys.calls.length;
    controller.stop();
    assert.equal(hotkeys.calls.length, count, "a second stop has nothing left to clear");

    const other = fakeHotkeys();
    const second = C.create(other);
    second.update(Object.assign({policy: {}}, READY));
    second.update({policy: {}, running: false});
    assert.deepEqual(other.calls.at(-1), {op: "clear"});
    assert.equal(other.calls.filter(call => call.op === "set").length, 1, "a stopped shell sets nothing");
});

test("an older backend without setPolicyBinds degrades to Windows without throwing", () => {
    const hotkeys = fakeHotkeys({legacy: true});
    assert.equal(C.supported(hotkeys), false);
    assert.equal(C.supported(null), false);
    const controller = C.create(hotkeys);
    const result = controller.update(Object.assign({policy: {start: "caelestia"}}, READY));
    assert.equal(controller.status, "unsupported");
    assert.equal(controller.applied, false);
    assert.ok(result.surfaces.every(entry => entry.effectiveMode === "windows"));
    assert.deepEqual(hotkeys.calls, []);
    controller.stop();
    assert.deepEqual(hotkeys.calls, []);
    assert.equal(controller.status, "unsupported");
});

test("a refused overlay is cleared so loaded keybinds and Windows keep routing", () => {
    const logs = [];
    const hotkeys = fakeHotkeys({refuse: true});
    const controller = C.create(hotkeys, message => logs.push(message));
    controller.update(Object.assign({policy: {}}, READY));
    assert.deepEqual(hotkeys.calls.at(-1), {op: "clear"});
    assert.equal(controller.status, "refused");
    assert.equal(controller.applied, false);
    controller.update(Object.assign({policy: {}}, READY));
    assert.equal(logs.filter(line => line.startsWith("CAELESTIA_SURFACE_POLICY_REFUSED")).length, 1);
});

test("the controller writes no files, registry or Explorer state", () => {
    for (const source of [controllerSource, facade, read("windows/services/keybinds/SurfacePolicy.js")]) {
        const code = source.split("\n").filter(line => !line.trim().startsWith("//")).join("\n");
        assert.doesNotMatch(code, /keybinds\.json|Registry|HKEY_|HKCU|FileView|setText|Process\b|explorer\.exe|ShellExecute/i);
    }
});

test("the facade is staged, owned by the shell generation and follows Hotkeys reloads", () => {
    for (const file of ["SurfacePolicy.js", "SurfacePolicyController.js", "WindowsSurfaces.qml"])
        assert.equal(sources[`windows/services/keybinds/${file}`], `services/${file}`);
    assert.match(facade, /^pragma Singleton/m);
    assert.match(facade, /Controller\.create\(Native\.Hotkeys/);
    assert.match(facade, /GlobalConfig\.windows\?\.surfaces/);
    assert.match(facade, /function onBindsChanged\(\): void \{ root\.schedule\(\); \}/);
    assert.match(facade, /function onAboutToQuit\(\): void \{ root\.stop\(\); \}/);
    assert.match(facade, /Component\.onDestruction: root\.stop\(\)/);
    for (const signal of ["onPolicyChanged", "onRunningChanged", "onShellReadyChanged", "onPanelsReadyChanged", "onLockActivationChanged", "onFileManagerReadinessChanged"])
        assert.match(facade, new RegExp(`${signal}: root\\.schedule\\(\\)`));
    assert.match(facade, /fileManagerReadiness: root\.fileManagerReadiness/);
    assert.match(facade, /FileManager\.arkeReady/);
    assert.doesNotMatch(facade, /Native\.Supervisor/);
    assert.match(shortcuts, /name: "fileManager"[\s\S]*?onPressed: Paths\.openFolder\(Paths\.home\)/);
    assert.match(facade, /windows\.surfaces = Object\.assign/);
    for (const property of ["running", "shellReady", "panelsReady", "lockActivation"])
        assert.match(shell, new RegExp(`target: WindowsSurfaces\\s+property: "${property}"`));
    assert.match(shell, /property: "running"\s+value: root\.parityEnabled/);
    assert.match(shell, /property: "lockActivation"\s+value: root\.parityEnabled && CaelestiaLock\.available/);
});

// Evaluate the page's note helper without a QML engine.
function pageFunction(name) {
    const start = page.indexOf(`    function ${name}(`);
    assert.ok(start >= 0, `${name} exists`);
    const end = page.indexOf("\n    }\n", start) + 6;
    const body = page.slice(start, end)
        .replace(/function (\w+)\((\w+): \w+\): \w+/, "function $1($2)")
        .replace(/Tr\.tr\(("[^"]*")\)/g, "$1");
    return vm.runInNewContext(`(${body.trim()})`);
}

test("Settings lists every surface in policy order with its own modes", () => {
    assert.match(page, /SectionHeader \{\s+text: Tr\.tr\("Windows surfaces"\)/);
    assert.match(page, /model: WindowsSurfaces\.surfaceDefinitions/);
    assert.match(page, /WindowsSurfaces\.setMode\(surfaceRow\.modelData\.id/);
    assert.match(page, /text: WindowsSurfaces\.elevatedNote/);
    assert.deepEqual(plain(P.SURFACES.map(entry => entry.label)),
        ["Start", "Search", "Notifications", "Quick Settings", "Widgets", "File Explorer", "Power-user menu"]);
    assert.deepEqual(plain(P.SURFACES.find(entry => entry.id === "widgets").modes), ["windows", "off"]);
    const label = pageFunction("surfaceModeLabel");
    assert.deepEqual(["caelestia", "windows", "off"].map(label), ["Caelestia", "Windows", "Off"]);
    assert.match(P.ELEVATED_NOTE, /Super\+Shift\+Space/);
});

test("Settings exposes default-off Arke configuration without ownership automation", () => {
    assert.match(page, /SectionHeader \{\s+text: Tr\.tr\("File manager"\)/);
    assert.match(page, /label: Tr\.tr\("Preferred file manager"\)/);
    assert.match(page, /setWindowsOption\("fileManager", "preferred", item === menuItems\[1\] \? "arke" : "windows"\)/);
    assert.match(page, /setWindowsOption\("fileManager", "arkePath", value\.trim\(\)\)/);
    assert.match(page, /FileManager\.validExecutableInput\(value\)/);
    assert.match(page, /arkePathRow\.field\.valid/);
    assert.match(page, /objectName: "arkeExecutableRow"/);
    assert.match(page, /FileManager\.openArkeSettings\(\)/);
    assert.match(page, /Caelestia does not change Windows associations/);
    const section = page.slice(page.indexOf('text: Tr.tr("File manager")'));
    assert.doesNotMatch(section, /Regedit|HKEY_|registry|powershell/i);
});

test("Settings explains user collisions and surfaces that are not ready", () => {
    const note = pageFunction("surfaceNote");
    const hotkeys = fakeHotkeys({loaded: loadedFrom(shipped).concat([{keys: "Ctrl+Escape", action: "exec", command: "calc.exe"}])});
    const controller = C.create(hotkeys);
    let result = controller.update(Object.assign({policy: {}}, READY));
    const start = result.surfaces.find(entry => entry.id === "start");
    assert.equal(note(start), "Your keybind Ctrl+Escape runs run calc.exe, so it overrides the Start setting");
    assert.equal(note(result.surfaces.find(entry => entry.id === "search")), "", "Windows mode needs no note");

    result = controller.update({policy: {}, running: true, shellReady: true, panelsReady: false});
    assert.match(note(result.surfaces.find(entry => entry.id === "notifications")), /Waiting for the Caelestia sidebar/);

    result = controller.update({policy: {fileManager: "caelestia"}, running: true, shellReady: true,
        panelsReady: true, fileManagerReadiness: "arke-unavailable"});
    assert.equal(note(result.surfaces.find(entry => entry.id === "fileManager")),
        "Arke is not enabled or available, so Windows handles Win+E");
    assert.equal(note(null), "");
});

// Mirrors hotkeys.cpp:policyAllows: explicit binds (empty default identity) are
// never suppressed by policy release entries; inherited defaults are suppressed
// when a release entry matches both normalized chord and identity.
function policyAllows(bind, releases) {
    if (typeof bind.identity !== "string" || bind.identity === "")
        return true;
    const chord = P.normalizeChord(bind.keys);
    return !releases.some(spec => P.normalizeChord(spec.keys) === chord
        && (spec.identity === "" || spec.identity === undefined || spec.identity === bind.identity));
}

function activeMediaChords(hotkeys) {
    const call = lastSet(hotkeys);
    const releases = call ? call.release : [];
    const mediaChords = new Set([
        "XF86AudioPlay", "XF86AudioNext", "XF86AudioPrev", "XF86AudioStop",
        "XF86AudioRaiseVolume", "XF86AudioLowerVolume", "XF86AudioMute",
        "Ctrl+Super+Space", "Ctrl+Super+Equal", "Ctrl+Super+Minus",
        "Ctrl+Super+Backspace", "Shift+Super+M"
    ]);
    return hotkeys.loadedBinds()
        .filter(bind => mediaChords.has(P.normalizeChord(bind.keys)) && policyAllows(bind, releases))
        .map(bind => P.normalizeChord(bind.keys))
        .sort();
}

test("controller transitions hardware multimedia keys across disabled, unavailable, no-sessions, Stop and capability changes", () => {
    const hotkeys = fakeHotkeys();
    const controller = C.create(hotkeys);
    const nonHardware = ["Ctrl+Super+Backspace", "Ctrl+Super+Equal", "Ctrl+Super+Minus",
        "Ctrl+Super+Space", "Shift+Super+M"];

    // All controls disabled / unavailable: only non-hardware chords stay active.
    controller.update(Object.assign({policy: {}, mediaCapabilities: {}}, READY));
    assert.deepEqual(activeMediaChords(hotkeys), nonHardware);
    assert.deepEqual(chords(lastSet(hotkeys)), ["Ctrl+Escape", "Super", "Super+N"]);

    // Audio becomes ready with valid increment and mute: volume keys reclaimed; media still released.
    controller.update(Object.assign({
        policy: {},
        mediaCapabilities: {volumeUp: true, volumeDown: true, volumeMute: true}
    }, READY));
    assert.deepEqual(activeMediaChords(hotkeys),
        nonHardware.concat(["XF86AudioLowerVolume", "XF86AudioMute", "XF86AudioRaiseVolume"]).sort());

    // Invalid volume reading or zero increment: volumeUp/Down released while volumeMute stays active.
    controller.update(Object.assign({
        policy: {},
        mediaCapabilities: {volumeUp: false, volumeDown: false, volumeMute: true}
    }, READY));
    assert.deepEqual(activeMediaChords(hotkeys), nonHardware.concat(["XF86AudioMute"]).sort());

    // Media player arrives with toggle+next only; Stop remains incapable and released.
    controller.update(Object.assign({
        policy: {},
        mediaCapabilities: {
            volumeUp: true, volumeDown: true, volumeMute: true,
            mediaToggle: true, mediaNext: true, mediaPrev: false, mediaStop: false
        }
    }, READY));
    assert.deepEqual(activeMediaChords(hotkeys), nonHardware.concat([
        "XF86AudioLowerVolume", "XF86AudioMute", "XF86AudioNext",
        "XF86AudioPlay", "XF86AudioRaiseVolume"
    ]).sort());

    // Player gains prev, then loses all sessions, then recovers all except Stop.
    controller.update(Object.assign({
        policy: {},
        mediaCapabilities: {
            volumeUp: true, volumeDown: true, volumeMute: true,
            mediaToggle: true, mediaNext: true, mediaPrev: true, mediaStop: false
        }
    }, READY));
    assert.ok(activeMediaChords(hotkeys).includes("XF86AudioPrev"));
    assert.ok(!activeMediaChords(hotkeys).includes("XF86AudioStop"));

    controller.update(Object.assign({
        policy: {},
        mediaCapabilities: {volumeUp: false, volumeDown: false, volumeMute: false}
    }, READY));
    assert.deepEqual(activeMediaChords(hotkeys), nonHardware);

    controller.update(Object.assign({
        policy: {},
        mediaCapabilities: {mediaToggle: true, volumeMute: true}
    }, READY));
    assert.deepEqual(activeMediaChords(hotkeys),
        nonHardware.concat(["XF86AudioMute", "XF86AudioPlay"]).sort());
});

test("full first-launch and edited profiles without inherited identities keep their own keys", () => {
    const hotkeys = fakeHotkeys({loaded: shipped});
    const controller = C.create(hotkeys);
    const edited = shipped.filter(bind => bind.keys !== "XF86AudioMute").map(bind =>
        bind.keys === "XF86AudioPlay" ? {keys: bind.keys, action: "exec", command: "custom.exe"} : bind);
    for (const profile of [shipped, edited]) {
        hotkeys.setLoaded(profile);
        const result = controller.update(READY);
        assert.deepEqual(lastSet(hotkeys).release, []);
        assert.deepEqual(chords(lastSet(hotkeys)), ["Ctrl+Escape"], "no duplicate launcher or sidebar");
        assert.equal(result.mediaKeys.length, 7);
        assert.ok(result.mediaKeys.every(key => !key.released));
        assert.deepEqual(plain(P.applyToBinds(profile, result)).filter(bind => !bind.surface), profile);
    }
});

test("controller preserves explicit hardware key overrides across Hotkeys reloads and clears on teardown", () => {
    const hotkeys = fakeHotkeys();
    const controller = C.create(hotkeys);
    controller.update(Object.assign({policy: {}, mediaCapabilities: {}}, READY));
    assert.ok(!activeMediaChords(hotkeys).includes("XF86AudioPlay"));

    // User reloads keybinds.json with an explicit override on XF86AudioPlay (no identity)
    // and an extra custom bind on XF86AudioStop.
    const reloaded = loadedFrom(shipped)
        .map(bind => bind.keys === "XF86AudioPlay"
            ? {keys: "XF86AudioPlay", action: "exec", command: "custom-play.exe"}
            : bind)
        .concat([{keys: "XF86AudioStop", action: "exec", command: "custom-stop.exe"}]);
    hotkeys.setLoaded(reloaded);
    controller.update(Object.assign({policy: {}, mediaCapabilities: {}}, READY));

    const call = lastSet(hotkeys);
    assert.equal(call.release.some(spec => spec.keys === "XF86AudioPlay"), false,
        "overridden XF86AudioPlay is not released");
    assert.ok(call.release.some(spec => spec.keys === "XF86AudioStop"
        && spec.identity === "global:caelestia:mediaStop@XF86AudioStop"),
        "shipped XF86AudioStop default is still released by identity");
    const activeAfterReload = activeMediaChords(hotkeys);
    assert.ok(activeAfterReload.includes("XF86AudioPlay"), "explicit XF86AudioPlay stays active");
    assert.ok(activeAfterReload.includes("XF86AudioStop"), "explicit custom XF86AudioStop stays active");

    // Teardown drops the overlay once.
    controller.stop();
    assert.deepEqual(hotkeys.calls.at(-1), {op: "clear"});
    const callsAfterStop = hotkeys.calls.length;
    controller.stop();
    assert.equal(hotkeys.calls.length, callsAfterStop);
});

test("tiling activation merges the exact preset binds into the one overlay call", () => {
    const hotkeys = fakeHotkeys();
    assert.equal(C.tilingSupported(hotkeys), true);
    const controller = C.create(hotkeys);
    const result = controller.update(Object.assign({policy: {}}, READY, TILING_ON));
    const call = lastSet(hotkeys);
    const tilingBinds = call.binds.filter(bind => bind.surface === "tiling");
    assert.equal(call.binds.length, 13, "three default surface binds plus ten tiling binds in one call");
    assert.deepEqual(plain(tilingBinds.map(b => [b.keys, b.dispatch]).sort()),
        plain(T.PRESET_ENTRIES.map(b => [b.keys, b.dispatch]).sort()));
    for (const bind of tilingBinds) {
        assert.deepEqual(plain(Object.keys(bind).sort()),
            ["action", "description", "dispatch", "keys", "surface"]);
        assert.equal(bind.action, "dispatch");
        assert.equal(bind.surface, "tiling");
    }
    assert.deepEqual(plain(result.tiling),
        {supported: true, activation: true, effective: true, desired: 10, refused: false});
    assert.equal(controller.tilingRefused, false);
    assert.equal(controller.status, "active");
    // The merged resolution round-trips through applyToBinds and switch-back
    // to a surface-only policy removes the tiling binds again.
    const table = plain(P.applyToBinds(hotkeys.loadedBinds(), result));
    assert.equal(table.filter(bind => bind.surface === "tiling").length, 10);
    const off = C.create(fakeHotkeys());
    const surfaceOnly = off.update(Object.assign({policy: {}}, READY));
    const restored = plain(P.applyToBinds(table, surfaceOnly));
    assert.equal(restored.filter(bind => bind.surface === "tiling").length, 0);
});

test("tiling binds stay off without opt-in, effectiveness, support or a running shell", () => {
    const cases = [
        {options: {}, input: {tilingActivation: false, tilingEffective: true}},
        {options: {}, input: {tilingActivation: true, tilingEffective: false}},
        {options: {tilingSupported: false}, input: TILING_ON},
        {options: {}, input: TILING_ON, extra: {shellReady: false}}
    ];
    for (const item of cases) {
        const hotkeys = fakeHotkeys(item.options);
        const controller = C.create(hotkeys);
        const result = controller.update(Object.assign({policy: {}}, READY, item.input, item.extra));
        const call = lastSet(hotkeys);
        assert.equal(call.binds.some(bind => bind.surface === "tiling"), false, JSON.stringify(item));
        assert.equal(result.tiling.desired, 0, JSON.stringify(item));
    }
    const legacy = fakeHotkeys({legacy: true});
    assert.equal(C.tilingSupported(legacy), false);
    const legacyResult = C.create(legacy).update(Object.assign({policy: {}}, READY, TILING_ON));
    assert.equal(legacyResult.tiling.supported, false);
    assert.equal(legacyResult.tiling.desired, 0);
    assert.deepEqual(legacy.calls, []);
});

test("tiling activation composes with Windows-only and Caelestia surface policies", () => {
    const windowsOnly = fakeHotkeys();
    C.create(windowsOnly).update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(lastSet(windowsOnly).binds.length, 10, "Windows surfaces release nothing and claim nothing");
    assert.ok(lastSet(windowsOnly).binds.every(bind => bind.surface === "tiling"));

    const loaded = loadedFrom(shipped).concat([
        {keys: "Win+BracketRight", action: "exec", command: "everything.exe", description: "Open Everything"}
    ]);
    const conflicted = fakeHotkeys({loaded});
    const result = C.create(conflicted).update(Object.assign({policy: {search: "caelestia"}}, READY, TILING_ON));
    const call = lastSet(conflicted);
    assert.equal(call.binds.filter(bind => bind.surface === "tiling").length, 9, "taken chord skipped");
    assert.ok(call.binds.some(bind => bind.surface === "search"), "surface policy still applies");
    assert.equal(result.tiling.desired, 9);
    const table = plain(P.applyToBinds(conflicted.loadedBinds(), result));
    assert.equal(table.filter(bind => bind.keys === "Win+BracketRight").length, 1, "user bind preserved");
});

test("a refused tiling overlay falls back to surface-only once and never loops", () => {
    const logs = [];
    const hotkeys = fakeHotkeys({refuseTiling: true});
    const controller = C.create(hotkeys, message => logs.push(message));
    const result = controller.update(Object.assign({policy: {}}, READY, TILING_ON));
    assert.equal(controller.tilingRefused, true);
    assert.equal(controller.status, "active", "surface policy stays active after tiling refusal");
    assert.equal(result.tiling.refused, true);
    assert.equal(result.tiling.desired, 10);
    assert.deepEqual(chords(lastSet(hotkeys)), ["Ctrl+Escape", "Super", "Super+N"],
        "applied resolution is the valid surface-only policy");
    assert.equal(hotkeys.calls.filter(call => call.op === "set"
        && call.binds.some(bind => bind.surface === "tiling")).length, 1);
    assert.equal(logs.filter(line => line.startsWith("CAELESTIA_TILING_POLICY_REFUSED")).length, 1);

    const before = hotkeys.calls.length;
    controller.update(Object.assign({policy: {}}, READY, TILING_ON));
    assert.equal(hotkeys.calls.length, before + 1, "steady state reapplies surface-only exactly once");
    assert.equal(lastSet(hotkeys).binds.some(bind => bind.surface === "tiling"), false,
        "remembered refusal does not retry the combined overlay");

    const tilingAttempts = () => hotkeys.calls.filter(call => call.op === "set"
        && call.binds.some(bind => bind.surface === "tiling")).length;
    const attemptsBefore = tilingAttempts();
    controller.update(Object.assign({policy: {search: "caelestia"}}, READY, TILING_ON));
    assert.equal(tilingAttempts(), attemptsBefore + 1,
        "a changed signature retries the combined overlay");

    controller.stop();
    assert.deepEqual(hotkeys.calls.at(-1), {op: "clear"});
});

test("a fully refused overlay clears and reports refused without tiling state", () => {
    const hotkeys = fakeHotkeys({refuse: true});
    const controller = C.create(hotkeys);
    const result = controller.update(Object.assign({policy: {}}, READY, TILING_ON));
    assert.equal(controller.status, "refused");
    assert.equal(controller.tilingRefused, false);
    assert.equal(result.tiling.refused, false);
    assert.deepEqual(hotkeys.calls.at(-1), {op: "clear"});
});

test("an unreadable hook claims nothing and reports unavailable", () => {
    const hotkeys = fakeHotkeys({loadedThrows: true});
    const controller = C.create(hotkeys);
    const result = controller.update(Object.assign({policy: {}}, READY, TILING_ON));
    assert.equal(controller.status, "unavailable");
    assert.equal(controller.applied, false);
    assert.equal(result.tiling.desired, 0);
    assert.deepEqual(hotkeys.calls, []);
});

test("active tiling routes are released when reading binds fails on disable, then restore on recovery", () => {
    const hotkeys = fakeHotkeys({loaded: []});
    const controller = C.create(hotkeys);
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(routedTilingRows(hotkeys).length, 10, "ten routed tiling binds after activation");
    assert.equal(controller.status, "active");

    // The reproduced failure: the next update turns the preset off while
    // loadedBinds throws. The owned overlay must be released, not left live.
    hotkeys.setLoadedThrows(true);
    const failed = controller.update(Object.assign(
        {policy: ALL_WINDOWS}, READY, {tilingActivation: false, tilingEffective: false}));
    assert.equal(controller.status, "unavailable");
    assert.equal(controller.applied, false);
    assert.equal(failed.tiling.desired, 0);
    assert.equal(tilingRows(hotkeys).length, 0, "no stale tiling route survives the failed read");
    assert.equal(clearCalls(hotkeys), 1, "owned overlay cleared exactly once");
    const callsAfterFailure = hotkeys.calls.length;

    // A steady unreadable state makes no blind reapply and no repeated clear.
    controller.update(Object.assign(
        {policy: ALL_WINDOWS}, READY, {tilingActivation: false, tilingEffective: false}));
    assert.equal(hotkeys.calls.length, callsAfterFailure, "no set or clear while reads keep failing");

    // Recovery restores the wanted overlay without any keybinds.json write.
    hotkeys.setLoadedThrows(false);
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(controller.status, "active");
    assert.equal(routedTilingRows(hotkeys).length, 10, "tiling routes restore after recovery");
});

test("a read failure while still wanting tiling also releases owned routes, and disable or layout exit replaces them", () => {
    const hotkeys = fakeHotkeys({loaded: []});
    const controller = C.create(hotkeys);
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(routedTilingRows(hotkeys).length, 10);

    hotkeys.setLoadedThrows(true);
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(controller.status, "unavailable");
    assert.equal(tilingRows(hotkeys).length, 0, "wanting does not keep routes the backend cannot verify");
    assert.equal(clearCalls(hotkeys), 1);

    hotkeys.setLoadedThrows(false);
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(routedTilingRows(hotkeys).length, 10, "recovery reapplies the wanted preset");

    // Layout exit with a readable table replaces the overlay surface-only.
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY,
        {tilingActivation: true, tilingEffective: false}));
    assert.equal(tilingRows(hotkeys).length, 0, "leaving Scrolling unapplies every tiling bind");
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(routedTilingRows(hotkeys).length, 10, "returning to Scrolling reapplies");
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY,
        {tilingActivation: false, tilingEffective: true}));
    assert.equal(tilingRows(hotkeys).length, 0, "turning the preset off unapplies every tiling bind");
});

test("a malformed loaded list releases owned routes and applies nothing blindly", () => {
    const hotkeys = fakeHotkeys({loaded: []});
    const controller = C.create(hotkeys);
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(routedTilingRows(hotkeys).length, 10);

    hotkeys.setLoadedMalformed(true);
    const setsBefore = hotkeys.calls.filter(call => call.op === "set").length;
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(controller.status, "unavailable");
    assert.equal(tilingRows(hotkeys).length, 0, "malformed read releases the owned tiling routes");
    assert.equal(clearCalls(hotkeys), 1);
    assert.equal(hotkeys.calls.filter(call => call.op === "set").length, setsBefore,
        "no blind reapply over a malformed list");

    hotkeys.setLoadedMalformed(false);
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(routedTilingRows(hotkeys).length, 10, "recovery from a malformed list reapplies");
});

test("a mixed valid and malformed loaded list is unavailable and releases owned routes", () => {
    const valid = {keys: "Super+BracketLeft", action: "exec", command: "example.exe"};
    for (const bad of [null, "bind", 42, [valid]]) {
        assert.equal(C.tryLoadedBinds({loadedBinds: () => [valid, bad]}), null,
            "mixed entry rejects the whole list: " + JSON.stringify(bad));
    }
    assert.deepEqual(plain(C.tryLoadedBinds({loadedBinds: () => [valid]})), [valid]);
    // A QVariantList arrives array-like rather than as a JS array; indexing
    // by length keeps that support while per-entry validation still rejects.
    assert.deepEqual(plain(C.tryLoadedBinds({loadedBinds: () => ({0: valid, length: 1})})), [valid],
        "array-like QVariantList keeps working");

    const hotkeys = fakeHotkeys({loaded: []});
    const controller = C.create(hotkeys);
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(routedTilingRows(hotkeys).length, 10);
    const setsBefore = hotkeys.calls.filter(call => call.op === "set").length;

    hotkeys.loadedBinds = () => [valid, null];
    const failed = controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(controller.status, "unavailable");
    assert.equal(failed.tiling.desired, 0);
    assert.equal(tilingRows(hotkeys).length, 0, "mixed list releases the owned tiling routes");
    assert.equal(clearCalls(hotkeys), 1, "mixed-list release clears exactly once");
    assert.equal(hotkeys.calls.filter(call => call.op === "set").length, setsBefore,
        "no blind reapply over a mixed list");

    hotkeys.loadedBinds = () => [];
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(controller.status, "active");
    assert.equal(routedTilingRows(hotkeys).length, 10, "recovery from a mixed list reapplies");
});

test("stopped shell and teardown release owned tiling routes exactly once", () => {
    const hotkeys = fakeHotkeys({loaded: []});
    const controller = C.create(hotkeys);
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(routedTilingRows(hotkeys).length, 10);

    controller.update({policy: ALL_WINDOWS, running: false});
    assert.equal(tilingRows(hotkeys).length, 0, "a stopped shell drops the tiling routes");
    assert.equal(clearCalls(hotkeys), 1);
    controller.update({policy: ALL_WINDOWS, running: false});
    assert.equal(clearCalls(hotkeys), 1, "repeated stopped updates clear nothing more");

    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(routedTilingRows(hotkeys).length, 10, "restart reapplies the preset");
    controller.stop();
    assert.equal(tilingRows(hotkeys).length, 0, "teardown drops the tiling routes");
    assert.equal(clearCalls(hotkeys), 2);
    controller.stop();
    assert.equal(clearCalls(hotkeys), 2, "a second teardown is a no-op");
});

test("a controller that never applied never clears another owner's overlay", () => {
    const hotkeys = fakeHotkeys({loaded: []});
    const owner = C.create(hotkeys);
    owner.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(routedTilingRows(hotkeys).length, 10);

    const other = C.create(hotkeys);
    other.stop();
    assert.equal(clearCalls(hotkeys), 0, "stop on a bystander controller clears nothing");
    assert.equal(routedTilingRows(hotkeys).length, 10, "owner routes survive a bystander stop");

    hotkeys.setLoadedThrows(true);
    other.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(other.status, "unavailable");
    assert.equal(clearCalls(hotkeys), 0, "a failed read on a non-owner clears nothing");
    assert.equal(routedTilingRows(hotkeys).length, 10, "owner routes survive a bystander read failure");
    hotkeys.setLoadedThrows(false);

    owner.stop();
    assert.equal(tilingRows(hotkeys).length, 0, "the owner teardown releases its own routes");
    assert.equal(clearCalls(hotkeys), 1);
});

test("a missing hook keeps policy rows present but unrouted until the hook returns", () => {
    const hotkeys = fakeHotkeys({loaded: [], hookActive: false});
    const controller = C.create(hotkeys);
    controller.update(Object.assign({policy: ALL_WINDOWS}, READY, TILING_ON));
    assert.equal(tilingRows(hotkeys).length, 10, "the backend still reports the applied rows");
    assert.ok(tilingRows(hotkeys).every(bind => bind.policy === true
        && bind.submap === "" && bind.mechanism === "unavailable"));
    assert.equal(routedTilingRows(hotkeys).length, 0, "nothing routes while the hook is down");
    // loadedBinds still answers while the hook is down; only routing waits.
    assert.equal(controller.status, "active");
    hotkeys.setHookActive(true);
    assert.equal(routedTilingRows(hotkeys).length, 10, "rows route once the hook returns");
    assert.ok(tilingRows(hotkeys).every(bind => bind.mechanism === "hook"));
});

test("tiling wiring is staged through WindowsSurfaces with live shell state", () => {
    const preview = read("windows/services/keybinds/WindowsTilingShortcuts.qml");
    assert.match(facade, /tilingActivation: root\.tilingActivation/);
    assert.match(facade, /tilingEffective: root\.tilingScrollingActive/);
    assert.match(facade, /Preset\.normalizeActivation/);
    assert.match(facade, /onTilingStatusChanged: root\.schedule\(\)/);
    assert.match(facade, /onTilingLayoutChanged: root\.schedule\(\)/);
    assert.match(shell, /property: "tilingStatus"/);
    assert.match(shell, /property: "tilingLayout"/);
    assert.match(preview, /function onResolutionChanged\(\): void \{ root\.schedule\(\); \}/);
    assert.match(preview, /import "SurfacePolicyController\.js" as Controller/);
    assert.match(preview, /Controller\.tryLoadedBinds\(Native\.Hotkeys\)/,
        "preview reuses the controller loaded-binds validation");
    assert.doesNotMatch(preview, /plainBinds\(raw\)/,
        "preview never resolves ownership over a silently filtered loaded list");
    const previewCode = preview.split("\n").filter(line => !line.trim().startsWith("//")).join("\n");
    assert.doesNotMatch(previewCode, /setPolicyBinds|clearPolicyBinds/);
    assert.match(controllerSource, /\.import "TilingShortcutPreset\.js" as Preset/);
    assert.match(controllerSource, /supportsTilingShortcutPreset === true/);
});

test("WindowsSurfaces facade guards Audio and Players observation behind support, readiness and opt-ins", () => {
    assert.match(facade, /readonly property bool audioControlsOptIn: Quickshell\.env\("CAELESTIA_WINDOWS_AUDIO"\) === "1"/);
    assert.match(facade, /Quickshell\.env\("CAELESTIA_WINDOWS_AUDIO_CONTROLS"\) === "1"/);
    assert.match(facade, /readonly property bool mediaControlsOptIn: Quickshell\.env\("CAELESTIA_WINDOWS_MEDIA"\) === "1"/);
    assert.match(facade, /Quickshell\.env\("CAELESTIA_WINDOWS_MEDIA_CONTROLS"\) === "1"/);
    assert.match(facade, /readonly property bool _observeAudio: root\.supported && root\.running && root\.shellReady && root\.audioControlsOptIn/);
    assert.match(facade, /readonly property bool _observeMedia: root\.supported && root\.running && root\.shellReady && root\.mediaControlsOptIn/);
    assert.match(facade, /onMediaCapabilitiesChanged: root\.schedule\(\)/);
    assert.match(facade, /mediaCapabilities: root\.mediaCapabilities/);
});
