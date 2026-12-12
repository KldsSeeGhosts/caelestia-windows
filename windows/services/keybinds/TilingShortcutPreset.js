.pragma library
.import "SurfacePolicy.js" as Policy

// Opt-in tiling shortcut preset (Nexus > Window management > Tiling shortcuts).
//
// Pure data and resolution logic for the ten documented scrolling navigation
// chords. The resolver compares the preset against the backend's loaded binds
// (keybinds.json, without the policy overlay) and the overlay binds the
// backend actually applied (Hotkeys.binds), and reports who owns each chord
// today. It writes nothing: it never calls Hotkeys.setPolicyBinds, never edits
// keybinds.json and never calls a dispatcher directly.
// SurfacePolicyController.js applies the resolved overlay binds through the
// same in-memory Hotkeys.setPolicyBinds overlay as the Windows surfaces, and
// removes them again when the preset turns off, when effective Scrolling
// tiling stops, or when the shell stops. Nothing is written to
// keybinds.json; entries there stay the user's own until removed.
//
// Activation needs all of: the saved opt-in at
// windows.tilingShortcuts.activate, a backend reporting
// Hotkeys.supportsTilingShortcutPreset === true, readable loaded binds, and
// effective interactive Scrolling tiling (Tiling status "tiling" in the
// "scrolling" layout) in a ready running shell. Saved config alone never
// activates, and the legacy copy-preview choice
// (windows.tilingShortcuts.enabled) never activates.
//
// A chord with no Caelestia bind is reported as "free in Caelestia". That says
// nothing about Windows or the focused app, which may still handle the chord.
// "Active" means the backend reports the overlay entry in Hotkeys.binds as a
// current policy bind in the global submap with a routing mechanism ("hook"
// or "hotkey"). Rows the backend lists but cannot route ("unavailable" while
// the hook is down, "none" for an inactive submap or a blocked chord) and
// hand-written binds never read Active. It does not claim operating-system
// ownership of the chord everywhere.

// The documented safe navigation chords (USER-GUIDE.md, "Switching to
// Scrolling, navigating, and reverting"). Keep keys, dispatch strings and
// descriptions in step with that example. Scope notes follow KEYBINDS.md.
const PRESET_ENTRIES = [
    {
        keys: "Super+BracketLeft",
        dispatch: "movefocus l",
        description: "Focus column left",
        scope: "scrolling-fallback",
        scopeNote: "Applies while the preset is on in interactive Scrolling. Focus moves across columns and rows."
    },
    {
        keys: "Super+BracketRight",
        dispatch: "movefocus r",
        description: "Focus column right",
        scope: "scrolling-fallback",
        scopeNote: "Applies while the preset is on in interactive Scrolling. Focus moves across columns and rows."
    },
    {
        keys: "Super+Shift+BracketLeft",
        dispatch: "movewindow l",
        description: "Move window or column left",
        scope: "scrolling-fallback",
        scopeNote: "Applies while the preset is on in interactive Scrolling. Swaps rows or pops the window into a new column."
    },
    {
        keys: "Super+Shift+BracketRight",
        dispatch: "movewindow r",
        description: "Move window or column right",
        scope: "scrolling-fallback",
        scopeNote: "Applies while the preset is on in interactive Scrolling. Swaps rows or pops the window into a new column."
    },
    {
        keys: "Ctrl+Super+BracketLeft",
        dispatch: "layoutmsg movewindowto l",
        description: "Stack into left column",
        scope: "scrolling-fallback",
        scopeNote: "Applies while the preset is on in interactive Scrolling. Stacks the window into the adjacent column."
    },
    {
        keys: "Ctrl+Super+BracketRight",
        dispatch: "layoutmsg movewindowto r",
        description: "Stack into right column",
        scope: "scrolling-fallback",
        scopeNote: "Applies while the preset is on in interactive Scrolling. Stacks the window into the adjacent column."
    },
    {
        keys: "Super+Backslash",
        dispatch: "layoutmsg promote",
        description: "Pop window to its own column",
        scope: "scrolling-only",
        scopeNote: "Scrolling only. The preset applies no keys in other layouts."
    },
    {
        keys: "Super+Apostrophe",
        dispatch: "layoutmsg center",
        description: "Center active column",
        scope: "scrolling-only",
        scopeNote: "Scrolling only. The preset applies no keys in other layouts."
    },
    {
        keys: "Super+Alt+BracketRight",
        dispatch: "layoutmsg colresize +conf",
        description: "Cycle column width preset",
        scope: "scrolling-only",
        scopeNote: "Scrolling only. The preset applies no keys in other layouts."
    },
    {
        keys: "Super+Alt+Backslash",
        dispatch: "fullscreen 1",
        description: "Toggle full column width (or maximize outside Scrolling)",
        scope: "mixed",
        scopeNote: "Toggles full column width on a tiled Scrolling window. The preset applies no keys outside Scrolling."
    }
];

const STATUS_LABELS = {
    preset: "In keybinds.json",
    yours: "Your bind wins",
    shipped: "Shipped default",
    free: "Not bound in Caelestia",
    reserved: "Reserved by Windows",
    unknown: "Not checked",
    active: "Active",
    withheld: "Not applied"
};

// The activation opt-in lives in the free-form Windows extension map at
// windows.tilingShortcuts.activate. Only an explicit true opts in; a missing,
// malformed or legacy value keeps the preset off and applies nothing. The old
// copy-preview choice at windows.tilingShortcuts.enabled is deliberately not
// read here, so a prior preview choice can never activate the preset.
function normalizeActivation(raw) {
    return !!raw && typeof raw === "object" && !Array.isArray(raw) && raw.activate === true;
}

// Case-insensitive chord comparison key. Policy.normalizeChord folds modifier
// aliases and order, but leaves key casing from the input ("Bracketleft" for
// "bracketleft"), while the backend resolves key names case-insensitively.
// Lowercasing the whole normalized chord makes "win+bracketleft",
// "META+BRACKETLEFT" and "Super+BracketLeft" compare equal.
function chordKey(keys) {
    return Policy.normalizeChord(keys).toLowerCase();
}

function normalizeDispatch(value) {
    return String(value ?? "").trim().replace(/\s+/g, " ");
}

function isGlobalSubmap(bind) {
    return Policy.isGlobalSubmap(bind);
}

function isInheritedDefault(bind) {
    return typeof bind.identity === "string" && bind.identity !== "";
}

// The keybinds.json form of a preset entry, for users who bind the chords by
// hand. Nexus never writes this form.
function bindObject(entry) {
    return {
        keys: entry.keys,
        action: "dispatch",
        dispatch: entry.dispatch,
        description: entry.description
    };
}

// The in-memory policy overlay form applied through
// Hotkeys.setPolicyBinds. Exactly these fields, nothing else.
function overlayBind(entry) {
    return {
        keys: entry.keys,
        action: "dispatch",
        dispatch: entry.dispatch,
        surface: "tiling",
        description: entry.description
    };
}

function describeConflict(bind) {
    if (isInheritedDefault(bind))
        return "the inherited shipped default " + Policy.describeBind(bind);
    return "your bind " + Policy.describeBind(bind);
}

// True only when an actual backend bind (Hotkeys.binds, overlay included) is
// this preset entry applied through the tiling surface AND currently routed.
// The backend's describeBinds(true) lists every policy row, routed or not,
// so membership alone proves nothing. A routed row carries a positive
// "policy" flag, sits in the global submap, and reports a routing mechanism:
// "hook" for a live hook trigger, "hotkey" for a registered hotkey. Rows
// with "unavailable" (hook down), "none" (inactive submap or blocked chord),
// "native", a missing mechanism or any unknown mechanism are listed but not
// routed, and a hand-written bind in keybinds.json has no policy flag at all.
function isOverlayEntry(bind, preset) {
    return !!bind && typeof bind === "object" && !Array.isArray(bind)
        && bind.policy === true
        && isGlobalSubmap(bind)
        && (bind.mechanism === "hook" || bind.mechanism === "hotkey")
        && bind.surface === "tiling"
        && bind.action === "dispatch"
        && chordKey(bind.keys) === chordKey(preset.keys)
        && normalizeDispatch(bind.dispatch) === preset.dispatch;
}

// Resolve every preset chord against the loaded binds and the live context.
//
// options: {binds, available, actualBinds, supported, optIn, effective,
//           refused, tilingStatus, tilingLayout}
//   binds        Hotkeys.loadedBinds() entries (plain copies, overlay
//                excluded). Inherited shipped defaults carry a backend
//                identity; explicit user binds do not.
//   available    false when the backend cannot report binds. Every entry
//                then reads "unknown" and nothing is marked for the overlay.
//   actualBinds  Hotkeys.binds entries (plain copies, overlay included). An
//                entry found here as a routed tiling policy bind (see
//                isOverlayEntry) reads "active", and only while supported,
//                opted in, effective and not refused; stale membership left
//                behind by any of those ending never reads Active.
//   supported    Hotkeys.supportsTilingShortcutPreset === true.
//   optIn        the saved windows.tilingShortcuts.activate choice.
//   effective    interactive Scrolling tiling is actually running in a ready
//                shell (never saved config alone).
//   refused      the controller's last combined overlay call was refused and
//                the valid surface-only policy is in effect instead.
//   tilingStatus / tilingLayout  live Tiling status and layout text, used
//                only to explain why nothing applies while ineffective.
//
// Returns {available, supported, optIn, effective, refused, entries, counts,
// overlayBinds, summary}. overlayBinds holds the exact setPolicyBinds entries
// for the free chords when activation wants them; the controller merges them
// into its single overlay call and skips any chord a surface bind claims.
// Resolving the same input twice returns the same result.
function resolvePreset(options) {
    const input = options && typeof options === "object" ? options : {};
    const available = input.available !== false;
    const supported = input.supported === true;
    const optIn = input.optIn === true;
    const effective = input.effective === true;
    const refused = input.refused === true;
    const binds = available && Array.isArray(input.binds) ? input.binds : [];
    const actual = Array.isArray(input.actualBinds) ? input.actualBinds : [];
    const tilingStatus = typeof input.tilingStatus === "string" ? input.tilingStatus : "";
    const tilingLayout = typeof input.tilingLayout === "string" ? input.tilingLayout.trim().toLowerCase() : "";
    const wanting = available && supported && optIn && effective;
    const entries = [];
    const conflicts = [];
    const counts = {preset: 0, yours: 0, shipped: 0, free: 0, reserved: 0, unknown: 0, active: 0, withheld: 0};

    for (const preset of PRESET_ENTRIES) {
        const wanted = chordKey(preset.keys);
        const entry = {
            keys: preset.keys,
            dispatch: preset.dispatch,
            description: preset.description,
            scope: preset.scope,
            scopeNote: preset.scopeNote,
            status: "unknown",
            overlay: false,
            active: false,
            conflicts: [],
            submapBinds: 0
        };
        const reserved = Policy.reservedReason(preset.keys);
        entries.push(entry);
        if (reserved) {
            entry.status = "reserved";
            entry.conflicts.push({
                keys: preset.keys, kind: "reserved",
                message: preset.keys + " is reserved for " + reserved + ", so the preset never uses it"
            });
            counts.reserved++;
            conflicts.push(entry.conflicts[0]);
            continue;
        }
        if (!available) {
            counts.unknown++;
            continue;
        }

        const matches = [];
        for (const bind of binds) {
            if (!bind || typeof bind !== "object" || chordKey(bind.keys) !== wanted)
                continue;
            if (!isGlobalSubmap(bind)) {
                entry.submapBinds++;
                continue;
            }
            matches.push(bind);
        }
        const exact = matches.filter(bind => bind.action === "dispatch"
            && normalizeDispatch(bind.dispatch) === preset.dispatch);
        const userTaken = matches.filter(bind => !exact.includes(bind) && !isInheritedDefault(bind));
        const shippedTaken = matches.filter(bind => !exact.includes(bind) && isInheritedDefault(bind));

        for (const bind of userTaken) {
            entry.conflicts.push({
                keys: preset.keys, kind: "user",
                message: exact.length > 0
                    ? preset.keys + " already runs " + describeConflict(bind)
                        + " next to the preset entry, so both actions run while both entries stay in keybinds.json"
                    : preset.keys + " already runs " + describeConflict(bind)
                        + ", so the preset leaves it alone"
            });
        }
        // With an exact preset bind present, the "also has" note below covers
        // the shipped entry instead of repeating it here.
        if (exact.length === 0) {
            for (const bind of shippedTaken) {
                entry.conflicts.push({
                    keys: preset.keys, kind: "shipped",
                    message: preset.keys + " is " + describeConflict(bind)
                        + ". Remap or disable that default in keybinds.json before the preset can apply this chord"
                });
            }
        }

        const ownershipFree = userTaken.length === 0 && exact.length === 0 && shippedTaken.length === 0;
        entry.overlay = ownershipFree && wanting;
        entry.active = ownershipFree && wanting && !refused
            && actual.some(bind => isOverlayEntry(bind, preset));

        if (userTaken.length > 0) {
            entry.status = "yours";
        } else if (exact.length > 0) {
            entry.status = "preset";
            if (shippedTaken.length > 0) {
                entry.conflicts.push({
                    keys: preset.keys, kind: "shipped",
                    message: preset.keys + " also has " + describeConflict(shippedTaken[0])
                        + ", so both actions run while both entries stay in keybinds.json"
                });
            }
        } else if (shippedTaken.length > 0) {
            entry.status = "shipped";
        } else if (entry.active) {
            entry.status = "active";
        } else if (entry.overlay) {
            entry.status = "withheld";
        } else {
            entry.status = "free";
        }
        counts[entry.status]++;
        for (const item of entry.conflicts)
            conflicts.push(item);
    }

    const summary = [];
    if (!available) {
        summary.push("Caelestia could not read the active keybinds, so chord ownership cannot be checked. The preset applies no keys.");
    } else if (!supported) {
        summary.push("This Caelestia backend cannot apply tiling shortcut binds, so the preset below is preview only and grabs no keys while it runs.");
    } else {
        if (!optIn) {
            summary.push("The tiling shortcut preset is off. Turn it on to apply the free chords below in Caelestia while interactive Scrolling tiling is active. Nothing is written to keybinds.json.");
        } else if (!effective) {
            if (tilingStatus === "disabled")
                summary.push("Tiling is off, so the preset applies no keys.");
            else if (tilingStatus === "observing")
                summary.push("Tiling is not in interactive mode, so the preset applies no keys.");
            else if (tilingStatus === "refused")
                summary.push("Tiling is refused right now, so the preset applies no keys. See the Tiling status above.");
            else if (tilingLayout === "dwindle" || tilingLayout === "master")
                summary.push("Layout is " + (tilingLayout === "dwindle" ? "Dwindle" : "Master")
                    + ", not Scrolling, so the preset applies no keys. It has no fallback in other layouts.");
            else
                summary.push("Interactive Scrolling tiling is not active, so the preset applies no keys.");
        }
        if (refused && wanting)
            summary.push("The backend refused the tiling shortcut binds, so these chords stay with Windows and your keybinds. Your Windows surface shortcuts are unchanged.");
    }
    for (const item of conflicts)
        summary.push(item.message);
    if (available && counts.yours + counts.shipped > 0)
        summary.push("Chords marked \"Your bind wins\" or \"Shipped default\" stay exactly as they are. The preset does not apply them and does not edit keybinds.json.");
    summary.push("Turning the preset off, leaving interactive Scrolling, or quitting Caelestia removes the overlay entries at once. Entries you add to keybinds.json yourself stay there until you remove them.");

    return {
        available,
        supported,
        optIn,
        effective,
        refused,
        entries,
        counts,
        overlayBinds: entries.filter(entry => entry.overlay).map(entry => overlayBind(entry)),
        summary
    };
}

function statusLabel(status) {
    return STATUS_LABELS[status] ?? STATUS_LABELS.unknown;
}
