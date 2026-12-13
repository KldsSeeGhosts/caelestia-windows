// Headless checks of the native surface policy (issue #199).
// Run: node --test windows/tests/SurfacePolicy.test.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const repo = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(repo, file), "utf8");
const P = vm.runInNewContext(
    read("windows/services/keybinds/SurfacePolicy.js").replace(/^\.pragma library\s*/, "")
    + "\n;({SURFACES, MEDIA_KEYS, RESERVED, ELEVATED_NOTE, normalizeChord, normalizePolicy, defaultPolicy,"
    + " explicitUserBinds, reservedReason, resolve, applyToBinds})");
const shipped = JSON.parse(read("defaults/windows/keybinds.json")).binds;
const plain = value => JSON.parse(JSON.stringify(value));

const READY = {shell: "running", launcher: "ready", sidebar: "ready", utilities: "ready", session: "ready", fileManager: "ready"};
const ALL_CAELESTIA = {start: "caelestia", search: "caelestia", notifications: "caelestia",
    quickSettings: "caelestia", widgets: "off", fileManager: "caelestia", powerMenu: "caelestia"};
const ALL_WINDOWS = {start: "windows", search: "windows", notifications: "windows",
    quickSettings: "windows", widgets: "windows", fileManager: "windows", powerMenu: "windows"};

function run(policy, readiness = READY, userBinds = shipped) {
    return P.resolve({policy, readiness, userBinds, defaultBinds: shipped});
}
function effective(policy, readiness = READY, userBinds = shipped) {
    return plain(P.applyToBinds(userBinds, run(policy, readiness, userBinds)));
}
function on(table, chord) {
    return table.filter(bind => P.normalizeChord(bind.keys) === P.normalizeChord(chord));
}
function status(result, id) {
    return result.surfaces.find(entry => entry.id === id);
}

test("chords normalize aliases and modifier order", () => {
    assert.equal(P.normalizeChord("win+s"), "Super+S");
    assert.equal(P.normalizeChord("Shift+Meta+space"), "Shift+Super+Space");
    assert.equal(P.normalizeChord("control+esc"), "Ctrl+Escape");
    assert.equal(P.normalizeChord("Logo"), "Super");
    assert.equal(P.normalizeChord("Super+A+B"), "");
    assert.equal(P.normalizeChord(""), "");
    assert.equal(P.normalizeChord(null), "");
});

test("fresh defaults keep today's behavior and the shipped table unchanged in effect", () => {
    assert.deepEqual(plain(P.defaultPolicy()), {start: "caelestia", search: "windows",
        notifications: "caelestia", quickSettings: "windows", widgets: "windows", fileManager: "windows", powerMenu: "windows"});
    const table = effective({});
    assert.deepEqual(on(table, "Super").map(b => [b.name, b.onRelease, b.surface]),
        [["caelestia:launcher", true, "start"]]);
    assert.deepEqual(on(table, "Super+N").map(b => b.name), ["caelestia:sidebar"]);
    for (const chord of ["Super+S", "Super+Q", "Super+A", "Super+W", "Super+E", "Super+X"])
        assert.equal(on(table, chord).length, 0, `${chord} stays native`);
    // Non-surface defaults are untouched.
    assert.equal(on(table, "Super+Shift+Space").length, 1);
    assert.equal(on(table, "Super+L").length, 0, "Win+L is never a shipped Caelestia bind");
    assert.equal(on(table, "Super+Shift+L").length, 0, "the opt-in lock chord is not a shipped default");
    assert.equal(table.length, shipped.length + 1, "Ctrl+Escape joins the Start surface");
});

test("each surface switches between modes and switch-back leaves no stale binds", () => {
    const base = effective({});
    for (const entry of P.SURFACES) {
        for (const mode of entry.modes) {
            const table = effective({[entry.id]: mode});
            const owned = table.filter(bind => bind.surface === entry.id);
            if (mode === "windows") {
                assert.equal(owned.length, 0, `${entry.id} windows owns nothing`);
                for (const chord of entry.chords)
                    assert.equal(on(table, chord).length, 0, `${entry.id} ${chord} is native`);
            } else {
                assert.deepEqual(plain(owned.map(b => b.keys).sort()), plain(entry.chords.map(P.normalizeChord).sort()));
                for (const chord of entry.chords)
                    assert.equal(on(table, chord).length, 1, `${entry.id} ${chord} fires once`);
            }
            // Re-applying the default policy over the switched table restores
            // the fresh state exactly.
            const back = plain(P.applyToBinds(table, run({}, READY, table)));
            assert.deepEqual(back, base, `${entry.id} ${mode} switch-back`);
        }
    }
});

test("stop, start-up and reload leave no surface binds behind", () => {
    const active = effective(ALL_CAELESTIA);
    assert.ok(active.some(bind => bind.surface));
    for (const readiness of [{shell: "stopped"}, {shell: "starting"}, {}, undefined]) {
        const table = plain(P.applyToBinds(active, P.resolve({policy: ALL_CAELESTIA, readiness,
            userBinds: active, defaultBinds: shipped})));
        assert.equal(table.filter(bind => bind.surface).length, 0);
        for (const entry of P.SURFACES)
            for (const chord of entry.chords)
                assert.equal(on(table, chord).length, 0, `${chord} native while ${readiness?.shell}`);
    }
    // Reload: resolving the active table again is idempotent.
    const again = plain(P.applyToBinds(active, run(ALL_CAELESTIA, READY, active)));
    assert.deepEqual(again, active);
});

test("readiness gates each surface separately", () => {
    const result = run(ALL_CAELESTIA, {shell: "running", launcher: "starting", sidebar: "unavailable",
        utilities: "ready", session: "ready"});
    assert.equal(status(result, "start").effectiveMode, "windows");
    assert.match(status(result, "start").reason, /Waiting for the Caelestia launcher/);
    assert.equal(status(result, "search").effectiveMode, "windows");
    assert.match(status(result, "notifications").reason, /unavailable/);
    assert.equal(status(result, "quickSettings").effectiveMode, "caelestia");
    assert.equal(status(result, "widgets").effectiveMode, "off");
    assert.equal(status(result, "fileManager").effectiveMode, "windows");
    assert.deepEqual(plain(result.binds.map(b => b.surface).sort()), ["powerMenu", "quickSettings", "widgets"]);
    assert.match(status(run(ALL_CAELESTIA, {shell: "stopped"}), "widgets").reason, /not running/);
    assert.match(status(run(ALL_CAELESTIA, {shell: "starting"}), "start").reason, /starting/);
});

test("Win+E file-manager routing is opt-in, readiness-gated and conflict-aware", () => {
    const active = run({fileManager: "caelestia"}, READY);
    assert.deepEqual(plain(active.binds.filter(bind => bind.surface === "fileManager")), [{
        keys: "Super+E",
        action: "global",
        name: "caelestia:fileManager",
        surface: "fileManager",
        description: "Open the preferred file manager instead of File Explorer"
    }]);
    assert.equal(status(active, "fileManager").effectiveMode, "caelestia");

    for (const [value, pattern] of [["takeover-off", /not taking over/], ["arke-unavailable", /Arke is not enabled or available/]]) {
        const gated = run({fileManager: "caelestia"}, Object.assign({}, READY, {fileManager: value}));
        assert.equal(gated.binds.some(bind => bind.keys === "Super+E"), false, value);
        assert.equal(status(gated, "fileManager").effectiveMode, "windows", value);
        assert.match(status(gated, "fileManager").reason, pattern, value);
    }

    const user = shipped.concat([{keys: "Win+E", action: "exec", command: "everything.exe", description: "Open Everything"}]);
    const conflicted = run({fileManager: "caelestia"}, READY, user);
    assert.equal(conflicted.binds.some(bind => bind.surface === "fileManager"), false);
    assert.equal(status(conflicted, "fileManager").effectiveMode, "user");
    assert.match(status(conflicted, "fileManager").collisions[0].message, /Super\+E runs Open Everything/);
});

test("an explicit user bind wins over the surface policy and explains the collision", () => {
    const user = shipped.concat([
        {keys: "Win+S", action: "exec", command: "everything.exe", description: "Open Everything"},
        {keys: "Super+A", action: "global", name: "caelestia:utilities"}
    ]);
    const result = run({search: "caelestia", quickSettings: "windows"}, READY, user);
    const search = status(result, "search");
    assert.deepEqual(plain(search.collisions), [{chord: "Super+S", kind: "user",
        message: "Your keybind Super+S runs Open Everything, so it overrides the Search setting"}]);
    assert.equal(search.effectiveMode, "caelestia", "Super+Q still opens launcher search");
    const quick = status(result, "quickSettings");
    assert.equal(quick.collisions.length, 1);
    assert.match(quick.collisions[0].message, /overrides the Quick Settings setting/);

    const table = plain(P.applyToBinds(user, result));
    assert.deepEqual(on(table, "Super+S").map(b => b.command), ["everything.exe"]);
    assert.deepEqual(on(table, "Super+Q").map(b => b.surface), ["search"]);
    assert.deepEqual(on(table, "Super+A").map(b => b.name), ["caelestia:utilities"]);
});

test("a user bind that already targets the surface is not duplicated", () => {
    const user = shipped.concat([{keys: "Super+A", action: "global", name: "caelestia:utilities"}]);
    const result = run({quickSettings: "caelestia"}, READY, user);
    assert.equal(status(result, "quickSettings").collisions.length, 0);
    assert.equal(on(plain(P.applyToBinds(user, result)), "Super+A").length, 1);
});

test("a user who rebinds every surface chord sees the surface as user-owned", () => {
    const user = [{keys: "Super+X", action: "exec", command: "a.exe"}];
    const result = run({powerMenu: "caelestia"}, READY, user);
    assert.equal(status(result, "powerMenu").effectiveMode, "user");
    assert.equal(result.binds.filter(b => b.surface === "powerMenu").length, 0);
});

test("a matching entry in the supplied defaults ignores description edits", () => {
    assert.equal(P.explicitUserBinds(shipped, shipped).length, 0);
    const seeded = plain(shipped).map(bind => Object.assign(bind, {description: "edited text"}));
    assert.equal(P.explicitUserBinds(seeded, shipped).length, 0);
    const edited = plain(shipped);
    edited.find(bind => bind.keys === "Super+N").name = "caelestia:dashboard";
    assert.deepEqual(P.explicitUserBinds(edited, shipped).map(b => b.keys), ["Super+N"]);
    // Submap binds never collide with global surface chords.
    assert.equal(P.explicitUserBinds([{keys: "Super+S", action: "exec", command: "x", submap: "resize"}], []).length, 0);
});

test("reserved Windows, IME, accessibility, Lock and Task Manager chords are protected", () => {
    for (const chord of ["Ctrl+Alt+Del", "Win+L", "Ctrl+Shift+Esc", "Win+Space", "Alt+Shift",
        "Win+Period", "Win+U", "Ctrl+Win+Enter", "Win+Plus", "Win+H", "Super+Shift+Space"])
        assert.notEqual(P.reservedReason(chord), "", chord);
    const claimed = new Set(P.SURFACES.flatMap(entry => entry.chords.map(P.normalizeChord)));
    for (const entry of P.RESERVED)
        assert.ok(!claimed.has(P.normalizeChord(entry.chord)), `${entry.chord} is never a surface chord`);
    for (const readiness of [READY, {shell: "stopped"}]) {
        for (const policy of [ALL_CAELESTIA, ALL_WINDOWS, {}]) {
            const result = run(policy, readiness);
            for (const bind of result.binds)
                assert.equal(P.reservedReason(bind.keys), "", bind.keys);
            for (const item of result.release)
                assert.equal(P.reservedReason(item.keys), "", item.keys);
            const table = plain(P.applyToBinds(shipped, result));
            assert.equal(on(table, "Super+L").length, 0, "Win+L stays unbound");
            assert.equal(on(table, "Super+Shift+L").length, 0, "no session lock bind exists while the feature is off");
            assert.equal(on(table, "Super+Shift+Space").length, 1, "elevated fallback survives");
        }
    }
});

test("applyToBinds round-trips tiling surface binds and removes them on switch-back", () => {
    const tilingBind = {
        keys: "Super+BracketLeft", action: "dispatch", dispatch: "movefocus l",
        surface: "tiling", description: "Focus column left"
    };
    const withTiling = plain(P.applyToBinds(shipped, {binds: [tilingBind], release: []}));
    assert.equal(on(withTiling, "Super+BracketLeft").length, 1);
    assert.deepEqual(plain(P.applyToBinds(withTiling, {binds: [tilingBind], release: []})), withTiling,
        "reapplying the same tiling policy is idempotent");
    const without = plain(P.applyToBinds(withTiling, {binds: [], release: []}));
    assert.equal(on(without, "Super+BracketLeft").length, 0, "switch-back removes tiling binds");
    assert.equal(without.filter(bind => bind.surface).length, 0);
});

test("invalid modes fall back with a warning and Off is Widgets-only", () => {
    const {policy, warnings} = P.normalizePolicy({start: "off", widgets: "caelestia", search: 3, bogus: "x"});
    assert.equal(policy.start, "caelestia");
    assert.equal(policy.widgets, "windows");
    assert.equal(policy.search, "windows");
    assert.equal(warnings.length, 4);
    assert.deepEqual(plain(P.normalizePolicy(null).policy), plain(P.defaultPolicy()));
    assert.deepEqual(plain(P.normalizePolicy([]).policy), plain(P.defaultPolicy()));
    for (const entry of P.SURFACES)
        assert.equal(entry.modes.includes("off"), entry.id === "widgets", entry.id);
    assert.deepEqual(P.SURFACES.find(e => e.id === "powerMenu").defaultMode, "windows");
});

test("the elevated-window note names the registered fallback that ships", () => {
    assert.match(P.ELEVATED_NOTE, /Super\+Shift\+Space/);
    const fallback = shipped.find(bind => bind.keys === "Super+Shift+Space");
    assert.equal(fallback.register, true);
    assert.equal(fallback.name, "caelestia:launcher");
});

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

const HARDWARE_MEDIA_KEYS = [
    ["mediaToggle", "XF86AudioPlay", "global:caelestia:mediaToggle@XF86AudioPlay"],
    ["mediaNext", "XF86AudioNext", "global:caelestia:mediaNext@XF86AudioNext"],
    ["mediaPrev", "XF86AudioPrev", "global:caelestia:mediaPrev@XF86AudioPrev"],
    ["mediaStop", "XF86AudioStop", "global:caelestia:mediaStop@XF86AudioStop"],
    ["volumeUp", "XF86AudioRaiseVolume", "global:caelestia:volumeUp"],
    ["volumeDown", "XF86AudioLowerVolume", "global:caelestia:volumeDown"],
    ["volumeMute", "XF86AudioMute", "global:caelestia:volumeMute@XF86AudioMute"]
];

const NON_HARDWARE_MEDIA_CHORDS = [
    "Ctrl+Super+Space",
    "Ctrl+Super+Equal",
    "Ctrl+Super+Minus",
    "Ctrl+Super+Backspace",
    "Super+Shift+M"
];

test("hardware multimedia key normalization preserves exact XF86 names", () => {
    for (const [, key] of HARDWARE_MEDIA_KEYS) {
        assert.equal(P.normalizeChord(key.toLowerCase()), key);
        assert.equal(P.normalizeChord(key), key);
    }
});

test("incapable hardware multimedia keys are released by exact identity while non-hardware chords stay intact", () => {
    const loaded = shippedWithIdentities();
    const result = P.resolve({policy: {}, readiness: READY, userBinds: loaded, defaultBinds: loaded});
    for (const [id, key, identity] of HARDWARE_MEDIA_KEYS) {
        assert.deepEqual(
            plain(result.release.filter(item => item.keys === key)),
            [{keys: key, identity}],
            `${key} released with exact shipped identity`
        );
        const statusEntry = result.mediaKeys.find(entry => entry.id === id);
        assert.equal(statusEntry.capable, false);
        assert.equal(statusEntry.released, true);
    }
    const table = plain(P.applyToBinds(loaded, result));
    for (const [, key] of HARDWARE_MEDIA_KEYS)
        assert.equal(on(table, key).length, 0, `${key} released back to Windows`);
    for (const chord of NON_HARDWARE_MEDIA_CHORDS)
        assert.equal(on(table, chord).length, 1, `non-hardware chord ${chord} stays intact`);
    // Surface policy still resolves normally alongside hardware media releases.
    assert.deepEqual(on(table, "Super").map(b => [b.name, b.onRelease, b.surface]),
        [["caelestia:launcher", true, "start"]]);
    assert.deepEqual(on(table, "Super+N").map(b => b.name), ["caelestia:sidebar"]);
});

test("capable hardware multimedia keys are reclaimed selectively and Stop stays released when incapable", () => {
    const loaded = shippedWithIdentities();
    const cases = [
        {caps: {volumeMute: true}, kept: ["XF86AudioMute"]},
        {caps: {volumeUp: true, volumeDown: true, volumeMute: true},
            kept: ["XF86AudioRaiseVolume", "XF86AudioLowerVolume", "XF86AudioMute"]},
        {caps: {mediaToggle: true, mediaNext: true, mediaPrev: true, mediaStop: false},
            kept: ["XF86AudioPlay", "XF86AudioNext", "XF86AudioPrev"]},
        {caps: {mediaToggle: true, mediaNext: true, mediaPrev: true, mediaStop: false,
            volumeUp: true, volumeDown: true, volumeMute: true},
            kept: ["XF86AudioPlay", "XF86AudioNext", "XF86AudioPrev",
                "XF86AudioRaiseVolume", "XF86AudioLowerVolume", "XF86AudioMute"]}
    ];
    for (const item of cases) {
        const result = P.resolve({
            policy: {},
            readiness: READY,
            userBinds: loaded,
            defaultBinds: loaded,
            mediaCapabilities: item.caps
        });
        const table = plain(P.applyToBinds(loaded, result));
        for (const [, key] of HARDWARE_MEDIA_KEYS) {
            const expectedCount = item.kept.includes(key) ? 1 : 0;
            assert.equal(on(table, key).length, expectedCount, `${key} count under ${JSON.stringify(item.caps)}`);
        }
        for (const chord of NON_HARDWARE_MEDIA_CHORDS)
            assert.equal(on(table, chord).length, 1, `${chord} never released`);
    }
    // A starting or stopped shell never claims hardware keys even when capabilities are true.
    for (const readiness of [{shell: "starting"}, {shell: "stopped"}]) {
        const result = P.resolve({
            policy: {},
            readiness,
            userBinds: loaded,
            defaultBinds: loaded,
            mediaCapabilities: {mediaToggle: true, volumeUp: true, volumeMute: true}
        });
        for (const [, key] of HARDWARE_MEDIA_KEYS)
            assert.ok(result.release.some(spec => spec.keys === key), `${key} released while ${readiness.shell}`);
    }
});

test("explicit user binds, submaps, modified chords and mismatched combos are never released", () => {
    const loaded = shippedWithIdentities();
    // Explicit override replacing the shipped XF86AudioPlay bind (no default identity).
    const overridden = loaded.map(bind => bind.keys === "XF86AudioPlay"
        ? {keys: "XF86AudioPlay", action: "global", name: "caelestia:mediaToggle"}
        : bind);
    // Custom user exec on XF86AudioStop alongside defaults, plus submap and modified chord.
    const withExtras = overridden.concat([
        {keys: "XF86AudioStop", action: "exec", command: "stop-app.exe"},
        {keys: "Ctrl+XF86AudioPlay", action: "global", name: "caelestia:mediaToggle",
            identity: "global:caelestia:mediaToggle@XF86AudioPlay"},
        {keys: "XF86AudioNext", action: "global", name: "caelestia:mediaNext",
            identity: "global:caelestia:mediaNext@XF86AudioNext", submap: "media"}
    ]);
    const defaults = withExtras.filter(bind => typeof bind.identity === "string" && bind.identity !== "");
    const result = P.resolve({policy: {}, readiness: READY, userBinds: withExtras, defaultBinds: defaults});

    // Overridden XF86AudioPlay has no identity so no release selector is emitted for it.
    assert.equal(result.release.some(spec => spec.keys === "XF86AudioPlay"), false);
    const table = plain(P.applyToBinds(withExtras, result));
    assert.equal(on(table, "XF86AudioPlay").length, 1, "explicit user override on XF86AudioPlay survives");
    assert.deepEqual(on(table, "XF86AudioStop").map(b => b.command), ["stop-app.exe"],
        "explicit user bind on XF86AudioStop survives while shipped default is released");
    assert.equal(on(table, "Ctrl+XF86AudioPlay").length, 1, "modified chord is untouched");
    assert.equal(table.filter(b => b.keys === "XF86AudioNext" && b.submap === "media").length, 1,
        "submap bind is untouched");
    // Standalone user table with no inherited identities releases zero hardware media keys.
    const standalone = HARDWARE_MEDIA_KEYS.map(([, key]) => ({keys: key, action: "global", name: "caelestia:mediaStop"}));
    const standaloneResult = P.resolve({policy: {}, readiness: READY, userBinds: standalone, defaultBinds: []});
    assert.equal(standaloneResult.release.length, 0);
});
