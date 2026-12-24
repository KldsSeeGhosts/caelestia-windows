const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const repo = path.join(__dirname, "../..");
const read = file => fs.readFileSync(path.join(repo, file), "utf8");
const jsPath = "windows/shell/adapters/modules/nexus/pages/services/AdminHelperLogic.js";
const qmlPath = "windows/shell/adapters/modules/nexus/pages/services/AdminHelperPage.qml";
const model = vm.runInNewContext(read(jsPath) + "\n;({parseTaskStatus, parsePipeStatus, formatCountdown, parseAuditLog, viewState})");

test("AdminHelperLogic parses task and pipe status safely", () => {
    assert.equal(model.parseTaskStatus(1, '{"eligible":true,"enrolled":false,"running":false}'), null);
    assert.equal(model.parseTaskStatus(0, "{"), null);
    const task = model.parseTaskStatus(0, '{"eligible":true,"enrolled":true,"running":true,"message":""}');
    assert.deepEqual({ ...task }, { eligible: true, enrolled: true, running: true, message: "" });

    const pipe = model.parsePipeStatus(0, JSON.stringify({
        running: true,
        pid: 4242,
        grants: [{ key: "10|100|c:\\app.exe", name: "codex.exe", path: "C:\\app.exe", pid: 10, remainingSeconds: 615 }]
    }));
    assert.equal(pipe.running, true);
    assert.equal(pipe.pid, 4242);
    assert.equal(pipe.grants.length, 1);
    assert.equal(pipe.grants[0].name, "codex.exe");
    assert.equal(model.formatCountdown(615), "10m 15s");
    assert.equal(model.formatCountdown(5), "5s");
});

test("AdminHelperLogic parses JSONL audit entries newest-first and tolerates bad lines", () => {
    const lines = [
        JSON.stringify({ time: "2026-12-13T10:00:00.000Z", requester: { name: "codex.exe", pid: 100 }, command: "Get-Service", decision: "once", exitCode: 0, durationMs: 40 }),
        "not json",
        JSON.stringify({ time: "2026-12-13T10:01:00.000Z", requester: { name: "other.exe", pid: 200 }, command: "Stop-Service", decision: "denied", exitCode: null, durationMs: 1200 })
    ].join("\n");
    const entries = model.parseAuditLog(lines, 10);
    assert.equal(entries.length, 2);
    assert.equal(entries[0].decision, "denied");
    assert.equal(entries[0].exitCode, null);
    assert.equal(entries[1].decision, "once");
    assert.equal(entries[1].exitCode, 0);
});

test("AdminHelperLogic derives viewState and Nexus wiring is registered", () => {
    assert.equal(model.viewState(false, false, null, null).label, "Unavailable");
    assert.equal(model.viewState(true, true, null, null).label, "Checking");
    assert.equal(model.viewState(true, false, { eligible: true, enrolled: false, running: false }, { running: false }).label, "Off");
    assert.equal(model.viewState(true, false, { eligible: true, enrolled: true, running: true }, { running: true }).label, "Running");

    const sources = JSON.parse(read("windows/shell/sources.json"));
    assert.equal(sources[jsPath], "modules/nexus/pages/services/AdminHelperLogic.js");
    assert.equal(sources[qmlPath], "modules/nexus/pages/services/AdminHelperPage.qml");
    const qml = read(qmlPath);
    assert.ok(qml.includes("Caelestia-AdminHelper.ps1"));
    assert.ok(qml.includes("caelestia-admin.exe"));
    assert.ok(qml.includes("admin-helper.jsonl"));
});
