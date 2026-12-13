.pragma library
.import "SurfacePolicy.js" as Policy
.import "TilingShortcutPreset.js" as Preset

// Runtime half of the native surface policy (issue #199) and of the opt-in
// tiling shortcut preset.
//
// WindowsSurfaces.qml owns one controller per QML generation. Each update reads
// the configured policy, the backend's loaded binds and Caelestia surface
// readiness, resolves them with SurfacePolicy.js and hands the result to
// Hotkeys.setPolicyBinds. That single overlay also carries the tiling preset
// binds (surface "tiling") when the saved activation opt-in is on, the backend
// reports Hotkeys.supportsTilingShortcutPreset === true, and effective
// interactive Scrolling tiling is running in a ready shell. This controller
// is the only writer of the overlay: the preset preview facade never calls
// setPolicyBinds, and no dispatcher is ever called directly from settings.
// The overlay lives only in the backend's memory: keybinds.json, the registry
// and Explorer state are never written, and stop() calls
// Hotkeys.clearPolicyBinds() so Windows gets every native shortcut back at
// once.
//
// If the backend refuses the combined overlay, the controller retries once
// with the valid surface-only policy and remembers that combined signature,
// so a steady state cannot loop between the two. The remembered refusal
// clears as soon as the resolved signature changes.
//
// When loadedBinds() throws or returns a malformed list, the controller
// applies nothing blindly and releases any overlay it owns, so a disable,
// a layout exit, a stop or a failed read can never leave stale surface or
// tiling routes live in the backend. The release is tracked per controller:
// only a controller with a live owned overlay clears, and only once.
//
// A backend without setPolicyBinds (older pins) leaves routing untouched; the
// controller reports "unsupported" and Settings says Windows handles all
// surfaces. A backend with surface support but without
// supportsTilingShortcutPreset keeps the surfaces and simply never applies
// tiling binds.

function supported(hotkeys) {
    return !!hotkeys && typeof hotkeys.setPolicyBinds === "function"
        && typeof hotkeys.clearPolicyBinds === "function"
        && typeof hotkeys.loadedBinds === "function";
}

function tilingSupported(hotkeys) {
    return supported(hotkeys) && hotkeys.supportsTilingShortcutPreset === true;
}

// Read the backend table as plain copies (QVariantList and QVariantMap
// values from QML fail Array.isArray and carry wrapper prototypes). Returns
// null when the read fails or the list is malformed: a throw, a non-list
// value, or a non-object entry. An unreadable table is never treated as an
// empty one, so the controller cannot apply a blind policy over binds it
// could not see.
function tryLoadedBinds(hotkeys) {
    let raw;
    try {
        raw = hotkeys.loadedBinds();
    } catch (error) {
        return null;
    }
    if (!raw || typeof raw === "string" || typeof raw.length !== "number"
        || !isFinite(raw.length) || raw.length < 0 || Math.floor(raw.length) !== raw.length)
        return null;
    const binds = [];
    try {
        for (let i = 0; i < raw.length; ++i) {
            const bind = raw[i];
            if (!bind || typeof bind !== "object" || Array.isArray(bind))
                return null;
            const copy = JSON.parse(JSON.stringify(bind));
            if (!copy || typeof copy !== "object" || Array.isArray(copy))
                return null;
            binds.push(copy);
        }
    } catch (error) {
        return null;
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
    const fileManager = typeof state.fileManagerReadiness === "string" ? state.fileManagerReadiness : "starting";
    return {shell: "running", launcher: panel, sidebar: panel, utilities: panel, session: panel, fileManager};
}

function signature(binds, release) {
    return JSON.stringify([binds, release]);
}

function lockPolicyBinds(loadedBinds, activation, state) {
    if (activation !== true || !state || state.shell !== "running")
        return [];
    const loaded = Array.isArray(loadedBinds) ? loadedBinds : [];
    if (loaded.some(bind => bind && bind.action === "global" && bind.name === "caelestia:lock"))
        return [];
    const chord = Policy.normalizeChord("Super+Shift+L");
    if (loaded.some(bind => bind && Policy.isGlobalSubmap(bind)
        && Policy.normalizeChord(bind.keys) === chord))
        return [];
    return [{
        keys: "Super+Shift+L",
        action: "global",
        name: "caelestia:lock",
        surface: "lock",
        register: true,
        description: "Lock the session"
    }];
}

function create(hotkeys, log) {
    const report = typeof log === "function" ? log : () => {};
    const controller = {
        status: "idle",
        applied: false,
        // True only while an overlay this controller successfully applied is
        // live in the backend. Release paths clear the overlay only then,
        // so a controller never clears another owner's overlay and a steady
        // released state makes no repeated clear calls.
        owned: false,
        resolution: null,
        lastSignature: "",
        tilingRefused: false,
        refusedSignature: "",

        // Returns the resolution Settings shows. Never throws on backend
        // errors: a refused combined overlay falls back to the surface-only
        // policy, and a refused surface-only overlay is cleared so routing
        // falls back to the loaded keybinds and Windows.
        //
        // input adds tilingActivation (saved windows.tilingShortcuts.activate
        // opt-in) and tilingEffective (interactive Scrolling tiling actually
        // running). Tiling binds apply only while the shell is running.
        update(input) {
            const options = input && typeof input === "object" ? input : {};
            const state = readiness(options);
            const policy = plainPolicy(options.policy);
            const mediaCapabilities = plainCapabilities(options.mediaCapabilities);
            const tiling = {
                supported: tilingSupported(hotkeys),
                activation: options.tilingActivation === true,
                effective: options.tilingEffective === true,
                desired: 0,
                refused: false
            };
            if (!supported(hotkeys)) {
                controller.status = "unsupported";
                controller.applied = false;
                controller.owned = false;
                controller.tilingRefused = false;
                controller.refusedSignature = "";
                controller.resolution = Object.assign(Policy.resolve({
                    policy,
                    userBinds: [],
                    defaultBinds: [],
                    readiness: {shell: "stopped"},
                    mediaCapabilities
                }), {tiling});
                return controller.resolution;
            }

            const loaded = tryLoadedBinds(hotkeys);
            if (loaded === null) {
                // The backend cannot report its binds (a throw or a
                // malformed list): claim nothing instead of applying a
                // blind policy over the user's unknown table, and release
                // any overlay this controller applied earlier. Leaving it
                // live would keep stale surface and tiling routes routed
                // on a disable, layout exit or stop that arrives with the
                // failed read. The release happens once per owned overlay;
                // a steady unreadable state makes no further calls, and a
                // readable table restores the wanted policy on recovery.
                // The remembered tiling refusal survives, so recovery does
                // not blindly retry a combination already refused.
                const wasStatus = controller.status;
                const releasedOverlay = releaseOverlay();
                controller.status = "unavailable";
                controller.applied = false;
                controller.tilingRefused = false;
                controller.lastSignature = "";
                if (releasedOverlay || wasStatus !== "unavailable")
                    report("CAELESTIA_SURFACE_POLICY status=unavailable binds=0 release=0 tiling=0 tilingRefused=false");
                controller.resolution = Object.assign(Policy.resolve({
                    policy,
                    userBinds: [],
                    defaultBinds: [],
                    readiness: {shell: "stopped"},
                    mediaCapabilities
                }), {tiling});
                return controller.resolution;
            }
            const defaults = loaded.filter(bind => typeof bind.identity === "string" && bind.identity !== "");
            const surfaces = Policy.resolve({
                policy,
                userBinds: loaded,
                defaultBinds: defaults,
                readiness: state,
                mediaCapabilities
            });

            // Tiling preset binds join the same overlay call. The preset
            // resolver skips every chord a loaded bind already owns; the
            // chord guard below also skips any chord a surface bind claims,
            // so the two policies can never fight over one chord.
            const lockBinds = lockPolicyBinds(loaded, options.lockActivation === true, state);
            const baseBinds = surfaces.binds.concat(lockBinds);
            let tilingBinds = [];
            if (tiling.supported && tiling.activation && tiling.effective && state.shell === "running") {
                const resolved = Preset.resolvePreset({
                    binds: loaded,
                    available: true,
                    supported: true,
                    optIn: true,
                    effective: true
                });
                const claimed = new Set(baseBinds.map(bind => Policy.normalizeChord(bind.keys)));
                tilingBinds = resolved.overlayBinds
                    .filter(bind => !claimed.has(Policy.normalizeChord(bind.keys)));
            }
            tiling.desired = tilingBinds.length;
            const combinedBinds = baseBinds.concat(tilingBinds);
            const combined = signature(combinedBinds, surfaces.release);
            const baseOnly = signature(baseBinds, surfaces.release);
            if (controller.refusedSignature !== "" && combined !== controller.refusedSignature)
                controller.refusedSignature = "";
            const remembered = tilingBinds.length > 0 && controller.refusedSignature === combined;

            const finish = (binds, next) => {
                controller.owned = true;
                controller.applied = binds.length > 0 || surfaces.release.length > 0;
                controller.status = state.shell === "running" ? "active" : "waiting";
                if (next !== controller.lastSignature)
                    report("CAELESTIA_SURFACE_POLICY status=" + controller.status
                        + " binds=" + binds.length + " release=" + surfaces.release.length
                        + " tiling=" + tilingBinds.length + " tilingRefused=" + tiling.refused);
                controller.lastSignature = next;
                controller.resolution = Object.assign({}, surfaces, {
                    binds: binds.slice(),
                    tiling
                });
                return controller.resolution;
            };

            if (state.shell === "stopped") {
                controller.stop();
                controller.resolution = Object.assign({}, surfaces, {binds: [], tiling});
                return controller.resolution;
            }

            if (remembered) {
                // This exact combination was already refused. Re-apply only
                // the valid non-tiling policy without retrying the tiling
                // binds, so a steady state makes no refused calls.
                tiling.refused = true;
                controller.tilingRefused = true;
                const ok = hotkeys.setPolicyBinds(baseBinds, surfaces.release) === true;
                if (!ok) {
                    hotkeys.clearPolicyBinds();
                    controller.owned = false;
                    controller.status = "refused";
                    controller.applied = false;
                    controller.lastSignature = "";
                    controller.resolution = Object.assign({}, surfaces, {binds: combinedBinds, tiling});
                    return controller.resolution;
                }
                return finish(baseBinds, baseOnly);
            }

            const ok = hotkeys.setPolicyBinds(combinedBinds, surfaces.release) === true;
            if (!ok && tilingBinds.length > 0) {
                if (controller.status !== "refused" || !controller.tilingRefused)
                    report("CAELESTIA_TILING_POLICY_REFUSED binds=" + tilingBinds.length
                        + " release=" + surfaces.release.length);
                const fallback = hotkeys.setPolicyBinds(baseBinds, surfaces.release) === true;
                if (fallback) {
                    tiling.refused = true;
                    controller.tilingRefused = true;
                    controller.refusedSignature = combined;
                    // The stored resolution keeps the desired tiling binds
                    // out: what Settings shows as applied is the non-tiling policy.
                    return finish(baseBinds, baseOnly);
                }
            }
            if (!ok) {
                if (controller.status !== "refused")
                    report("CAELESTIA_SURFACE_POLICY_REFUSED binds=" + combinedBinds.length
                        + " release=" + surfaces.release.length);
                hotkeys.clearPolicyBinds();
                controller.owned = false;
                controller.tilingRefused = false;
                controller.refusedSignature = "";
                controller.status = "refused";
                controller.applied = false;
                controller.lastSignature = "";
                controller.resolution = Object.assign({}, surfaces, {binds: combinedBinds, tiling});
                return controller.resolution;
            }
            controller.tilingRefused = false;
            controller.refusedSignature = "";
            return finish(combinedBinds, combined);
        },

        // Teardown, shutdown and switch-back: drop the whole overlay.
        stop() {
            if (releaseOverlay())
                report("CAELESTIA_SURFACE_POLICY status=stopped");
            controller.applied = false;
            controller.lastSignature = "";
            controller.tilingRefused = false;
            controller.refusedSignature = "";
            if (controller.status !== "unsupported")
                controller.status = "stopped";
        }
    };

    // Clear the backend overlay only while this controller owns a live one.
    // Returns true when a clear call was made. A controller that never
    // applied (or already released) makes no call, so teardown, a stopped
    // shell and failed reads cannot clear another owner's overlay or clear
    // repeatedly in a steady state.
    function releaseOverlay() {
        if (!controller.owned || !supported(hotkeys))
            return false;
        hotkeys.clearPolicyBinds();
        controller.owned = false;
        return true;
    }
    return controller;
}
