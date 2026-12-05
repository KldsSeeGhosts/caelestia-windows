const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const root = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(root, file), "utf8").replace(/\r\n/g, "\n");
const shell = read("windows/shell/shell.qml");
const toaster = read("windows/shell/adapters/ipc/ToasterIpc.qml");

function targetBlock(target) {
    const match = shell.match(new RegExp(String.raw`IpcHandler \{\n        target: "${target}"\n([\s\S]*?)\n    \}`));
    assert.ok(match, `missing ${target} IPC target`);
    return match[1];
}

test("upstream IPC mutations keep upstream void return contracts", () => {
    const drawers = targetBlock("drawers");
    assert.match(drawers, /function toggle\(drawer: string\): void/);
    assert.doesNotMatch(drawers, /function toggle\(drawer: string\): bool/);

    const mpris = targetBlock("mpris");
    for (const name of ["play", "pause", "playPause", "next", "previous", "stop"])
        assert.match(mpris, new RegExp(String.raw`function ${name}\(\): void`));

    assert.match(targetBlock("audio"), /function cycleOutput\(\): void/);
    assert.match(targetBlock("nexus"), /function open\(\): void/);
    assert.match(targetBlock("windowinfo"), /function open\(\): bool/);
    assert.match(targetBlock("windowinfo"), /function close\(\): bool/);
    assert.match(targetBlock("windowinfo"), /function isOpen\(\): string/);
    for (const name of ["info", "success", "warn", "error"])
        assert.match(toaster, new RegExp(String.raw`function ${name}\(title: string, message: string, icon: string\): void`));
});

test("drawer and MPRIS public surface matches the staged Windows backend", () => {
    assert.match(shell, /return \["launcher", "dashboard", "session", "sidebar", "utilities", "osd", "bar", "quota"\]/);
    assert.match(shell, /"playbackState", "isPlaying", "canPlay", "canPause", "canSeek", "canGoNext", "canGoPrevious"/);
});

function body(source, name) {
    const match = source.match(new RegExp(String.raw`^([ ]+)function ${name}\(([^)]*)\): \w+ (\{[\s\S]*?\n\1\})`, "m"));
    assert.ok(match, `missing ${name} function`);
    return `function ${name}(${match[2].replace(/: \w+/g, "")}) ${match[3]}`;
}

test("launcher shortcut closes the open screen before opening on the cursor screen", () => {
    const shortcuts = read("windows/shell/adapters/daemons/Shortcuts.qml");
    const handler = shortcuts.match(/name: "launcher"\n[\s\S]*?onReleased: (\{[\s\S]*?\n        \})/);
    assert.ok(handler, "missing launcher shortcut release handler");

    const screens = [{name: "A"}, {name: "B"}];
    const states = new Map(screens.map(screen => [screen, {launcher: false}]));
    let cursor = "B";
    const root = {launcherInterrupted: false, logState() {}};
    const context = vm.createContext({
        root,
        Quickshell: {screens},
        ShellState: {forScreen: screen => states.get(screen)},
        Native: {Input: {cursorScreenForFocus: () => cursor}},
        Hypr: {focusedMonitor: null}
    });
    vm.runInContext(`${body(shortcuts, "screenState")}\nfunction release() ${handler[1]}`, context);
    root.screenState = context.screenState;
    const launchers = () => screens.map(screen => states.get(screen).launcher);

    context.release();
    assert.deepEqual(launchers(), [false, true], "opens on B");

    cursor = "A";
    root.launcherInterrupted = true;
    context.release();
    assert.deepEqual(launchers(), [false, true], "interrupted release leaves B open");
    assert.equal(root.launcherInterrupted, false);

    context.release();
    assert.deepEqual(launchers(), [false, false], "closes B without opening A");
    context.release();
    assert.deepEqual(launchers(), [true, false], "next release opens on A");

    states.get(screens[1]).launcher = true;
    context.release();
    assert.deepEqual(launchers(), [false, false], "closes both if both were open");
});

test("focus guard dismissal closes the drawer through its screen state", () => {
    const guard = shell.match(/WindowsFocusGuard \{\n([\s\S]*?)\n            \}/);
    assert.ok(guard, "missing drawer focus guard");
    const handler = guard[1].match(/onDismissRequested: (\{[\s\S]*?\n                \})/);
    assert.ok(handler, "missing drawer dismissal handler");
    const screenState = {launcher: true, session: true};
    vm.runInNewContext(`(() => ${handler[1]})()`, {content: {screenState}});
    assert.deepEqual(screenState, {launcher: false, session: false});
});

test("drawer toggles return nothing and media playback and capabilities are public", () => {
    const state = {
        quota: false,
        quotaOpens: 0,
        openQuotaInteractively() {
            this.quota = true;
            this.quotaOpens++;
        }
    };
    const root = {
        ipcDrawerState: () => state,
        ipcDrawerNames: () => ["quota"],
        ipcActivePlayer: () => ({
            canSeek: true, shuffle: false, loopState: 2, shuffleSupported: true, loopSupported: true,
            canControl: true, canTogglePlaying: true, trackArtists: "Fixture artist",
            dbusName: "private", desktopEntry: "private", uniqueId: 4, trackArtUrl: "private", metadata: {}
        })
    };
    const context = vm.createContext({root, Players: {canStop: () => false}});
    vm.runInContext([body(shell, "ipcSetDrawer"), body(targetBlock("drawers"), "toggle"),
        body(targetBlock("mpris"), "getActive")].join("\n"), context);
    context.ipcDrawerNames = root.ipcDrawerNames;
    context.ipcDrawerState = root.ipcDrawerState;
    root.ipcSetDrawer = context.ipcSetDrawer;
    assert.equal(context.toggle("quota"), undefined);
    assert.equal(state.quota, true);
    assert.equal(state.quotaOpens, 1, "an IPC open requests interactive quota");
    assert.equal(context.toggle("quota"), undefined);
    assert.equal(state.quota, false);
    assert.equal(state.quotaOpens, 1, "an IPC close does not request focus");
    assert.equal(context.getActive("canSeek"), "true");
    assert.equal(context.getActive("shuffle"), "false");
    assert.equal(context.getActive("loopState"), "2");
    assert.equal(context.getActive("canStop"), "false");
    for (const prop of ["shuffleSupported", "loopSupported", "canControl", "canTogglePlaying"])
        assert.equal(context.getActive(prop), "true");
    assert.equal(context.getActive("trackArtists"), "Fixture artist");
    for (const prop of ["dbusName", "desktopEntry", "uniqueId", "trackArtUrl", "metadata"])
        assert.equal(context.getActive(prop), "Invalid property");
});

test("Nexus toggle reports success when opening and closing, while open stays void", () => {
    const factory = {
        windowCount: 0,
        create() { this.windowCount++; return {}; },
        closeAll() { this.windowCount = 0; }
    };
    const root = {parityEnabled: true};
    const context = vm.createContext({root, Nexus: {WindowFactory: factory}});
    vm.runInContext([body(shell, "openNexus"), body(targetBlock("nexus"), "open"),
        body(targetBlock("nexus"), "toggle")].join("\n"), context);
    root.openNexus = context.openNexus;
    assert.equal(context.toggle(), true);
    assert.equal(factory.windowCount, 1);
    assert.equal(context.toggle(), true);
    assert.equal(factory.windowCount, 0);
    assert.equal(context.open(), undefined);
    assert.equal(factory.windowCount, 1);
    root.parityEnabled = false;
    assert.equal(context.toggle(), false);
    assert.equal(factory.windowCount, 1);
});

test("QML IPC code does not use Object.hasOwn, which QJSEngine lacks", () => {
    for (const file of ["windows/shell/shell.qml", "windows/shell/adapters/ipc/ToasterIpc.qml"])
        assert.doesNotMatch(read(file), /Object\.hasOwn\s*\(/);
    assert.match(toaster, /Object\.prototype\.hasOwnProperty\.call\(types, kind\)/);
});

test("Windows-only IPC extensions are documented separately from upstream parity", () => {
    const docs = read("windows/docs/KEYBINDS.md");
    assert.match(docs, /core upstream targets keep upstream's return contracts/);
    assert.match(docs, /Windows-only extensions are explicit/);
    assert.match(docs, /includes `bar` and `quota`/);
});
