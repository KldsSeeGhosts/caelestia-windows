pragma Singleton

import QtQuick
import qs.utils

QtObject {
    id: root

    property var list: []
    readonly property var files: list.filter(entry => !entry.engine)
    property var onlineNames: []
    property var preferredTarget: undefined
    property var writes: []
    property bool acceptWrites: true
    property var preview: null
    readonly property bool showPreview: preview !== null
    readonly property int previewRevision: 0
    property var screenFiles: ({})
    property string paletteImage: ""
    readonly property bool externalWallpaperActive: false

    signal pickerRequested(var screen, string search, var afterActivation)

    function openPicker(screen, search, afterActivation): void {
        root.pickerRequested(screen, String(search ?? ""), afterActivation);
    }

    function captureScreen(screen): var {
        if (!root.onlineNames.includes(screen?.name))
            return null;
        const targetId = "test:" + screen.name;
        return screen.targetId === undefined || screen.targetId === targetId ? {name: screen.name, targetId} : null;
    }

    function defaultPickerTarget(screen): var {
        return root.preferredTarget;
    }

    function visibleOwnSource(): string {
        return root.paletteImage;
    }

    function usableFile(path): bool {
        return root.list.some(entry => entry.onDisk !== false && !entry.engine && Paths.samePath(entry.path, path));
    }

    function requestPreview(entry, screen, owner): void {
        if (!screen || entry.onDisk === false || !(entry.engine ? entry.preview : entry.path)) {
            root.stopPreview(owner);
            return;
        }
        root.preview = {path: entry.path, screen: screen.name, owner};
    }

    function stopPreview(owner): void {
        if (owner === undefined || root.preview?.owner === owner)
            root.preview = null;
    }

    function setWallpaper(path, target): bool {
        const accepted = root.acceptWrites && (target === undefined || root.captureScreen(target) !== null);
        root.writes = [...root.writes, {path, target, accepted}];
        if (!accepted)
            return false;
        if (target)
            root.screenFiles = Object.assign({}, root.screenFiles, {[target.targetId]: path});
        else {
            root.screenFiles = {};
            root.paletteImage = path;
        }
        root.stopPreview();
        return true;
    }
}
