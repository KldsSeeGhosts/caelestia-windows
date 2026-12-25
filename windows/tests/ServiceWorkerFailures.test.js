// Execute shipped QML functions and handlers with recording processes/timers.
// No native worker, registry, endpoint, clipboard or desktop input is used.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const test = require("node:test");
const read = file => fs.readFileSync(path.resolve(__dirname, file), "utf8").replace(/\r\n/g, "\n");
const notifs = read("../services/notifications/Notifs.qml");
const quota = read("../quota/services/Quota.qml");
const sessionBackend = read("../services/session/NativeSessionBackend.qml");
const wallpaperFolder = read("../shell/adapters/services/WallpaperFolderService.qml");
const updatesPage = read("../shell/adapters/modules/nexus/pages/UpdatesPage.qml");

function body(source, name) {
    const match = source.match(new RegExp(`    function ${name}\\([^\\n]*\\)(?:: \\w+)? \\{\\n([\\s\\S]*?)\\n    \\}`));
    assert.ok(match, name);
    return match[1];
}
function block(source, start, end) {
    const from = source.indexOf(start);
    const to = source.indexOf(end, from + start.length);
    assert.ok(from >= 0 && to > from, start);
    return source.slice(from, to);
}
function handler(source, name) {
    const match = source.match(new RegExp(`${name}: (?:[^\\n]*=> )?\\{\\n([\\s\\S]*?)\\n        \\}`));
    assert.ok(match, name);
    return match[1];
}
function run(source, context) {
    return vm.runInNewContext(`(function () { ${source}\n })()`, context);
}
function timer() {
    return { pending: false, starts: 0, start() { this.pending = true; this.starts++; },
        stop() { this.pending = false; } };
}
function install(source, names, context) {
    for (const name of names)
        context.root[name] = () => run(body(source, name), context);
}

const worker = block(notifs, "id: bannerProcess", "// Runs even when mirroring");
const recovery = block(notifs, "id: bannerRecovery", "    Connections {");
const ack = worker.match(/onRead: line => \{\n([\s\S]*?)\n            \}/)[1];

function banners() {
    const root = { bannerFailed: false, bannerRecoveryComplete: true,
        bannerConsecutiveFailures: 0,
        bannerFailureLimit: Number(notifs.match(/bannerFailureLimit: (\d+)/)[1]),
        bannerStarting: false, bannerStopping: false, bannerStarted: false,
        pendingBannerApps: [], recoveries: 0, configureBanners() {},
        recoverBanners() { this.recoveries++; } };
    Object.defineProperty(root, "bannerWanted", { get: () => root.bannerRecoveryComplete && !root.bannerFailed });
    const context = { root, bannerProcess: { write() {} }, console: { warn() {} }, Qt: { callLater() {} } };
    return { root, context };
}

for (const spawnFailure of [false, true]) {
    test(`banner retries stop at the cap after ${spawnFailure ? "spawn" : "worker initialization"} failures`, () => {
        const { root, context } = banners();
        for (let i = 1; i <= root.bannerFailureLimit; i++) {
            assert.equal(root.bannerWanted, true);
            if (spawnFailure)
                run(body(notifs, "bannerStartFailed"), context);
            else
                run(handler(worker, "onExited"), { ...context, code: 1 });
            assert.equal(root.bannerConsecutiveFailures, i);
            assert.equal(root.bannerWanted, false);
            run(handler(recovery, "onExited"), { ...context, code: 0 });
            assert.equal(root.bannerConsecutiveFailures, i, "restoration is not a healthy worker");
        }
        assert.equal(root.bannerWanted, false);
        assert.equal(root.recoveries, root.bannerFailureLimit);
    });
}

test("banner process startup does not reset failures, but a command acknowledgement does", () => {
    const { root, context } = banners();
    root.bannerConsecutiveFailures = 2;
    run(handler(worker, "onStarted"), context);
    assert.equal(root.bannerConsecutiveFailures, 2);
    run(ack, { ...context, line: "noise" });
    assert.equal(root.bannerConsecutiveFailures, 2);
    run(ack, { ...context, line: "ok\r" });
    assert.equal(root.bannerConsecutiveFailures, 0);
});

function quotaRig() {
    const root = { enabled: true, keyRefused: false, hubWanted: true, hubOnly: true,
        hubStarting: false, loading: true, hubState: "", hubRecords: [], hubDisabled: [], hubPartial: [],
        summaryRecords: [], providers: [], savedProviders: [], summaryIdentities: [], summaryRevision: 0,
        hubPartialPending: false, clockHolders: 1, adminKey: "test-only", mapHubAccounts: accounts => accounts,
        selectedProviderId: "", writes: [],
        cachePath: "/fake/quota-summary.json", cacheRecord: record => record,
        defaultProviderId() { return this.providers[0]?.id || ""; },
        friendlyError: value => value, hubUpdatedAt: 0 };
    const context = { root, hubTimer: timer(), hubStartCheck: timer(), progressHold: timer(), hubProcess: { running: false, signal() {} },
        cacheFile: { setText(text) { root.writes.push(text); } },
        Hub: { order: rows => rows, merge: (a, b) => [...a, ...b], refusalMatches: record => !!record,
            progress: (rows, records) => [...rows.filter(row => !records.some(r => r.id === row.id)), ...records] } };
    install(quota, ["stopHub", "rebuild", "showRecords", "writeCache", "startHub", "hubFailed", "applyHubStatus",
        "endHubPass", "showHubProgress"], context);
    const args = (name, param) => root[name] = value => run(body(quota, name), { ...context, [param]: value });
    args("mergeRecords", "hubRows");
    args("setSummaryIdentities", "identities");
    args("applyHubProgress", "message");
    args("applyHubSnapshot", "message");
    args("adoptRefusal", "record");
    return context;
}

for (const mixed of [false, true]) {
    test(`a refused key retains ${mixed ? "mixed" : "hub-only"} readings and persisted detail`, () => {
        const context = quotaRig();
        const { root } = context;
        root.hubRecords = [{ id: "codex:hub", provider: "codex", history: { days: { today: 10 } } }];
        root.summaryRecords = mixed ? [{ id: "claude:summary", provider: "claude" }] : [];
        root.rebuild();
        const before = JSON.stringify(root.providers);
        root.keyRefused = true;
        root.stopHub();
        root.writeCache();
        assert.equal(root.hubRecords.length, 1);
        assert.equal(JSON.stringify(root.providers), before);
        assert.equal(JSON.stringify(JSON.parse(root.writes.at(-1)).providers), before);
    });
}

for (const method of ["recordRefusal", "adoptRefusal"]) {
    test(`${method} persists the refusal alongside the last-good readings`, () => {
        const context = quotaRig();
        const { root } = context;
        const record = { code: "key_rejected", fingerprint: "fake-fingerprint" };
        Object.assign(context.Hub, { refusal: () => record, refusalMatches: () => true });
        Object.assign(root, { adminKey: "test-only", abortRequests() {}, showRefusal() {} });
        Object.defineProperty(root, "keyRefusal", {
            get: () => root.keyRefused ? record : null,
            set() {
                root.keyRefused = true;
                root.stopHub(); // QML's hubWanted change while adopting the refusal.
            },
        });
        root.hubRecords = [{ id: "hub", history: { days: { today: 10 } } }];
        root.rebuild();
        run(body(quota, method), { ...context, record, code: "key_rejected" });
        const saved = JSON.parse(root.writes.at(-1));
        assert.equal(saved.providers[0].history.days.today, 10);
        assert.deepEqual(saved.refusal, record);
        assert.equal(root.hubRecords.length, 1);
    });
}

test("empty transient sources cannot erase a loaded cache", () => {
    const context = quotaRig();
    const { root } = context;
    Object.assign(root, { lastUpdatedAt: 0, hubSaved: {}, spend: {}, error: "" });
    const providers = [{ id: "codex:cached", provider: "codex" }];
    run(body(quota, "loadCache"), { ...context, raw: JSON.stringify({ providers, lastUpdatedAt: 123 }) });
    root.rebuild();
    assert.deepEqual(JSON.parse(JSON.stringify(root.providers)), providers);
    assert.equal(root.writes.length, 0);
    root.hubRecords = [{ id: "codex:live", provider: "codex" }];
    root.rebuild();
    assert.equal(root.providers[0].id, "codex:live");
    assert.equal(root.writes.length, 1);
});

test("turning off detail still removes hub rows when a summary exists", () => {
    const { root } = quotaRig();
    root.summaryRecords = [{ id: "summary" }];
    root.hubRecords = [{ id: "hub" }];
    root.stopHub();
    assert.deepEqual(JSON.parse(JSON.stringify(root.providers)), [{ id: "summary" }]);
});

const hubProcess = block(quota, "id: hubProcess", "    onHubWantedChanged:");
const startTimer = block(hubProcess, "id: hubStartCheck", "    Timer {\n        id: hubTimer");
const checkStart = startTimer.match(/onTriggered: \{\n([\s\S]*?)\n        \}/)[1];
for (const synchronous of [true, false]) {
    test(`${synchronous ? "a synchronous" : "an asynchronous"} interpreter spawn failure ends hub loading`, () => {
        const context = quotaRig();
        if (synchronous)
            Object.defineProperty(context.hubProcess, "running", { get: () => false, set() {} });
        context.root.startHub();
        if (!synchronous) {
            context.hubProcess.running = false;
            run(handler(hubProcess, "onRunningChanged"), context);
        }
        assert.equal(context.hubStartCheck.pending, true);
        run(checkStart, context);
        assert.equal(context.root.loading, false);
        assert.equal(context.root.status, "error");
        assert.equal(context.root.error, "helper_failed");
    });
}

test("a real exit wins the deferred spawn check; disabling cancels it", () => {
    const context = quotaRig();
    context.root.startHub();
    context.hubProcess.running = false;
    run(handler(hubProcess, "onRunningChanged"), context);
    run(handler(hubProcess, "onExited"), context);
    context.root.hubState = "handled";
    run(checkStart, context);
    assert.equal(context.root.hubState, "handled");
    context.root.stopHub();
    assert.equal(context.hubStartCheck.pending, false);
    assert.equal(context.root.hubStarting, false);
});

test("progress from a running pass changes the rows only: no cache write, status or age", () => {
    const context = quotaRig();
    const { root } = context;
    const progressHold = { running: false, start() { this.running = true; }, stop() { this.running = false; } };
    Object.assign(context, { progressHold, Date: { now: () => clock } });
    let clock = 0;
    const show = root.showRecords;
    let updates = 0;
    root.showRecords = () => { updates++; clock += cost; return show(); };
    let cost = 300;
    root.showHubProgress = () => run(body(quota, "showHubProgress"), context);
    const elapse = () => { progressHold.running = false; root.showHubProgress(); };
    context.Hub.progress = (rows, records) => [...rows, ...records];
    root.mapHubAccounts = accounts => accounts;
    const progress = (...ids) => run(body(quota, "applyHubProgress"),
        { ...context, message: { accounts: ids.map(id => ({ id, provider: "codex" })), complete: [] } });
    // The saved rows from before a restart are the ones progress updates.
    root.savedProviders = root.providers = [{ id: "saved", provider: "codex" }];
    Object.assign(root, { status: "loading", lastUpdatedAt: 5 });
    const shown = () => root.providers.map(r => r.id).join();
    // A closed drawer does no work for it.
    root.clockHolders = 0;
    progress("a");
    assert.equal(updates, 0);
    // One that has just opened keeps its rows until the slide is over.
    root.clockHolders = 1;
    progressHold.running = true;
    progress("b");
    assert.equal(shown(), "saved");
    elapse();
    assert.equal(shown(), "saved,a,b");
    // The next update waits ten times what this one cost.
    assert.deepEqual([progressHold.running, progressHold.interval], [true, 3000]);
    progress("c");
    assert.deepEqual([shown(), updates], ["saved,a,b", 1]);
    cost = 1;
    elapse();
    assert.deepEqual([shown(), updates, progressHold.interval], ["saved,a,b,c", 2, 1000]);
    // Nothing new since, as while an account hangs: nothing is redrawn.
    elapse();
    assert.deepEqual([updates, progressHold.running], [2, false]);
    assert.deepEqual([root.writes.length, root.status, root.lastUpdatedAt, root.hubRecords.length], [0, "loading", 5, 0]);
    // A line the helper wrote before it was stopped is ignored.
    root.hubWanted = false;
    progress("late");
    assert.equal(shown(), "saved,a,b,c");
});

// A drawer showing one account a running pass has read, over a saved reading.
function midPass() {
    const context = quotaRig();
    const { root } = context;
    Object.assign(root, { abortRequests() {}, showRefusal() {}, hubStarting: false });
    root.hubRecords = [{ id: "a", reading: "old" }, { id: "b", reading: "old" }];
    root.rebuild();
    context.progressHold.running = false;
    root.applyHubProgress({ accounts: [{ id: "a", reading: "new" }], complete: [] });
    const reading = rows => rows.map(r => r.id + ":" + r.reading).sort().join();
    assert.equal(reading(root.providers), "a:new,b:old");
    return { context, root, shown: () => reading(root.providers),
        saved: () => reading(JSON.parse(root.writes.at(-1)).providers) };
}

test("the cache never holds a running pass, whoever writes it", () => {
    for (const write of [
        root => root.writeCache(), // the spend replies
        root => root.rebuild(), // a summary
        root => root.adoptRefusal({ code: "banned" }),
    ]) {
        const { root, saved } = midPass();
        const before = root.writes.length;
        write(root);
        assert.equal(root.writes.length, before + 1);
        assert.equal(saved(), "a:old,b:old");
    }
});

test("however a pass ends, the drawer is back to the last good reading", () => {
    const ends = {
        refusal: root => root.applyHubSnapshot({ state: { refusal: { code: "banned" } } }),
        "refused key": root => { root.keyRefused = true; root.stopHub(); },
        "switched off": root => { root.enabled = false; root.stopHub(); },
        crash: root => root.hubFailed(),
        "exit after it is no longer wanted": root => { root.hubWanted = false; root.hubFailed(); },
        "another summary": root => root.setSummaryIdentities([{ ref: "codex:x" }]),
    };
    for (const [name, end] of Object.entries(ends)) {
        const { context, root, shown } = midPass();
        root.hubPartialPending = true;
        context.progressHold.pending = true;
        end(root);
        assert.equal(shown(), "a:old,b:old", name);
        assert.deepEqual([root.hubPartial.length, root.hubPartialPending, context.progressHold.pending], [0, false, false], name);
        // The next pass starts from the saved rows, not from the abandoned ones.
        Object.assign(root, { enabled: true, hubWanted: true });
        root.applyHubProgress({ accounts: [{ id: "b", reading: "new" }], complete: [] });
        assert.equal(shown(), "a:old,b:new", name);
    }
    // Another endpoint ends it too.
    assert.match(body(quota, "applyEndpoint"), /abortRequests\(\);\s+root\.endHubPass\(\);/);
});

test("progress matched against another summary never shows beside its rows", () => {
    const { root } = quotaRig();
    root.hubOnly = false;
    root.setSummaryIdentities([{ ref: "codex:row" }]);
    root.summaryRecords = [{ id: "row" }];
    root.rebuild();
    const ids = () => root.providers.map(r => r.id).join();
    const progress = summaryRevision => root.applyHubProgress({ accounts: [{ id: "login", summaryRevision }], complete: [] });
    progress(0); // read before the helper had the summary
    assert.equal(ids(), "row");
    // The same summary again changes nothing; matched progress shows.
    root.setSummaryIdentities([{ ref: "codex:row" }]);
    progress(1);
    assert.equal(ids(), "row,login");
    // With no summary to expect, nothing is held back.
    const alone = quotaRig().root;
    alone.applyHubProgress({ accounts: [{ id: "login", summaryRevision: 7 }], complete: [] });
    assert.equal(alone.providers.map(r => r.id).join(), "login");
});

const keepalive = block(quota, "id: keepaliveProcess", "    function applyKeepaliveSummary");
const consume = keepalive.match(/onRead: data => \{\n([\s\S]*?)\n            \}/)[1];
test("the keepalive consumer exposes partial inference failure and quota-only reads", () => {
    const root = { keepaliveError: "", keepaliveTotal: 7 };
    const context = { root, qsTr: text => {
        const format = value => ({ arg: argument => format(value.replace(/%\d/, String(argument))), toString: () => value });
        return format(text);
    } };
    root.applyKeepaliveSummary = message => run(body(quota, "applyKeepaliveSummary"), { ...context, message });
    for (const counts of [{ succeeded: 1, fallback: 0, failed: 1 }, { succeeded: 0, fallback: 2, failed: 0 }]) {
        run(consume, { ...context, data: JSON.stringify({ ok: false, ...counts }) });
        assert.equal(String(root.keepaliveError),
            `Keepalive: ${counts.succeeded} inference succeeded, ${counts.fallback} quota reads only, ${counts.failed} failed`);
    }
    root.keepaliveError = "";
    run(consume, { ...context, data: JSON.stringify({ ok: true, succeeded: 2, fallback: 0, failed: 0 }) });
    assert.equal(root.keepaliveError, "");
});

// PowerShell 7 resolution in every shipped caller follows one order: the
// CAELESTIA_POWERSHELL override, then each fixed install location only after
// WindowsFiles.isFile confirms the candidate exists. An unverified path is
// never returned; with no candidate the result is "" so callers stay disabled
// instead of spawning an empty or missing program.
function powerShellResolver(source, name) {
    const match = source.match(new RegExp(`readonly property string ${name}: \\{\\n([\\s\\S]*?)\\n    \\}`));
    assert.ok(match, `${name} resolver`);
    return match[1];
}

function resolvePowerShell(resolver, environment, existing) {
    const context = {
        Quickshell: { env: name => environment[name] },
        WindowsFiles: { isFile: candidate => existing.has(candidate) },
    };
    return run(resolver, context);
}

const PF = "C:\\Program Files";
const LAD = "C:\\Users\\fixture\\AppData\\Local";
const MSI = PF + "\\PowerShell\\7\\pwsh.exe";
const PER_USER = LAD + "\\Programs\\PowerShell\\7\\pwsh.exe";
const STORE = LAD + "\\Microsoft\\WindowsApps\\Microsoft.PowerShell_8wekyb3d8bbwe\\pwsh.exe";

for (const [file, name] of [
    [notifs, "powerShellExecutable"],
    [sessionBackend, "powershell"],
    [wallpaperFolder, "powerShellExecutable"],
    [updatesPage, "powerShellExecutable"],
]) {
    const sourceName = { [notifs]: "Notifs.qml", [sessionBackend]: "NativeSessionBackend.qml",
        [wallpaperFolder]: "WallpaperFolderService.qml", [updatesPage]: "UpdatesPage.qml" }[file];
    const resolver = powerShellResolver(file, name);
    const env = { ProgramFiles: PF, LOCALAPPDATA: LAD };

    test(`${sourceName} honors CAELESTIA_POWERSHELL before probing`, () => {
        assert.equal(resolvePowerShell(resolver, { ...env, CAELESTIA_POWERSHELL: "D:\\tools\\pwsh.exe" }, new Set()),
            "D:\\tools\\pwsh.exe");
    });

    test(`${sourceName} returns the machine-wide install only after probing it`, () => {
        assert.equal(resolvePowerShell(resolver, env, new Set([MSI])), MSI);
        // An unprobed ProgramFiles candidate is never returned: when the MSI
        // file is absent the next candidates are tried instead.
        assert.notEqual(resolvePowerShell(resolver, env, new Set([STORE])), MSI);
    });

    test(`${sourceName} falls back to the per-user install when the MSI is absent`, () => {
        assert.equal(resolvePowerShell(resolver, env, new Set([PER_USER])), PER_USER);
    });

    test(`${sourceName} falls back to the Store alias when only it exists`, () => {
        assert.equal(resolvePowerShell(resolver, env, new Set([STORE])), STORE);
    });

    test(`${sourceName} prefers the per-user install over the Store alias`, () => {
        assert.equal(resolvePowerShell(resolver, env, new Set([PER_USER, STORE])), PER_USER);
    });

    test(`${sourceName} returns an empty path when no candidate exists`, () => {
        assert.equal(resolvePowerShell(resolver, env, new Set()), "");
        assert.equal(resolvePowerShell(resolver, {}, new Set()), "");
    });
}

test("Notifs.qml never runs the banner helper without a resolved interpreter", () => {
    // bannerWanted and the recovery guard both require a non-empty resolved
    // executable, so a machine with no probed pwsh.exe keeps the banner
    // processes stopped instead of spawning an empty program path.
    assert.match(notifs, /bannerWanted: [^\n]*\n[^\n]*powerShellExecutable !== ""/);
    assert.match(notifs, /function recoverBanners\(\): void \{\n\s+if \(bannerHelper !== "" && powerShellExecutable !== ""/);
});
