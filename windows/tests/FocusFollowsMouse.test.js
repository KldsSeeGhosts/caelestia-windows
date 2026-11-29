const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { test } = require("node:test");

const read = file => fs.readFileSync(path.resolve(__dirname, "../..", file), "utf8");
const service = "windows/services/focusfollowsmouse";

test("the production shell stages the managed hover-focus wrapper", () => {
    const sources = JSON.parse(read("windows/shell/sources.json"));
    assert.equal(sources[`${service}/FocusFollowsMouse.qml`], "services/FocusFollowsMouse.qml");
    assert.equal(sources[`${service}/NativeFocusFollowsMouse.qml`], "services/NativeFocusFollowsMouse.qml");

    const facade = read(`${service}/FocusFollowsMouse.qml`);
    const wrapper = read(`${service}/NativeFocusFollowsMouse.qml`);
    assert.match(facade, /source: Qt\.resolvedUrl\("NativeFocusFollowsMouse\.qml"\)/);
    assert.match(wrapper, /^import Quickshell\.Windows$/m);
    assert.doesNotMatch(facade + wrapper, /\b(?:WindowsFocusFollowsMouse|SPI_SETACTIVEWINDOWTRACKING)\b/);
});

test("QML cannot instantiate the legacy kernel tracking controller", () => {
    const plugin = read("plugin/src/Caelestia/Windows/Focus/windowsfocusfollowsmouse.hpp");
    assert.match(plugin, /class WindowsFocusFollowsMouse[^{]*\{[^}]*\bQML_UNCREATABLE\(/);
});
