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
    + "\n;({SURFACES, MEDIA_KEYS, ELEVATED_NOTE, normalizeChord, resolve, applyToBinds})");
const C = vm.runInNewContext(library("windows/services/keybinds/SurfacePolicyController.js")
    + "\n;({supported, readiness, create})", {Policy: P});

const shipped = JSON.parse(read("defaults/windows/keybinds.json")).binds;
const facade = read("windows/services/keybinds/WindowsSurfaces.qml");
const controllerSource = read("windows/services/keybinds/SurfacePolicyController.js");
const page = read("windows/shell/adapters/modules/nexus/pages/WindowManagementPage.qml");
const shell = read("windows/shell/shell.qml");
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

function fakeHotkeys(options = {}) {
    const calls = [];
    let loaded = options.loaded ?? loadedFrom(shipped);
    const hotkeys = {
        calls,
        setLoaded(value) { loaded = value; },
        loadedBinds() { return loaded.map(bind => Object.assign({}, bind)); },
        clearPolicyBinds() { calls.push({op: "clear"}); },
        setPolicyBinds(binds, release) {
            calls.push({op: "set", binds: plain(binds), release: plain(release)});
            return options.refuse ? false : binds.every(bind => bind.action === "global");
        }
    };
    if (options.legacy) {
        delete hotkeys.setPolicyBinds;
        delete hotkeys.clearPolicyBinds;
    }
    return hotkeys;
}

const READY = {running: true, shellReady: true, panelsReady: true};
const ALL_WINDOWS = {start: "windows", search: "windows", notifications: "windows",
    quickSettings: "windows", widgets: "windows", powerMenu: "windows"};
const lastSet = hotkeys => hotkeys.calls.filter(call => call.op === "set").at(-1);
const chords = call => call.binds.map(bind => bind.keys).sort();

test("readiness maps the shell state onto SurfacePolicy readiness keys", () => {
    assert.deepEqual(plain(C.readiness({running: false})), {shell: "stopped"});
    assert.deepEqual(plain(C.readiness({running: true, shellReady: false})), {shell: "starting"});
    assert.deepEqual(plain(C.readiness(READY)),
        {shell: "running", launcher: "ready", sidebar: "ready", utilities: "ready", session: "ready"});
    assert.equal(C.readiness({running: true, shellReady: true, panelsReady: false}).launcher, "starting");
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
        assert.doesNotMatch(code, /keybinds\.json|Registry|HKEY_|HKCU|FileView|setText|Process\b|explorer/i);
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
    for (const signal of ["onPolicyChanged", "onRunningChanged", "onShellReadyChanged", "onPanelsReadyChanged"])
        assert.match(facade, new RegExp(`${signal}: root\\.schedule\\(\\)`));
    assert.match(facade, /windows\.surfaces = Object\.assign/);
    for (const property of ["running", "shellReady", "panelsReady"])
        assert.match(shell, new RegExp(`target: WindowsSurfaces\\s+property: "${property}"`));
    assert.match(shell, /property: "running"\s+value: root\.parityEnabled/);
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
        ["Start", "Search", "Notifications", "Quick Settings", "Widgets", "Power-user menu"]);
    assert.deepEqual(plain(P.SURFACES.find(entry => entry.id === "widgets").modes), ["windows", "off"]);
    const label = pageFunction("surfaceModeLabel");
    assert.deepEqual(["caelestia", "windows", "off"].map(label), ["Caelestia", "Windows", "Off"]);
    assert.match(P.ELEVATED_NOTE, /Super\+Shift\+Space/);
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
