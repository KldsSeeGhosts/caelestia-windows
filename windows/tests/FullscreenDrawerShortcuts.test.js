const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const root = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(root, file), "utf8").replace(/\r\n/g, "\n");
const shortcuts = read("windows/shell/adapters/daemons/Shortcuts.qml");
const contentWindow = read("modules/drawers/ContentWindow.qml");

function body(source, name) {
    const match = source.match(new RegExp(String.raw`^([ ]+)function ${name}\(([^)]*)\): \w+ (\{[\s\S]*?\n\1\})`, "m"));
    assert.ok(match, `missing ${name} function`);
    return `function ${name}(${match[2].replace(/: \w+/g, "")}) ${match[3]}`;
}

test("ContentWindow gates fullscreen drawer occlusion to Windows so Linux behavior is preserved", () => {
    assert.match(contentWindow, /readonly property bool fullscreenHidesDrawers:\s*Qt\.platform\.os === "windows"/);
    assert.match(contentWindow, /&& hasFullscreen\s*&& !contentItem\.Config\.general\.showOverFullscreen\s*&& WlrLayershell\.layer !== WlrLayer\.Overlay/);
});

test("ContentWindow limits session keyboardFocus narrowing to occluded fullscreen", () => {
    assert.match(
        contentWindow,
        /readonly property bool sessionKeyboardFocus:\s*root\.fullscreenHidesDrawers\s*\?\s*sessionActive\s*:\s*sessionFocus/
    );
    assert.match(
        contentWindow,
        /WlrLayershell\.keyboardFocus:\s*\(launcherFocus \|\| sessionKeyboardFocus\)\s*\?\s*WlrKeyboardFocus\.OnDemand\s*:\s*WlrKeyboardFocus\.None/
    );
});

test("Shortcuts ordinaryDrawersHidden honors ContentWindow state and per-monitor fallback", () => {
    const screenA = { name: "DP-1" };
    const screenB = { name: "DP-2" };
    const monitorA = {
        lastIpcObject: { specialWorkspace: { name: "" }, fullscreenOccluder: true },
        activeWorkspace: { toplevels: { values: [] } }
    };
    const monitorB = {
        lastIpcObject: { specialWorkspace: { name: "" }, fullscreenOccluder: false },
        activeWorkspace: { toplevels: { values: [] } }
    };
    let rootWindowA = null;
    let showOverA = false;

    const rootObj = {};
    const context = vm.createContext({
        root: rootObj,
        ShellState: {
            componentsFor: screen => screen === screenA && rootWindowA ? { rootWindow: rootWindowA } : null
        },
        GlobalConfig: {
            forScreen: name => ({ general: { showOverFullscreen: name === "DP-1" ? showOverA : false } })
        },
        Hypr: {
            workspaces: { values: [] },
            monitorFor: screen => (screen === screenA ? monitorA : monitorB)
        }
    });
    vm.runInContext(
        `${body(shortcuts, "monitorHasFullscreen")}\n${body(shortcuts, "ordinaryDrawersHidden")}`,
        context
    );
    rootObj.monitorHasFullscreen = context.monitorHasFullscreen;
    rootObj.ordinaryDrawersHidden = context.ordinaryDrawersHidden;

    // Fallback path when no ContentWindow is mounted yet.
    assert.equal(context.ordinaryDrawersHidden({ modelData: screenA }), true);
    assert.equal(context.ordinaryDrawersHidden({ modelData: screenB }), false);

    // Per-screen showOverFullscreen fallback honors opt-in overlay.
    showOverA = true;
    assert.equal(context.ordinaryDrawersHidden({ modelData: screenA }), false);
    showOverA = false;

    // Mounted ContentWindow takes precedence (including explicit Overlay layer).
    rootWindowA = { fullscreenHidesDrawers: false };
    assert.equal(context.ordinaryDrawersHidden({ modelData: screenA }), false);
    rootWindowA = { fullscreenHidesDrawers: true };
    assert.equal(context.ordinaryDrawersHidden({ modelData: screenA }), true);
    assert.equal(context.ordinaryDrawersHidden(null), false);
});
