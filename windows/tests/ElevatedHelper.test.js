const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const repo = path.join(__dirname, "../..");
const read = file => fs.readFileSync(path.join(repo, file), "utf8");
const pages = "windows/shell/adapters/modules/nexus/pages";
const js = `${pages}/ElevatedHelperLogic.js`;
const page = read(`${pages}/WindowManagementPage.qml`);
const model = vm.runInNewContext(read(js) + "\n;({parseStatus, view})");
const off = { eligible: true, enrolled: false, message: "" };
const enrolled = { eligible: true, enrolled: true, message: "" };

test("Settings distinguishes backend support, eligibility, enrollment, and live connection", () => {
    assert.equal(model.view(false, false, true, false, off).state, "unsupported");
    assert.equal(model.view(true, false, false, false, null).state, "ineligible");
    assert.equal(model.view(true, false, true, true, null).state, "checking");
    assert.equal(model.view(true, false, true, false, null).state, "unknown");
    assert.equal(model.view(true, false, true, false, off).state, "off");
    assert.equal(model.view(true, false, true, false, enrolled).state, "disconnected");
    assert.equal(model.view(true, true, true, false, enrolled).state, "connected");
});

test("Only valid, current status allows an explicit action", () => {
    assert.equal(model.parseStatus(1, JSON.stringify(off)), null);
    assert.equal(model.parseStatus(0, "{"), null);
    assert.equal(model.parseStatus(0, '{"eligible":"true","enrolled":false,"message":""}'), null);
    assert.equal(model.view(true, false, true, false, model.parseStatus(0, JSON.stringify(off))).action, "Enable");
    assert.equal(model.view(true, false, true, false, { ...enrolled, eligible: false }).action, "Disable");
    assert.equal(model.view(true, false, true, false, { ...off, eligible: false }).action, "");
    assert.equal(model.view(true, false, true, true, enrolled).action, "");
    assert.equal(model.view(true, false, false, false, off).action, "");
});

test("The staged page reads Hotkeys and confines task requests to the installed management script", () => {
    const sources = JSON.parse(read("windows/shell/sources.json"));
    assert.equal(sources[js], "modules/nexus/pages/ElevatedHelperLogic.js");
    for (const contract of ['Hotkeys["elevatedHelperSupported"]', 'Hotkeys["elevatedHelperConnected"]',
        'Quickshell.env("CAELESTIA_SHELL_SMOKE")', 'Quickshell.env("CAELESTIA_PROTECTED_DEPLOYMENT")',
        'onClicked: root.runHelper(root.helperState.action)', "Super+Shift+Space", '"-Action", action'])
        assert.ok(page.includes(contract), contract);
    assert.match(page, /Component\.onCompleted: runHelper\("Status"\)/);
    assert.doesNotMatch(page, /"-ExecutionPolicy"/);
});
