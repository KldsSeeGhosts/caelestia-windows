.pragma library

// Launcher activation contract (#198).
//
// The search text changes at once, but the result list keeps showing the
// previous mode's rows while it fades between delegates. Activation therefore
// follows the presented model, never the raw search text: each requested
// query/mode gets a generation, the list stamps the generation it actually
// shows, and an activation is dispatched only when the two agree. Keyboard
// activation that arrives during the mismatch is held as one pending request
// for the requested generation; pointer activation on a stale row is dropped.

// The delegate modes AppList can present.
var MODES = ["apps", "actions", "calc", "scheme", "variant"];

// True when the list shows the rows for the generation the search requested.
// `presenting` is set while a delegate transition is between its fade-out and
// the commit of the new delegate.
function isPresentationCurrent(view) {
    if (!view)
        return false;
    if (view.presenting === true)
        return false;
    if (view.presentedGeneration !== view.requestedGeneration)
        return false;
    return view.presentedState === view.state && MODES.indexOf(view.state) >= 0;
}

// An entry keeps its identity across delegate replacement when it is the same
// object or carries the same stable id.
function sameEntry(a, b) {
    if (a === b)
        return true;
    if (!a || !b || typeof a !== "object" || typeof b !== "object")
        return false;
    return typeof a.id === "string" && a.id.length > 0 && a.id === b.id;
}

// Decide which typed handler an activation of a presented row may run. The
// result names the handler; the caller runs it with the returned entry/item.
//   state:  presented delegate mode
//   kind:   "normal" | "elevated"
//   entries: the presented model values
//   index:  the activated row
//   item:   the delegate at that row, or null (it may not be created yet)
function resolve(state, kind, entries, index, item) {
    const values = entries ?? [];
    if (!(index >= 0 && index < values.length))
        return { handler: "none", reason: "no-row" };
    const entry = values[index];
    if (kind !== "normal" && kind !== "elevated")
        return { handler: "none", reason: "unknown-kind" };

    switch (state) {
    case "apps":
        // An action record (anything with its own onClicked) never reaches
        // the application launcher.
        if (!entry || typeof entry !== "object" || typeof entry.onClicked === "function")
            return { handler: "none", reason: "not-an-app" };
        if (kind === "elevated") {
            if (!item || typeof item.launchElevated !== "function" || !sameEntry(item.modelData, entry))
                return { handler: "none", reason: "no-elevation-row" };
            return { handler: "appElevated", entry: entry, item: item };
        }
        if (item && typeof item.launchNormal === "function" && sameEntry(item.modelData, entry))
            return { handler: "appItem", entry: entry, item: item };
        return { handler: "app", entry: entry };
    case "actions":
    case "scheme":
    case "variant":
        if (kind !== "normal")
            return { handler: "none", reason: "elevation-unsupported" };
        if (!entry || typeof entry.onClicked !== "function")
            return { handler: "none", reason: "no-action" };
        return { handler: "action", entry: entry };
    case "calc":
        if (kind !== "normal")
            return { handler: "none", reason: "elevation-unsupported" };
        if (!item || typeof item.onClicked !== "function")
            return { handler: "none", reason: "no-calc-row" };
        return { handler: "calc", item: item };
    default:
        return { handler: "none", reason: "unknown-state" };
    }
}

// Decide whether the Menu key or Shift+F10 may open the row menu. Only a
// presented app row whose delegate still holds the same entry has one.
function resolveMenu(state, entries, index, item) {
    const values = entries ?? [];
    if (state !== "apps")
        return { handler: "none", reason: "no-menu" };
    if (!(index >= 0 && index < values.length))
        return { handler: "none", reason: "no-row" };
    const entry = values[index];
    if (!entry || typeof entry !== "object" || typeof entry.onClicked === "function")
        return { handler: "none", reason: "not-an-app" };
    if (!item || typeof item.openContextMenuFromKeyboard !== "function" || !sameEntry(item.modelData, entry))
        return { handler: "none", reason: "no-menu-row" };
    return { handler: "appMenu", entry: entry, item: item };
}

// One pending keyboard activation, tied to the query generation it was made
// for. A newer request replaces an older one.
function makePending(generation, kind) {
    return { generation: generation, kind: kind };
}

// What to do with a pending activation now: "wait", "cancel" or "run".
function pendingAction(pending, generation, launcherOpen, current) {
    if (!pending)
        return "none";
    if (!launcherOpen || pending.generation !== generation)
        return "cancel";
    return current ? "run" : "wait";
}
