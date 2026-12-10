// The full-screen wallpaper picker: its pure logic, WallpaperPickerLogic.js,
// run as shipped in a vm, and source contracts for how the shell, the launcher
// and the wallpaper service reach it.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const test = require("node:test");

const repo = path.resolve(__dirname, "../..");
const pickerDir = "windows/shell/adapters/modules/wallpaperpicker";
const read = rel => fs.readFileSync(path.join(repo, rel), "utf8");

const source = read(`${pickerDir}/WallpaperPickerLogic.js`).replace(/^\.pragma library\s*$/m, "");
const Logic = vm.createContext({});
vm.runInContext(source, Logic);
// Results are copied out of the vm so deepEqual compares plain local objects.
const call = (name, ...args) => {
    const out = vm.runInContext(`${name}.apply(null, args)`, Object.assign(Logic, { args }));
    return out === undefined ? out : JSON.parse(JSON.stringify(out));
};

const image = name => ({ path: `C:/Walls/${name}`, relativePath: name });
const project = (id, title, type, extra = {}) => Object.assign({
    path: `D:/Steam/workshop/431960/${id}/project.json`,
    relativePath: id,
    title,
    type,
    engine: true,
    preview: `D:/Steam/workshop/431960/${id}/preview.gif`,
}, extra);

const list = [
    image("aurora.png"),
    image("dune.jpg"),
    project("101", "Neon Rain", "scene"),
    project("102", "Ember Drift", "Video"),
    project("103", "Graphite Waves", "web"),
    project("104", "Odd One", "preset"),
];

test("source counts split images from Wallpaper Engine projects", () => {
    assert.deepEqual(call("sourceCounts", list), { all: 6, images: 2, engine: 4 });
    assert.deepEqual(call("sourceCounts", []), { all: 0, images: 0, engine: 0 });
    assert.deepEqual(call("sourceCounts", null), { all: 0, images: 0, engine: 0 });
});

test("a source filter only applies when both kinds are listed", () => {
    const both = call("sourceCounts", list);
    assert.equal(call("effectiveSource", "engine", both), "engine");
    assert.equal(call("effectiveSource", "images", both), "images");
    assert.equal(call("effectiveSource", "bogus", both), "all");
    const imagesOnly = call("sourceCounts", list.slice(0, 2));
    assert.equal(call("effectiveSource", "engine", imagesOnly), "all");
});

test("engine kinds come back in display order, with unknown types grouped as other", () => {
    assert.deepEqual(call("engineKinds", list), ["scene", "video", "web", "other"]);
    assert.equal(call("engineKind", list[3]), "video");
    assert.equal(call("engineKind", list[5]), "other");
    assert.equal(call("engineKind", list[0]), "");
});

test("filtering combines search, source and kind", () => {
    const titles = out => out.map(e => e.title || e.relativePath);
    assert.deepEqual(titles(call("filterEntries", list, "", "all", "any")), titles(list));
    assert.deepEqual(titles(call("filterEntries", list, "", "images", "any")), ["aurora.png", "dune.jpg"]);
    assert.deepEqual(titles(call("filterEntries", list, "", "engine", "video")), ["Ember Drift"]);
    // A kind filter never hides images when every source is shown.
    assert.deepEqual(titles(call("filterEntries", list, "", "all", "video")), titles(list));
    // Search matches the file name and the project title, case-insensitively.
    assert.deepEqual(titles(call("filterEntries", list, "  NEON ", "all", "any")), ["Neon Rain"]);
    assert.deepEqual(titles(call("filterEntries", list, "103", "all", "any")), ["Graphite Waves"]);
    assert.deepEqual(titles(call("filterEntries", list, "dune", "engine", "any")), []);
});

test("arrow keys wrap left and right, and stop at the top and bottom rows", () => {
    // 10 tiles in 4 columns: rows 0-3, 4-7, 8-9.
    const move = (index, key, rows = 2) => call("moveIndex", index, 10, 4, key, rows);
    assert.equal(move(0, "left"), 9);
    assert.equal(move(9, "right"), 0);
    assert.equal(move(5, "right"), 6);
    assert.equal(move(1, "up"), 1);
    assert.equal(move(5, "up"), 1);
    assert.equal(move(1, "down"), 5);
    // The last row is partial: down from a tile above a gap lands on the last tile.
    assert.equal(move(6, "down"), 9);
    assert.equal(move(9, "down"), 9);
    assert.equal(move(9, "pageUp"), 1);
    assert.equal(move(0, "pageDown"), 8);
    assert.equal(move(3, "pageDown", 5), 9);
    assert.equal(move(6, "home"), 0);
    assert.equal(move(2, "end"), 9);
});

test("moving with nothing highlighted starts at the first tile, and an empty grid has none", () => {
    assert.equal(call("moveIndex", -1, 5, 3, "down", 1), 0);
    assert.equal(call("moveIndex", 12, 5, 3, "right", 1), 0);
    assert.equal(call("moveIndex", -1, 5, 3, "end", 1), 4);
    assert.equal(call("moveIndex", 0, 0, 3, "down", 1), -1);
    // A grid narrower than one tile still moves one tile at a time.
    assert.equal(call("moveIndex", 0, 3, 0, "down", 1), 1);
});

test("a wheel notch scrolls one row and touchpad pixels scroll proportionally", () => {
    const wheel = (from, angle, pixel) => call("wheelTarget", from, angle, pixel, 180, 0, 4000);
    // One notch down or up is one row.
    assert.equal(wheel(0, -120, 0), 180);
    assert.equal(wheel(900, 120, 0), 720);
    // A smooth wheel's finer steps move that fraction of a row.
    assert.equal(wheel(0, -30, 0), 45);
    // A pixel delta wins over its angle and moves exactly that far.
    assert.equal(wheel(500, -120, -37), 537);
    assert.equal(wheel(500, 0, 64), 436);
    // Scrolling stops at either end of the content.
    assert.equal(wheel(3950, -120, 0), 4000);
    assert.equal(wheel(60, 240, 0), 0);
    // Content shorter than the view cannot scroll.
    assert.equal(call("wheelTarget", 0, -120, 0, 180, 0, -200), 0);
});

test("tile markers name the displays a wallpaper is on", () => {
    const same = (a, b) => a.toLowerCase() === b.toLowerCase();
    const applied = [
        { label: "Display 1", path: "C:/Walls/aurora.png" },
        { label: "Display 2", path: "c:/walls/AURORA.png" },
        { label: "Display 3", path: "C:/Walls/dune.jpg" },
    ];
    const showing = entry => vm.runInContext("displaysShowing(entry, applied, same)", Object.assign(Logic, { entry, applied, same }));
    assert.deepEqual([...showing(list[0])], ["Display 1", "Display 2"]);
    assert.deepEqual([...showing(list[1])], ["Display 3"]);
    assert.deepEqual([...showing(list[2])], []);
    assert.equal(call("markerText", ["Display 1", "Display 2"]), "On 2 displays");
    assert.equal(call("markerText", ["Display 3"]), "On Display 3");
    assert.equal(call("markerText", []), "");
});

test("the apply button names its target, and only a single-display pick keeps the picker open", () => {
    assert.equal(call("displayLabel", 0), "Display 1");
    assert.equal(call("applyText", "Display 2", false), "Set on Display 2");
    assert.equal(call("applyText", "", false), "Set on all displays");
    assert.equal(call("applyText", "Display 1", true), "Set wallpaper");
    assert.equal(call("closeAfterApply", true, 3), true);
    assert.equal(call("closeAfterApply", false, 1), true);
    assert.equal(call("closeAfterApply", false, 2), false);
});

test("thumbnails use project previews and skip cloud placeholders", () => {
    assert.equal(call("thumbnailPath", list[0]), "C:/Walls/aurora.png");
    assert.equal(call("thumbnailPath", list[2]), "D:/Steam/workshop/431960/101/preview.gif");
    assert.equal(call("thumbnailPath", Object.assign(image("cloud.png"), { onDisk: false })), "");
    assert.equal(call("thumbnailPath", project("105", "No preview", "scene", { preview: undefined })), "");
    assert.equal(call("isAnimated", "x/PREVIEW.GIF"), true);
    assert.equal(call("isAnimated", "x/preview.jpg"), false);
    assert.equal(call("kindLabel", list[0]), "Image");
    assert.equal(call("kindLabel", list[3]), "Wallpaper Engine video");
    assert.equal(call("kindLabel", list[5]), "Wallpaper Engine project");
    assert.equal(call("entryTitle", list[2]), "Neon Rain");
    assert.equal(call("entryTitle", list[1]), "dune.jpg");
});

test("every picker file is staged under modules/wallpaperpicker", () => {
    const sources = JSON.parse(read("windows/shell/sources.json"));
    for (const name of ["WallpaperPicker.qml", "WallpaperPickerContent.qml", "WallpaperPickerDisplay.qml",
        "WallpaperPickerTile.qml", "WallpaperPickerLogic.js"]) {
        assert.equal(sources[`${pickerDir}/${name}`], `modules/wallpaperpicker/${name}`, name);
        assert.ok(fs.existsSync(path.join(repo, pickerDir, name)), name);
    }
});

test("the shell hosts one picker, disabled during smoke", () => {
    const shell = read("windows/shell/shell.qml");
    assert.match(shell, /^import qs\.modules\.wallpaperpicker$/m);
    assert.equal(shell.match(/\bWallpaperPicker \{/g)?.length, 1);
    assert.match(shell, /WallpaperPicker \{\s*interactionEnabled: !root\.smoke\s*\}/);
});

test("the launcher opens the picker through the service and closes on activation", () => {
    const service = read("windows/shell/adapters/services/Wallpapers.qml");
    assert.match(service, /signal pickerRequested\(var screen, string search, var afterActivation\)/);
    assert.match(service, /function openPicker\(screen, search, afterActivation\): void \{\s*root\.pickerRequested\(screen \?\? null, String\(search \?\? ""\), afterActivation\);/);

    const actions = read("windows/shell/adapters/modules/launcher/services/Actions.qml");
    assert.match(actions, /command\[0\] === "autocomplete" && command\[1\] === "wallpaper"\) \{[^}]*Wallpapers\.openPicker\(screen, "", \(\) => \{\s*if \(screenState\)\s*screenState\.launcher = false;/);
    // Other autocomplete actions still fill the launcher prefix.
    assert.match(actions, /\} else if \(command\[0\] === "autocomplete" && command\.length > 1\) \{/);

    const strip = read("windows/shell/adapters/modules/launcher/WallpaperList.qml");
    assert.match(strip, /objectName: "launcherWallpaperBrowseAll"/);
    assert.match(strip, /function openPicker\(\): void \{[^}]*Wallpapers\.openPicker\(screen, search, \(\) => \{\s*if \(state\)\s*state\.launcher = false;/);

    const picker = read(`${pickerDir}/WallpaperPicker.qml`);
    assert.match(picker, /function onPickerRequested\(screen, search, afterActivation\): void \{\s*root\.open\(screen, search, afterActivation\);/);
});

test("the picker opens by IPC or a shortcut with no default key, and applies through setWallpaper only", () => {
    const picker = read(`${pickerDir}/WallpaperPicker.qml`);
    assert.match(picker, /target: "wallpaperPicker"/);
    for (const fn of ["open", "close", "toggle", "state"])
        assert.match(picker, new RegExp(`function ${fn}\\(\\): (void|string) \\{`), fn);
    assert.match(picker, /CustomShortcut \{\s*name: "wallpaperPicker"/);

    const keybinds = read("windows/docs/KEYBINDS.md");
    assert.match(keybinds, /caelestia:wallpaperPicker/);
    assert.match(keybinds, /ipc call wallpaperPicker toggle/);

    // Only apply() changes the wallpaper, so control gates and per-display
    // records stay in Wallpapers.setWallpaper; hover only previews.
    const content = read(`${pickerDir}/WallpaperPickerContent.qml`);
    const tile = read(`${pickerDir}/WallpaperPickerTile.qml`);
    assert.equal(picker.match(/Wallpapers\.setWallpaper\(/g)?.length, 1);
    assert.doesNotMatch(content + tile, /Wallpapers\.setWallpaper\(/);
    assert.match(picker, /Wallpapers\.requestPreview\(root\.highlightedEntry, root\.previewScreen, root\)/);
    assert.match(picker, /Wallpapers\.stopPreview\(root\)/);
});

test("the picker supplies a real preview screen for both target modes", () => {
    const picker = read(`${pickerDir}/WallpaperPicker.qml`);
    const service = read("windows/shell/adapters/services/Wallpapers.qml");
    assert.match(service, /function requestPreview\(entry, screen, owner\): void \{\s*if \(!screen \|\| !previewImage\(entry\)\) \{\s*stopPreview\(owner\);/);
    assert.match(picker, /readonly property var previewScreen: applyDisplay\?\.screen \?\? window\.screenTarget/);
    assert.match(picker, /onPreviewScreenChanged: updatePreview\(\)/);
});
