function parseStatus(exitCode, output) {
    if (exitCode !== 0)
        return null;
    try {
        const data = JSON.parse(output);
        return typeof data.eligible === "boolean" && typeof data.enrolled === "boolean" && typeof data.message === "string"
            ? data : null;
    } catch (_) {
        return null;
    }
}

function view(supported, connected, available, busy, status) {
    const enrolled = status?.enrolled === true;
    return {
        state: !supported ? "unsupported" : connected ? "connected" : !available ? "ineligible"
            : !status ? (busy ? "checking" : "unknown")
            : enrolled ? "disconnected" : status.eligible ? "off" : "ineligible",
        action: supported && available && !busy && (enrolled || status?.eligible === true)
            ? (enrolled ? "Disable" : "Enable") : ""
    };
}
