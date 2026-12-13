pragma Singleton
import QtQuick
QtObject {
    property string state: "C:/fixture/state"
    property string wallsdir: "C:/walls"
    function samePath(a, b): bool { return String(a ?? "").replace(/\\/g, "/").toLowerCase() === String(b ?? "").replace(/\\/g, "/").toLowerCase(); }
    function joinPath(a, b): string { return a + "/" + b; }
    function fileUrl(path): string { return "file:///" + String(path ?? "").replace(/\\/g, "/"); }
    function parentPath(path): string {
        const local = String(path ?? "").replace(/\\/g, "/");
        const slash = local.lastIndexOf("/");
        return slash > 0 ? local.slice(0, slash) : "";
    }
    function openFolderWithOpener(path, opener): bool { return opener(fileUrl(path)) === true; }
    function openFolder(path): bool { return Qt.openUrlExternally(fileUrl(path)); }
    function revealFileWithOpener(path, opener): bool {
        const folder = parentPath(path);
        return folder ? opener(fileUrl(folder)) === true : false;
    }
    function revealFileWithFallback(path, fallback): bool { return fallback(path) === true; }
    function revealFile(path): bool {
        const folder = parentPath(path);
        return folder ? Qt.openUrlExternally(fileUrl(folder)) : false;
    }
}
