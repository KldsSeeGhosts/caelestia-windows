.pragma library
.import "SurfacePolicy.js" as Policy

// Runtime half of the native surface policy (issue #199).
//
// WindowsSurfaces.qml owns one controller per QML generation. Each update reads
// the configured policy, the backend's loaded binds and Caelestia surface
// readiness, resolves them with SurfacePolicy.js and hands the result to
// Hotkeys.setPolicyBinds. That overlay lives only in the backend's memory:
// keybinds.json, the registry and Explorer state are never written, and
// stop() calls Hotkeys.clearPolicyBinds() so Windows gets every native
// shortcut back at once.
//
// A backend without setPolicyBinds (older pins) leaves routing untouched; the
// controller reports "unsupported" and Settings says Windows handles all
// surfaces.

function supported(hotkeys) {
    return !!hotkeys && typeof hotkeys.setPolicyBinds === "function"
        && typeof hotkeys.clearPolicyBinds === "function"
        && typeof hotkeys.loadedBinds === "function";
}

// QVariantList and QVariantMap values from QML fail Array.isArray and carry
// wrapper prototypes, so take plain copies before resolving.
function plainBinds(value) {
    if (!value || typeof value.length !== "number")
        return [];
    const binds = [];
    for (let i = 0; i < value.length; ++i) {
        const bind = value[i];
        if (bind && typeof bind === "object")
            binds.push(JSON.parse(JSON.stringify(bind)));
    }
    return binds;
}

function plainPolicy(value) {
    if (!value || typeof value !== "object")
        return {};
    try {
        const copy = JSON.parse(JSON.stringify(value));
        return copy && typeof copy === "object" && !Array.isArray(copy) ? copy : {};
    } catch (error) {
        return {};
    }
}

function plainCapabilities(value) {
    const capabilities = {};
    const source = value && typeof value === "object" ? value : null;
    if (Array.isArray(Policy.MEDIA_KEYS)) {
        for (const entry of Policy.MEDIA_KEYS)
            capabilities[entry.id] = source ? source[entry.id] === true : false;
        return capabilities;
    }
    if (!source)
        return capabilities;
    for (const key of Object.keys(source))
        capabilities[key] = source[key] === true;
    return capabilities;
}

// input: {running, shellReady, panelsReady}. A stopped or starting shell keeps
// every surface on Windows; panel readiness gates the panel-backed surfaces.
function readiness(input) {
    const state = input && typeof input === "object" ? input : {};
    if (state.running === false)
        return {shell: "stopped"};
    if (state.shellReady !== true)
        return {shell: "starting"};
    const panel = state.panelsReady === true ? "ready" : "starting";
    return {shell: "running", launcher: panel, sidebar: panel, utilities: panel, session: panel};
}

function signature(resolution) {
    return JSON.stringify([resolution.binds, resolution.release]);
}

function create(hotkeys, log) {
    const report = typeof log === "function" ? log : () => {};
    const controller = {
        status: "idle",
        applied: false,
        resolution: null,
        lastSignature: "",

        // Returns the resolution Settings shows. Never throws on backend
        // errors: a refused overlay is cleared so routing falls back to the
        // loaded keybinds and Windows.
        update(input) {
            const options = input && typeof input === "object" ? input : {};
            const state = readiness(options);
            const policy = plainPolicy(options.policy);
            const mediaCapabilities = plainCapabilities(options.mediaCapabilities);
            if (!supported(hotkeys)) {
                controller.status = "unsupported";
                controller.applied = false;
                controller.resolution = Policy.resolve({
                    policy,
                    userBinds: [],
                    defaultBinds: [],
                    readiness: {shell: "stopped"},
                    mediaCapabilities
                });
                return controller.resolution;
            }

            const loaded = plainBinds(hotkeys.loadedBinds());
            const defaults = loaded.filter(bind => typeof bind.identity === "string" && bind.identity !== "");
            const resolution = Policy.resolve({
                policy,
                userBinds: loaded,
                defaultBinds: defaults,
                readiness: state,
                mediaCapabilities
            });
            controller.resolution = resolution;

            if (state.shell === "stopped") {
                controller.stop();
                return resolution;
            }

            const next = signature(resolution);
            const ok = hotkeys.setPolicyBinds(resolution.binds, resolution.release) === true;
            if (!ok) {
                if (controller.status !== "refused")
                    report("CAELESTIA_SURFACE_POLICY_REFUSED binds=" + resolution.binds.length
                        + " release=" + resolution.release.length);
                hotkeys.clearPolicyBinds();
                controller.status = "refused";
                controller.applied = false;
                controller.lastSignature = "";
                return resolution;
            }
            controller.applied = resolution.binds.length > 0 || resolution.release.length > 0;
            controller.status = state.shell === "running" ? "active" : "waiting";
            if (next !== controller.lastSignature)
                report("CAELESTIA_SURFACE_POLICY status=" + controller.status
                    + " binds=" + resolution.binds.length + " release=" + resolution.release.length);
            controller.lastSignature = next;
            return resolution;
        },

        // Teardown, shutdown and switch-back: drop the whole overlay.
        stop() {
            const hadState = controller.applied || controller.lastSignature !== "" || controller.status === "refused";
            if (supported(hotkeys) && hadState) {
                hotkeys.clearPolicyBinds();
                report("CAELESTIA_SURFACE_POLICY status=stopped");
            }
            controller.applied = false;
            controller.lastSignature = "";
            if (controller.status !== "unsupported")
                controller.status = "stopped";
        }
    };
    return controller;
}
