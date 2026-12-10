.pragma library

// Pure helpers for the wallpaper picker overlay (WallpaperPicker.qml). They
// take plain values so windows/tests/WallpaperPicker.test.js can check them
// headlessly; nothing here reads a service, a screen or the disk.

// Source filters the picker offers. "all" keeps whatever the wallpaper
// service lists (local files, Wallpaper Engine projects or both, as the
// Wallpaper Engine picker setting decides).
var SOURCES = ["all", "images", "engine"];

// Wallpaper Engine project types, in the order the picker shows them.
// project.json uses lowercase names; anything else is grouped as "other".
var ENGINE_KINDS = ["scene", "video", "web", "application"];

function isEngine(entry) {
    return !!(entry && entry.engine);
}

function engineKind(entry) {
    if (!isEngine(entry))
        return "";
    var kind = String(entry.type || "").toLowerCase();
    return ENGINE_KINDS.indexOf(kind) >= 0 ? kind : "other";
}

function matchesSearch(entry, needle) {
    if (!needle)
        return true;
    var text = (String(entry.relativePath || "") + " " + String(entry.title || "")).toLowerCase();
    return text.indexOf(needle) >= 0;
}

// Filters the service list by search text, source and engine kind. A kind
// filter applies only to Wallpaper Engine entries.
function filterEntries(list, search, source, kind) {
    var needle = String(search || "").trim().toLowerCase();
    var out = [];
    for (var i = 0; i < (list || []).length; i++) {
        var entry = list[i];
        if (!entry)
            continue;
        if (source === "images" && isEngine(entry))
            continue;
        if (source === "engine" && !isEngine(entry))
            continue;
        if (source === "engine" && kind && kind !== "any" && engineKind(entry) !== kind)
            continue;
        if (!matchesSearch(entry, needle))
            continue;
        out.push(entry);
    }
    return out;
}

// How many entries each source chip would show. Chips are only worth showing
// when both kinds are present.
function sourceCounts(list) {
    var counts = {all: 0, images: 0, engine: 0};
    for (var i = 0; i < (list || []).length; i++) {
        if (!list[i])
            continue;
        counts.all++;
        if (isEngine(list[i]))
            counts.engine++;
        else
            counts.images++;
    }
    return counts;
}

// The engine kinds that occur in the list, in display order.
function engineKinds(list) {
    var seen = {};
    for (var i = 0; i < (list || []).length; i++) {
        var kind = engineKind(list[i]);
        if (kind)
            seen[kind] = true;
    }
    var out = [];
    for (var k = 0; k < ENGINE_KINDS.length; k++) {
        if (seen[ENGINE_KINDS[k]])
            out.push(ENGINE_KINDS[k]);
    }
    if (seen.other)
        out.push("other");
    return out;
}

// A source chip that no longer has entries falls back to "all", so a
// filter left over from an earlier session can never show an empty grid.
function effectiveSource(source, counts) {
    if (counts.images === 0 || counts.engine === 0)
        return "all";
    return SOURCES.indexOf(source) >= 0 ? source : "all";
}

// Grid keyboard movement. Left/right step one tile and wrap across rows;
// up/down move a whole row and stop at the edges; page keys move `rows`
// rows. Returns the new index, or -1 for an empty grid.
function moveIndex(index, count, columns, key, rows) {
    if (count <= 0)
        return -1;
    var cols = Math.max(1, Math.floor(columns || 1));
    var page = Math.max(1, Math.floor(rows || 1)) * cols;
    if (index < 0 || index >= count)
        return key === "end" ? count - 1 : 0;
    var current = index;
    switch (key) {
    case "left":
        return (current - 1 + count) % count;
    case "right":
        return (current + 1) % count;
    case "up":
        return current - cols >= 0 ? current - cols : current;
    case "down":
        if (current + cols < count)
            return current + cols;
        // The last row can be partial: drop to its last tile rather than
        // refusing to move when there is a row below.
        return Math.floor(current / cols) < Math.floor((count - 1) / cols) ? count - 1 : current;
    case "pageUp":
        return Math.max(0, current - page);
    case "pageDown":
        return Math.min(count - 1, current + page);
    case "home":
        return 0;
    case "end":
        return count - 1;
    }
    return current;
}

// Where one wheel event scrolls the grid. A mouse notch (120 angle units)
// moves one row; finer angle steps from smooth wheels move that fraction of a
// row. A touchpad's pixel delta moves exactly that many pixels. The result is
// clamped to the grid's content.
function wheelTarget(from, angleY, pixelY, rowHeight, minY, maxY) {
    var delta = pixelY ? -pixelY : -(angleY || 0) / 120 * Math.max(1, rowHeight || 0);
    return Math.max(minY, Math.min(Math.max(minY, maxY), from + delta));
}

// Which display labels currently show this entry. `applied` is a list of
// {label, path} for each display; `same(a, b)` compares two paths.
function displaysShowing(entry, applied, same) {
    var out = [];
    if (!entry || !entry.path)
        return out;
    for (var i = 0; i < (applied || []).length; i++) {
        var item = applied[i];
        if (item && item.path && same(item.path, entry.path))
            out.push(item.label);
    }
    return out;
}

// Short marker text for a tile: "On Display 1", "On 2 displays", or "".
function markerText(labels) {
    if (!labels || labels.length === 0)
        return "";
    if (labels.length === 1)
        return "On " + labels[0];
    return "On " + labels.length + " displays";
}

// A display's label is its position, because Windows screen names such as
// "\\.\DISPLAY3" are neither stable nor meaningful to most people.
function displayLabel(index) {
    return "Display " + (index + 1);
}

// The apply button and the accessible name for the current target.
function applyText(targetLabel, singleDisplay) {
    if (singleDisplay || !targetLabel)
        return singleDisplay ? "Set wallpaper" : "Set on all displays";
    return "Set on " + targetLabel;
}

// Whether applying should close the picker. With one display, or when the
// pick replaces every display, the job is done; with several displays and
// one target, the picker stays open so the next display can be picked.
function closeAfterApply(targetIsAll, displayCount) {
    return targetIsAll || displayCount <= 1;
}

// Kind label for the preview pane.
function kindLabel(entry) {
    if (!entry)
        return "";
    if (!isEngine(entry))
        return "Image";
    var kind = engineKind(entry);
    var names = {scene: "Scene", video: "Video", web: "Web", application: "Application", other: "Project"};
    return "Wallpaper Engine " + names[kind].toLowerCase();
}

// Title shown under a tile and in the preview pane.
function entryTitle(entry) {
    if (!entry)
        return "";
    return String(entry.title || entry.relativePath || entry.name || "");
}

// The image a tile or preview shows. Engine projects use their preview
// file; a cloud placeholder (onDisk false) shows none, so opening the picker
// never downloads it.
function thumbnailPath(entry) {
    if (!entry || entry.onDisk === false)
        return "";
    if (isEngine(entry))
        return String(entry.preview || "");
    return String(entry.path || "");
}

// Engine previews are often GIFs; the large preview animates them.
function isAnimated(path) {
    return /\.gif$/i.test(String(path || ""));
}
