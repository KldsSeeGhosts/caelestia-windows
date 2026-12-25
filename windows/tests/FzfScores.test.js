const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const source = fs.readFileSync(path.join(__dirname, "../../utils/scripts/fzf.js"), "utf8").replace(/^\.pragma.*$/m, "");

// Finder options are shared inside the library, so every case loads its own.
function load() {
    const context = vm.createContext({});
    context.Finder = vm.runInContext(`${source}\nFinder`, context);
    return context;
}

const names = ["Visual Studio Code", "visual studio", "VisualStudio2026", "vs", "Steam", "stEam", "\u00c9diteur \u00c9l\u00e9gant",
    "e\u0301cole", "\u0130stanbul", "Stra\u00dfe", "\u4e2d\u6587\u8f93\u5165\u6cd5", "\ud83c\udfae Game Bar", "a_b-c.d 1x2", "", " padded ", "aaaaaaaa",
    "ss sS Ss SS", "word ".repeat(600), "x".repeat(4000) + " studio"];
const queries = ["s", "S", "st", "St", "studio", "vsc", "e", "\u00e9", "\u00c9l", "ecole", "i", "\u4e2d\u6cd5", "\ud83c\udfae", "game", "1", "a1", " ", "aa",
    "ss", "word", "zz", "word ".repeat(40), "x".repeat(300), "x".repeat(5000)];
// Repeatable random strings from a small alphabet, so near-ties are common.
let seed = 1;
const random = n => (seed = seed * 48271 % 2147483647) % n;
const word = max => Array.from({ length: 1 + random(max) }, () => "aabB1 _-\u00e9\u00c9\u4e2d"[random(11)]).join("");
for (let i = 0; i < 300; i++)
    names.push(word(24));
for (let i = 0; i < 80; i++)
    queries.push(word(6));

const cases = [{}, { casing: "case-sensitive" }, { casing: "case-insensitive" }, { normalize: false }, { forward: false },
    { limit: 3 }, { sort: false }, { sort: false, limit: 5 }, { fuzzy: "v1" }, { fuzzy: false },
    { casing: "case-sensitive", normalize: false, forward: false }];
for (const options of cases) {
    test(`findScores ranks exactly as find with ${JSON.stringify(options)}`, () => {
        const finder = new (load().Finder)(names.map(name => ({ name })), { selector: item => item.name, ...options });
        for (const query of ["", ...queries]) {
            const expected = finder.find(query), actual = finder.findScores(query);
            assert.equal(actual.length, expected.length, JSON.stringify(query.slice(0, 40)));
            for (let i = 0; i < expected.length; i++) {
                assert.equal(actual[i].item, expected[i].item);
                assert.equal(actual[i].score, expected[i].score);
                assert.equal(finder.items[actual[i].index ?? finder.items.indexOf(actual[i].item)], actual[i].item);
            }
        }
    });
}

test("tiebreakers still receive match positions", () => {
    const seen = [];
    const finder = new (load().Finder)(["xab", "ab", "ab"], {
        tiebreakers: [(a, b) => { seen.push(a.positions.size, b.positions.size); return a.start - b.start; }]
    });
    finder.findScores("ab");
    assert.ok(seen.length > 0 && seen.every(size => size === 2));
});

test("findScores prepares names once and builds no position sets", () => {
    const context = load();
    const finder = new context.Finder(names);
    let sets = 0, prepared = 0;
    const prepare = context.prepareScoreText;
    context.Set = class extends Set { constructor(...args) { super(...args); sets++; } };
    context.prepareScoreText = (...args) => { prepared++; return prepare(...args); };
    for (const query of ["s", "st", "stu"])
        finder.findScores(query);
    assert.deepEqual([sets, prepared], [0, names.length]);
    finder.find("s");
    assert.ok(sets > 0, "find still reports positions");
});
