.pragma library

// Pure elevation-result handling for launcher and Nexus tests. The caller owns
// every UI decision; this module only normalizes the backend result and invokes
// the matching callback after ShellExecute has returned.
function canonicalStatus(result) {
    const value = String(result && typeof result === "object" ? result.status ?? "" : "").toLowerCase();
    if (value === "started")
        return "started";
    if (value === "cancelled")
        return "cancelled";
    if (value === "notsupported")
        return "notSupported";
    if (value === "queued")
        return "queued";
    return "refused";
}

function errorText(result, fallback) {
    const value = result && typeof result === "object" ? result.error : "";
    return typeof value === "string" && value.length > 0 ? value : fallback;
}

function launchDisabledError() {
    return "Application launching is disabled; this session is read-only.";
}

function runAsAdminDetailed(appActions, entryId, ownerWindow, launchEnabled) {
    if (launchEnabled !== true)
        return { status: "refused", error: launchDisabledError() };
    if (!appActions || typeof appActions.runAsAdminDetailed !== "function")
        return { status: "notSupported", error: "Windows elevation is unavailable." };
    if (typeof entryId !== "string" || entryId.length === 0)
        return { status: "notSupported", error: "The application entry is not available." };
    try {
        const result = appActions.runAsAdminDetailed(entryId, ownerWindow);
        return result && typeof result === "object"
            ? result
            : { status: "refused", error: "Windows returned no elevation result." };
    } catch (error) {
        return { status: "refused", error: String(error) };
    }
}

function commandList(entry) {
    if (!entry || typeof entry !== "object" || !entry.command || typeof entry.command.length !== "number")
        return [];
    return Array.prototype.slice.call(entry.command).filter(value => typeof value === "string");
}

// The first token of an unstructured exec string, without surrounding quotes.
function firstToken(text) {
    const value = typeof text === "string" ? text.trim() : "";
    if (!value)
        return "";
    if (value[0] === "\"") {
        const end = value.indexOf("\"", 1);
        return end > 0 ? value.slice(1, end) : value.slice(1);
    }
    const space = value.search(/\s/);
    return space > 0 ? value.slice(0, space) : value;
}

function baseName(path) {
    const value = String(path ?? "");
    return value.slice(Math.max(value.lastIndexOf("\\"), value.lastIndexOf("/")) + 1).toLowerCase();
}

// The executable or AppsFolder token the entry itself launches. Display names
// and comments never count: "Terminal" in a label is not an identity.
function entryExecutable(entry) {
    const command = commandList(entry);
    if (command.length > 0 && command[0].trim())
        return command[0].trim();
    return firstToken(entry && typeof entry === "object" ? entry.execString : "");
}

const TERMINALS = {
    "wt.exe": { kind: "windowsTerminal", label: "Windows Terminal" },
    "windowsterminal.exe": { kind: "windowsTerminal", label: "Windows Terminal" },
    "pwsh.exe": { kind: "pwsh", label: "PowerShell 7" },
    "powershell.exe": { kind: "windowsPowerShell", label: "Windows PowerShell" },
    "cmd.exe": { kind: "cmd", label: "Command Prompt" }
};

// Identify a terminal or shell entry by what it launches. Returns
// { kind, label, executable, packaged } or null for every other entry.
function terminalIdentity(entry) {
    if (!entry || typeof entry !== "object")
        return null;
    const executable = entryExecutable(entry);
    const tokens = [executable, typeof entry.id === "string" ? entry.id : ""];
    for (const token of tokens) {
        const lower = String(token).toLowerCase();
        // Packaged Windows Terminal: Microsoft.WindowsTerminal[Preview]_<publisher>!App
        const packaged = /^(?:shell:appsfolder\\)?microsoft\.windowsterminal(preview)?_[a-z0-9]+!/.exec(lower);
        if (packaged)
            return { kind: "windowsTerminal", label: packaged[1] ? "Windows Terminal Preview" : "Windows Terminal",
                executable: token, packaged: true };
    }
    const known = TERMINALS[baseName(executable)];
    if (known)
        return { kind: known.kind, label: known.label, executable: executable, packaged: false };
    return null;
}

// Microsoft Sudo requires the command it elevates. Only a shell entry names
// that command; a terminal host such as Windows Terminal does not, so it gets
// no inline action rather than a guessed shell. Returns { executable, label }
// or null.
function inlineSudoShell(entry) {
    const identity = terminalIdentity(entry);
    if (!identity || identity.kind === "windowsTerminal")
        return null;
    return { executable: identity.executable, label: identity.label };
}

// Kept for callers that only need the command name; "" when none applies.
function shellExecutableForEntry(entry) {
    const shell = inlineSudoShell(entry);
    return shell ? shell.executable : "";
}

// Inline sudo opens the selected shell entry (its own executable, arguments
// and working directory) in a new Windows Terminal tab. null when the entry
// does not name a shell.
function inlineSudoSpec(entry) {
    const shell = inlineSudoShell(entry);
    if (!shell)
        return null;
    const spec = {
        verb: "open",
        target: "wt.exe",
        args: ["new-tab", "--", "sudo.exe", "--inline", shell.executable].concat(commandList(entry).slice(1))
    };
    const workingDir = typeof entry.workingDirectory === "string" ? entry.workingDirectory.trim() : "";
    if (workingDir)
        spec.workingDir = workingDir;
    return spec;
}

function isInlineSudoEnabled(appActions) {
    if (!appActions || typeof appActions.isInlineSudoEnabled !== "function")
        return false;
    try {
        return appActions.isInlineSudoEnabled() === true;
    } catch (error) {
        return false;
    }
}

function launchInlineSudo(appActions, entry, ownerWindow, launchEnabled) {
    if (launchEnabled !== true)
        return { status: "refused", error: launchDisabledError() };
    if (!appActions || typeof appActions.launchShellAction !== "function")
        return { status: "notSupported", error: "Windows shell actions are unavailable." };
    const spec = inlineSudoSpec(entry);
    if (!spec)
        return { status: "notSupported", error: "Inline sudo needs a specific shell entry, such as PowerShell 7 or Command Prompt." };
    if (!isInlineSudoEnabled(appActions))
        return { status: "refused", error: "Inline sudo is no longer enabled.", inlineSudoEnabled: false };
    try {
        const result = appActions.launchShellAction(spec, ownerWindow);
        if (result && typeof result === "object")
            return result;
        return result === true
            ? { status: "started" }
            : { status: "refused", error: "Windows returned no shell action result." };
    } catch (error) {
        return { status: "refused", error: String(error) };
    }
}

// Qt reports numeric keypad Enter with Qt.KeypadModifier set. Mask that bit
// out before comparing the exact Ctrl+Shift chord.
function isCtrlShiftEnter(key, modifiers, constants) {
    const keys = constants || {};
    const keypad = Number(keys.keypadModifier ?? 0);
    const mods = Number(modifiers ?? 0) & ~keypad;
    const required = Number(keys.controlModifier ?? 0) | Number(keys.shiftModifier ?? 0);
    return (key === keys.returnKey || key === keys.enterKey) && mods === required;
}

// The context-menu key with no modifiers, or Shift+F10.
function isMenuKey(key, modifiers, constants) {
    const keys = constants || {};
    const mods = Number(modifiers ?? 0) & ~Number(keys.keypadModifier ?? 0);
    if (key === keys.menuKey)
        return mods === 0;
    return key === keys.f10Key && mods === Number(keys.shiftModifier ?? 0);
}

// Whether "Run as administrator" can run for an entry right now, with a short
// reason when it cannot. The menu always shows the item; this only decides
// enabled state and the reason text. Never calls the backend.
//   info:   last AppActions.info() result, or null when not read yet
//   state:  { launchEnabled, backendAvailable, pending }
function adminAvailability(info, state) {
    const s = state || {};
    if (s.launchEnabled !== true)
        return { enabled: false, reason: "launching is off" };
    if (s.backendAvailable !== true)
        return { enabled: false, reason: "unavailable here" };
    if (s.pending === true)
        return { enabled: false, reason: "waiting for Windows" };
    if (!info || typeof info !== "object" || !("canRunAsAdmin" in info))
        return { enabled: false, reason: "checking" };
    if (info.canRunAsAdmin === true)
        return { enabled: true, reason: "" };
    return { enabled: false, reason: info.packaged === true ? "this app does not allow it" : "not supported for this app" };
}

// Fold an appInfoUpdated(entryId, requestId, catalogGeneration, info) signal
// into the info a row already holds. Returns the merged info, or null when the
// update belongs to another entry, an older catalog, or a superseded request.
function mergeAppInfo(current, rowEntryId, entryId, requestId, generation, info) {
    if (!info || typeof info !== "object")
        return null;
    if (typeof rowEntryId !== "string" || !rowEntryId
        || String(entryId ?? "").toLowerCase() !== rowEntryId.toLowerCase())
        return null;
    const held = current && typeof current === "object" ? current : {};
    const heldGeneration = Number(held.catalogGeneration ?? 0);
    if (Number(generation ?? 0) < heldGeneration)
        return null;
    const heldRequest = Number(held.requestId ?? 0);
    if (heldRequest > 0 && Number(generation ?? 0) === heldGeneration && Number(requestId ?? 0) !== heldRequest)
        return null;
    const merged = {};
    for (const key in held)
        merged[key] = held[key];
    for (const key in info)
        merged[key] = info[key];
    merged.propertiesPending = info.propertiesPending === true;
    merged.catalogGeneration = Number(generation ?? merged.catalogGeneration ?? 0);
    return merged;
}

// True when held info came from an older catalog than the backend reports.
function isInfoStale(info, catalogGeneration) {
    if (!info || typeof info !== "object" || catalogGeneration === undefined || catalogGeneration === null)
        return false;
    return Number(info.catalogGeneration ?? 0) < Number(catalogGeneration);
}

// One elevation request per entry at a time. ShellExecuteEx("runas") blocks
// the GUI thread until UAC answers, so key presses made meanwhile arrive in a
// burst afterwards; a short settle window drops them for the same entry.
var SETTLE_MS = 600;

function makeGate() {
    return { pending: "", settledEntry: "", settleUntil: 0 };
}

// "run", "autoRepeat", "duplicate" (a request is in flight) or "settling".
function gateDecision(gate, entryId, now, isAutoRepeat) {
    if (isAutoRepeat === true)
        return "autoRepeat";
    const id = String(entryId ?? "").toLowerCase();
    if (gate.pending)
        return "duplicate";
    if (id && gate.settledEntry === id && Number(now) < gate.settleUntil)
        return "settling";
    return "run";
}

function gateBegin(gate, entryId) {
    gate.pending = String(entryId ?? "").toLowerCase() || "?";
}

function gateFinish(gate, entryId, now) {
    gate.pending = "";
    gate.settledEntry = String(entryId ?? "").toLowerCase();
    gate.settleUntil = Number(now) + SETTLE_MS;
}

// Shared by every launcher screen: UAC is one desktop-wide prompt.
var sharedGate = makeGate();

// Run one elevation through the gate and report it. Returns
// { status, error, ran } where ran is false for a suppressed request.
//   request: { appActions, entryId, owner, launchEnabled, isAutoRepeat, now }
function elevate(gate, request, handlers) {
    const r = request || {};
    const now = typeof r.now === "function" ? r.now : () => Date.now();
    const decision = gateDecision(gate, r.entryId, now(), r.isAutoRepeat);
    if (decision !== "run")
        return { status: decision, error: "", ran: false };
    const sink = handlers || {};
    gateBegin(gate, r.entryId);
    if (typeof sink.pending === "function")
        sink.pending();
    let result;
    try {
        result = runAsAdminDetailed(r.appActions, r.entryId, r.owner, r.launchEnabled);
    } finally {
        gateFinish(gate, r.entryId, now());
    }
    const outcome = report(result, sink);
    return { status: outcome.status, error: outcome.error, ran: true };
}

// The selected-row hint. Returns a state key ("pending", "cancelled",
// "refused") or the list of chords to show.
function selectedHint(elevationState, adminEnabled) {
    if (elevationState === "pending" || elevationState === "cancelled" || elevationState === "refused")
        return { state: elevationState, chords: [] };
    const chords = ["open"];
    if (adminEnabled === true)
        chords.push("admin");
    return { state: "", chords: chords };
}

// The menu label for the separate elevated window. Terminal and shell entries
// name the program that opens so nothing reads as a substituted shell.
function adminWindowLabel(entry) {
    const identity = terminalIdentity(entry);
    return identity ? identity.label : "";
}

function report(result, handlers) {
    const status = canonicalStatus(result);
    const error = errorText(result, "Windows refused the elevation request.");
    const sink = handlers || {};
    if (status === "started") {
        if (typeof sink.started === "function")
            sink.started(result);
    } else if (status === "cancelled") {
        if (typeof sink.cancelled === "function")
            sink.cancelled(error, result);
    } else {
        if (typeof sink.refused === "function")
            sink.refused(error, status, result);
    }
    return { status: status, error: error };
}
