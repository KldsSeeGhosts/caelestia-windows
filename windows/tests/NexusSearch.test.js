const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");
const generator = require("../scripts/nexus-search-index.js");

const root = path.resolve(__dirname, "../..");
const nexus = "windows/shell/adapters/modules/nexus";
const read = file => fs.readFileSync(path.join(root, file), "utf8").replace(/\r\n/g, "\n");

function loadLibrary(file) {
    const context = {};
    vm.createContext(context);
    vm.runInContext(read(file).replace(/^\.pragma.*$/m, ""), context);
    return context;
}

// Values from the vm context have their own prototypes; compare plain copies.
const plain = value => JSON.parse(JSON.stringify(value));
const logic = loadLibrary(`${nexus}/SearchLogic.js`);
const index = plain(loadLibrary(`${nexus}/SearchIndex.js`).rows);
const tr = { tr: s => s, trCtx: s => s };

// PageRegistry is evaluated with a Tr stub, as the generator does.
function registryPages() {
    const source = read(`${nexus}/PageRegistry.qml`);
    const list = source.slice(source.indexOf("pages: [") + "pages: ".length, source.lastIndexOf("]") + 1);
    const context = { Tr: tr };
    vm.createContext(context);
    return vm.runInContext(`(${list.replace(/\/\/.*$/mg, "")})`, context);
}

const pages = registryPages();
const entries = logic.buildEntries(pages, index, tr);
const search = query => plain(logic.group(logic.search(entries, query)));

test("the committed index matches the page sources", () => {
    const { rows, problems } = generator.build();
    assert.deepEqual(problems, []);
    assert.equal(read(generator.output), generator.render(rows),
        "SearchIndex.js is stale; run node windows/scripts/nexus-search-index.js");
});

test("every visible settings row has searchable text", () => {
    assert.ok(index.length > 150, `index has ${index.length} rows`);
    for (const row of index) {
        assert.ok(row.label.trim(), `row without label on page ${row.page} ${row.path}`);
        assert.ok(pages[row.page] && !pages[row.page].hidden, `row on hidden page: ${row.label}`);
    }
    // A row with neither a static label nor keywords fails the build.
    const page = generator.collectSource(`
        import QtQuick
        PageBase {
            title: Tr.tr("Probe")
            ColumnLayout {
                ToggleRow { text: root.dynamicLabel }
                ToggleRow { text: root.other; searchKeywords: Tr.tr("Probe keyword") }
                SectionHeader { text: Tr.tr("Probe section") }
                StepperRow { label: model.name }
                Repeater { model: someRuntimeList; InfoRow { label: modelData.name } }
            }
        }`);
    assert.equal(page.rows.filter(row => !row.dynamic).length, 3);
    const problems = page.rows.filter(row => !row.dynamic)
        .map(row => generator.rowProblem(generator.entryFor(row, 0, { path: [], trail: [] })));
    assert.deepEqual(problems.map(Boolean), [true, false, false]);
});

test("rows carry page, sub-page path, section and declared keywords", () => {
    const find = label => index.find(row => row.label === label);
    assert.deepEqual(find("Inner gap"), {
        page: 7, path: [], trail: [], section: "Gaps", label: "Inner gap",
        description: "Per window, doubled between tiles (px)", keywords: []
    });
    assert.deepEqual(find("Show seconds").path, [2, 10]);
    assert.deepEqual(find("Show seconds").trail, ["Taskbar", "Clock"]);
    assert.match(find("Theme").keywords.join(), /Dark mode/);
    assert.match(find("Preferred file manager").keywords.join(), /File Explorer, Arke/);
    // Rows of a component the page declares (WallpaperEngineSettings) count.
    assert.equal(find("Wallpaper Engine wallpapers").section, "Wallpaper Engine");
    // Surface rows come from SurfacePolicy's definitions.
    const surfaces = index.filter(row => row.section === "Windows surfaces");
    assert.ok(surfaces.some(row => row.label === "Search"));
    assert.ok(surfaces.every(row => /Taskbar, Start/.test(row.keywords.join())));
    // A row that opens a sub-page leads to it; detail pages opened from a
    // delegate (a selected network, device or app) are not indexed.
    assert.equal(index.find(row => row.label === "Taskbar" && row.kind === "page").path.join(), "2");
    assert.ok(!index.some(row => row.label === "Forget network" || row.label === "Uninstall"));
});

test("label, description and keyword matches", () => {
    let hit = search("focus delay")[0];
    assert.equal(hit.label, "Focus delay");
    assert.equal(hit.field, 0);
    assert.equal(hit.breadcrumb, "Window management › Focus");
    assert.deepEqual(hit.target, { label: "Focus delay", key: "" });

    hit = search("doubled between tiles")[0];
    assert.equal(hit.label, "Inner gap");
    assert.equal(hit.field, 1);

    hit = search("dark mode")[0];
    assert.equal(hit.label, "Theme");
    assert.equal(hit.field, 2);

    assert.equal(search("file explorer")[0].label, "File Explorer");
    assert.ok(search("arke").some(r => r.label === "Preferred file manager"));
    assert.ok(search("start").some(r => r.label === "Start" && r.page === 7));
});

test("case-insensitive, prefix and typo tolerant", () => {
    assert.equal(search("FOCUS DELAY")[0].label, "Focus delay");
    assert.equal(search("transp")[0].label, "Transparency");
    assert.equal(search("tilng")[0].label, "Enable tiling");
    assert.equal(search("notifcations")[0].label, "Notifications");
    assert.deepEqual(search("zzzz"), []);
    // Context (section, sub-page) narrows but never matches alone.
    assert.equal(search("taskbar clock")[0].label, "Clock");
    assert.ok(search("taskbar seconds").some(r => r.label === "Show seconds"));
    assert.ok(!search("taskbar").some(r => r.label === "Show seconds"));
});

test("ranking: exact and prefix labels, then descriptions, then keywords", () => {
    const ranked = plain(logic.search(entries, "volume"));
    const fields = ranked.map(r => r.field);
    assert.deepEqual(fields, [...fields].sort((a, b) => a - b));
    assert.equal(ranked[0].entry.label, "Volume");
    assert.equal(ranked[1].entry.label, "Volume step");

    const scores = ["Notifications", "Notifications page", "Notification"].map(label =>
        logic.score({ label, description: "", keywords: "", context: "" }, "notifications"));
    assert.ok(scores[0].rank < scores[1].rank && scores[1].rank < scores[2].rank);
    const field = (label, description, keywords) =>
        logic.score({ label, description, keywords, context: "" }, "gap").rank;
    assert.ok(field("Gap", "", "") < field("Other", "Gap", "") && field("Other", "Gap", "") < field("Other", "", "Gap"));
});

test("results group by page with breadcrumbs and keep page titles", () => {
    const results = search("notifications");
    assert.equal(results[0].label, "Notifications");
    const pagesSeen = [];
    for (const r of results) {
        if (r.groupStart)
            pagesSeen.push(r.page);
        else
            assert.equal(r.page, pagesSeen.at(-1));
    }
    assert.equal(new Set(pagesSeen).size, pagesSeen.length);
    assert.ok(results.some(r => r.kind === "page" && !r.breadcrumb && r.page === 9), "Services page listed");
    const expire = results.find(r => r.label === "Expire automatically");
    assert.equal(expire.breadcrumb, "Services › Notifications");
    assert.ok(search("window management").some(r => r.kind === "page" && r.page === 7 && !r.breadcrumb));
    assert.equal(search("show seconds")[0].breadcrumb, "Panels › Taskbar › Clock");
});
