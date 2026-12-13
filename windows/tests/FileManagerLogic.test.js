// Headless checks of the Arke file-manager request and reply logic.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");
const source = fs.readFileSync(path.join(__dirname, "../shell/adapters/services/FileManagerLogic.js"), "utf8");
const Logic = vm.runInNewContext(source.replace(/^\.pragma library\s*/, "")
    + "\n;({cleanExecutablePath, validExecutableInput, candidatePaths, resolveExecutable, openRequest,"
    + " revealRequest, settingsRequest, evaluateResult, payloadWithinLimit, MAX_PAYLOAD_CHARS, MAX_OUTPUT_BYTES})");
const plain = value => JSON.parse(JSON.stringify(value));
const env = {
    LOCALAPPDATA: "C:\\Users\\Ermin\\AppData\\Local",
    USERPROFILE: "C:\\Users\\Ermin",
    ProgramFiles: "C:\\Program Files"
};
test("folder and reveal requests preserve exact native paths and selection names", () => {
    assert.deepEqual(plain(Logic.openRequest("D:\\Work Dir\\ünicode")), {
        v: 1, cmd: "open", path: "D:\\Work Dir\\ünicode"
    });
    const exactName = "e\u0301 rocket \u{1F680} end\u00A0";
    assert.deepEqual(plain(Logic.revealRequest("D:/Work Dir/" + exactName)), {
        v: 1, cmd: "open", path: "D:\\Work Dir", select: [exactName]
    });
    assert.deepEqual(plain(Logic.revealRequest("\\\\server\\share\\Dir With Spaces\\snowman ☃.txt")), {
        v: 1, cmd: "open", path: "\\\\server\\share\\Dir With Spaces", select: ["snowman ☃.txt"]
    });
    assert.deepEqual(plain(Logic.revealRequest("C:/file.txt")), {
        v: 1, cmd: "open", path: "C:\\", select: ["file.txt"]
    });
    for (const value of ["", "folder/file.txt", "C:relative.txt", "//server", "//?/C:/file.txt"]) {
        assert.equal(Logic.openRequest(value), null, JSON.stringify(value));
        assert.equal(Logic.revealRequest(value), null, JSON.stringify(value));
    }
    assert.equal(Logic.revealRequest("D:/folder/"), null);
});
test("executable discovery uses fixed locations and basic local arke.exe sanity", () => {
    assert.deepEqual(plain(Logic.candidatePaths(env)), [
        "C:/Users/Ermin/AppData/Local/Programs/Arke/arke.exe",
        "C:/Users/Ermin/scoop/apps/arke/current/arke.exe",
        "C:/Program Files/Arke/arke.exe"
    ]);
    const detected = Logic.resolveExecutable("", env, path => path.includes("scoop/"));
    assert.deepEqual(plain(detected), {
        path: "C:/Users/Ermin/scoop/apps/arke/current/arke.exe", state: "ready", source: "detected"
    });
    assert.equal(Logic.resolveExecutable("C:/Tools/Arke/arke.exe", env, () => true).path, "C:/Tools/Arke/arke.exe");
    assert.equal(Logic.resolveExecutable('"C:\\Tools\\Arke\\arke.exe"', env, () => true).path, "C:/Tools/Arke/arke.exe");
    assert.equal(Logic.resolveExecutable("C:/Tools/Arke/arke.exe", env, () => false).state, "missing-configured");
    for (const invalid of ["arke.exe", "C:/Tools/Arke/missing.exe", "//server/share/arke.exe", "c:/tools/arke/ARKE.EXE"]) {
        assert.equal(Logic.resolveExecutable(invalid, env, () => true).state, "invalid-configured", invalid);
    }
    assert.equal(Logic.validExecutableInput(""), true);
});
test("settings, limits, and the three reply outcomes are explicit", () => {
    assert.deepEqual(plain(Logic.settingsRequest()), {v: 1, cmd: "run", id: "open_settings"});
    assert.equal(Logic.MAX_PAYLOAD_CHARS, 30000);
    assert.equal(Logic.MAX_OUTPUT_BYTES, 16384);
    assert.equal(Logic.payloadWithinLimit("a".repeat(30001)), false);
    const done = (stdout, exitCode, extra = {}) => Object.assign({
        v: 1, state: "done", stdout, exitCode,
        complete: true, timedOut: false, truncated: false, writeFailed: false
    }, extra);
    assert.deepEqual(plain(Logic.evaluateResult(done('{"v":1,"ok":true}\n', 0))), {outcome: "accepted", reason: ""});
    assert.deepEqual(plain(Logic.evaluateResult({v: 1, state: "start-failed"})), {outcome: "fallback", reason: "start-failed"});
    for (const code of ["bad_request", "unknown_command", "unsupported_version", "not_allowed", "not_found"]) {
        assert.deepEqual(plain(Logic.evaluateResult(done(`{"v":1,"error":{"code":"${code}","message":"x"}}`, 1))), {
            outcome: "fallback", reason: "api-error", code
        });
    }
    for (const result of [
        done("", 1), done("not json", 0), done('{"v":2,"ok":true}', 0), done('{"v":1,"ok":true}', 1),
        done('{"v":1,"ok":true,"error":{"code":"not_found","message":"x"}}', 1),
        done('{"v":1,"error":{"code":"unavailable","message":"x"}}', 1),
        done('{"v":1,"ok":true}', 0, {timedOut: true}), done('{"v":1,"ok":true}', 0, {truncated: true}), null
    ]) {
        assert.equal(Logic.evaluateResult(result).outcome, "unclear", JSON.stringify(result));
    }
});
