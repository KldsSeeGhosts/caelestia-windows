// The drawer's pure logic, QuotaLogic.js, run as shipped in a vm: pooled limits,
// severity, gauge captions, money, reset countdowns and per-provider spend.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const test = require("node:test");

const source = fs.readFileSync(path.resolve(__dirname, "../quota/modules/quota/QuotaLogic.js"), "utf8")
    .replace(/^\.pragma library\s*$/m, "");
const Logic = vm.createContext({});
vm.runInContext(source, Logic);
// Results are copied out of the vm so deepEqual compares plain local objects.
const call = (name, ...args) => {
    const out = vm.runInContext(`${name}.apply(null, args)`, Object.assign(Logic, { args }));
    return out === undefined ? out : JSON.parse(JSON.stringify(out));
};

const limit = (title, used, resetsAt = "") => ({ title, label: title, percent: used, resetsAt });
const account = (provider, name, limits) => ({ provider, accountLabel: name, limits });
const NOW = Date.parse("2026-11-04T12:00:00Z");
const later = ms => new Date(NOW + ms).toISOString();
const MIN = 60000, HOUR = 3600000, DAY = 86400000;

test("severity: warning at 30% left or less, critical at 10% or less", () => {
    assert.equal(call("severity", 0.31), "normal");
    assert.equal(call("severity", 0.30), "warning");
    assert.equal(call("severity", 0.11), "warning");
    assert.equal(call("severity", 0.10), "critical");
    assert.equal(call("severity", 0), "critical");
    assert.equal(call("severity", null), "normal");
});

test("a gauge's caption shortens the window's name", () => {
    assert.equal(call("shortTitle", limit("5-hour", 0.2)), "5h");
    assert.equal(call("shortTitle", limit("Five Hour", 0.2)), "5h");
    assert.equal(call("shortTitle", limit("Five-Hour", 0.2)), "5h");
    assert.equal(call("shortTitle", limit("5h", 0.2)), "5h");
    assert.equal(call("shortTitle", limit("Twelve Hour", 0.2)), "12h");
    assert.equal(call("shortTitle", limit("24h", 0.2)), "Day");
    assert.equal(call("shortTitle", limit("Daily", 0.2)), "Day");
    assert.equal(call("shortTitle", limit("Weekly", 0.2)), "Week");
    assert.equal(call("shortTitle", limit("Monthly", 0.2)), "Month");
    assert.equal(call("shortTitle", limit("Opus · Weekly", 0.2)), "Week");
    assert.equal(call("shortTitle", limit("API", 0.2)), "API");
});

test("dollars read like an OpenUsage row", () => {
    assert.equal(call("money", 4), "$4");
    assert.equal(call("money", 4.82), "$4.82");
    assert.equal(call("money", 182.4), "$182.40");
    assert.equal(call("money", 0), "$0");
    assert.equal(call("money", 1234), "$1.2K");
    assert.equal(call("money", 2500000), "$2.5M");
});

test("reset countdowns read like OpenUsage's", () => {
    assert.equal(call("resetShort", later(6 * DAY + 23 * HOUR + 5 * MIN), NOW), "6d 23h");
    assert.equal(call("resetShort", later(4 * HOUR + 10 * MIN), NOW), "4h 10m");
    assert.equal(call("resetShort", later(4 * HOUR + 9 * MIN + 1000), NOW), "4h 10m", "minutes round up");
    assert.equal(call("resetShort", later(12 * MIN), NOW), "12m");
    assert.equal(call("resetShort", later(2 * HOUR), NOW), "2h");
    assert.equal(call("resetShort", later(5 * MIN), NOW), "soon");
    assert.equal(call("resetShort", later(-MIN), NOW), "soon");
    assert.equal(call("resetShort", "", NOW), "");
    assert.equal(call("resetShort", "not a date", NOW), "");
});
test("the spoken countdown names its units", () => {
    assert.equal(call("resetSpoken", later(4 * HOUR + 53 * MIN), NOW), "4 hours 53 minutes");
    assert.equal(call("resetSpoken", later(HOUR), NOW), "1 hour");
    assert.equal(call("resetSpoken", later(HOUR + MIN), NOW), "1 hour 1 minute");
    assert.equal(call("resetSpoken", later(45 * MIN), NOW), "45 minutes");
    assert.equal(call("resetSpoken", later(6 * DAY + 23 * HOUR), NOW), "6 days 23 hours");
    assert.equal(call("resetSpoken", later(2 * DAY), NOW), "2 days");
    assert.equal(call("resetSpoken", "", NOW), "");
});

test("spend is one provider's own cost, null until the range loads", () => {
    const spend = {
        today: { rows: [{ provider: "codex", cost: 1.62 }, { provider: "claude", cost: 1.44 }] },
        month: { rows: [] },
    };
    assert.equal(call("spendFor", spend, "today", "claude"), 1.44);
    assert.equal(call("spendFor", spend, "today", "openai"), 1.62, "vendor names fold onto the analytics id");
    assert.equal(call("spendFor", spend, "today", "zai"), 0, "a loaded range without that provider is zero");
    assert.equal(call("spendFor", spend, "yesterday", "claude"), null);
    assert.equal(call("spendFor", {}, "today", "claude"), null);
});

test("an account's windows run shortest first, then weekly, then model-scoped", () => {
    const titles = call("accountWindows", account("claude", "a", [
        limit("Opus · Weekly", 0.5), limit("Weekly", 0.5), limit("5-hour", 0.5),
    ])).map(l => l.title);
    assert.deepEqual(titles, ["5-hour", "Weekly", "Opus · Weekly"]);
    // Word-form and compact hour labels compact in shortTitle only; windowHours
    // ranking keeps Weekly and Monthly ahead of unrecognized raw labels.
    assert.equal(call("windowHours", "5-hour"), 5);
    assert.equal(call("windowHours", "Daily"), 24);
    assert.equal(call("windowHours", "Five Hour"), 0);
    assert.equal(call("windowHours", "5h"), 0);
    const wordTitles = call("accountWindows", account("antigravity", "b", [
        limit("Weekly", 0.0), limit("Five Hour", 0.0),
    ])).map(l => l.title);
    assert.deepEqual(wordTitles, ["Weekly", "Five Hour"]);
    const compactTitles = call("accountWindows", account("antigravity", "c", [
        limit("5h", 0.2), limit("Monthly", 0.3), limit("Weekly", 0.4),
    ])).map(l => l.title);
    assert.deepEqual(compactTitles, ["Weekly", "Monthly", "5h"]);
});

test("token counts read like OpenUsage's", () => {
    assert.equal(call("count", 331.4e6), "331.4M");
    assert.equal(call("count", 16.1e6), "16.1M");
    assert.equal(call("count", 1.2e6), "1.2M");
    assert.equal(call("count", 3.3e9), "3.3B");
    assert.equal(call("count", 842), "842");
    assert.equal(call("count", 1500), "1.5K");
});

test("reset credits: earliest first, numbered, absolute time, countdown and expiry colour", () => {
    const local = (y, m, d, h, min) => new Date(y, m, d, h, min).getTime();
    const now = local(2026, 10, 4, 16, 0);
    const entries = call("resetEntries", [
        new Date(local(2026, 10, 30, 15, 32)).toISOString(),
        new Date(local(2026, 10, 6, 18, 51)).toISOString(),
        new Date(local(2026, 10, 4, 16, 3)).toISOString(),
    ], now);
    assert.deepEqual(entries.map(e => e.number), [1, 2, 3]);
    assert.equal(entries[0].time, "Expiring soon", "within five minutes");
    assert.equal(entries[0].countdown, "");
    assert.equal(entries[0].severity, "critical");
    assert.equal(entries[1].time, "Nov 6 at 6:51 PM");
    assert.equal(entries[1].countdown, "2d 2h");
    assert.equal(entries[1].severity, "warning", "within 7 days");
    assert.equal(entries[2].time, "Nov 30 at 3:32 PM");
    assert.equal(entries[2].severity, "normal");
    assert.equal(call("whenAbsolute", local(2026, 10, 4, 20, 5), now), "today at 8:05 PM");
    assert.equal(call("whenAbsolute", local(2026, 10, 5, 9, 0), now), "tomorrow at 9:00 AM");
});

const pct = value => Math.round(value * 100);

test("a pooled limit averages its accounts and keeps a segment for each", () => {
    const pools = call("pooledLimits", [
        account("codex", "a", [limit("Weekly", 0.33), limit("5-hour", 1)]),
        account("codex", "b", [limit("5-hour", 0.75), limit("Weekly", 0.63)]),
        account("codex", "c", [limit("Weekly", 1)]),
    ]);
    assert.deepEqual(pools.map(p => p.label), ["5 hours", "Week"], "shortest first");
    assert.deepEqual(pools.map(p => pct(p.remaining)), [13, 35]);
    assert.deepEqual(pools[0].segments.map(s => [s.account.accountLabel, pct(s.remaining), s.severity]), [["a", 0, "critical"], ["b", 25, "warning"]]);
    assert.deepEqual(pools.map(p => p.severity), ["warning", "normal"]);
    assert.deepEqual(call("pooledLimits", []), []);
});

test("the next refill is the soonest reset that returns something", () => {
    const next = (...limits) => call("pooledLimits", limits.map((l, i) => account("codex", "a" + i, [l])))[0].next;
    const one = next(limit("5-hour", 1, later(3 * HOUR)), limit("5-hour", 0.75, later(2 * HOUR)));
    assert.equal(one.resetsAt, later(2 * HOUR));
    assert.equal(pct(one.gain), 38);
    const both = next(limit("5-hour", 1, later(2 * HOUR + 20000)), limit("5-hour", 0.5, later(2 * HOUR)));
    assert.equal(pct(both.gain), 75, "accounts that reset together count together");
    const skip = next(limit("5-hour", 0, later(HOUR)), limit("5-hour", 0.5, later(2 * HOUR)));
    assert.equal(skip.resetsAt, later(2 * HOUR), "a full account's reset returns nothing");
    assert.equal(next(limit("5-hour", 0.5)), null, "no reset reported");
    assert.equal(next(limit("5-hour", 0, later(HOUR))), null, "nothing to refill");
});

test("missing is not zero, and unreported accounts stay out of the average", () => {
    const pool = call("pooledLimits", [account("x", "a", [limit("Weekly", null)]), account("x", "b", [limit("Weekly", 0.4)])])[0];
    assert.equal(pct(pool.remaining), 60);
    assert.equal(pool.segments.length, 1);
    const none = call("pooledLimits", [account("x", "a", [limit("Weekly", null)])])[0];
    assert.equal(none.remaining, null);
    assert.equal(none.severity, "normal");
});

test("the same window under two spellings pools across accounts but not within one", () => {
    const across = call("pooledLimits", [account("x", "a", [limit("5-hour", 0.2)]), account("x", "b", [limit("Five Hour", 0.4)])]);
    assert.deepEqual(across.map(p => [p.label, pct(p.remaining)]), [["5 hours", 70]]);
    const within = call("pooledLimits", [account("x", "a", [limit("5-hour", 0.2), limit("Five Hour", 0.4)])]);
    assert.deepEqual(within.map(p => p.label), ["5 hours", "Five Hour"]);
});

test("model-scoped limits follow the main ones, unless an account has nothing else", () => {
    const pools = call("pooledLimits", [account("claude", "a", [limit("Opus · Weekly", 0.9), limit("Weekly", 0.3), limit("5-hour", 0.7)])]);
    assert.deepEqual(pools.map(p => [p.label, p.scoped]), [["5 hours", false], ["Week", false], ["Opus · Week", true]]);
    const only = call("pooledLimits", [account("antigravity", "a", [limit("Gemini · 5-hour", 0.1), limit("Claude · Weekly", 0.2)])]);
    assert.deepEqual(only.map(p => [p.label, p.scoped]), [["Gemini · 5 hours", false], ["Claude · Week", false]]);
});

test("disabled, cooling and signed-out accounts cannot take a request", () => {
    for (const state of ["disabled", "cooldown", "auth"])
        assert.equal(call("routable", state), false, state);
    for (const state of ["ok", "stale", "none"])
        assert.equal(call("routable", state), true, state);
});
