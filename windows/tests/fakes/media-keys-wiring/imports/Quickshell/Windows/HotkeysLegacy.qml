pragma Singleton

import QtQuick

// Legacy Hotkeys fake without setPolicyBinds/clearPolicyBinds.
QtObject {
    id: root
    signal bindsChanged()
    function loadedBinds() { return []; }
}
