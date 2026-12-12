pragma Singleton

import QtQuick
import "../TestConfig.js" as Config

// Realistic fake for the new native contract:
// - supportsTilingShortcutPreset === true (Config.TILING_SUPPORTED)
// - setPolicyBinds(binds, release) accepts the existing surface globals plus
//   only the ten exact preset tiling pairs, each exactly
//   {keys, action: "dispatch", dispatch, surface: "tiling", description?};
//   anything else is refused (returns false, nothing applied)
// - loadedBinds() excludes the overlay; binds includes it. Both describe
//   rows the way describeBinds(true) does at the pinned backend: every row
//   carries submap and mechanism, policy rows carry policy:true, and rows
//   the backend lists but cannot route stay present with mechanism "none"
//   (inactive submap, released default, or a chord an explicit loaded bind
//   claims) or "unavailable" (routed chord, hook down). A missing hook
//   never makes loadedBinds throw; only loadedThrows does.
// - Config.REFUSE_TILING refuses any call carrying tiling binds
// - simulateReload drops the overlay, like a keybinds.json reload
QtObject {
    id: root

    // No explicit bindsChanged signal: the binds property below generates it,
    // and simulateReload emits it by reassigning binds.

    readonly property var presetPairs: ({
        "Super+BracketLeft": "movefocus l",
        "Super+BracketRight": "movefocus r",
        "Super+Shift+BracketLeft": "movewindow l",
        "Super+Shift+BracketRight": "movewindow r",
        "Ctrl+Super+BracketLeft": "layoutmsg movewindowto l",
        "Ctrl+Super+BracketRight": "layoutmsg movewindowto r",
        "Super+Backslash": "layoutmsg promote",
        "Super+Apostrophe": "layoutmsg center",
        "Super+Alt+BracketRight": "layoutmsg colresize +conf",
        "Super+Alt+Backslash": "fullscreen 1"
    })

    property bool supportsTilingShortcutPreset: Config.TILING_SUPPORTED !== false
    property bool refuseTiling: Config.REFUSE_TILING === true
    property bool loadedThrows: Config.LOADED_THROWS === true
    property bool loadedMalformed: Config.LOADED_MALFORMED === true
    property bool loadedMixedMalformed: Config.LOADED_MIXED_MALFORMED === true
    property bool hookActive: Config.HOOK_ACTIVE !== false

    property var _loaded: JSON.parse(JSON.stringify(Config.LOADED_BINDS ?? []))
    property var policyBinds: []
    property var policyRelease: []
    property bool policyActive: false
    property var binds: []
    property var calls: []
    property int setCalls: 0
    property int clearCalls: 0

    function normalizeChord(keys) {
        if (typeof keys !== "string" || keys.trim() === "")
            return "";
        const aliases = {win: "Super", meta: "Super", logo: "Super", control: "Ctrl",
            menu: "Alt", esc: "Escape", del: "Delete", enter: "Return"};
        const mods = [];
        let key = "";
        for (const part of keys.split("+")) {
            const token = part.trim();
            if (!token)
                return "";
            const lower = token.toLowerCase();
            if (aliases[lower]) {
                if (mods.indexOf(aliases[lower]) < 0)
                    mods.push(aliases[lower]);
            } else if (lower === "ctrl" || lower === "alt" || lower === "shift" || lower === "super") {
                const mod = lower[0].toUpperCase() + lower.slice(1);
                if (mods.indexOf(mod) < 0)
                    mods.push(mod);
            } else {
                if (key)
                    return "";
                key = token.length === 1 ? token.toUpperCase() : token[0].toUpperCase() + token.slice(1);
            }
        }
        const ordered = ["Ctrl", "Alt", "Shift", "Super"].filter(mod => mods.indexOf(mod) >= 0);
        return key ? ordered.concat([key]).join("+") : ordered.join("+");
    }

    function isGlobalBind(bind) {
        return bind.submap === undefined || bind.submap === "" || bind.submap === "reset";
    }

    function released(bind, releases) {
        if (typeof bind.identity !== "string" || bind.identity === "")
            return false;
        const chord = root.normalizeChord(bind.keys);
        return releases.some(spec => root.normalizeChord(spec.keys) === chord
            && (spec.identity === "" || spec.identity === undefined || spec.identity === bind.identity));
    }

    function explicitLoadedClaims(policyBind) {
        const chord = root.normalizeChord(policyBind.keys);
        return root._loaded.some(bind => !(typeof bind.identity === "string" && bind.identity !== "")
            && root.isGlobalBind(bind) && root.normalizeChord(bind.keys) === chord);
    }

    function replacedByPolicy(bind) {
        if (!(typeof bind.identity === "string" && bind.identity !== ""))
            return false;
        const chord = root.normalizeChord(bind.keys);
        return root.policyBinds.some(policyBind => root.normalizeChord(policyBind.keys) === chord);
    }

    function describeBind(bind, isPolicy) {
        const copy = JSON.parse(JSON.stringify(bind));
        copy.submap = copy.submap === "reset" ? "" : (copy.submap ?? "");
        if (isPolicy)
            copy.policy = true;
        else
            delete copy.policy;
        let routed = root.isGlobalBind(copy) && copy.action !== "native";
        if (routed && isPolicy)
            routed = !root.explicitLoadedClaims(copy);
        if (routed && !isPolicy)
            routed = !root.released(copy, root.policyRelease) && !root.replacedByPolicy(copy);
        copy.mechanism = !routed ? "none" : (root.hookActive ? "hook" : "unavailable");
        return copy;
    }

    function recomputeBinds() {
        root.binds = root._loaded.map(bind => root.describeBind(bind, false))
            .concat(root.policyBinds.map(bind => root.describeBind(bind, true)));
    }

    function loadedBinds() {
        if (root.loadedThrows)
            throw new Error("keyboard hook unavailable");
        if (root.loadedMalformed)
            return {not: "a bind list"};
        if (root.loadedMixedMalformed) {
            // Valid described binds with one null entry mixed in: the list
            // length is well formed, so only per-entry validation rejects it.
            const described = root._loaded.map(bind => root.describeBind(bind, false));
            return [described[0] ?? null, null].concat(described.slice(1));
        }
        return root._loaded.map(bind => root.describeBind(bind, false));
    }

    function validTilingBind(bind) {
        if (bind.action !== "dispatch" || bind.surface !== "tiling")
            return false;
        for (const key of Object.keys(bind)) {
            if (["keys", "action", "dispatch", "surface", "description"].indexOf(key) < 0)
                return false;
        }
        return root.presetPairs[bind.keys] === bind.dispatch;
    }

    function setPolicyBinds(binds, release) {
        root.setCalls++;
        const nextBinds = JSON.parse(JSON.stringify(binds ?? []));
        const nextRelease = JSON.parse(JSON.stringify(release ?? []));
        root.calls = root.calls.concat([{op: "set", binds: nextBinds, release: nextRelease}]);
        const tiling = nextBinds.filter(bind => bind.surface === "tiling");
        if (root.refuseTiling && tiling.length > 0)
            return false;
        if (!root.supportsTilingShortcutPreset && tiling.length > 0)
            return false;
        if (!tiling.every(bind => root.validTilingBind(bind)))
            return false;
        const same = root.policyActive
            && JSON.stringify(root.policyBinds) === JSON.stringify(nextBinds)
            && JSON.stringify(root.policyRelease) === JSON.stringify(nextRelease);
        if (same)
            return true;
        // The backend stores every accepted policy row; a row whose chord an
        // explicit loaded bind claims stays listed with mechanism "none".
        root.policyBinds = nextBinds;
        root.policyRelease = nextRelease;
        root.policyActive = true;
        root.recomputeBinds();
        return true;
    }

    function clearPolicyBinds() {
        root.clearCalls++;
        root.calls = root.calls.concat([{op: "clear"}]);
        if (!root.policyActive)
            return;
        root.policyBinds = [];
        root.policyRelease = [];
        root.policyActive = false;
        root.recomputeBinds();
    }

    function simulateReload(nextLoaded) {
        root._loaded = JSON.parse(JSON.stringify(nextLoaded ?? []));
        root.policyBinds = [];
        root.policyRelease = [];
        root.policyActive = false;
        root.recomputeBinds();
        root.bindsChanged();
    }

    onHookActiveChanged: root.recomputeBinds()

    Component.onCompleted: root.recomputeBinds()
}
