// Hub mode's pure parts, run as shipped in a vm: provider order, the summary and
// hub merge (dedupe by identity), the identities sent to the helper, and the
// usage rows the drawer builds from a hub read's history.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const test = require("node:test");

function load(file) {
    const context = vm.createContext({});
    vm.runInContext(fs.readFileSync(path.resolve(__dirname, file), "utf8").replace(/^\.pragma library\s*$/m, ""), context);
    return (name, ...args) => {
        const out = vm.runInContext(`${name}.apply(null, args)`, Object.assign(context, { args }));
        return out === undefined ? out : JSON.parse(JSON.stringify(out));
    };
}
const hub = load("../quota/services/QuotaHub.js");
const logic = load("../quota/modules/quota/QuotaLogic.js");

const row = (provider, id, extra = {}) => Object.assign({ id: provider + ":" + id, provider, tierLabel: "Plan", planReported: true, limits: [] }, extra);

test("order is codex-first, then the rest in first-seen order", () => {
    const out = hub("order", [row("zai", "z"), row("mystery", "m"), row("claude", "c1"), row("codex", "x"), row("claude", "c2")]);
    assert.deepEqual(out.map(r => r.id), ["codex:x", "claude:c1", "claude:c2", "zai:z", "mystery:m"]);
});

test("a hub account matched to a summary row adds its detail instead of a second row", () => {
    const summary = [row("codex", "codex-hub-row", { limits: [{ title: "5-hour", percent: 0.3 }] }), row("claude", "s1")];
    const history = { days: { "2026-11-04": { totals: { tokens: 5 } } } };
    const resets = { count: 2, expiries: ["2026-11-06T00:00:00Z"] };
    const hubRows = [
        row("codex", "hub-aaa", { summaryRef: "codex:codex-hub-row", history, resetCredits: resets, limits: [{ title: "x" }] }),
        row("antigravity", "hub-bbb", { summaryRef: "" }),
        row("claude", "hub-ccc", { summaryRef: "claude:gone" }),
    ];
    const out = hub("order", hub("merge", summary, hubRows));
    assert.deepEqual(out.map(r => r.id), ["codex:codex-hub-row", "claude:s1", "claude:hub-ccc", "antigravity:hub-bbb"]);
    assert.deepEqual(out[0].history, history);
    assert.deepEqual(out[0].resetCredits, resets);
    // The summary's own windows stay.
    assert.deepEqual(out[0].limits, [{ title: "5-hour", percent: 0.3 }]);
    // The inputs are not changed.
    assert.equal(summary[0].history, undefined);
});

test("progress updates rows in place and adds only whole providers", () => {
    const limits = [{ title: "5-hour", percent: 0.3 }];
    const saved = (provider, tag, extra) => row(provider, "cached-" + tag, Object.assign({ hubId: tag, limits }, extra));
    const read = (provider, tag, extra) => row(provider, tag, Object.assign({ hubId: tag, limits, fresh: true }, extra));
    const show = (...args) => hub("progress", ...args).map(r => r.id + (r.fresh ? "*" : ""));
    const rows = [saved("codex", "a"), saved("codex", "b"), saved("claude", "c"), row("zai", "z")];
    // One account of an unfinished provider: its own row, same place, nothing else.
    assert.deepEqual(show(rows, [read("codex", "b")], []), ["codex:cached-a", "codex:b*", "claude:cached-c", "zai:z"]);
    // A login with no row yet waits for its provider, whether that has rows or not.
    assert.deepEqual(show(rows, [read("codex", "new"), read("antigravity", "g")], []), rows.map(r => r.id));
    assert.deepEqual(show([], [read("codex", "a")], []), []);
    // A complete provider is replaced as a whole: added and removed logins show.
    assert.deepEqual(show(rows, [read("codex", "a"), read("codex", "new")], ["codex"]),
        ["codex:a*", "codex:new*", "claude:cached-c", "zai:z"]);
    // A first read that failed has no windows and does not empty the saved row.
    assert.deepEqual(show(rows, [read("claude", "c", { limits: [] })], []), rows.map(r => r.id));
});

test("a hub plan fills only a summary row that reported none", () => {
    const out = hub("merge", [row("codex", "a", { tierLabel: "Codex", planReported: false }), row("codex", "b")],
        [row("codex", "h1", { summaryRef: "codex:a", tierLabel: "Pro 200" }), row("codex", "h2", { summaryRef: "codex:b", tierLabel: "Pro 200" })]);
    assert.deepEqual(out.map(r => r.tierLabel), ["Pro 200", "Plan"]);
});

test("identities name each summary row by its drawer id and reported identity", () => {
    const out = hub("identities", { providers: [
        { id: "Open_Code", accounts: [{ id: "a1", label: "me@example.test" }, null, { id: "", label: "" }] },
        null,
        { id: "codex", accounts: [{ id: "c1", label: "c@example.test", email: "c@example.test" }] },
    ] });
    assert.deepEqual(out, [
        { ref: "open-code:a1", provider: "open-code", keys: ["me@example.test", "a1"] },
        { ref: "codex:c1", provider: "codex", keys: ["c@example.test", "c1", "c@example.test"] },
    ]);
    assert.deepEqual(hub("identities", null), []);
});

const NOW = Date.parse("2026-11-04T12:00:00Z");
const day = (tokens, input, cached, output, models) => ({ totals: { tokens, input, cached, output, turns: 3 }, byModel: models });
const account = days => ({ history: { days } });

test("usage rows sum a provider's accounts per UTC range, with Top Models", () => {
    const accounts = [
        account({ "2026-11-04": day(100, 10, 80, 10, { a: { tokens: 60 }, b: { tokens: 40 } }),
                  "2026-11-03": day(50, 5, 40, 5, { a: { tokens: 50 } }),
                  "2026-10-01": day(999, 0, 0, 0, {}) }),
        account({ "2026-11-04": day(100, 10, 80, 10, { b: { tokens: 100 } }) }),
        { history: null },
    ];
    const today = logic("usageFor", accounts, "today", NOW);
    assert.equal(today.tokens, 200);
    assert.deepEqual(today.models, [{ name: "b", tokens: 140 }, { name: "a", tokens: 60 }]);
    assert.equal(logic("usageFor", accounts, "yesterday", NOW).tokens, 50);
    // Thirty days back from today, so October 1 is out.
    assert.equal(logic("usageFor", accounts, "month", NOW).tokens, 250);
    assert.equal(logic("usageFor", [{}, { history: {} }], "today", NOW), null);
    // An account with history but nothing today reads 0, not missing.
    assert.equal(logic("usageFor", [account({})], "today", NOW).tokens, 0);
});

test("the usage detail has the cost, tokens, mix and model shares", () => {
    const usage = logic("usageFor", [account({ "2026-11-04": day(16.1e6, 1.2e6, 14.3e6, 0.6e6, { m1: { tokens: 12e6 }, m2: { tokens: 4.1e6 } }) })], "today", NOW);
    const detail = logic("usageDetail", "Today", 4.82, usage);
    assert.deepEqual(detail.figures, ["$4.82", "16.1M tokens"]);
    assert.deepEqual(detail.tokenParts.map(p => p.title), ["Input", "Cache Read", "Output"]);
    assert.equal(detail.fillsTotal, true);
    assert.deepEqual(detail.models, [{ name: "m1", value: "75%" }, { name: "m2", value: "25%" }]);
    // Spend alone (CPA Manager without a hub) keeps the old detail.
    assert.deepEqual(logic("usageDetail", "Today", 1.5, null), { title: "Today", figures: ["$1.50"] });
    // Parts that do not add up to the total draw no mix bar.
    const partial = logic("usageFor", [account({ "2026-11-04": { totals: { tokens: 100, output: 10 } } })], "today", NOW);
    const partialDetail = logic("usageDetail", "Today", null, partial);
    assert.equal(partialDetail.fillsTotal, false);
    assert.deepEqual(partialDetail.tokenParts, [{ title: "Output", number: 10 }]);
    assert.deepEqual(partialDetail.models, []);
});

test("a refused key is remembered by a salted SHA-256 fingerprint, the same one the helper writes", () => {
    const crypto = require("node:crypto");
    for (const key of ["", "k", "SENTINEL-ADMIN-KEY-5d0b3e", "ключ-🔑", "x".repeat(200)]) {
        const expected = crypto.createHash("sha256").update("salt01\0" + key, "utf8").digest("hex").slice(0, 16);
        assert.equal(hub("fingerprint", "salt01", key), expected);
    }
    const record = hub("refusal", "key_rejected", "the-key", 1000);
    assert.equal(record.code, "key_rejected");
    assert.equal(record.until, 0);
    assert.ok(!JSON.stringify(record).includes("the-key"));
    assert.equal(hub("refusalMatches", record, "the-key"), true);
    assert.equal(hub("refusalMatches", record, "a-new-key"), false);
    assert.equal(hub("refusalMatches", record, ""), false);
    assert.equal(hub("refusal", "banned", "k", 1000).until, 1000 + 30 * 60000);
    // A record written by providers/hub.py (salt "a1b2", key "test-admin-key-0001").
    const python = { salt: "a1b2", code: "key_rejected", until: 0,
                     fingerprint: crypto.createHash("sha256").update("a1b2\0test-admin-key-0001").digest("hex").slice(0, 16) };
    assert.equal(hub("refusalMatches", python, "test-admin-key-0001"), true);
});

test("only a 401 or an IP ban closes the gate", () => {
    assert.equal(hub("refusalCode", 401, ""), "key_rejected");
    assert.equal(hub("refusalCode", 403, '{"error":"IP banned due to too many failed attempts"}'), "banned");
    assert.equal(hub("refusalCode", 403, '{"error":"remote management disabled"}'), "");
    assert.equal(hub("refusalCode", 404, ""), "");
    assert.equal(hub("refusalCode", 200, "{}"), "");
});

test("a ban window expires on its own; a 401 never does", () => {
    const crypto = require("node:crypto");
    const banned = { salt: "s1", code: "banned", until: 5000,
                     fingerprint: crypto.createHash("sha256").update("s1\0the-key").digest("hex").slice(0, 16) };
    assert.equal(hub("refusalExpired", banned, "the-key", 4999), false);
    assert.equal(hub("refusalExpired", banned, "the-key", 5000), true);
    // Another key, or a 401, is not retryable this way.
    assert.equal(hub("refusalExpired", banned, "other-key", 9999), false);
    const rejected = Object.assign({}, banned, { code: "key_rejected", until: 0 });
    assert.equal(hub("refusalExpired", rejected, "the-key", 9999), false);
});

test("a request is tagged by the key it used, without the key", () => {
    const a = hub("requestTag", "SENTINEL-KEY-A");
    assert.equal(a, hub("requestTag", "SENTINEL-KEY-A"));
    assert.notEqual(a, hub("requestTag", "SENTINEL-KEY-B"));
    assert.equal(a.length, 16);
    assert.ok(!a.includes("SENTINEL"));
});

test("an account that reports itself is not covered by its provider's error", () => {
    for (const status of ["ok", "disabled", "inactive"])
        assert.equal(hub("reportsItself", { status }), true);
    for (const account of [{ status: "error" }, { status: "" }, {}, null])
        assert.equal(hub("reportsItself", account), false);
});

test("the hub marks switched-off logins and accounts Google wants verified", () => {
    const summary = [row("codex", "on"), row("codex", "off"),
        row("antigravity", "g", { quotaAuthRequired: true, errorCode: "unauthorized", quotaError: "Signed out" })];
    const verify = row("antigravity", "hub-g", { summaryRef: "antigravity:g", errorCode: "verify_required", quotaError: "Verify" });
    const out = hub("merge", summary, [verify], ["codex:off"]);
    assert.deepEqual(out.map(r => !!r.disabled), [false, true, false]);
    assert.equal(out[2].errorCode, "verify_required");
    assert.equal(out[2].quotaError, "Verify");
    // A row the summary read successfully keeps its own state.
    assert.equal(hub("merge", [row("antigravity", "g")], [verify], [])[0].quotaError, undefined);
});
