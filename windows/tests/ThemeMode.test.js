// Light, Dark and Auto theme and the colour style setting.
// Run: node --test windows/tests/ThemeMode.test.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { test } = require("node:test");

const repo = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(repo, file), "utf8");
const helper = "windows/shell/adapters/services/ThemeModeLogic.js";
const L = vm.runInNewContext(read(helper).replace(/^\.pragma library\s*/, "")
    + "\n;({settings, withSetting, parseTime, formatTime, parseLocation, sunTimes, desiredMode, lightWindow, inLightWindow})");

const at = (hours, minutes = 0) => new Date(2026, 11, 9, hours, minutes);

test("a profile without colour settings keeps today's behaviour", () => {
    const value = L.settings(undefined);
    assert.equal(value.mode, "auto");
    assert.equal(value.source, "wallpaper");
    assert.equal(value.style, "faithful");
    assert.equal(L.desiredMode(value, at(12), {}), "", "the wallpaper decides, as before");
});

test("settings reject unknown values and keep the rest", () => {
    const value = L.settings({ mode: "sepia", source: "moon", light: "25:00", dark: "18:30", style: "loud" });
    assert.equal(value.mode, "auto");
    assert.equal(value.source, "wallpaper");
    assert.equal(value.light, 7 * 60, "an invalid time falls back to 07:00");
    assert.equal(value.dark, 18 * 60 + 30);
    assert.equal(value.style, "faithful");
    assert.equal(L.parseTime("7:05"), 425);
    assert.equal(L.formatTime(425), "07:05");
    assert.equal(L.formatTime(-60), "23:00");
});

test("a write keeps the other colour settings", () => {
    const before = { mode: "auto", source: "sun", extra: 1 };
    const after = L.withSetting(before, "style", "material");
    assert.deepEqual(JSON.parse(JSON.stringify(after)), { mode: "auto", source: "sun", extra: 1, style: "material" });
    assert.equal(before.style, undefined, "the original map is not changed");
    assert.deepEqual(JSON.parse(JSON.stringify(L.withSetting(undefined, "mode", "dark"))), { mode: "dark" });
});

test("light and dark fix the mode whatever the clock says", () => {
    for (const mode of ["light", "dark"])
        for (const hour of [3, 12, 22])
            assert.equal(L.desiredMode(L.settings({ mode, source: "schedule" }), at(hour), {}), mode);
});

test("set times switch at the boundaries, also across midnight", () => {
    const day = L.settings({ mode: "auto", source: "schedule", light: "07:00", dark: "19:00" });
    assert.equal(L.desiredMode(day, at(6, 59), {}), "dark");
    assert.equal(L.desiredMode(day, at(7, 0), {}), "light");
    assert.equal(L.desiredMode(day, at(18, 59), {}), "light");
    assert.equal(L.desiredMode(day, at(19, 0), {}), "dark");
    const night = L.settings({ mode: "auto", source: "schedule", light: "22:00", dark: "06:00" });
    assert.equal(L.desiredMode(night, at(23), {}), "light");
    assert.equal(L.desiredMode(night, at(3), {}), "light");
    assert.equal(L.desiredMode(night, at(12), {}), "dark");
});

test("equal schedule times mean light all day", () => {
    for (const source of ["schedule", "sun"]) {
        const value = L.settings({ mode: "auto", source, light: "07:00", dark: "07:00" });
        for (const time of [at(0), at(6, 59), at(7), at(7, 1), at(23, 59)])
            assert.equal(L.desiredMode(value, time, { location: null }), "light", source);
    }
});

test("Windows' app mode is followed, and an unknown mode leaves it alone", () => {
    const value = L.settings({ mode: "auto", source: "windows" });
    assert.equal(L.desiredMode(value, at(12), { windowsScheme: 2 }), "dark");
    assert.equal(L.desiredMode(value, at(12), { windowsScheme: 1 }), "light");
    assert.equal(L.desiredMode(value, at(12), { windowsScheme: 0 }), "");
});

test("sunrise and sunset come from the location, in local time", () => {
    // London on the June solstice: 04:43 and 21:21 BST. Node's clock zone is
    // whatever the runner uses, so compare UTC minutes.
    const date = new Date(Date.UTC(2026, 5, 21, 12));
    const local = new Date(date.getFullYear(), date.getMonth(), date.getDate());
    const offset = -local.getTimezoneOffset();
    const sun = L.sunTimes(local, { lat: 51.5, lon: -0.13 });
    assert.ok(Math.abs(sun.sunrise - offset - (3 * 60 + 43)) <= 4, `sunrise ${sun.sunrise - offset}`);
    assert.ok(Math.abs(sun.sunset - offset - (20 * 60 + 21)) <= 4, `sunset ${sun.sunset - offset}`);
    assert.deepEqual(JSON.parse(JSON.stringify(L.sunTimes(new Date(2026, 11, 9), { lat: 78.2, lon: 15.6 }))), { polar: "dark" });
    assert.deepEqual(JSON.parse(JSON.stringify(L.sunTimes(new Date(2026, 5, 21), { lat: 78.2, lon: 15.6 }))), { polar: "light" });
    assert.equal(L.sunTimes(new Date(), null), null);
});

test("Auto by the sun uses the location, and the set times without one", () => {
    const value = L.settings({ mode: "auto", source: "sun", light: "08:00", dark: "20:00" });
    const noLocation = L.lightWindow(value, at(12), { location: null });
    assert.deepEqual(JSON.parse(JSON.stringify(noLocation)), { light: 480, dark: 1200, fromSun: false });
    const location = { lat: 51.5, lon: -0.13 };
    const window = L.lightWindow(value, at(12), { location });
    assert.equal(window.fromSun, true);
    const noon = L.desiredMode(value, new Date(2026, 11, 9, Math.floor((window.light + window.dark) / 120)), { location });
    assert.equal(noon, "light");
    const midnight = L.desiredMode(value, at(0, 30), { location });
    assert.equal(midnight, "dark");
    assert.equal(L.desiredMode(value, at(12), { location: { lat: 78.2, lon: 15.6 } }), "dark", "polar night");
});

test("locations parse like Weather.loc and reject nonsense", () => {
    assert.deepEqual(JSON.parse(JSON.stringify(L.parseLocation("42.73,-82.8"))), { lat: 42.73, lon: -82.8 });
    for (const bad of ["", "abc", "91,0", "0,181", "1,2,3", undefined, null])
        assert.equal(L.parseLocation(bad), null, String(bad));
});

test("the shell wires the setting into colours, the generator and settings", () => {
    const colours = read("windows/shell/adapters/services/Colours.qml");
    assert.match(colours, /import "ThemeModeLogic\.js" as ThemeLogic/);
    assert.match(colours, /faithful \? parsed\.windowsFaithful/, "Faithful roles override the palette");
    assert.match(colours, /onFaithfulStyleChanged/, "a style change repaints without regenerating");
    assert.match(colours, /function setMode\(mode: string\)[\s\S]*setThemeSetting\("mode", mode\)[\s\S]*SchemeGenerator\.setMode/,
        "a light or dark pick turns Auto off");

    const generator = read("windows/shell/adapters/services/SchemeGenerator.qml");
    assert.match(generator, /property string forcedMode: ""/);
    assert.match(generator, /function applyWallpaper\(path: string, smart: bool, mode: string\)/);
    assert.match(generator, /function previewWallpaper\(path: string, smart: bool, request: int, mode: string\)/);
    assert.match(generator, /mode: modeIndex > 0/, "a queued request reports its mode");

    const wallpapers = read("windows/shell/adapters/services/Wallpapers.qml");
    assert.match(wallpapers, /SchemeGenerator\.applyWallpaper\(paletteImage, smart, mode\)/);
    assert.match(wallpapers, /root\.previewRevision, SchemeGenerator\.forcedMode/);
    assert.doesNotMatch(wallpapers, /ThemeMode\.|Colours\.forcedMode/,
        "Wallpapers stays loadable in fixtures that fake only its own services");

    const themeMode = read("windows/shell/adapters/services/ThemeMode.qml");
    assert.match(themeMode, /target: SchemeGenerator\s+property: "forcedMode"/);
    assert.match(themeMode, /Colours\.scheme !== "dynamic"/, "only wallpaper palettes follow Auto");
    assert.match(themeMode, /followsSun \? Logic\.parseLocation\(Weather\.loc\)/, "Weather is read only for the sun");

    const shell = read("windows/shell/shell.qml");
    assert.match(shell, /target: ThemeMode\s+property: "active"\s+value: !root\.smoke/);

    const sources = JSON.parse(read("windows/shell/sources.json"));
    assert.equal(sources["windows/shell/adapters/services/ThemeMode.qml"], "services/ThemeMode.qml");
    assert.equal(sources["windows/shell/adapters/services/ThemeModeLogic.js"], "services/ThemeModeLogic.js");

    const variants = read("windows/shell/adapters/modules/launcher/services/M3Variants.qml");
    assert.match(variants, /Colours\.setColourStyle\("material"\);\s+SchemeGenerator\.setVariant/);

    const page = read("windows/shell/adapters/modules/nexus/pages/WallpaperAndStyle.qml");
    for (const label of ["Theme", "Switch by", "Light from", "Dark from", "Colour style", "Tint backgrounds"])
        assert.ok(page.includes(`Tr.tr("${label}")`), label);
    assert.doesNotMatch(page, /Tr\.tr\("Dark theme"\)/, "the old toggle is replaced");

    const guide = read("windows/docs/wallpaper-displays.md");
    for (const source of ["Sunrise and sunset", "Set times", "Windows app mode", "Wallpaper brightness"]) {
        assert.ok(page.includes(`Tr.tr("${source}")`), source);
        assert.ok(guide.includes(`**${source}**`), `the guide names ${source}`);
    }
});

test("the scheme bridge saves Faithful roles beside the upstream palette", () => {
    const bridge = read("windows/scripts/scheme/win_scheme.py");
    assert.match(bridge, /data\["windowsFaithful"\] = _faithful\(thumb, scheme\)/);
    assert.match(bridge, /preview_parser\.add_argument\("--mode", choices=\["light", "dark"\]\)/);
    assert.match(bridge, /"windowsFaithful" not in state/, "older palettes gain Faithful roles on list");
});
