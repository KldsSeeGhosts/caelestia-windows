.pragma library

// Native Windows surface policy (issue #199).
//
// Pure data and resolution logic for replacing Start, Search, Notifications,
// Quick Settings, Widgets and the power-user menu with Caelestia surfaces.
// The resolver decides which chords Caelestia should own for a given policy,
// user keybind table and surface readiness. It writes nothing and touches no
// registry, group policy or Explorer state, so every decision lasts only as
// long as the shell's keyboard hook. An empty result means Windows handles
// every surface chord natively.
//
// SurfacePolicyController.js applies the result through the backend's
// in-memory Hotkeys.setPolicyBinds overlay; keybinds.json is never rewritten.

const MODES = ["caelestia", "windows", "off"];

// Order matters: Settings lists the surfaces in this order.
const SURFACES = [
    {
        id: "start",
        label: "Start",
        chords: ["Super", "Ctrl+Escape"],
        modes: ["caelestia", "windows"],
        defaultMode: "caelestia",
        readiness: "launcher",
        target: {action: "global", name: "caelestia:launcher"},
        description: "Toggle the Caelestia launcher instead of Start"
    },
    {
        id: "search",
        label: "Search",
        chords: ["Super+S", "Super+Q"],
        modes: ["caelestia", "windows"],
        defaultMode: "windows",
        readiness: "launcher",
        target: {action: "global", name: "caelestia:launcher"},
        description: "Open Caelestia launcher search instead of Windows Search"
    },
    {
        id: "notifications",
        label: "Notifications",
        chords: ["Super+N"],
        modes: ["caelestia", "windows"],
        defaultMode: "caelestia",
        readiness: "sidebar",
        target: {action: "global", name: "caelestia:sidebar"},
        description: "Toggle the Caelestia notification sidebar"
    },
    {
        id: "quickSettings",
        label: "Quick Settings",
        chords: ["Super+A"],
        modes: ["caelestia", "windows"],
        defaultMode: "windows",
        readiness: "utilities",
        target: {action: "global", name: "caelestia:utilities"},
        description: "Toggle Caelestia controls instead of Quick Settings"
    },
    {
        id: "widgets",
        label: "Widgets",
        chords: ["Super+W"],
        modes: ["windows", "off"],
        defaultMode: "windows",
        readiness: "shell",
        target: {action: "global", name: "caelestia:surfaceOff"},
        description: "Suppress the Widgets board while Caelestia runs"
    },
    {
        id: "fileManager",
        label: "File Explorer",
        chords: ["Super+E"],
        modes: ["caelestia", "windows"],
        defaultMode: "windows",
        readiness: "fileManager",
        target: {action: "global", name: "caelestia:fileManager"},
        description: "Open the preferred file manager instead of File Explorer"
    },
    {
        id: "powerMenu",
        label: "Power-user menu",
        chords: ["Super+X"],
        modes: ["caelestia", "windows"],
        defaultMode: "windows",
        readiness: "session",
        target: {action: "global", name: "caelestia:session"},
        description: "Toggle the Caelestia session menu instead of the Win+X menu"
    }
];

// Shipped physical multimedia keys whose default global shortcuts are released
// back to Windows while Caelestia cannot perform the requested command.
// Non-hardware chords (Ctrl+Super+*, Super+Shift+M) and explicit user binds are
// never listed or released here.
const MEDIA_KEYS = [
    {
        id: "mediaToggle",
        keys: "XF86AudioPlay",
        action: "global",
        name: "caelestia:mediaToggle",
        identities: ["global:caelestia:mediaToggle@XF86AudioPlay", "global:caelestia:mediaToggle"]
    },
    {
        id: "mediaNext",
        keys: "XF86AudioNext",
        action: "global",
        name: "caelestia:mediaNext",
        identities: ["global:caelestia:mediaNext@XF86AudioNext", "global:caelestia:mediaNext"]
    },
    {
        id: "mediaPrev",
        keys: "XF86AudioPrev",
        action: "global",
        name: "caelestia:mediaPrev",
        identities: ["global:caelestia:mediaPrev@XF86AudioPrev", "global:caelestia:mediaPrev"]
    },
    {
        id: "mediaStop",
        keys: "XF86AudioStop",
        action: "global",
        name: "caelestia:mediaStop",
        identities: ["global:caelestia:mediaStop@XF86AudioStop", "global:caelestia:mediaStop"]
    },
    {
        id: "volumeUp",
        keys: "XF86AudioRaiseVolume",
        action: "global",
        name: "caelestia:volumeUp",
        identities: ["global:caelestia:volumeUp", "global:caelestia:volumeUp@XF86AudioRaiseVolume"]
    },
    {
        id: "volumeDown",
        keys: "XF86AudioLowerVolume",
        action: "global",
        name: "caelestia:volumeDown",
        identities: ["global:caelestia:volumeDown", "global:caelestia:volumeDown@XF86AudioLowerVolume"]
    },
    {
        id: "volumeMute",
        keys: "XF86AudioMute",
        action: "global",
        name: "caelestia:volumeMute",
        identities: ["global:caelestia:volumeMute@XF86AudioMute", "global:caelestia:volumeMute"]
    }
];

// Chords the policy never claims, and that a user bind should not take.
// Windows owns SAS and Lock outright; the others are IME, language,
// accessibility or recovery shortcuts. Super+Shift+Space is Caelestia's
// registered launcher fallback for elevated foreground windows.
const RESERVED = [
    {chord: "Ctrl+Alt+Delete", reason: "Secure Attention Sequence (Windows)"},
    {chord: "Super+L", reason: "Lock Windows"},
    {chord: "Ctrl+Shift+Escape", reason: "Task Manager"},
    {chord: "Super+Space", reason: "Input language switching"},
    {chord: "Alt+Shift", reason: "Input language switching"},
    {chord: "Ctrl+Shift", reason: "Keyboard layout switching"},
    {chord: "Super+Period", reason: "Emoji and IME panel"},
    {chord: "Super+Semicolon", reason: "Emoji and IME panel"},
    {chord: "Super+H", reason: "Voice typing"},
    {chord: "Super+U", reason: "Accessibility settings"},
    {chord: "Ctrl+Super+Return", reason: "Narrator"},
    {chord: "Super+Equal", reason: "Magnifier"},
    {chord: "Super+Minus", reason: "Magnifier"},
    {chord: "Super+Escape", reason: "Magnifier"},
    {chord: "Ctrl+Super+C", reason: "Color filters"},
    {chord: "Ctrl+Shift+Super+B", reason: "Graphics driver reset"},
    {chord: "Super+Shift+Space", reason: "Caelestia launcher fallback over elevated windows"}
];

// The keyboard hook cannot see keys while an elevated window has the
// foreground, so Windows handles every surface chord there.
const ELEVATED_NOTE = "While an elevated app has the foreground, Windows handles these shortcuts. "
    + "Use Super+Shift+Space to open the Caelestia launcher there.";

const MODIFIER_ORDER =["Ctrl", "Alt", "Shift", "Super"];
const MODIFIER_ALIASES = {
    ctrl: "Ctrl", control: "Ctrl", control_l: "Ctrl", control_r: "Ctrl",
    alt: "Alt", menu: "Alt", alt_l: "Alt", alt_r: "Alt",
    shift: "Shift", shift_l: "Shift", shift_r: "Shift",
    super: "Super", win: "Super", windows: "Super", meta: "Super", mod4: "Super",
    logo: "Super", super_l: "Super", super_r: "Super", lwin: "Super", rwin: "Super"
};
const KEY_ALIASES = {
    esc: "Escape", enter: "Return", del: "Delete", ins: "Insert", plus: "Equal",
    page_up: "PageUp", prior: "PageUp", page_down: "PageDown", next: "PageDown",
    print: "PrintScreen", sysrq: "PrintScreen",
    xf86audioplay: "XF86AudioPlay", xf86audionext: "XF86AudioNext",
    xf86audioprev: "XF86AudioPrev", xf86audiostop: "XF86AudioStop",
    xf86audioraisevolume: "XF86AudioRaiseVolume",
    xf86audiolowervolume: "XF86AudioLowerVolume",
    xf86audiomute: "XF86AudioMute"
};

// Canonical chord text: modifiers in a fixed order, aliases folded, so
// "win+s", "Super+S" and "Meta+s" compare equal. Returns "" for junk.
function normalizeChord(keys) {
    if (typeof keys !== "string" || keys.trim() === "")
        return "";
    const mods = [];
    let key = "";
    for (const part of keys.split("+")) {
        const token = part.trim();
        if (!token)
            return "";
        const lower = token.toLowerCase();
        const mod = MODIFIER_ALIASES[lower];
        if (mod) {
            if (!mods.includes(mod))
                mods.push(mod);
            continue;
        }
        if (key)
            return "";
        key = KEY_ALIASES[lower] ?? (token.length === 1 ? token.toUpperCase() : token[0].toUpperCase() + token.slice(1));
    }
    const ordered = MODIFIER_ORDER.filter(mod => mods.includes(mod));
    if (!key && ordered.length === 0)
        return "";
    return key ? [...ordered, key].join("+") : ordered.join("+");
}

function surface(id) {
    return SURFACES.find(entry => entry.id === id) ?? null;
}

function reservedReason(keys) {
    const chord = normalizeChord(keys);
    const entry = RESERVED.find(item => normalizeChord(item.chord) === chord);
    return entry ? entry.reason : "";
}

function defaultPolicy() {
    const policy = {};
    for (const entry of SURFACES)
        policy[entry.id] = entry.defaultMode;
    return policy;
}

// Fill gaps and reject modes a surface does not offer, for example "off" for
// Start. Unknown surface ids are reported and dropped.
function normalizePolicy(raw) {
    const policy = defaultPolicy();
    const warnings = [];
    const source = raw !== null && typeof raw === "object" && !Array.isArray(raw) ? raw : {};
    for (const id of Object.keys(source)) {
        const entry = surface(id);
        if (!entry) {
            warnings.push(`Unknown surface "${id}" ignored`);
            continue;
        }
        const mode = source[id];
        if (typeof mode === "string" && entry.modes.includes(mode))
            policy[id] = mode;
        else
            warnings.push(`${entry.label}: "${mode}" is not one of ${entry.modes.join(", ")}; using ${entry.defaultMode}`);
    }
    return {policy, warnings};
}

function bindIdentity(bind) {
    if (!bind || typeof bind !== "object")
        return "";
    const action = String(bind.action ?? "");
    const detail = action === "global" ? bind.name
        : action === "exec" ? bind.command
        : action === "dispatch" ? bind.dispatch
        : action === "ipc" ? `${bind.target}:${bind.function}`
        : action === "key" ? bind.key : "";
    return `${normalizeChord(bind.keys)}|${action}|${detail ?? ""}`;
}

function releaseIdentity(bind) {
    return typeof bind.identity === "string" && bind.identity !== "" ? bind.identity : bindIdentity(bind);
}

function describeBind(bind) {
    const action = String(bind.action ?? "");
    if (bind.description)
        return String(bind.description);
    if (action === "global")
        return String(bind.name ?? "a Caelestia shortcut");
    if (action === "exec")
        return `run ${bind.command ?? "a command"}`;
    if (action === "native")
        return "a disabled default";
    return `a ${action || "custom"} bind`;
}

// The controller supplies only inherited entries as defaultBinds. A full
// first-launch copy without "extends" has no inherited identities and stays
// explicit. Ignore the overlay itself and matches in the supplied defaults.
function explicitUserBinds(userBinds, defaultBinds) {
    const shipped = new Set((Array.isArray(defaultBinds) ? defaultBinds : []).map(bindIdentity));
    return (Array.isArray(userBinds) ? userBinds : [])
        .filter(bind => bind && typeof bind === "object" && normalizeChord(bind.keys) !== "")
        .filter(bind => typeof bind.surface !== "string" && bind.policy !== true)
        .filter(bind => !(typeof bind.identity === "string" && bind.identity !== ""))
        .filter(bind => bind.submap === undefined || bind.submap === "" || bind.submap === "reset")
        .filter(bind => !shipped.has(bindIdentity(bind)));
}

function isGlobalSubmap(bind) {
    return bind.submap === undefined || bind.submap === "" || bind.submap === "reset";
}

function matchesShippedMediaKey(bind, entry) {
    if (!bind || typeof bind !== "object" || bind.policy === true)
        return false;
    if (!isGlobalSubmap(bind))
        return false;
    if (typeof bind.identity !== "string" || !entry.identities.includes(bind.identity))
        return false;
    if (bind.action !== entry.action || bind.name !== entry.name)
        return false;
    return normalizeChord(bind.keys) === entry.keys;
}

function isTarget(bind, entry) {
    return bind.action === entry.target.action && bind.name === entry.target.name;
}

// readiness: {shell: "running" | "starting" | "stopped", <key>: "ready" | ...}.
// A surface counts as ready only while the shell runs and its key is "ready";
// "shell" readiness needs only the running shell.
function surfaceReady(entry, readiness) {
    const state = readiness && typeof readiness === "object" ? readiness : {};
    if (state.shell !== "running")
        return false;
    return entry.readiness === "shell" || state[entry.readiness] === "ready";
}

// Resolve the chords Caelestia owns.
//
// Returns:
//   binds:    keybind entries Caelestia should add for the policy.
//   release:  inherited surface defaults and unavailable hardware key defaults.
//   surfaces: per-surface status for Settings, with collision notices.
function resolve(options) {
    const input = options && typeof options === "object" ? options : {};
    const {policy, warnings} = normalizePolicy(input.policy);
    const explicit = explicitUserBinds(input.userBinds, input.defaultBinds);
    const defaults = Array.isArray(input.defaultBinds) ? input.defaultBinds : [];
    const binds = [];
    const release = [];
    const surfaces = [];

    for (const entry of SURFACES) {
        const mode = policy[entry.id];
        const ready = surfaceReady(entry, input.readiness);
        const collisions = [];
        const chords = [];

        for (const keys of entry.chords) {
            const chord = normalizeChord(keys);
            const reserved = reservedReason(chord);
            if (reserved) {
                collisions.push({chord, kind: "reserved", message: `${chord} is reserved for ${reserved}`});
                continue;
            }
            const user = explicit.find(bind => normalizeChord(bind.keys) === chord);
            if (user && !(mode === "caelestia" && isTarget(user, entry))) {
                collisions.push({
                    chord, kind: "user",
                    message: `Your keybind ${chord} runs ${describeBind(user)}, so it overrides the ${entry.label} setting`
                });
                continue;
            }
            chords.push(chord);
        }

        let effective = mode;
        let reason = "";
        if (mode === "windows") {
            reason = "Windows handles this surface";
        } else if (!ready) {
            effective = "windows";
            reason = surfaceReasonText(entry, input.readiness);
        } else if (chords.length === 0) {
            effective = collisions.some(item => item.kind === "user") ? "user" : "windows";
            reason = "Every chord for this surface is taken";
        }

        // Surface chords never keep a shipped default bind: the policy owns
        // them. Explicit user binds were filtered out above and stay put.
        for (const chord of chords) {
            for (const bind of defaults) {
                // Prefer the backend's default identity, which is what
                // Hotkeys.setPolicyBinds matches a release selector against.
                if (normalizeChord(bind.keys) === chord)
                    release.push({keys: chord, identity: releaseIdentity(bind), surface: entry.id});
            }
        }

        if (effective === mode && mode !== "windows") {
            for (const chord of chords) {
                if (userBound(explicit, chord, entry))
                    continue;
                binds.push({
                    keys: chord,
                    action: entry.target.action,
                    name: entry.target.name,
                    onRelease: entry.id === "start" && chord === "Super" ? true : undefined,
                    surface: entry.id,
                    description: entry.description
                });
            }
        }
        surfaces.push({
            id: entry.id, label: entry.label, modes: entry.modes.slice(),
            mode, effectiveMode: effective, ready, reason, collisions
        });
    }

    const mediaCapabilities = input.mediaCapabilities && typeof input.mediaCapabilities === "object"
        ? input.mediaCapabilities : {};
    const mediaKeys = [];
    const releasedSelectors = new Set(release.map(item => `${normalizeChord(item.keys)}|${item.identity ?? ""}`));

    for (const entry of MEDIA_KEYS) {
        const capable = input.readiness?.shell === "running" && mediaCapabilities[entry.id] === true;
        let released = false;
        if (!capable) {
            for (const bind of defaults) {
                if (!matchesShippedMediaKey(bind, entry))
                    continue;
                const selector = {keys: entry.keys, identity: bind.identity};
                const token = `${selector.keys}|${selector.identity}`;
                if (!releasedSelectors.has(token)) {
                    releasedSelectors.add(token);
                    release.push(selector);
                }
                released = true;
            }
        }
        mediaKeys.push({
            id: entry.id,
            keys: entry.keys,
            name: entry.name,
            capable,
            released
        });
    }

    return {
        binds: binds.map(bind => {
            const copy = Object.assign({}, bind);
            if (copy.onRelease === undefined)
                delete copy.onRelease;
            return copy;
        }),
        release, surfaces, mediaKeys, warnings
    };
}

// The user already binds the chord to this surface's target: do not add a
// duplicate trigger for it.
function userBound(explicit, chord, entry) {
    return explicit.some(bind => normalizeChord(bind.keys) === chord && isTarget(bind, entry));
}

function surfaceReasonText(entry, readiness) {
    const state = readiness && typeof readiness === "object" ? readiness : {};
    if (state.shell === "stopped")
        return "Caelestia is not running, so Windows handles this surface";
    if (state.shell !== "running")
        return "Caelestia is starting; Windows handles this surface until it is ready";
    const value = state[entry.readiness];
    if (entry.id === "fileManager") {
        if (value === "takeover-off")
            return "Caelestia is not taking over Windows shell shortcuts, so Windows handles Win+E";
        if (value === "arke-unavailable")
            return "Arke is not enabled or available, so Windows handles Win+E";
    }
    if (value === "unavailable")
        return `The Caelestia ${entry.readiness} is unavailable, so Windows handles this surface`;
    return `Waiting for the Caelestia ${entry.readiness}; Windows handles this surface until it is ready`;
}

function isReleasedBy(bind, spec) {
    if (!spec || typeof spec !== "object" || !isGlobalSubmap(bind))
        return false;
    if (normalizeChord(bind.keys) !== normalizeChord(spec.keys))
        return false;
    if (typeof spec.identity === "string" && spec.identity !== "")
        return releaseIdentity(bind) === spec.identity;
    return true;
}

// Apply a resolution to a loaded keybind table: remove released default
// chords and previously managed surface binds, then add the new managed binds.
// Running it with a stopped shell returns the table with no surface binds.
function applyToBinds(table, resolution) {
    const source = Array.isArray(table) ? table : [];
    const releases = Array.isArray(resolution?.release) ? resolution.release : [];
    const kept = source.filter(bind => bind && typeof bind === "object"
        && typeof bind.surface !== "string"
        && !releases.some(spec => isReleasedBy(bind, spec)));
    return kept.concat(resolution?.binds ?? []);
}
