import QtQml
import Quickshell.Windows

// Each QML engine has its own InputSettings. The backend coordinates live
// owners across reloads, so releasing this one does not stop its replacement.
QtObject {
    id: root

    // Older InputSettings implements the same setters with kernel X-Mouse.
    readonly property var inputSettings: InputSettings
    readonly property bool supported: root.inputSettings.managedFocusFollowsMouseSupported === true
    property bool ownsFocus: false
    readonly property bool applied: root.ownsFocus && root.inputSettings.focusFollowsMouse

    function apply(delayMs: int, raise: bool): bool {
        if (!root.supported)
            return false;
        const settings = root.inputSettings;
        settings.focusFollowsMouseDelayMs = delayMs;
        settings.raiseOnFocus = raise;
        settings.focusFollowsMouse = true;
        root.ownsFocus = settings.focusFollowsMouse;
        return root.ownsFocus;
    }

    function release(): void {
        if (!root.ownsFocus)
            return;
        root.ownsFocus = false;
        root.inputSettings.focusFollowsMouse = false;
    }

    Component.onDestruction: root.release()
}
