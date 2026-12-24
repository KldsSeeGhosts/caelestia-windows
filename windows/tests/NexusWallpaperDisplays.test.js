const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { test } = require("node:test");
const repo = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(repo, file), "utf8");
const base = "windows/shell/adapters/";

test("Nexus and launcher picks do not infer a target from their window", () => {
    for (const file of [
        "modules/nexus/pages/wallandstyle/WallpaperSelect.qml",
        "modules/nexus/pages/wallandstyle/WallpaperCategory.qml",
    ]) {
        const source = read(base + file);
        assert.doesNotMatch(source, /(?:setWallpaper|setRandom|captureScreen)\([^\n]*, root\.QsWindow/,
            `${file} still scopes a pick to its window`);
        assert.match(source, /Wallpapers\.setWallpaper\([^\n]*root\.nState\.wallpaperTarget/);
    }
    const content = read(base + "modules/launcher/ContentList.qml");
    const list = read(base + "modules/launcher/WallpaperList.qml");
    const tile = read(base + "modules/launcher/items/WallpaperItem.qml");
    assert.match(content, /wallpaperList\.item\.applyCurrent\(\)/);
    assert.match(list, /function applyCurrent\(\): void \{ apply\(highlightedEntry\); \}/);
    assert.match(tile, /onClicked: root\.clicked\(\)/);
    assert.match(list, /onClicked: root\.apply\(tile\.modelData\)/);
    assert.match(list, /Wallpapers\.setWallpaper\(entry\.path, Wallpapers\.defaultPickerTarget\(pickerScreen\)\)/);
    for (const source of [content, tile])
        assert.doesNotMatch(source, /Wallpapers\.setWallpaper\(/);
    assert.match(read(base + "modules/launcher/services/Actions.qml"),
        /Wallpapers\.choose\(Wallpapers\.defaultPickerTarget/);
});

test("Nexus sends the All displays item as an omitted target", () => {
    const control = read(base + "components/wallpaper/WallpaperDisplays.qml");
    assert.match(control, /model: \[\{name: "", targetId: ""\},/);
    assert.match(control, /screenTarget: modelData\.name \? modelData : undefined/);
    assert.match(control, /root\.targetSelected\(item\.screenTarget\)/);
    const selector = read(base + "modules/nexus/pages/wallandstyle/WallpaperSelect.qml");
    assert.match(selector, /onTargetSelected: screen => root\.nState\.wallpaperTarget = screen/);
    assert.match(selector, /browseDialog\.targetScreen = root\.nState\.wallpaperTarget/);
    assert.match(selector, /Wallpapers\.setWallpaper\(path, targetScreen\)/);
    assert.match(selector, /Wallpapers\.setRandom\(root\.nState\.wallpaperTarget\)/);
});

test("Windows stages native Nexus display and engine controls with searchable routes", () => {
    const manifest = JSON.parse(read("windows/shell/sources.json"));
    const main = base + "modules/nexus/pages/WallpaperAndStyle.qml";
    assert.equal(manifest[main], "modules/nexus/pages/WallpaperAndStyle.qml");
    for (const component of ["WallpaperDisplays", "WallpaperEngineSettings"]) {
        assert.equal(manifest[base + `components/wallpaper/${component}.qml`],
            `components/wallpaper/${component}.qml`);
        assert.ok(read(main).includes(`${component} {`));
    }
    assert.doesNotMatch(read(base + "modules/nexus/pages/ServicesPage.qml"), /WallpaperEngine/);
    // Settings search reaches both controls on the main Wallpaper & style page.
    const index = read(base + "modules/nexus/SearchIndex.js");
    assert.match(index, /\{"page":0,"path":\[\],[^\n]*"label":"Wallpaper Engine wallpapers"/);
    assert.match(index, /\{"page":0,"path":\[\],[^\n]*"label":"Apply next wallpaper to"/);
    assert.match(read(base + "modules/nexus/PageRegistry.qml"), /keywords: Tr\.tr\("Background, Wallpaper Engine, displays/);
});
