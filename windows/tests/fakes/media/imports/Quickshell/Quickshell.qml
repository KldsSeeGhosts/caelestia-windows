pragma Singleton

import QtQuick

// Records the key the production code requests from Quickshell's icon
// provider, without loading an image provider offscreen. Like the real QString
// parameters, an undefined icon arrives as the text "undefined".
QtObject {
    function iconPath(icon, fallback) {
        const path = "image://icon/" + String(icon);
        return fallback === undefined ? path : path + "?fallback=" + fallback;
    }
}
