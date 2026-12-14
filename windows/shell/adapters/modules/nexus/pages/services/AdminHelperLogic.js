function parseTaskStatus(exitCode, output) {
    if (exitCode !== 0 || !output)
        return null;
    try {
        const data = JSON.parse(output);
        if (typeof data.eligible !== "boolean" || typeof data.enrolled !== "boolean" || typeof data.running !== "boolean")
            return null;
        return {
            eligible: data.eligible,
            enrolled: data.enrolled,
            running: data.running,
            message: typeof data.message === "string" ? data.message : ""
        };
    } catch (_) {
        return null;
    }
}

function parsePipeStatus(exitCode, output) {
    if (exitCode !== 0 || !output)
        return { running: false, pid: 0, grants: [] };
    try {
        const data = JSON.parse(output);
        const grants = Array.isArray(data.grants) ? data.grants.filter(g => g && typeof g.key === "string") : [];
        return {
            running: data.running === true,
            pid: Number(data.pid ?? 0) || 0,
            grants: grants.map(g => ({
                key: String(g.key),
                name: String(g.name || "Unknown"),
                path: String(g.path || ""),
                pid: Number(g.pid ?? 0) || 0,
                expiresAtUtc: String(g.expiresAtUtc || ""),
                remainingSeconds: Math.max(0, Number(g.remainingSeconds ?? 0) || 0)
            }))
        };
    } catch (_) {
        return { running: false, pid: 0, grants: [] };
    }
}

function formatCountdown(seconds) {
    const s = Math.max(0, Math.floor(Number(seconds) || 0));
    const mins = Math.floor(s / 60);
    const rem = s % 60;
    if (mins > 0)
        return `${mins}m ${rem < 10 ? "0" : ""}${rem}s`;
    return `${rem}s`;
}

function parseAuditLog(text, maxEntries) {
    const limit = maxEntries > 0 ? maxEntries : 20;
    if (!text || typeof text !== "string")
        return [];
    const lines = text.split(/\r?\n/).filter(l => l.trim().length > 0);
    const recent = lines.slice(Math.max(0, lines.length - limit)).reverse();
    const out = [];
    for (let i = 0; i < recent.length; i++) {
        try {
            const row = JSON.parse(recent[i]);
            if (!row || typeof row !== "object")
                continue;
            const req = row.requester && typeof row.requester === "object" ? row.requester : {};
            out.push({
                time: String(row.time || ""),
                requesterName: String(req.name || "unknown"),
                requesterPid: Number(req.pid ?? 0) || 0,
                command: String(row.command || ""),
                decision: String(row.decision || "denied"),
                exitCode: row.exitCode === null || row.exitCode === undefined ? null : Number(row.exitCode),
                durationMs: Number(row.durationMs ?? 0) || 0
            });
        } catch (_) {
        }
    }
    return out;
}

function viewState(available, busy, taskStatus, pipeStatus) {
    if (!available)
        return { label: "Unavailable", enrolled: false, running: false, canToggle: false };
    if (busy && !taskStatus)
        return { label: "Checking", enrolled: false, running: false, canToggle: false };
    const enrolled = taskStatus?.enrolled === true;
    const running = pipeStatus?.running === true || taskStatus?.running === true;
    const eligible = taskStatus?.eligible === true;
    const label = running ? "Running" : enrolled ? "Enabled (stopped)" : eligible ? "Off" : "Unavailable";
    return {
        label: label,
        enrolled: enrolled,
        running: running,
        canToggle: !busy && (enrolled || eligible)
    };
}
