pragma Singleton

import QtQuick
import "../TestConfig.js" as Config

QtObject {
    id: root

    signal bindsChanged()

    property var _loaded: buildLoaded(Config.SHIPPED_BINDS)
    property var policyBinds: []
    property var policyRelease: []
    property bool policyActive: false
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

    function loadedBinds() {
        return JSON.parse(JSON.stringify(root._loaded));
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
        root.bindsChanged();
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
        root.bindsChanged();
    }

    function simulateReload(nextLoaded) {
        root._loaded = JSON.parse(JSON.stringify(nextLoaded));
        root.policyBinds = [];
        root.policyRelease = [];
        root.policyActive = false;
        root.bindsChanged();
    }
}
