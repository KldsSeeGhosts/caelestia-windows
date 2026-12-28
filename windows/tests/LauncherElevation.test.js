// Launcher elevation UX (#197): discoverable hints and menu, disabled reasons,
// terminal identity, request states, duplicate suppression and async app info.
// Run: node --test windows/tests/LauncherElevation.test.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const repo = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(repo, file), "utf8").replace(/\r\n/g, "\n");
const plain = value => JSON.parse(JSON.stringify(value));

function load(file, names) {
    const source = read(file).replace(/^\.pragma library\s*/m, "");
    return vm.runInNewContext(`${source}\n;({ ${names.join(", ")} })`, {});
}

const E = load("windows/services/apps/ElevationLogic.js", [
    "terminalIdentity", "inlineSudoShell", "inlineSudoSpec", "launchInlineSudo", "isMenuKey", "isCtrlShiftEnter",
    "adminAvailability", "mergeAppInfo", "isInfoStale", "makeGate", "gateDecision", "elevate",
    "selectedHint", "adminWindowLabel", "SETTLE_MS"
]);
const L = load("windows/shell/adapters/modules/launcher/LauncherActivation.js", ["resolveMenu", "resolve"]);
const S = load("windows/services/apps/ShellActionSchema.js", ["captureLauncherSession", "dismissLauncherSession"]);

const appItem = read("windows/shell/adapters/modules/launcher/items/AppItem.qml");
const content = read("windows/shell/adapters/modules/launcher/Content.qml");
const contentList = read("windows/shell/adapters/modules/launcher/ContentList.qml");
const appInfo = read("windows/shell/adapters/modules/nexus/pages/apps/AppInfo.qml");

const keys = {
    returnKey: 0x01000004, enterKey: 0x01000005, menuKey: 0x01000055, f10Key: 0x01000039,
    controlModifier: 0x04000000, shiftModifier: 0x02000000, altModifier: 0x08000000, keypadModifier: 0x20000000
};

test("terminal identity comes from the launched executable, not the label", () => {
    const cases = [
        [{ id: "Microsoft.WindowsTerminal_8wekyb3d8bbwe!App", name: "Terminal", command: ["Microsoft.WindowsTerminal_8wekyb3d8bbwe!App"] },
            { kind: "windowsTerminal", label: "Windows Terminal", packaged: true }],
        [{ id: "Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe!App", name: "Terminal Preview",
            execString: "shell:AppsFolder\\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe!App" },
            { kind: "windowsTerminal", label: "Windows Terminal Preview", packaged: true }],
        [{ id: "c:/tools/terminal/windowsterminal.exe", name: "Windows Terminal (portable)", command: ["C:\\Tools\\Terminal\\WindowsTerminal.exe"] },
            { kind: "windowsTerminal", label: "Windows Terminal", packaged: false }],
        [{ id: "pwsh", name: "PowerShell 7 (x64)", command: ["C:/Program Files/PowerShell/7/pwsh.exe", "-WorkingDirectory", "~"] },
            { kind: "pwsh", label: "PowerShell 7", packaged: false }],
        [{ id: "winps", name: "Windows PowerShell", execString: "\"C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe\" -NoLogo" },
            { kind: "windowsPowerShell", label: "Windows PowerShell", packaged: false }],
        [{ id: "cmd", name: "Command Prompt", command: ["C:\\Windows\\System32\\cmd.exe"] },
            { kind: "cmd", label: "Command Prompt", packaged: false }]
    ];
    for (const [entry, expected] of cases) {
        const identity = E.terminalIdentity(entry);
        assert.ok(identity, entry.name);
        assert.equal(identity.kind, expected.kind, entry.name);
        assert.equal(identity.label, expected.label, entry.name);
        assert.equal(identity.packaged, expected.packaged, entry.name);
    }
    // Labels alone never make an identity.
    assert.equal(E.terminalIdentity({ id: "vendor.term", name: "PowerShell 7 Terminal", command: ["C:/Vendor/term.exe"] }), null);
    assert.equal(E.terminalIdentity({ id: "notes", name: "Command Prompt cheatsheet", execString: "notepad.exe cmd.txt" }), null);
    assert.equal(E.terminalIdentity(null), null);
});

test("inline sudo opens the selected shell with its own arguments and directory", () => {
    const pwsh = { id: "pwsh", command: ["C:/Program Files/PowerShell/7/pwsh.exe", "-NoLogo", "-NoExit"], workingDirectory: "D:/Work" };
    assert.deepEqual(plain(E.inlineSudoSpec(pwsh)), {
        verb: "open",
        target: "wt.exe",
        args: ["new-tab", "--", "sudo.exe", "--inline", "C:/Program Files/PowerShell/7/pwsh.exe", "-NoLogo", "-NoExit"],
        workingDir: "D:/Work"
    });
    assert.deepEqual(plain(E.inlineSudoShell(pwsh)), { executable: "C:/Program Files/PowerShell/7/pwsh.exe", label: "PowerShell 7" });
    assert.equal(E.inlineSudoShell({ command: ["powershell.exe"] }).label, "Windows PowerShell");
    assert.equal(E.inlineSudoShell({ command: ["cmd.exe", "/k", "echo hi"] }).label, "Command Prompt");

    // No terminal host or unknown entry gets a substituted Windows PowerShell 5.1.
    for (const entry of [
        { id: "Microsoft.WindowsTerminal_8wekyb3d8bbwe!App", command: ["Microsoft.WindowsTerminal_8wekyb3d8bbwe!App"] },
        { id: "wt", command: ["wt.exe", "-p", "PowerShell"] },
        { id: "alacritty", name: "Terminal", command: ["alacritty.exe"] }
    ]) {
        assert.equal(E.inlineSudoSpec(entry), null, entry.id);
        assert.equal(E.inlineSudoShell(entry), null, entry.id);
    }

    const calls = [];
    const backend = { isInlineSudoEnabled: () => true, launchShellAction: spec => (calls.push(spec), { status: "started" }) };
    const result = E.launchInlineSudo(backend, { id: "wt", command: ["wt.exe"] }, {}, true);
    assert.equal(result.status, "notSupported");
    assert.match(result.error, /specific shell entry/);
    assert.equal(calls.length, 0);
    // The opt-in is still rechecked for shell entries.
    const off = E.launchInlineSudo({ isInlineSudoEnabled: () => false, launchShellAction: () => calls.push("x") }, pwsh, {}, true);
    assert.equal(off.status, "refused");
    assert.equal(calls.length, 0);
});

test("the separate elevated window always targets the selected entry", () => {
    const entries = [
        { id: "Microsoft.WindowsTerminal_8wekyb3d8bbwe!App", name: "Windows Terminal" },
        { id: "c:/tools/terminal/windowsterminal.exe", name: "Windows Terminal (portable)" },
        { id: "pwsh-shortcut", name: "PowerShell 7", command: ["pwsh.exe", "-NoExit", "-Command", "cd D:/Work"], workingDirectory: "D:/Work" },
        { id: "winps", name: "Windows PowerShell", command: ["powershell.exe"] },
        { id: "cmd", name: "Command Prompt", command: ["cmd.exe"] }
    ];
    for (const entry of entries) {
        const seen = [];
        const owner = { owner: entry.id };
        const outcome = E.elevate(E.makeGate(), {
            appActions: { runAsAdminDetailed: (id, parent) => (seen.push([id, parent]), { status: "started" }) },
            entryId: entry.id, owner, launchEnabled: true, now: () => 0
        }, {});
        assert.equal(outcome.status, "started");
        // The backend resolves the entry's own shortcut, arguments and working
        // directory from its id; nothing else is substituted.
        assert.deepEqual(seen, [[entry.id, owner]], entry.name);
    }
    assert.equal(E.adminWindowLabel({ command: ["pwsh.exe"] }), "PowerShell 7");
    assert.equal(E.adminWindowLabel({ command: ["code.exe"] }), "");
    assert.ok(appItem.includes('Tr.tr("Run as administrator (new %1 window)").arg(root.identityLabel)'));
});

test("Menu and Shift+F10 open the row menu; other chords do not", () => {
    assert.equal(E.isMenuKey(keys.menuKey, 0, keys), true);
    assert.equal(E.isMenuKey(keys.f10Key, keys.shiftModifier, keys), true);
    assert.equal(E.isMenuKey(keys.f10Key, keys.shiftModifier | keys.keypadModifier, keys), true);
    assert.equal(E.isMenuKey(keys.f10Key, 0, keys), false);
    assert.equal(E.isMenuKey(keys.f10Key, keys.controlModifier | keys.shiftModifier, keys), false);
    assert.equal(E.isMenuKey(keys.menuKey, keys.altModifier, keys), false);
    assert.equal(E.isMenuKey(keys.returnKey, 0, keys), false);
    // The menu chords never collide with elevation.
    assert.equal(E.isCtrlShiftEnter(keys.f10Key, keys.shiftModifier, keys), false);

    const alpha = { id: "fixture.alpha" };
    const row = { modelData: alpha, openContextMenuFromKeyboard() {} };
    assert.equal(L.resolveMenu("apps", [alpha], 0, row).handler, "appMenu");
    assert.equal(L.resolveMenu("apps", [alpha], 0, { ...row, modelData: { id: "fixture.beta" } }).handler, "none");
    assert.equal(L.resolveMenu("apps", [alpha], 0, null).handler, "none");
    assert.equal(L.resolveMenu("apps", [{ name: "x", onClicked() {} }], 0, row).handler, "none");
    assert.equal(L.resolveMenu("actions", [alpha], 0, row).handler, "none");
    assert.equal(L.resolveMenu("apps", [], 0, row).handler, "none");

    const pressed = content.match(/Keys\.onPressed: event => \{([\s\S]*?)\n        \}/)?.[1] ?? "";
    const menu = pressed.indexOf("root.isMenuKeyEvent(event)");
    assert.ok(menu > pressed.indexOf("root.isElevationKeyEvent(event)"), "elevation chord is checked first");
    assert.ok(menu < pressed.indexOf("GlobalConfig.launcher.vimKeybinds"), "the menu chord works without vim keybinds");
    assert.match(pressed.slice(menu), /if \(!event\.isAutoRepeat\)\s+list\.openCurrentMenu\(\);/);
    assert.ok(content.includes("menuKey: Qt.Key_Menu") && content.includes("f10Key: Qt.Key_F10"));
    assert.ok(contentList.includes("LauncherActivation.resolveMenu("));
    assert.match(contentList, /function openCurrentMenu\(\): bool \{\n        if \(requestedMode === "search"\)\n            return unifiedSearch\.item\?\.toggleMenu\(\) === true;\n        if \(!screenState\.launcher \|\| requestedMode !== "apps" \|\| !presentationCurrent\)/);
});

test("the selected row shows its keyboard hint and an overflow button", () => {
    assert.deepEqual(plain(E.selectedHint("", true)), { state: "", chords: ["open", "admin"] });
    assert.deepEqual(plain(E.selectedHint("", false)), { state: "", chords: ["open"] });
    for (const state of ["pending", "cancelled", "refused"])
        assert.deepEqual(plain(E.selectedHint(state, true)), { state, chords: [] });

    for (const marker of [
        'objectName: "appItemKeyHint"',
        'objectName: "appItemMenuButton"',
        'icon: "more_vert"',
        'Tr.tr("Enter open")',
        'Tr.tr("Ctrl+Shift+Enter admin")',
        'Tr.tr("Waiting for administrator approval")',
        "visible: (root.current && root.showKeyHint) || root.hint.state !== \"\"",
        "function openContextMenuFromKeyboard(): void"
    ])
        assert.ok(appItem.includes(marker), `AppItem contains ${marker}`);
    // The menu shows before the capability lookup runs.
    const open = appItem.match(/function openContextMenu\(position\): void \{([\s\S]*?)\n    \}/)?.[1] ?? "";
    assert.ok(open.indexOf("menuLoader.active = true") < open.indexOf("Qt.callLater(root.ensureActionInfo)"));
    assert.ok(!open.includes("readActionInfo()"), "opening the menu never calls info() synchronously");
});

test("Run as administrator stays listed with a short reason when it cannot run", () => {
    const ok = { launchEnabled: true, backendAvailable: true, pending: false };
    assert.deepEqual(plain(E.adminAvailability({ canRunAsAdmin: true }, ok)), { enabled: true, reason: "" });
    assert.deepEqual(plain(E.adminAvailability({ canRunAsAdmin: false }, ok)), { enabled: false, reason: "not supported for this app" });
    assert.deepEqual(plain(E.adminAvailability({ canRunAsAdmin: false, packaged: true }, ok)), { enabled: false, reason: "this app does not allow it" });
    assert.deepEqual(plain(E.adminAvailability(null, ok)), { enabled: false, reason: "checking" });
    assert.deepEqual(plain(E.adminAvailability({}, ok)), { enabled: false, reason: "checking" });
    assert.equal(E.adminAvailability({ canRunAsAdmin: true }, { ...ok, launchEnabled: false }).reason, "launching is off");
    assert.equal(E.adminAvailability({ canRunAsAdmin: true }, { ...ok, backendAvailable: false }).reason, "unavailable here");
    assert.equal(E.adminAvailability({ canRunAsAdmin: true }, { ...ok, pending: true }).reason, "waiting for Windows");
    // A pending Properties lookup does not hold back elevation.
    assert.equal(E.adminAvailability({ canRunAsAdmin: true, propertiesPending: true }, ok).enabled, true);

    const item = appItem.match(/objectName: "appItemRunAsAdmin"([\s\S]*?)\n            \}/)?.[1] ?? "";
    assert.ok(!/\bvisible:/.test(item), "the admin item is never hidden");
    assert.ok(item.includes("enabled: root.adminState.enabled"));
    assert.ok(item.includes("root.adminReasonText(root.adminState.reason)"));
    for (const reason of ["launching is off", "unavailable here", "waiting for Windows", "checking",
        "this app does not allow it", "not supported for this app"])
        assert.ok(appItem.includes(`Tr.tr("${reason}")`), reason);
});

test("pending, started, cancelled and refused requests report once each", () => {
    for (const [status, expected] of [["started", "started"], ["cancelled", "cancelled"], ["refused", "refused"], ["notSupported", "refused"]]) {
        const seen = [];
        const gate = E.makeGate();
        const outcome = E.elevate(gate, {
            appActions: {
                runAsAdminDetailed() {
                    assert.equal(gate.pending, "app", "the gate is held while Windows answers");
                    seen.push("backend");
                    return { status, error: `${status} error` };
                }
            },
            entryId: "app", owner: {}, launchEnabled: true, now: () => 100
        }, {
            pending: () => seen.push("pending"),
            started: () => seen.push("started"),
            cancelled: () => seen.push("cancelled"),
            refused: () => seen.push("refused")
        });
        assert.deepEqual(seen, ["pending", "backend", expected], status);
        assert.equal(outcome.ran, true);
        assert.equal(gate.pending, "", "the gate is released before the outcome handler");
    }

    // A throwing backend still releases the gate and reports a refusal.
    const gate = E.makeGate();
    const seen = [];
    const outcome = E.elevate(gate, {
        appActions: { runAsAdminDetailed() { throw new Error("boom"); } },
        entryId: "app", owner: {}, launchEnabled: true, now: () => 0
    }, { refused: message => seen.push(message) });
    assert.equal(outcome.status, "refused");
    assert.equal(gate.pending, "");
    assert.match(seen[0], /boom/);
});

test("auto-repeat and duplicate requests for the same entry are dropped", () => {
    const gate = E.makeGate();
    let clock = 1000;
    let calls = 0;
    const request = extra => Object.assign({
        appActions: { runAsAdminDetailed: () => (calls++, { status: "cancelled" }) },
        entryId: "App", owner: {}, launchEnabled: true, now: () => clock
    }, extra);

    assert.equal(E.elevate(gate, request({ isAutoRepeat: true }), {}).status, "autoRepeat");
    assert.equal(calls, 0);
    assert.equal(E.elevate(gate, request(), {}).status, "cancelled");
    assert.equal(calls, 1);
    // Presses queued while UAC blocked the GUI thread arrive straight after.
    assert.equal(E.elevate(gate, request({ entryId: "app" }), {}).status, "settling");
    clock += E.SETTLE_MS - 1;
    assert.equal(E.elevate(gate, request(), {}).status, "settling");
    clock += 1;
    assert.equal(E.elevate(gate, request(), {}).status, "cancelled", "a deliberate retry runs after the settle window");
    assert.equal(calls, 2);
    // Another entry is not held by the settle window.
    assert.equal(E.elevate(gate, request({ entryId: "other" }), {}).status, "cancelled");
    assert.equal(calls, 3);

    // A request made while one is in flight is a duplicate.
    const busy = E.makeGate();
    busy.pending = "app";
    assert.equal(E.gateDecision(busy, "app", 0, false), "duplicate");
    assert.equal(E.gateDecision(busy, "other", 0, false), "duplicate");

    assert.ok(content.includes("!event.isAutoRepeat"), "the key handler also ignores auto-repeat");
});

test("success closes only the launcher session that asked", () => {
    const state = { launcher: true, launcherGeneration: 4 };
    const session = S.captureLauncherSession(state);
    state.launcher = false; state.launcherGeneration++;
    state.launcher = true; state.launcherGeneration++;
    S.dismissLauncherSession(session);
    assert.equal(state.launcher, true, "a reopened launcher stays open");
    const current = S.captureLauncherSession(state);
    S.dismissLauncherSession(current);
    assert.equal(state.launcher, false);
});

test("async appInfoUpdated folds into the row's info only when it matches", () => {
    const pending = { canRunAsAdmin: true, canOpenProperties: false, propertiesPending: true, requestId: 7, catalogGeneration: 3 };
    const merged = E.mergeAppInfo(pending, "Fixture.App", "fixture.app", 7, 3, { canOpenProperties: true, propertiesPending: false });
    assert.equal(merged.canOpenProperties, true);
    assert.equal(merged.propertiesPending, false);
    assert.equal(merged.canRunAsAdmin, true, "fields the update omits are kept");
    assert.equal(merged.catalogGeneration, 3);
    assert.equal(pending.propertiesPending, true, "the held info is not mutated");

    assert.equal(E.mergeAppInfo(pending, "fixture.app", "other.app", 7, 3, { canOpenProperties: true }), null, "other entry");
    assert.equal(E.mergeAppInfo(pending, "fixture.app", "fixture.app", 6, 3, { canOpenProperties: true }), null, "superseded request");
    assert.equal(E.mergeAppInfo(pending, "fixture.app", "fixture.app", 7, 2, { canOpenProperties: true }), null, "older catalog");
    assert.equal(E.mergeAppInfo(pending, "fixture.app", "fixture.app", 9, 4, { canOpenProperties: false })?.catalogGeneration, 4,
        "a newer catalog replaces the request");
    assert.equal(E.mergeAppInfo(null, "fixture.app", "fixture.app", 1, 1, { canRunAsAdmin: true })?.canRunAsAdmin, true,
        "an update before the first read is accepted");
    assert.equal(E.mergeAppInfo(pending, "", "", 7, 3, {}), null);
    assert.equal(E.mergeAppInfo(pending, "fixture.app", "fixture.app", 7, 3, null), null);

    assert.equal(E.isInfoStale({ catalogGeneration: 2 }, 3), true);
    assert.equal(E.isInfoStale({ catalogGeneration: 3 }, 3), false);
    assert.equal(E.isInfoStale({}, undefined), false, "older runtimes report no generation");

    for (const source of [appItem, appInfo]) {
        assert.ok(source.includes("ignoreUnknownSignals: true"));
        assert.ok(source.includes("function onAppInfoUpdated(entryId, requestId, catalogGeneration, info): void"));
        assert.ok(source.includes("ElevationLogic.mergeAppInfo("));
        assert.ok(source.includes("function onCatalogGenerationChanged(): void"));
    }
    // Rows read info on selection only from a non-blocking runtime.
    assert.ok(appItem.includes("Native.AppActions.catalogGeneration !== undefined"));
    assert.match(appItem, /if \(root\.current && root\.asyncInfo\)\n\s+root\.ensureActionInfo\(\);/);
    // Pending Properties shows disabled instead of disappearing.
    assert.ok(appItem.includes("root.actionInfo?.propertiesPending === true"));
});

test("Nexus inline sudo names its shell and keeps opt-in and capability checks", () => {
    for (const marker of [
        "ElevationLogic.inlineSudoShell(root.app)",
        'Tr.tr("Admin tab with %1 (inline sudo)").arg(root.inlineSudoShell?.label ?? "")',
        "ElevationLogic.isInlineSudoEnabled(root.appActions)"
    ])
        assert.ok(appInfo.includes(marker), marker);
    assert.ok(!appInfo.includes("function isTerminalEntry"), "no label-based terminal matching remains");
    const logic = read("windows/services/apps/ElevationLogic.js");
    assert.ok(!/return "powershell\.exe";/.test(logic), "no Windows PowerShell fallback");
});
