// Headless checks of the launcher's unified search ranking.
// Run: node --test windows/tests/LauncherSearch.test.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const file = path.resolve(__dirname, "../shell/adapters/modules/launcher/SearchLogic.js");
const L = vm.runInNewContext(fs.readFileSync(file, "utf8").replace(/^\.pragma library\s*/, "")
    + "\n;({modeForText, nextScope, terms, hasFilter, matchTier, rankApps, rankFiles, staleFiles, wantsFiles, rankWindows,"
    + " rankCommands, looksLikeMath, compose, highlight, fileIcon, fileName, parentFolder, formatSize})");
const plain = value => JSON.parse(JSON.stringify(value));

const NOW = Date.UTC(2026, 11, 28);
const DAY = 86400000;

test("prefix modes stay with the original list", () => {
    assert.equal(L.modeForText("", ">", "@"), "search");
    assert.equal(L.modeForText("report", ">", "@"), "search");
    assert.equal(L.modeForText(">calc 1+1", ">", "@"), "apps");
    assert.equal(L.modeForText("@c games", ">", "@"), "apps");
    assert.equal(L.modeForText("@someone", ">", "@"), "search");
    assert.equal(L.modeForText("x", "", ""), "search");
});

test("scopes cycle both ways", () => {
    assert.equal(L.nextScope("all", 1), "apps");
    assert.equal(L.nextScope("all", -1), "commands");
    assert.equal(L.nextScope("commands", 1), "all");
});

test("filters are not name words and a drive letter is not a filter", () => {
    assert.deepEqual(plain(L.terms("Report ext:pdf dm:today")), ["report"]);
    assert.equal(L.hasFilter("ext:pdf"), true);
    assert.equal(L.hasFilter("c:\\work"), false);
});

test("names match exactly, by prefix, word, initials, substring, then words", () => {
    assert.equal(L.matchTier("report.pdf", "report"), 5);
    assert.equal(L.matchTier("report-final.pdf", "report"), 4);
    assert.equal(L.matchTier("my-report.pdf", "report"), 3);
    assert.equal(L.matchTier("Visual Studio Code", "vsc"), 3);
    assert.equal(L.matchTier("myreport.pdf", "report"), 2);
    assert.equal(L.matchTier("final tax report", "report final"), 1);
    assert.equal(L.matchTier("Paint", "report"), 0);
    assert.equal(L.matchTier("anything", ""), 0);
});

test("apps rank by match, then by how often they are launched", () => {
    const items = [
        { id: "a", name: "Jagex Launcher", frequency: 1 },
        { id: "b", name: "Prism Launcher", frequency: 9 },
        { id: "c", name: "Launcher", frequency: 0 },
        { id: "d", name: "Large Unch Er", frequency: 50 }
    ];
    assert.deepEqual(plain(L.rankApps(items, "launcher", "all").map(i => i.id)), ["c", "b", "a"]);
    assert.equal(L.rankApps(items, "launcher", "apps").length, 4);
    assert.equal(L.rankApps(items, "lnch", "all").length, 2, "scattered letters keep two rows");
    assert.deepEqual(plain(L.rankApps(items, "", "all").map(i => i.id)), ["a", "b", "c", "d"]);
});

test("files rank personal and recent above machine-made folders", () => {
    const ranked = L.rankFiles([
        { path: "D:\\app\\node_modules\\x\\report.md", modified: NOW },
        { path: "C:\\Windows\\System32\\report.md", modified: NOW },
        { path: "D:\\Work\\report.md", modified: NOW - 400 * DAY },
        { path: "D:\\Work\\new\\report.md", modified: NOW - DAY / 2 },
        { path: "d:\\work\\REPORT.md", modified: 0 }
    ], "report", NOW);
    assert.deepEqual(plain(ranked.map(f => f.path)).slice(0, 2), ["D:\\Work\\new\\report.md", "D:\\Work\\report.md"]);
    assert.equal(ranked.length, 4, "one path is listed once");
});

test("a filter-only query lists the newest files first", () => {
    const ranked = L.rankFiles([
        { path: "D:\\a\\old.pdf", modified: NOW - 900 * DAY },
        { path: "D:\\a\\new.pdf", modified: NOW - 2 * DAY }
    ], "ext:pdf", NOW);
    assert.equal(ranked[0].name, "new.pdf");
});

test("old hits stay only while they still match", () => {
    const hits = [{ path: "D:\\a\\report.md" }, { path: "D:\\a\\repo" }];
    assert.equal(L.staleFiles(hits, "rep", "rep").length, 2);
    assert.deepEqual(plain(L.staleFiles(hits, "rep", "repor")), [hits[0]]);
    assert.equal(L.staleFiles(hits, "rep", "rep ext:md").length, 0);
    assert.equal(L.staleFiles(hits, "rep", "").length, 0);
});

test("a single letter searches files only in the Files scope", () => {
    assert.equal(L.wantsFiles("a", "all"), false);
    assert.equal(L.wantsFiles("a", "files"), true);
    assert.equal(L.wantsFiles("ab", "all"), true);
    assert.equal(L.wantsFiles("ab", "apps"), false);
    assert.equal(L.wantsFiles("  ", "files"), false);
});

test("windows match on title or application", () => {
    const windows = [{ title: "Inbox", appId: "mail" }, { title: "notes.md", appId: "cursor" }];
    assert.equal(L.rankWindows(windows, "cursor")[0].window.title, "notes.md");
    assert.equal(L.rankWindows(windows, "").length, 2);
    assert.equal(L.rankWindows(windows, "ext:md").length, 0);
});

test("arithmetic is recognised without catching dates and names", () => {
    for (const text of ["1920*1080/144", "(2+3)*4", "2^10", "sqrt(9)"])
        assert.equal(L.looksLikeMath(text), true, text);
    for (const text of ["2026", "2026-12-28", "28/12/2026", "-5", "12+", "report"])
        assert.equal(L.looksLikeMath(text), false, text);
});

test("sections with a strong match move above loose ones", () => {
    const row = (key, tier) => ({ key, tier });
    const sections = [
        { kind: "app", title: "Apps", rows: [row("app:1", 2)] },
        { kind: "file", title: "Files", rows: [1, 2, 3, 4, 5, 6, 7, 8].map(i => row("file:" + i, 5)) },
        { kind: "window", title: "Windows", rows: [] }
    ];
    const all = L.compose(sections, "all", "report");
    assert.equal(all.keys[0], "file:1");
    assert.equal(all.keys.length, 7, "six files and one app");
    assert.equal(all.rows["file:1"].header, "Files");
    assert.equal(all.rows["file:2"].header, "");
    assert.equal(all.rows["app:1"].header, "Apps");
    const files = L.compose([sections[1]], "files", "report");
    assert.equal(files.keys.length, 8);
    assert.equal(files.rows["file:1"].header, "", "one scope needs no header");
});

test("highlighting escapes names", () => {
    assert.equal(L.highlight("a<b> Report", "report", "#fff"), "a&lt;b&gt; <font color=\"#fff\">Report</font>");
    assert.equal(L.highlight("Paint", "zz", "#fff"), "Paint");
});

test("paths, icons and sizes", () => {
    assert.equal(L.fileName("D:\\a\\b.txt"), "b.txt");
    assert.equal(L.parentFolder("D:\\b.txt"), "D:\\");
    assert.equal(L.parentFolder("D:\\a\\b.txt"), "D:\\a");
    assert.equal(L.fileIcon("x.PDF", false), "picture_as_pdf");
    assert.equal(L.fileIcon("x.pdf", true), "folder");
    assert.equal(L.fileIcon("x.unknown", false), "draft");
    assert.equal(L.formatSize(-1), "");
    assert.equal(L.formatSize(512), "512 B");
    assert.equal(L.formatSize(1536), "1.5 KB");
});

test("a chosen window is activated before the launcher closes", () => {
    // Closing first hands focus back to the previous application, and Windows
    // then refuses the switch.
    const view = fs.readFileSync(path.resolve(path.dirname(file), "UnifiedSearch.qml"), "utf8").replace(/\r\n/g, "\n");
    for (const action of ["switch", "close"]) {
        const body = view.match(new RegExp(`case "${action}":([\\s\\S]*?)return true;`))?.[1] ?? "";
        const activate = body.indexOf("RunningApps.activateNow(row.id)");
        assert.ok(activate >= 0 && activate < body.indexOf("dismiss()"), action);
    }
});
