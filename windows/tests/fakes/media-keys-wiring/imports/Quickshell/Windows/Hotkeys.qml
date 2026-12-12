pragma Singleton

import QtQuick
import "../TestConfig.js" as Config

// Fake mirroring describeBinds(true) row shape: loadedBinds() excludes the
// policy overlay, the binds property includes it, every row carries submap
// and mechanism, and policy rows carry policy:true. A missing hook keeps
// the rows listed with mechanism "unavailable" instead of failing the read.
// No explicit bindsChanged signal: the binds property generates it.
QtObject {
    id: root

    property var _loaded: buildLoaded(Config.SHIPPED_BINDS)
    property var policyBinds: []
    property var policyRelease: []
    property bool policyActive: false
    property var binds: []
    property bool hookActive: true
    property var calls: []
    property int setCalls: 0
    property int clearCalls: 0

    function backendIdentity(bind) {
        if (bind.action === "global") {
            const parts = String(bind.name ?? "").split(":");
            return "global:" + parts[0] + ":" + (parts[1] ?? "");
        }
        if (bind.action === "exec")
            return "exec:" + String(bind.command ?? "");
        return String(bind.action ?? "");
    }

    function buildLoaded(table) {
        const list = Array.isArray(table) ? table : [];
        const ids = list.map(backendIdentity);
        return list.map((bind, i) => {
            const copy = JSON.parse(JSON.stringify(bind));
            const id = ids[i];
            copy.identity = ids.filter(other => other === id).length > 1 ? (id + "@" + bind.keys) : id;
            return copy;
        });
    }

    function isGlobalBind(bind) {
        return bind.submap === undefined || bind.submap === "" || bind.submap === "reset";
    }

    function describeBind(bind, isPolicy) {
        const copy = JSON.parse(JSON.stringify(bind));
        copy.submap = copy.submap === "reset" ? "" : (copy.submap ?? "");
        if (isPolicy)
            copy.policy = true;
        else
            delete copy.policy;
        const chord = String(copy.keys ?? "");
        let routed = root.isGlobalBind(copy) && copy.action !== "native";
        if (routed && isPolicy) {
            routed = !root._loaded.some(other => !(typeof other.identity === "string" && other.identity !== "")
                && root.isGlobalBind(other) && String(other.keys ?? "") === chord);
        }
        if (routed && !isPolicy) {
            const released = root.policyRelease.some(spec => String(spec.keys ?? "") === chord
                && (spec.identity === "" || spec.identity === undefined || spec.identity === copy.identity));
            const replaced = typeof copy.identity === "string" && copy.identity !== ""
                && root.policyBinds.some(policyBind => String(policyBind.keys ?? "") === chord);
            routed = !released && !replaced;
        }
        copy.mechanism = !routed ? "none" : (root.hookActive ? "hook" : "unavailable");
        return copy;
    }

    function recomputeBinds() {
        root.binds = root._loaded.map(bind => root.describeBind(bind, false))
            .concat(root.policyBinds.map(bind => root.describeBind(bind, true)));
    }

    function loadedBinds() {
        return root._loaded.map(bind => root.describeBind(bind, false));
    }

    function setPolicyBinds(binds, release) {
        root.setCalls++;
        const nextBinds = JSON.parse(JSON.stringify(binds ?? []));
        const nextRelease = JSON.parse(JSON.stringify(release ?? []));
        root.calls = root.calls.concat([{op: "set", binds: nextBinds, release: nextRelease}]);
        const same = root.policyActive
            && JSON.stringify(root.policyBinds) === JSON.stringify(nextBinds)
            && JSON.stringify(root.policyRelease) === JSON.stringify(nextRelease);
        if (same)
            return true;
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
        root._loaded = JSON.parse(JSON.stringify(nextLoaded));
        root.policyBinds = [];
        root.policyRelease = [];
        root.policyActive = false;
        root.recomputeBinds();
    }

    onHookActiveChanged: root.recomputeBinds()

    Component.onCompleted: root.recomputeBinds()
}
