// Colours for each display (windows.colours.perDisplay).
// Run: node --test windows/tests/DisplayPalette.test.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const repo = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(repo, file), "utf8");
const load = (file, names) => vm.runInNewContext(read(file).replace(/^\.pragma library\s*/, "") + `\n;({${names}})`);

const D = load("windows/shell/adapters/services/DisplayPaletteLogic.js", "samePath, requestKey, wanted, choose");
const T = load("windows/shell/adapters/services/ThemeModeLogic.js", "settings, withSetting");
const plain = value => JSON.parse(JSON.stringify(value));

const sources = JSON.parse(read("windows/shell/sources.json"));
const stagedQml = Object.keys(sources).filter(file => file.endsWith(".qml") && fs.existsSync(path.join(repo, file)));

test("the setting is off unless the profile turns it on", () => {
    assert.equal(T.settings(undefined).perDisplay, false);
    assert.equal(T.settings({ perDisplay: "yes" }).perDisplay, false, "only a real true turns it on");
    assert.equal(T.settings({ perDisplay: true }).perDisplay, true);
    const after = T.withSetting({ mode: "dark", style: "material" }, "perDisplay", true);
    assert.deepEqual(plain(after), { mode: "dark", style: "material", perDisplay: true }, "the other colour settings stay");
});

test("paths compare the way Windows does", () => {
    assert.ok(D.samePath("C:\\Walls\\Aurora.png", "c:/walls/aurora.png"));
    assert.ok(!D.samePath("", ""), "two empty paths are not the same image");
    assert.ok(!D.samePath(undefined, null));
    assert.ok(!D.samePath("C:/a.png", "C:/b.png"));
});

test("only displays with another image need a palette of their own", () => {
    const images = { left: "C:/Walls/aurora.png", right: "C:\\Walls\\ember.png", empty: "", missing: undefined };
    assert.deepEqual(plain(D.wanted(images, "c:/walls/AURORA.png")), { right: "C:\\Walls\\ember.png" });
    assert.deepEqual(plain(D.wanted(images, "")), { left: "C:/Walls/aurora.png", right: "C:\\Walls\\ember.png" });
    assert.deepEqual(plain(D.wanted(null, "x")), {});
});

test("a new image, scheme choice or mode makes a new request", () => {
    const key = D.requestKey("C:/a.png", true, "dark");
    assert.equal(key, "C:/a.png|1|dark");
    assert.notEqual(key, D.requestKey("C:/b.png", true, "dark"));
    assert.notEqual(key, D.requestKey("C:/a.png", false, "dark"));
    assert.notEqual(key, D.requestKey("C:/a.png", true, "light"));
});

test("each display picks the palette it shows", () => {
    const base = { enabled: true, targetId: "right", ready: true, showPreview: false, previewTargetId: "" };
    assert.equal(D.choose({ ...base, enabled: false }), "global", "off keeps today's colours");
    assert.equal(D.choose({ ...base, targetId: "" }), "global", "an unknown display keeps today's colours");
    assert.equal(D.choose(base), "own");
    assert.equal(D.choose({ ...base, ready: false }), "shared", "until its palette arrives it shows the shell palette");
    assert.equal(D.choose({ ...base, showPreview: true, previewTargetId: "right" }), "preview");
    assert.equal(D.choose({ ...base, showPreview: true, previewTargetId: "left" }), "own", "a preview for another display leaves this one alone");
    assert.equal(D.choose({ ...base, showPreview: true, previewTargetId: "" }), "preview", "a preview for all displays shows everywhere");
});

test("Colours offers a palette per display and keeps one light or dark mode", () => {
    const colours = read("windows/shell/adapters/services/Colours.qml");
    assert.match(colours, /import "DisplayPaletteLogic\.js" as DisplayLogic/);
    assert.match(colours, /readonly property bool perDisplayActive: perDisplay && scheme === "dynamic" && SchemeGenerator\.available/);
    assert.match(colours, /function paletteFor\(screenName: string\): var/);
    assert.match(colours, /function tPaletteFor\(screenName: string\): var/);
    assert.match(colours, /DisplayLogic\.wanted\(Wallpapers\.displayPaletteImages, Wallpapers\.paletteImage\)/);
    assert.match(colours, /SchemeGenerator\.generateDisplay\(id, key, image, smart, mode\)/);
    assert.match(colours, /SchemeGenerator\.cancelDisplay\(id\)/);
    assert.match(colours, /root\.currentLight \? "light" : "dark"/, "every display asks for the shell palette's mode");
    assert.match(colours, /function onDisplayReady\(targetId: string, key: string, data\): void/);
    assert.match(colours, /function setPerDisplay\(enabled: bool\): void/);
});

test("the generator runs display palettes quietly after the shell's own work", () => {
    const gen = read("windows/shell/adapters/services/SchemeGenerator.qml");
    assert.match(gen, /signal displayReady\(string targetId, string key, var data\)/);
    assert.match(gen, /function generateDisplay\(targetId: string, key: string, path: string, smart: bool, mode: string\): void/);
    assert.match(gen, /function cancelDisplay\(targetId: string\): void/);
    assert.match(gen, /kind: "display"/);
    const pump = gen.slice(gen.indexOf("function pump()"));
    const pending = pump.indexOf("pending");
    const preview = pump.indexOf("queuedPreview");
    const display = pump.indexOf("nextDisplayJob()");
    assert.ok(pending >= 0 && preview > pending && display > preview, "saved work, then the preview, then display palettes");
    const fake = read("windows/tests/fakes/wallpaper/services/SchemeGenerator.qml");
    assert.match(fake, /function generateDisplay\(/);
    assert.match(fake, /function cancelDisplay\(/);
    assert.match(fake, /signal displayReady\(/);
});

test("Wallpapers names the image and target of every display", () => {
    const walls = read("windows/shell/adapters/services/Wallpapers.qml");
    assert.match(walls, /readonly property string paletteImage: paletteImageForTarget\(paletteScreenId\)/);
    assert.match(walls, /readonly property var screenTargetIds:/);
    assert.match(walls, /readonly property var displayPaletteImages:/);
    assert.equal(sources["windows/shell/adapters/services/DisplayPaletteLogic.js"], "services/DisplayPaletteLogic.js");
});

test("the setting has its own row on the Wallpaper & style page", () => {
    const page = read("windows/shell/adapters/modules/nexus/pages/WallpaperAndStyle.qml");
    const at = page.indexOf('objectName: "perDisplayColoursRow"');
    assert.ok(at > 0, "the row exists");
    const row = page.slice(page.lastIndexOf("ToggleRow {", at), page.indexOf("\n    }", at) + 6);
    assert.match(row, /checked: Colours\.perDisplay/);
    assert.match(row, /Colours\.setPerDisplay\(checked\)/);
    assert.match(row, /last: true/);
});

test("shell components ask for their own display's colours", () => {
    const allowed = new Set(["windows/shell/adapters/services/Colours.qml", "windows/shell/shell.qml"]);
    const bare = /\bColours\.(palette|tPalette)\b(?!For)/;
    const offenders = stagedQml.filter(file => !allowed.has(file) && bare.test(read(file)));
    assert.deepEqual(offenders, [], "these read the one shell palette directly");
    const users = stagedQml.filter(file => /Colours\.t?[Pp]aletteFor\(/.test(read(file)));
    assert.ok(users.length > 150, `found ${users.length} files`);
    for (const file of users) {
        const text = read(file);
        if (/Colours\.t?[Pp]aletteFor\(Config\.screen\)/.test(text))
            assert.match(text, /^import Caelestia\.Config\s*$/m, `${file} needs Caelestia.Config for Config.screen`);
    }
});

test("objects that do not pass Config down name an item that does", () => {
    // ShapePath, GradientStop, PropertyChanges and BlobGroup are not items, so a bare
    // Config.screen inside them would always be empty.
    const nonItem = /^\s*(ShapePath|GradientStop|PropertyChanges|BlobGroup)\s*\{/;
    const problems = [];
    for (const file of stagedQml) {
        const lines = read(file).split("\n");
        const stack = [];
        lines.forEach((line, index) => {
            const opens = (line.match(/\{/g) || []).length;
            const closes = (line.match(/\}/g) || []).length;
            if (stack.some(Boolean) && /Colours\.t?[Pp]aletteFor\(Config\.screen\)/.test(line))
                problems.push(`${file}:${index + 1}`);
            const isNonItem = nonItem.test(line);
            for (let i = 0; i < opens; i++)
                stack.push(i === 0 && isNonItem);
            for (let i = 0; i < closes; i++)
                stack.pop();
        });
    }
    assert.deepEqual(problems, []);
});

test("every floating window tells its content which display it is on", () => {
    // StyledWindow does this for layer surfaces. A plain FloatingWindow has to
    // do it itself, or everything inside shows the shell palette.
    const windows = stagedQml.filter(file => /^\s*FloatingWindow\s*\{/m.test(read(file)));
    assert.ok(windows.length > 0);
    for (const file of windows)
        assert.match(read(file), /^\s*contentItem\.Config\.screen:/m, file);
});
