// Headless checks of the Nexus tiling shortcut preset activation.
// Run: node --test windows/tests/TilingShortcutPreset.test.js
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
    + "\n;({SURFACES, RESERVED, normalizeChord, reservedReason, describeBind, isGlobalSubmap})");
const T = vm.runInNewContext(library("windows/services/keybinds/TilingShortcutPreset.js")
    + "\n;({PRESET_ENTRIES, STATUS_LABELS, normalizeActivation, chordKey, resolvePreset,"
    + " bindObject, overlayBind, isOverlayEntry, statusLabel})", {Policy: P});

const shipped = JSON.parse(read("defaults/windows/keybinds.json")).binds;
const presetSource = read("windows/services/keybinds/TilingShortcutPreset.js");
const facade = read("windows/services/keybinds/WindowsTilingShortcuts.qml");
const surfacesFacade = read("windows/services/keybinds/WindowsSurfaces.qml");
const page = read("windows/shell/adapters/modules/nexus/pages/WindowManagementPage.qml");
const shell = read("windows/shell/shell.qml");
const sources = JSON.parse(read("windows/shell/sources.json"));

const SCROLLING = {tilingStatus: "tiling", tilingLayout: "scrolling"};
const WANTING = {supported: true, optIn: true, effective: true, ...SCROLLING};

// Hotkeys.loadedBinds() as the backend describes the shipped table: inherited
// defaults carry a deduplicated identity, explicit binds carry none.
function shippedWithIdentities(table = shipped) {
    const ids = table.map(bind => {
        if (bind.action === "global") {
            const [appid, name] = bind.name.split(":");
            return `global:${appid}:${name}`;
        }
        if (bind.action === "exec")
            return `exec:${bind.command}`;
        return bind.action;
    });
    return table.map((bind, i) => {
        const copy = Object.assign({}, bind);
        const id = ids[i];
        copy.identity = ids.filter(other => other === id).length > 1 ? `${id}@${bind.keys}` : id;
        return copy;
    });
}

function entry(result, keys) {
    const wanted = T.chordKey(keys);
    return result.entries.find(item => T.chordKey(item.keys) === wanted);
}

test("preset definition matches the documented scrolling chords exactly", () => {
    const guide = read("windows/docs/USER-GUIDE.md");
    const block = guide.match(/```json\n(\{\n  "extends": "defaults",[\s\S]*?)\n```/);
    assert.ok(block, "documented preset JSON block exists");
    const documented = JSON.parse(block[1]).binds;
    assert.deepEqual(plain(documented), plain(T.PRESET_ENTRIES.map(T.bindObject)));
    assert.equal(T.PRESET_ENTRIES.length, 10);
    assert.deepEqual(plain(T.PRESET_ENTRIES.map(item => item.dispatch)), [
        "movefocus l", "movefocus r", "movewindow l", "movewindow r",
        "layoutmsg movewindowto l", "layoutmsg movewindowto r",
        "layoutmsg promote", "layoutmsg center", "layoutmsg colresize +conf", "fullscreen 1"
    ]);
    for (const bind of T.PRESET_ENTRIES.map(T.overlayBind)) {
        assert.deepEqual(plain(Object.keys(bind).sort()),
            ["action", "description", "dispatch", "keys", "surface"]);
        assert.equal(bind.action, "dispatch");
        assert.equal(bind.surface, "tiling");
    }
});

test("no preset chord is reserved or a taskbar-filter chord", () => {
    const taskbarChords = ["Super+T", "Super+Shift+T", "Super+B", "Super+Enter",
        "Super+Alt+Enter", "Super+Shift+Enter"];
    for (let digit = 0; digit <= 9; digit++) {
        taskbarChords.push(`Super+${digit}`, `Super+Shift+${digit}`,
            `Ctrl+Super+${digit}`, `Alt+Super+${digit}`);
    }
    const taskbar = new Set(taskbarChords.map(T.chordKey));
    for (const preset of T.PRESET_ENTRIES) {
        assert.equal(P.reservedReason(preset.keys), "", preset.keys);
        assert.equal(taskbar.has(T.chordKey(preset.keys)), false, preset.keys);
    }
});

test("only an explicit activate opt-in counts and the legacy preview choice never activates", () => {
    assert.equal(T.normalizeActivation({activate: true}), true);
    for (const raw of [null, undefined, {}, {activate: false}, {activate: "true"}, {activate: 1},
        {enabled: true}, {enabled: true, activate: false}, [], "true"])
        assert.equal(T.normalizeActivation(raw), false, JSON.stringify(raw));
});

test("preview before opt-in grabs nothing and every free chord is withheld from the overlay", () => {
    const loaded = shippedWithIdentities();
    const off = T.resolvePreset({binds: loaded, supported: true, optIn: false, effective: true, ...SCROLLING});
    assert.ok(off.entries.every(item => item.status === "free" && item.overlay === false && item.active === false));
    assert.deepEqual(plain(off.overlayBinds), []);
    assert.ok(off.summary.some(line => line.includes("preset is off")));
    assert.ok(off.summary.some(line => line.includes("Nothing is written to keybinds.json")));

    const wanting = T.resolvePreset({binds: loaded, actualBinds: [], ...WANTING});
    assert.ok(wanting.entries.every(item => item.status === "withheld" && item.overlay === true));
    assert.deepEqual(plain(wanting.counts),
        {preset: 0, yours: 0, shipped: 0, free: 0, reserved: 0, unknown: 0, active: 0, withheld: 10});
    assert.equal(wanting.overlayBinds.length, 10);
    assert.deepEqual(plain(wanting.overlayBinds.map(bind => bind.keys).sort()),
        plain(T.PRESET_ENTRIES.map(item => item.keys).sort()));
    assert.equal(T.statusLabel("withheld"), "Not applied");
});

test("backend-reported overlay binds read Active and file entries keep precedence", () => {
    const loaded = shippedWithIdentities();
    // Hotkeys.binds rows as describeBinds(true) reports a routed policy bind:
    // policy flag set, global submap, hook mechanism, no default identity.
    const actual = T.PRESET_ENTRIES.map(T.overlayBind).map(bind => Object.assign({}, bind, {
        policy: true, submap: "", mechanism: "hook"
    }));
    const result = T.resolvePreset({binds: loaded, actualBinds: actual, ...WANTING});
    assert.ok(result.entries.every(item => item.status === "active" && item.active === true));
    assert.equal(T.statusLabel("active"), "Active");
    // A hand-written file entry owns its chord even if an overlay copy appears.
    const withFile = T.resolvePreset({
        binds: loaded.concat([{keys: "Super+BracketLeft", action: "dispatch", dispatch: "movefocus l"}]),
        actualBinds: actual, ...WANTING
    });
    assert.equal(entry(withFile, "Super+BracketLeft").status, "preset");
    assert.equal(withFile.overlayBinds.length, 9);
    assert.ok(!withFile.overlayBinds.some(bind => T.chordKey(bind.keys) === T.chordKey("Super+BracketLeft")));
});

test("policy rows the backend cannot route never read Active", () => {
    const loaded = shippedWithIdentities();
    const preset = T.PRESET_ENTRIES[0];
    const routed = Object.assign({}, T.overlayBind(preset), {policy: true, submap: "", mechanism: "hook"});
    assert.equal(T.isOverlayEntry(routed, preset), true);
    // Missing hook, inactive submap, native and unknown mechanisms are all
    // present in describeBinds(true) output but must not count as routed.
    for (const mechanism of ["unavailable", "none", "native", "banana", undefined, null]) {
        const row = Object.assign({}, routed, {mechanism});
        assert.equal(T.isOverlayEntry(row, preset), false, String(mechanism));
        const result = T.resolvePreset({
            binds: loaded,
            actualBinds: T.PRESET_ENTRIES.map(item => Object.assign({}, T.overlayBind(item),
                {policy: true, submap: "", mechanism})),
            ...WANTING
        });
        assert.ok(result.entries.every(item => item.active === false && item.status === "withheld"),
            String(mechanism));
        assert.equal(result.counts.active, 0, String(mechanism));
        assert.equal(result.overlayBinds.length, 10,
            "wanting preset still offers the chords for the next apply: " + String(mechanism));
    }
    // A routed mechanism in a named submap is still inactive for the preset.
    assert.equal(T.isOverlayEntry(Object.assign({}, routed, {submap: "resize"}), preset), false);
    const submapped = T.resolvePreset({
        binds: loaded,
        actualBinds: T.PRESET_ENTRIES.map(item => Object.assign({}, T.overlayBind(item),
            {policy: true, submap: "resize", mechanism: "hook"})),
        ...WANTING
    });
    assert.ok(submapped.entries.every(item => item.active === false && item.status === "withheld"));
});

test("manual binds and stale membership never read Active", () => {
    const loaded = shippedWithIdentities();
    const preset = T.PRESET_ENTRIES[0];
    const base = Object.assign({}, T.overlayBind(preset), {submap: "", mechanism: "hook"});
    // A hand-written keybinds.json bind has no policy flag (and no tiling
    // surface); even an exact dispatch pair must not read as the overlay.
    for (const row of [
        Object.assign({}, base),
        Object.assign({}, base, {policy: false}),
        Object.assign({}, base, {policy: true, surface: undefined})
    ]) {
        assert.equal(T.isOverlayEntry(row, preset), false, JSON.stringify(row));
    }
    const manual = T.resolvePreset({
        binds: loaded,
        actualBinds: T.PRESET_ENTRIES.map(item => Object.assign({}, T.overlayBind(item),
            {submap: "", mechanism: "hook"})),
        ...WANTING
    });
    assert.ok(manual.entries.every(item => item.active === false));
    // Positive current policy is required, but the pair must also be exact.
    assert.equal(T.isOverlayEntry(
        Object.assign({}, base, {policy: true, dispatch: "movefocus u"}), preset), false);
    // A routed row only reads Active while supported, opted in, effective
    // and not refused; stale membership after any of those ends is not Active.
    const actual = T.PRESET_ENTRIES.map(item => Object.assign({}, T.overlayBind(item),
        {policy: true, submap: "", mechanism: "hook"}));
    const staleCases = [
        {binds: loaded, actualBinds: actual, supported: true, optIn: false, effective: true, ...SCROLLING},
        {binds: loaded, actualBinds: actual, supported: true, optIn: true, effective: false, ...SCROLLING},
        {binds: loaded, actualBinds: actual, supported: false, optIn: true, effective: true, ...SCROLLING},
        {binds: loaded, actualBinds: actual, refused: true, ...WANTING}
    ];
    for (const input of staleCases) {
        const result = T.resolvePreset(input);
        assert.ok(result.entries.every(item => item.active === false && item.status !== "active"),
            JSON.stringify({optIn: input.optIn, effective: input.effective, supported: input.supported, refused: input.refused}));
    }
    const refused = T.resolvePreset(staleCases[3]);
    assert.ok(refused.entries.every(item => item.status === "withheld"));
});

test("aliases and dispatch spacing still recognize an active preset entry", () => {
    const loaded = shippedWithIdentities().concat([
        {keys: "win+bracketleft", action: "dispatch", dispatch: "movefocus  l"},
        {keys: "META+BRACKETRIGHT", action: "dispatch", dispatch: "movefocus r"},
        {keys: "Super+shift+bracketleft", action: "dispatch", dispatch: "movewindow l"}
    ]);
    const result = T.resolvePreset({binds: loaded, ...WANTING});
    assert.equal(entry(result, "Super+BracketLeft").status, "preset");
    assert.equal(entry(result, "Super+BracketRight").status, "preset");
    assert.equal(entry(result, "Super+Shift+BracketLeft").status, "preset");
    assert.equal(result.counts.preset, 3);
    assert.equal(result.overlayBinds.length, 7);
});

test("a user bind wins over the preset chord and is never applied", () => {
    const loaded = shippedWithIdentities().concat([
        {keys: "Win+BracketRight", action: "exec", command: "everything.exe", description: "Open Everything"},
        {keys: "Super+Apostrophe", action: "global", name: "caelestia:dashboard"}
    ]);
    const result = T.resolvePreset({binds: loaded, ...WANTING});
    const focus = entry(result, "Super+BracketRight");
    assert.equal(focus.status, "yours");
    assert.equal(focus.overlay, false);
    assert.deepEqual(plain(focus.conflicts), [{
        keys: "Super+BracketRight", kind: "user",
        message: "Super+BracketRight already runs your bind Open Everything, so the preset leaves it alone"
    }]);
    assert.equal(entry(result, "Super+Apostrophe").status, "yours");
    assert.equal(result.overlayBinds.length, 8);
    assert.ok(result.summary.some(line => line.includes("stay exactly as they are")));
    const both = T.resolvePreset({
        binds: loaded.concat([{keys: "Super+BracketRight", action: "dispatch", dispatch: "movefocus r"}]),
        ...WANTING
    });
    assert.equal(entry(both, "Super+BracketRight").status, "yours");
    assert.match(entry(both, "Super+BracketRight").conflicts[0].message, /both actions run/);
});

test("an inherited shipped default blocks the chord until remapped in keybinds.json", () => {
    const loaded = shippedWithIdentities().concat([{
        keys: "Super+Backslash", action: "global", name: "caelestia:dashboard",
        identity: "global:caelestia:dashboard@Super+Backslash"
    }]);
    const result = T.resolvePreset({binds: loaded, ...WANTING});
    const promote = entry(result, "Super+Backslash");
    assert.equal(promote.status, "shipped");
    assert.equal(promote.overlay, false);
    assert.match(promote.conflicts[0].message, /inherited shipped default/);
    assert.match(promote.conflicts[0].message, /Remap or disable that default in keybinds\.json before the preset can apply/);
    assert.equal(result.overlayBinds.length, 9);
    const both = T.resolvePreset({
        binds: loaded.concat([{keys: "Super+Backslash", action: "dispatch", dispatch: "layoutmsg promote"}]),
        ...WANTING
    });
    assert.equal(entry(both, "Super+Backslash").status, "preset");
    assert.match(entry(both, "Super+Backslash").conflicts[0].message, /both actions run/);
});

test("submap binds never block a preset chord", () => {
    const loaded = shippedWithIdentities().concat([
        {keys: "Super+BracketLeft", action: "exec", command: "resize.exe", submap: "resize"}
    ]);
    const result = T.resolvePreset({binds: loaded, ...WANTING});
    const focus = entry(result, "Super+BracketLeft");
    assert.equal(focus.status, "withheld");
    assert.equal(focus.submapBinds, 1);
    assert.equal(result.overlayBinds.length, 10);
});

test("an unavailable hook reports every chord unknown and applies nothing", () => {
    const result = T.resolvePreset({available: false, binds: [], ...WANTING});
    assert.equal(result.available, false);
    assert.ok(result.entries.every(item => item.status === "unknown" && item.overlay === false));
    assert.deepEqual(plain(result.overlayBinds), []);
    assert.match(result.summary[0], /could not read the active keybinds/);
    assert.equal(T.statusLabel("unknown"), "Not checked");
});

test("an unsupported backend previews only and applies nothing", () => {
    const result = T.resolvePreset({binds: shippedWithIdentities(), supported: false, optIn: true, effective: true, ...SCROLLING});
    assert.equal(result.supported, false);
    assert.ok(result.entries.every(item => item.status === "free"));
    assert.deepEqual(plain(result.overlayBinds), []);
    assert.ok(result.summary.some(line => line.includes("cannot apply tiling shortcut binds")));
    assert.ok(result.summary.some(line => line.includes("grabs no keys")));
});

test("ineffective tiling blocks activation with the exact reason", () => {
    const loaded = shippedWithIdentities();
    const cases = [
        [{tilingStatus: "disabled", tilingLayout: "scrolling"}, /Tiling is off/],
        [{tilingStatus: "observing", tilingLayout: "scrolling"}, /not in interactive mode/],
        [{tilingStatus: "refused", tilingLayout: "scrolling"}, /Tiling is refused/],
        [{tilingStatus: "tiling", tilingLayout: "dwindle"}, /Layout is Dwindle, not Scrolling/],
        [{tilingStatus: "tiling", tilingLayout: "master"}, /Layout is Master, not Scrolling/],
        [{tilingStatus: "", tilingLayout: ""}, /Interactive Scrolling tiling is not active/]
    ];
    for (const [state, pattern] of cases) {
        const result = T.resolvePreset({binds: loaded, supported: true, optIn: true, effective: false, ...state});
        assert.deepEqual(plain(result.overlayBinds), [], JSON.stringify(state));
        assert.ok(result.summary.some(line => pattern.test(line)), JSON.stringify(state));
    }
});

test("a refused overlay reads withheld with an honest summary", () => {
    const result = T.resolvePreset({binds: shippedWithIdentities(), refused: true, actualBinds: [], ...WANTING});
    assert.ok(result.entries.every(item => item.status === "withheld"));
    assert.ok(result.summary.some(line => line.includes("backend refused the tiling shortcut binds")));
    assert.ok(result.summary.some(line => line.includes("Windows surface shortcuts are unchanged")));
});

test("reload is idempotent and pasting file entries turns free chords preset", () => {
    const loaded = shippedWithIdentities();
    const first = T.resolvePreset({binds: loaded, ...WANTING});
    assert.deepEqual(plain(T.resolvePreset({binds: loaded, ...WANTING})), plain(first));
    const pasted = loaded.concat(T.PRESET_ENTRIES.map(T.bindObject));
    const second = T.resolvePreset({binds: pasted, ...WANTING});
    assert.ok(second.entries.every(item => item.status === "preset"));
    assert.deepEqual(plain(second.overlayBinds), []);
    const reverted = T.resolvePreset({binds: loaded, ...WANTING});
    assert.deepEqual(plain(reverted), plain(first));
});

test("the preview path writes nothing and WindowsSurfaces owns the only overlay call", () => {
    const codeOf = source => source.split("\n").filter(line => !line.trim().startsWith("//")).join("\n");
    for (const source of [presetSource, facade]) {
        const code = codeOf(source);
        assert.doesNotMatch(code, /setPolicyBinds|clearPolicyBinds|FileView|Process\b|writeFile|Registry|HKEY_/);
    }
    assert.match(facade, /Controller\.tryLoadedBinds\(Native\.Hotkeys\)/,
        "preview reads loaded binds through the controller validation");
    assert.match(facade, /Native\.Hotkeys\["binds"\]/);
    assert.match(facade, /WindowsSurfaces\.tilingActivation/);
    assert.match(facade, /function onResolutionChanged\(\): void \{ root\.schedule\(\); \}/);
    assert.match(facade, /function onAboutToQuit\(\): void \{ root\.stop\(\); \}/);
    assert.doesNotMatch(facade, /copyPayload|clipboardText|setEnabled|tilingShortcuts\.enabled/);
    assert.match(surfacesFacade, /function setTilingActivate\(value: bool\): void \{/);
    assert.match(surfacesFacade, /delete current\.enabled;/);
    assert.match(surfacesFacade, /current\.activate = value === true;/);
    assert.match(surfacesFacade, /tilingActivation: root\.tilingActivation/);
    assert.match(shell, /property: "tilingStatus"\s+value: Tiling\.status/);
    assert.match(shell, /property: "tilingLayout"\s+value: Tiling\.layout/);
    assert.match(page, /SectionHeader \{\s+text: Tr\.tr\("Tiling shortcuts"\)/);
    assert.match(page, /WindowsSurfaces\.setTilingActivate\(checked\)/);
    assert.match(page, /checked: WindowsSurfaces\.tilingActivation/);
    assert.doesNotMatch(page, /clipboardText|copyPayload|WindowsTilingShortcuts\.preview|canCopy/);
    assert.doesNotMatch(page, /setPolicyBinds|clearPolicyBinds/);
    assert.equal(sources["windows/services/keybinds/TilingShortcutPreset.js"], "services/TilingShortcutPreset.js");
    assert.equal(sources["windows/services/keybinds/WindowsTilingShortcuts.qml"], "services/WindowsTilingShortcuts.qml");
    assert.equal(sources["windows/services/keybinds/WindowsSurfaces.qml"], "services/WindowsSurfaces.qml");
});
