// Structural checks for the non-rendering AppBar exclusion wiring. This does
// not create a native window; the backend owns the Win32 fixture coverage.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { test } = require("node:test");

const repo = path.resolve(__dirname, "../..");
const exclusions = fs.readFileSync(
    path.join(repo, "windows/shell/adapters/modules/drawers/Exclusions.qml"), "utf8"
).replace(/\r\n/g, "\n");

function exclusionBlocks() {
    return [...exclusions.matchAll(/AppBarExclusion\s*\{([\s\S]*?)\n    \}/g)].map(match => match[1]);
}

test("all four work-area exclusions use the non-rendering native type", () => {
    assert.ok(exclusions.includes("import Quickshell.Windows"));
    assert.equal((exclusions.match(/AppBarExclusion\s*\{/g) ?? []).length, 4);
    for (const removed of [
        "StyledWindow", "PanelWindow", "ExclusionZone", "anchors.left", "anchors.top",
        "anchors.right", "anchors.bottom", "exclusionMode", "mask:", "implicitWidth", "implicitHeight"
    ]) {
        assert.ok(!exclusions.includes(removed), `rendering-window wiring remains: ${removed}`);
    }
});

test("the left edge reserves the bar and the other edges reserve the border", () => {
    const blocks = exclusionBlocks();
    assert.equal(blocks.length, 4);
    const byEdge = new Map();
    for (const block of blocks) {
        const edge = block.match(/edge:\s*Qt\.(Left|Top|Right|Bottom)Edge/)?.[1];
        assert.ok(edge, `missing valid edge in ${block}`);
        assert.ok(!byEdge.has(edge), `duplicate ${edge} exclusion`);
        byEdge.set(edge, block);
        assert.ok(block.includes("screen: root.screen"), `${edge} must follow its ShellScreen`);
    }
    assert.deepEqual([...byEdge.keys()].sort(), ["Bottom", "Left", "Right", "Top"]);
    assert.ok(byEdge.get("Left").includes("exclusiveZone: root.zone"));
    for (const edge of ["Top", "Right", "Bottom"])
        assert.ok(byEdge.get(edge).includes("exclusiveZone: root.effectiveBorderZone"),
            `${edge} uses the configured border thickness`);
});

test("reservations stay gated by shell activity and a positive thickness", () => {
    assert.ok(exclusions.includes("property int borderZone: -1"));
    assert.ok(exclusions.includes(
        "root.borderZone >= 0\n        ? root.borderZone : (root.screen ? GlobalConfig.forScreen(root.screen.name).border.thickness : 0)"
    ));
    const blocks = exclusionBlocks();
    assert.equal(blocks.filter(block => block.includes("enabled: root.active && root.zone > 0")).length, 1);
    assert.equal(blocks.filter(block => block.includes("enabled: root.active && root.effectiveBorderZone > 0")).length, 3);
});

test("a null screen resolves the automatic border thickness to zero", () => {
    const binding = exclusions.match(
        /readonly property int effectiveBorderZone:\s*([\s\S]*?)\n\n/
    )?.[1] ?? "";
    const screenGuard = binding.indexOf("root.screen ?");
    const screenName = binding.indexOf("root.screen.name");
    assert.notEqual(screenGuard, -1, "automatic border lookup must guard root.screen");
    assert.notEqual(screenName, -1, "automatic border lookup must read the screen name");
    assert.ok(screenGuard < screenName, "root.screen must be guarded before reading root.screen.name");
    assert.ok(/:\s*0\)?\s*$/.test(binding), "null screen must fall back to a zero border thickness");
});

test("fullscreen does not remove the work-area reservations", () => {
    assert.ok(exclusions.includes("property bool fullscreen: false"));
    const blocks = exclusionBlocks();
    for (const block of blocks)
        assert.ok(!block.includes("root.fullscreen"),
            "fullscreen must lower the native helper, not unregister the AppBar");
    assert.ok(exclusions.includes("ABN_FULLSCREENAPP"));
});