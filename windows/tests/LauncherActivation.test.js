// Headless checks of the launcher activation contract (#198).
// Run: node --test windows/tests/LauncherActivation.test.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const repo = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(repo, file), "utf8");
const helper = "windows/shell/adapters/modules/launcher/LauncherActivation.js";
const L = vm.runInNewContext(read(helper).replace(/^\.pragma library\s*/, "")
    + "\n;({isPresentationCurrent, sameEntry, resolve, makePending, pendingAction})");

const app = (id, extra = {}) => Object.assign({ id, name: id }, extra);
const action = (name, calls) => ({ name, onClicked: list => calls.push([name, list]) });

test("presentation is current only for the committed generation and mode", () => {
    const view = { presenting: false, requestedGeneration: 3, presentedGeneration: 3, presentedState: "apps", state: "apps" };
    assert.equal(L.isPresentationCurrent(view), true);
    assert.equal(L.isPresentationCurrent({ ...view, presenting: true }), false, "mid-transition");
    assert.equal(L.isPresentationCurrent({ ...view, requestedGeneration: 4 }), false, "newer query");
    assert.equal(L.isPresentationCurrent({ ...view, state: "actions" }), false, "delegate mode changed");
    assert.equal(L.isPresentationCurrent({ ...view, state: "wallpapers", presentedState: "wallpapers" }), false);
    assert.equal(L.isPresentationCurrent(null), false);
});

test("entries keep identity by object or stable id", () => {
    const a = app("fixture.alpha");
    assert.equal(L.sameEntry(a, a), true);
    assert.equal(L.sameEntry(a, app("fixture.alpha")), true);
    assert.equal(L.sameEntry(a, app("fixture.beta")), false);
    assert.equal(L.sameEntry(app(""), app("")), false);
    assert.equal(L.sameEntry(0, null), false);
});

test("app rows launch through the matching row or the app launcher", () => {
    const alpha = app("fixture.alpha");
    const row = { modelData: alpha, launchNormal() {}, launchElevated() { return true; } };
    assert.equal(L.resolve("apps", "normal", [alpha], 0, row).handler, "appItem");
    assert.equal(L.resolve("apps", "normal", [alpha], 0, null).handler, "app");
    // A replaced delegate holding another entry is never used.
    const replaced = { ...row, modelData: app("fixture.beta") };
    const plan = L.resolve("apps", "normal", [alpha], 0, replaced);
    assert.equal(plan.handler, "app");
    assert.equal(plan.entry, alpha);
});

test("elevation needs an app row whose delegate holds the same entry", () => {
    const alpha = app("fixture.alpha");
    const row = { modelData: alpha, launchElevated() { return true; } };
    assert.equal(L.resolve("apps", "elevated", [alpha], 0, row).handler, "appElevated");
    assert.equal(L.resolve("apps", "elevated", [alpha], 0, null).handler, "none");
    assert.equal(L.resolve("apps", "elevated", [alpha], 0, { modelData: app("fixture.beta"), launchElevated() {} }).handler, "none");
    for (const state of ["actions", "scheme", "variant", "calc"])
        assert.equal(L.resolve(state, "elevated", [action("x", [])], 0, { onClicked() {} }).handler, "none", state);
});

test("an action record never reaches the app launcher", () => {
    const calls = [];
    const record = action("Calculator", calls);
    // The apps delegate can still be showing while values already hold actions.
    assert.equal(L.resolve("apps", "normal", [record], 0, null).handler, "none");
    assert.equal(L.resolve("apps", "normal", [record], 0, { modelData: record, launchNormal() {} }).handler, "none");
    assert.equal(L.resolve("apps", "elevated", [record], 0, { modelData: record, launchElevated() {} }).handler, "none");
    assert.equal(calls.length, 0);
});

test("an app entry never runs as an action, scheme or variant", () => {
    for (const state of ["actions", "scheme", "variant"]) {
        assert.equal(L.resolve(state, "normal", [app("fixture.alpha")], 0, null).handler, "none", state);
        const calls = [];
        const plan = L.resolve(state, "normal", [action("row", calls)], 0, null);
        assert.equal(plan.handler, "action", state);
        plan.entry.onClicked("list");
        assert.deepEqual(calls, [["row", "list"]]);
    }
});

test("calculator rows need a live calculator delegate", () => {
    assert.equal(L.resolve("calc", "normal", [0], 0, { onClicked() {} }).handler, "calc");
    assert.equal(L.resolve("calc", "normal", [0], 0, null).handler, "none");
    assert.equal(L.resolve("calc", "normal", [0], 0, { modelData: app("fixture.alpha") }).handler, "none");
});

test("zero results, bad indexes and unknown kinds activate nothing", () => {
    assert.equal(L.resolve("apps", "normal", [], 0, null).handler, "none");
    assert.equal(L.resolve("apps", "normal", [app("a")], -1, null).handler, "none");
    assert.equal(L.resolve("apps", "normal", [app("a")], 1, null).handler, "none");
    assert.equal(L.resolve("apps", "normal", undefined, 0, null).handler, "none");
    assert.equal(L.resolve("apps", "pointer", [app("a")], 0, null).handler, "none");
    assert.equal(L.resolve("wallpapers", "normal", [app("a")], 0, null).handler, "none");
});

test("one pending activation waits for its generation and is cancelled otherwise", () => {
    assert.equal(L.pendingAction(null, 1, true, true), "none");
    const pending = L.makePending(5, "normal");
    assert.equal(L.pendingAction(pending, 5, true, false), "wait");
    assert.equal(L.pendingAction(pending, 5, true, true), "run");
    assert.equal(L.pendingAction(pending, 6, true, true), "cancel", "a newer query");
    assert.equal(L.pendingAction(pending, 5, false, true), "cancel", "the launcher closed");
});

// Simulates AppList's request/commit sequence for an apps -> actions change
// with Enter before the transition commits.
test("a deferred Enter runs once against the requested mode", () => {
    const view = { presenting: false, requestedGeneration: 0, presentedGeneration: 0, presentedState: "apps", state: "apps" };
    let query = 0;
    let pending = null;
    const ran = [];
    const enter = () => {
        pending = null;
        if (L.isPresentationCurrent(view))
            ran.push(view.state);
        else
            pending = L.makePending(query, "normal");
    };
    const flush = () => {
        const next = L.pendingAction(pending, query, true, L.isPresentationCurrent(view));
        if (next === "run") {
            pending = null;
            ran.push(view.state);
        } else if (next === "cancel") {
            pending = null;
        }
    };

    // Type the action prefix: request a generation, start the transition.
    query++; view.requestedGeneration++; view.state = "actions"; view.presenting = true;
    enter();
    flush();
    assert.deepEqual(ran, [], "nothing runs on the stale rows");
    // Commit the new delegate.
    view.presentedGeneration = view.requestedGeneration; view.presentedState = "actions"; view.presenting = false;
    flush();
    flush();
    assert.deepEqual(ran, ["actions"]);

    // Remove the prefix, Enter, then type again before the commit.
    query++; view.requestedGeneration++; view.state = "apps"; view.presenting = true;
    enter();
    query++; view.requestedGeneration++;
    view.presentedGeneration = view.requestedGeneration; view.presentedState = "apps"; view.presenting = false;
    flush();
    assert.deepEqual(ran, ["actions"], "typing cancelled the held Enter");
});

test("production launcher files use the typed contract instead of raw search text", () => {
    const content = read("windows/shell/adapters/modules/launcher/Content.qml");
    const accepted = content.match(/onAccepted:[^\n]*/)?.[0] ?? "";
    assert.equal(accepted.trim(), 'onAccepted: list.activateCurrent("normal")');
    assert.doesNotMatch(content, /modelData\.onClicked|currentItem\.onClicked|Apps\.launchWithFeedback/);
    assert.match(content, /return list\.activateCurrent\("elevated"\);/);

    const contentList = read("windows/shell/adapters/modules/launcher/ContentList.qml");
    assert.match(contentList, /function activateCurrent\(kind: string\): bool/);
    assert.match(contentList, /LauncherActivation\.pendingAction\(/);

    const appList = read("modules/launcher/AppList.qml");
    assert.match(appList, /function activateIndex\(index: int, kind: string\): bool/);
    assert.match(appList, /LauncherActivation\.resolve\(state, kind, entries, index, itemAtIndex\(index\)\)/);
    assert.match(appList, /root\.stampPresented\(root\.committingGeneration\)/);

    for (const item of ["modules/launcher/items/ActionItem.qml", "modules/launcher/items/SchemeItem.qml",
        "modules/launcher/items/VariantItem.qml", "windows/shell/adapters/modules/launcher/items/AppItem.qml",
        "windows/shell/adapters/modules/launcher/items/CalcItem.qml"])
        assert.match(read(item), /activateIndex\(/, item);

    const sources = JSON.parse(read("windows/shell/sources.json"));
    assert.equal(sources["windows/shell/adapters/modules/launcher/LauncherActivation.js"], "modules/launcher/LauncherActivation.js");
});
