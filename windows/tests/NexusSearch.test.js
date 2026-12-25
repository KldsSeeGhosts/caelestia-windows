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
const searchIndex = logic.createIndex(entries);
const search = query => plain(logic.group(logic.search(searchIndex, query)));

// The matching rules written out directly: every word of every entry, with no
// shared vocabulary. Search must return exactly this. The caller splits the
// words and `isTypo` remembers its answers only to keep the suite quick.
const fieldWords = entry => [entry.label, entry.description, entry.keywords, entry.context].map(text => logic.words(text));

const typos = new Map();
function isTypo(token, word) {
    const key = token + " " + word;
    if (!typos.has(key)) {
        const edits = logic.allowedEdits(token);
        typos.set(key, edits > 0 && [word, word.slice(0, token.length)].some(w => logic.editDistance(token, w, edits) <= edits));
    }
    return typos.get(key);
}

function plainScore(entry, fields, query) {
    const tokens = logic.words(query);
    const quality = (token, word) => {
        if (word === token)
            return 0;
        if (word.startsWith(token))
            return 1;
        if (token.length >= 3 && word.includes(token))
            return 2;
        return isTypo(token, word) ? 3 : Infinity;
    };
    const best = tokens.map(token => Math.min(...fields.map((field, f) =>
        f * 4 + Math.min(Infinity, ...field.map(word => quality(token, word))))));
    if (!best.length || best.includes(Infinity) || Math.min(...best) >= 12)
        return null;
    const label = logic.normalize(entry.label);
    const phrase = tokens.join(" ");
    const rank = label === phrase ? -2 : label.startsWith(phrase) ? -1 : Math.max(...best);
    return { rank, total: best.reduce((a, b) => a + b), field: rank < 0 ? 0 : Math.floor(rank / 4) };
}

function plainSearch(list, fields, query) {
    return list.map((entry, order) => ({ entry, order, ...plainScore(entry, fields[order], query) })).filter(r => r.rank !== undefined)
        .sort((a, b) => a.rank - b.rank || a.total - b.total
            || (a.entry.breadcrumb ? 0 : 1) - (b.entry.breadcrumb ? 0 : 1) || a.order - b.order);
}

// Runs `body` and returns how often it called the library function `name`.
function countCalls(name, body) {
    const original = logic[name];
    let calls = 0;
    logic[name] = (...args) => {
        calls++;
        return original(...args);
    };
    try {
        body();
    } finally {
        logic[name] = original;
    }
    return calls;
}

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
    const ranked = plain(logic.search(searchIndex, "volume"));
    const fields = ranked.map(r => r.field);
    assert.deepEqual(fields, [...fields].sort((a, b) => a - b));
    assert.equal(ranked[0].entry.label, "Volume");
    assert.equal(ranked[1].entry.label, "Volume step");

    const only = (entry, query) => logic.search(logic.createIndex([entry]), query)[0];
    const scores = ["Notifications", "Notifications page", "Notification"].map(label =>
        only({ label, description: "", keywords: "", context: "" }, "notifications"));
    assert.ok(scores[0].rank < scores[1].rank && scores[1].rank < scores[2].rank);
    const field = (label, description, keywords) =>
        only({ label, description, keywords, context: "" }, "gap").rank;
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

test("indexed search returns what matching every entry directly returns", () => {
    const accents = { a: "\u00e1", e: "\u00ea", i: "\u00ef", o: "\u00f6", u: "\u016f" };
    const languages = {
        english: s => s,
        accented: s => s.replace(/[aeiou]/g, c => accents[c]),
        cyrillic: s => s.toLowerCase().replace(/[a-z]/g, c => String.fromCharCode(0x430 + c.charCodeAt(0) - 97))
    };
    for (const [name, translate] of Object.entries(languages)) {
        const translated = logic.buildEntries(pages, index, { tr: translate, trCtx: translate });
        const translatedIndex = logic.createIndex(translated);
        logic.prepareIndex(translatedIndex);
        const fields = translated.map(fieldWords);
        const queries = new Set(["", "  ", "\t\n", "!?", "\u0301", "\u65e5\u672c\u8a9e", "\ud83d\ude00",
            "constructor", "__proto__", "gap gap", "caf\u00e9"]);
        // Every 23rd word keeps the suite quick. Each gives a prefix of
        // rotating length, one and two typos, and a two-word query.
        const vocabulary = translatedIndex.vocabulary;
        for (let i = 0; i < vocabulary.length; i += 23) {
            const word = vocabulary[i];
            const at = i % word.length;
            const swapped = word.slice(0, at) + (word[at + 1] ?? "") + word[at] + word.slice(at + 2);
            queries.add(word).add(word.slice(0, at + 1)).add(word.slice(0, at) + word.slice(at + 1))
                .add(swapped).add("q" + swapped)
                .add(` ${word.toUpperCase()}  ${vocabulary[(i * 5 + 3) % vocabulary.length]} `);
        }
        let hits = 0;
        for (const query of queries) {
            const expected = plainSearch(translated, fields, query);
            const actual = logic.search(translatedIndex, query);
            assert.deepEqual(plain(actual), plain(expected), `${name}: ${JSON.stringify(query)}`);
            assert.ok(actual.every((r, i) => r.entry === expected[i].entry), "results hold the original entries");
            hits += expected.length > 0;
        }
        assert.ok(hits > queries.size / 2, `${name}: ${hits} of ${queries.size} queries matched`);
    }
});

test("entries are prepared once and each distinct word is compared once", () => {
    const fresh = logic.createIndex(entries);
    assert.equal(fresh.rows, null, "creating an index does no work");
    assert.ok(countCalls("normalize", () => logic.prepareIndex(fresh)) >= entries.length);
    assert.equal(countCalls("normalize", () => logic.prepareIndex(fresh)), 0, "preparing again is free");
    // Only the query is normalized per key.
    assert.equal(countCalls("normalize", () => logic.search(fresh, "wallpapr")), 1);
    // At most the whole word and its prefix per distinct word, and none for
    // words that lack too many of the query's letters.
    const distinct = new Set(entries.flatMap(e => [e.label, e.description, e.keywords, e.context].flatMap(t => [...logic.words(t)])));
    assert.equal(fresh.vocabulary.length, distinct.size);
    const compared = countCalls("editDistance", () => logic.search(fresh, "wallpapr"));
    assert.ok(compared > 0 && compared <= 2 * distinct.size, `${compared} comparisons for ${distinct.size} distinct words`);
    const withZ = [...distinct].filter(word => word.includes("z")).length;
    assert.ok(countCalls("editDistance", () => logic.search(fresh, "zzzzzz")) <= 2 * withZ);
});

test("pasted text compares each different word once and stops at one that matches nothing", () => {
    const fresh = logic.createIndex(entries);
    logic.prepareIndex(fresh);
    const compared = query => countCalls("matchWord", () => logic.search(fresh, query));
    assert.equal(compared("focus ".repeat(5000)), fresh.vocabulary.length);
    assert.equal(compared("focus delay"), 2 * fresh.vocabulary.length);
    assert.equal(compared("zzzz focus delay ".repeat(2000)), fresh.vocabulary.length);
    assert.equal(logic.search(fresh, "zzzz focus").length, 0);
    assert.ok(logic.search(fresh, "focus focus").length > 0);
});

test("an index covers only its own entries", () => {
    const french = { tr: s => s === "Focus delay" ? "D\u00e9lai du focus" : s, trCtx: s => s };
    const hiddenPage = pages.map((page, i) => i === 7 ? { ...page, hidden: true } : page);
    const labels = (list, query) => plain(logic.search(logic.createIndex(list), query)).map(r => r.entry.label);
    assert.ok(!labels(entries, "delai").includes("D\u00e9lai du focus"));
    assert.equal(labels(logic.buildEntries(pages, index, french), "delai")[0], "D\u00e9lai du focus");
    assert.ok(!labels(logic.buildEntries(hiddenPage, index, tr), "focus delay").includes("Focus delay"));
    assert.ok(labels(entries, "focus delay").includes("Focus delay"));
    assert.deepEqual(labels([], "focus"), []);
    // NavLocations must bind the index to the entries, and prepare it on focus.
    const view = read(`${nexus}/navpane/NavLocations.qml`);
    assert.match(view, /readonly property var searchIndex: SearchLogic\.createIndex\(root\.entries\)/);
    assert.match(view, /onKeyboardActiveChanged: \{\s*if \(keyboardActive\)\s*SearchLogic\.prepareIndex\(root\.searchIndex\);/);
});
