// Headless unit tests for tiling layout controls, non-destructive settings
// persistence, DragPreview marker clamping, and default shell.json safety.
// Run: node --test windows/tests/TilingLayoutControls.test.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const repo = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(repo, file), "utf8").replace(/\r\n/g, "\n");
const plain = value => JSON.parse(JSON.stringify(value));

test("default windows/shell/shell.json omits layout keys so saved tiling-layout.json is never clobbered", () => {
    const shellConfig = JSON.parse(read("windows/shell/shell.json"));
    const tiling = shellConfig.windows?.tiling ?? {};
    assert.equal(tiling.enabled, false, "tiling defaults off");
    assert.equal(tiling.mode, "observe", "tiling mode defaults to observe");
    for (const key of ["layout", "masterFactor", "masterOrientation", "scrollingColumnWidth", "scrollingCenter"]) {
        assert.equal(Object.hasOwn(tiling, key), false,
            `default shell.json leaves ${key} unspecified to preserve saved runtime layouts`);
    }
});

test("NativeTilingBackend feature-detects layout options and writes only explicitly configured fields", () => {
    const backend = read("windows/services/tiling/NativeTilingBackend.qml");
    assert.match(backend, /readonly property bool supportsLayoutOptions:/);
    for (const setter of ["setLayout", "setMasterFactor", "setMasterOrientation",
        "setScrollingColumnWidth", "setScrollingCenter"]) {
        assert.match(backend, new RegExp(`function ${setter}\\(`), `defines ${setter}`);
    }

    const applyMatch = backend.match(
        /    function applyOptions\(excluded, included, gapsIn, gapsOut, singleWindowGapsOut, borderColours, layoutOptions\): void \{([\s\S]*?)\n    \}/
    );
    assert.ok(applyMatch, "applyOptions with layoutOptions parameter exists");

    const writes = [];
    const state = {
        excluded: [], included: [], gapsIn: 5, gapsOut: 10, singleWindowGapsOut: 20, borderColours: true,
        layout: "scrolling", masterFactor: 0.62, masterOrientation: "top",
        scrollingColumnWidth: 0.67, scrollingCenter: "always"
    };
    const tilingProxy = new Proxy(state, {
        set(target, key, value) {
            writes.push([String(key), value]);
            target[key] = value;
            return true;
        }
    });
    const context = vm.createContext({
        root: { supportsIncluded: true, supportsLayoutOptions: true },
        Tiling: tilingProxy,
        console: { info() {} }
    });
    const applyOptions = vm.runInContext(
        `(function (excluded, included, gapsIn, gapsOut, singleWindowGapsOut, borderColours, layoutOptions) {${applyMatch[1]}\n})`,
        context
    );

    applyOptions(["explorer"], ["exe:notepad.exe"], 5, 10, 20, true, undefined);
    assert.equal(state.layout, "scrolling", "unspecified layoutOptions keeps saved scrolling layout");
    assert.equal(state.scrollingColumnWidth, 0.67, "unspecified layoutOptions keeps saved column width");
    assert.equal(state.scrollingCenter, "always", "unspecified layoutOptions keeps saved center mode");
    assert.equal(writes.some(([k]) => ["layout", "masterFactor", "masterOrientation",
        "scrollingColumnWidth", "scrollingCenter"].includes(k)), false,
        "unspecified layoutOptions performs zero layout writes");

    writes.length = 0;
    applyOptions(["explorer"], ["exe:notepad.exe"], 5, 10, 20, true, { layout: "master", masterFactor: 0.6 });
    assert.deepEqual(writes.filter(([k]) => ["layout", "masterFactor", "masterOrientation",
        "scrollingColumnWidth", "scrollingCenter"].includes(k)),
        [["layout", "master"], ["masterFactor", 0.6]],
        "only explicitly provided layout keys are written");
    assert.equal(state.masterOrientation, "top", "unprovided masterOrientation stays untouched");
    assert.equal(state.scrollingColumnWidth, 0.67, "unprovided scrollingColumnWidth stays untouched");
});

test("WindowManagementPage setWindowsOption preserves sibling keys and handles corrupt group values", () => {
    const page = read("windows/shell/adapters/modules/nexus/pages/WindowManagementPage.qml");
    const match = page.match(/    function setWindowsOption\(group: string, key: string, value: var\): void \{([\s\S]*?)\n    \}/);
    assert.ok(match, "setWindowsOption exists");

    const GlobalConfig = {
        windows: {
            restartFrozenShell: true,
            focusFollowsMouse: { enabled: true, delay: 150 },
            tiling: {
                enabled: true,
                mode: "interactive",
                include: ["exe:notepad.exe"],
                exclude: ["title:*Private*"],
                float: ["title:*Dialog*"],
                monitors: { "\\\\.\\DISPLAY2": false },
                gapsIn: 8
            }
        }
    };
    const setWindowsOption = vm.runInContext(
        `(function (group, key, value) {${match[1]}\n})`,
        vm.createContext({ GlobalConfig })
    );

    setWindowsOption("tiling", "layout", "scrolling");
    const saved = plain(GlobalConfig.windows);
    assert.equal(saved.tiling.layout, "scrolling");
    assert.deepEqual(saved.tiling.include, ["exe:notepad.exe"]);
    assert.deepEqual(saved.tiling.exclude, ["title:*Private*"]);
    assert.deepEqual(saved.tiling.float, ["title:*Dialog*"]);
    assert.deepEqual(saved.tiling.monitors, { "\\\\.\\DISPLAY2": false });
    assert.equal(saved.tiling.gapsIn, 8);
    assert.equal(saved.restartFrozenShell, true);
    assert.deepEqual(saved.focusFollowsMouse, { enabled: true, delay: 150 });
    assert.equal(Object.hasOwn(saved.tiling, "scrollingColumnWidth"), false,
        "setting layout does not synthesize unspecified scrolling keys");

    // Corrupt non-object group is replaced cleanly instead of throwing.
    GlobalConfig.windows = { tiling: "corrupt" };
    setWindowsOption("tiling", "layout", "master");
    assert.deepEqual(plain(GlobalConfig.windows.tiling), { layout: "master" });
});

test("WindowManagementPage exposes accessible layout, master and scrolling controls", () => {
    const page = read("windows/shell/adapters/modules/nexus/pages/WindowManagementPage.qml");
    for (const marker of [
        'objectName: "tilingLayoutSelect"',
        'objectName: "tilingMasterOrientationSelect"',
        'objectName: "tilingMasterFactorStepper"',
        'objectName: "tilingScrollingColumnWidthStepper"',
        'objectName: "tilingScrollingCenterSelect"',
        'visible: root.tilingLayout === "master"',
        'visible: root.tilingLayout === "scrolling"',
        "Accessible.role: Accessible.ComboBox",
        "activeFocusOnTab: enabled && visible",
        "FocusRing {"
    ]) {
        assert.ok(page.includes(marker), `WindowManagementPage contains ${marker}`);
    }
});

test("DragPreview marker clamping keeps swap badge centered on screen for partially off-screen scrolling columns", () => {
    const preview = read("windows/shell/adapters/modules/tiling/DragPreview.qml");
    assert.ok(preview.includes("readonly property bool clampToScreen: drops.width > 1 && drops.height > 1"));
    assert.ok(preview.includes("x: Math.round((visibleLeft + visibleRight) / 2 - plate.x - width / 2)"));

    function markerGeometry(drops, plate, badgeSize = 48) {
        const clampToScreen = drops.width > 1 && drops.height > 1;
        const visibleLeft = clampToScreen ? Math.max(0, plate.x) : plate.x;
        const visibleRight = clampToScreen ? Math.min(drops.width, plate.x + plate.width) : plate.x + plate.width;
        const visibleTop = clampToScreen ? Math.max(0, plate.y) : plate.y;
        const visibleBottom = clampToScreen ? Math.min(drops.height, plate.y + plate.height) : plate.y + plate.height;
        const visibleWidth = Math.max(0, visibleRight - visibleLeft);
        const visibleHeight = Math.max(0, visibleBottom - visibleTop);
        const x = Math.round((visibleLeft + visibleRight) / 2 - plate.x - badgeSize / 2);
        const y = Math.round((visibleTop + visibleBottom) / 2 - plate.y - badgeSize / 2);
        const visible = visibleWidth >= badgeSize * 2 && visibleHeight >= badgeSize * 2;
        return { x, y, screenX: plate.x + x, screenY: plate.y + y, visible };
    }

    // Fully on-screen tile: identical to centerIn parent.
    const normal = markerGeometry({ width: 1920, height: 1080 }, { x: 100, y: 50, width: 400, height: 300 });
    assert.equal(normal.visible, true);
    assert.equal(normal.x, 176);
    assert.equal(normal.y, 126);

    // Right-clipped scrolling column (x=1500, width=800 -> visible 1500..1920, center=1710).
    const rightClipped = markerGeometry({ width: 1920, height: 1080 }, { x: 1500, y: 10, width: 800, height: 1000 });
    assert.equal(rightClipped.visible, true);
    assert.equal(rightClipped.screenX + 24, 1710, "marker centered inside visible right slice");
    assert.ok(rightClipped.screenX >= 0 && rightClipped.screenX + 48 <= 1920, "marker stays on screen");

    // Left-clipped scrolling column (x=-500, width=800 -> visible 0..300, center=150).
    const leftClipped = markerGeometry({ width: 1920, height: 1080 }, { x: -500, y: 10, width: 800, height: 1000 });
    assert.equal(leftClipped.visible, true);
    assert.equal(leftClipped.screenX + 24, 150, "marker centered inside visible left slice");

    // Barely peeking scrolling sliver (visible width 60 < 96): hides badge cleanly.
    const sliver = markerGeometry({ width: 1920, height: 1080 }, { x: 1860, y: 10, width: 800, height: 1000 });
    assert.equal(sliver.visible, false);

    // Unlaid-out 1x1 offscreen window falls back to plate dimensions.
    const initial = markerGeometry({ width: 1, height: 1 }, { x: 100, y: 50, width: 400, height: 300 });
    assert.equal(initial.visible, true);
    assert.equal(initial.x, 176);
});
