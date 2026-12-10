.pragma library

// Per-display shell colours. With windows.colours.perDisplay on, each
// display's bar, frame and panels take the colours of that display's own
// wallpaper instead of the one shell palette.
//
// The shell palette (Colours.current) still comes from Wallpapers.paletteImage.
// A display whose wallpaper is that same image uses it as it is; only the
// other displays need a palette of their own, generated without saving any
// scheme state. Every display keeps the shell palette's light or dark mode,
// so one display never turns light while the others stay dark.

function samePath(a, b) {
    var left = String(a === undefined || a === null ? "" : a).replace(/\\/g, "/").toLowerCase();
    var right = String(b === undefined || b === null ? "" : b).replace(/\\/g, "/").toLowerCase();
    return left !== "" && left === right;
}

// What the palette request depends on. A change of any part makes a new one.
function requestKey(image, smart, mode) {
    return String(image) + "|" + (smart ? "1" : "0") + "|" + String(mode);
}

// The displays that need their own palette: target id -> image. A display
// that shows the shell palette's image, or has no image, needs none.
function wanted(images, mainImage) {
    var result = {};
    var source = images && typeof images === "object" ? images : {};
    for (var id in source) {
        var image = String(source[id] === undefined || source[id] === null ? "" : source[id]);
        if (id !== "" && image !== "" && !samePath(image, mainImage))
            result[id] = image;
    }
    return result;
}

// Which palette a display shows:
//   "global"  Colours.palette, exactly as without this feature (feature off,
//             or an item whose display is unknown)
//   "preview" the picker's preview, on the display being previewed, or on
//             every display when the preview is for all of them
//   "own"     the display's own palette
//   "shared"  the shell palette, for a display that shows its image or whose
//             own palette is not ready yet
function choose(state) {
    if (!state || !state.enabled || !state.targetId)
        return "global";
    if (state.showPreview && (!state.previewTargetId || state.previewTargetId === state.targetId))
        return "preview";
    return state.ready ? "own" : "shared";
}
