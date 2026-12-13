.pragma library
// Pure path and reply decisions for the optional Arke v1 integration.
const MAX_PAYLOAD_CHARS = 30000;
const MAX_OUTPUT_BYTES = 16384;
function cleanPath(path) {
    if (typeof path !== "string" || !path || /[\u0000-\u001f\u007f]/.test(path))
        return "";
    return path.replace(/\\/g, "/");
}
function cleanConfiguredPath(path) { return typeof path === "string" ? cleanPath(path.trim()) : ""; }
function isDrivePath(path) { return /^[A-Za-z]:\//.test(path); }
function isUncPath(path) {
    if (!path.startsWith("//") || path.startsWith("//?/") || path.startsWith("//./"))
        return false;
    const parts = path.slice(2).replace(/\/+$/, "").split("/");
    return parts.length >= 2 && parts.every(part => part.length > 0);
}
function isFullPath(path) { return isDrivePath(path) || isUncPath(path); }
function cleanLocalPath(path) {
    const value = cleanPath(path);
    return isFullPath(value) ? value : "";
}
function nativePath(path) { return path.replace(/\//g, "\\"); }
function cleanExecutablePath(path) {
    let value = cleanConfiguredPath(path);
    if (value.length > 1 && value.startsWith('"') && value.endsWith('"'))
        value = cleanConfiguredPath(value.slice(1, -1));
    return value;
}
function validExecutablePath(path) { return isDrivePath(path) && path.slice(path.lastIndexOf("/") + 1) === "arke.exe"; }
function validExecutableInput(value) {
    if (typeof value !== "string" || value.trim() === "")
        return true;
    const path = cleanExecutablePath(value);
    return path !== "" && validExecutablePath(path);
}
function candidatePaths(env) {
    const values = [];
    const add = (root, leaf) => {
        const base = cleanConfiguredPath(root);
        if (isDrivePath(base))
            values.push(base.replace(/\/+$/, "") + "/" + leaf);
    };
    add(env.LOCALAPPDATA || "", "Programs/Arke/arke.exe");
    add(env.USERPROFILE || "", "scoop/apps/arke/current/arke.exe");
    add(env.ProgramFiles || env.PROGRAMFILES || "", "Arke/arke.exe");
    return values;
}
function resolveExecutable(configured, env, probe) {
    if (typeof configured === "string" && configured.trim() !== "") {
        const explicit = cleanExecutablePath(configured);
        if (!validExecutablePath(explicit))
            return { path: "", state: "invalid-configured", source: "configured" };
        return probe(explicit) === true
            ? { path: explicit, state: "ready", source: "configured" }
            : { path: "", state: "missing-configured", source: "configured" };
    }
    for (const candidate of candidatePaths(env || {})) {
        if (probe(candidate) === true)
            return { path: candidate, state: "ready", source: "detected" };
    }
    return { path: "", state: "not-found", source: "detected" };
}
function openRequest(path) {
    const local = cleanLocalPath(path);
    return local ? { v: 1, cmd: "open", path: nativePath(local) } : null;
}
function splitFilePath(path) {
    const local = cleanLocalPath(path);
    if (!local || local.endsWith("/"))
        return null;
    const slash = local.lastIndexOf("/");
    const name = slash >= 0 ? local.slice(slash + 1) : "";
    let folder = "";
    if (isDrivePath(local) && slash === 2)
        folder = local.slice(0, 3);
    else if (slash > 0)
        folder = local.slice(0, slash);
    return name && folder && isFullPath(folder) ? { folder: folder, name: name } : null;
}
function revealRequest(path) {
    const parts = splitFilePath(path);
    return parts ? { v: 1, cmd: "open", path: nativePath(parts.folder), select: [parts.name] } : null;
}
function settingsRequest() { return { v: 1, cmd: "run", id: "open_settings" }; }
function payloadWithinLimit(payloadText) { return typeof payloadText === "string" && payloadText.length <= MAX_PAYLOAD_CHARS; }
const documentedRejections = {
    "bad_request": true,
    "unknown_command": true,
    "unsupported_version": true,
    "not_allowed": true,
    "not_found": true
};
function outcome(kind, reason, code) {
    const value = { outcome: kind, reason: reason };
    if (code)
        value.code = code;
    return value;
}
function unclear(reason) { return outcome("unclear", reason); }
// accepted completes; clear failure may use Explorer; anything else only logs.
function evaluateResult(result) {
    if (!result || typeof result !== "object" || Array.isArray(result) || result.v !== 1)
        return unclear("malformed-result");
    if (result.state === "start-failed")
        return outcome("fallback", "start-failed");
    if (result.state !== "done")
        return unclear("broker-error");
    if (result.timedOut === true)
        return unclear("timeout");
    if (result.truncated === true)
        return unclear("output-truncated");
    if (result.writeFailed === true)
        return unclear("write-failed");
    if (result.complete !== true)
        return unclear("partial-reply");
    const text = typeof result.stdout === "string" ? result.stdout.trim() : "";
    const exitCode = typeof result.exitCode === "number" ? result.exitCode : -1;
    if (!text)
        return unclear("no-reply");
    let data;
    try {
        data = JSON.parse(text);
    } catch (_) {
        return unclear("malformed-reply");
    }
    if (!data || typeof data !== "object" || Array.isArray(data) || data.v !== 1)
        return unclear("malformed-reply");
    const error = data.error;
    if (data.ok === true)
        return error === undefined && exitCode === 0 ? outcome("accepted", "") : unclear("inconsistent-reply");
    if (!error || typeof error !== "object" || Array.isArray(error)
            || typeof error.code !== "string" || typeof error.message !== "string")
        return unclear("unrecognized-reply");
    if (exitCode !== 1)
        return unclear("inconsistent-reply");
    return documentedRejections[error.code] === true
        ? outcome("fallback", "api-error", error.code)
        : unclear("unrecognized-error", error.code);
}
