pragma Singleton

import QtQuick

QtObject {
    readonly property bool busy: false
    readonly property bool enginePickerActive: false
    readonly property bool localSourceShown: true

    signal folderFinished(bool ok)

    function reloadWallpapers(): void {}
}
