pragma Singleton
import QtQuick
import Quickshell.Io
import qs.utils
QtObject {
    property bool available: true
    property string forcedMode: ""
    property var calls: []
    property int runs: 0
    property var pendingWallpaper: null
    property var previewCalls: []
    property var modeCalls: []
    property var displayCalls: []
    signal schemeChanged(var data)
    signal schemeListChanged()
    signal previewReady(int request, var data)
    signal displayReady(string targetId, string key, var data)
    function refresh(): void {}
    function setScheme(name, image): void {
        runs++;
        Files.contents = {
            [Paths.state + "/scheme.json"]: JSON.stringify({name}),
            [Paths.state + "/wallpaper/path.txt"]: image
        };
        schemeChanged({name, source: image});
    }
    function applyWallpaper(path, smart, mode): void {
        calls.push({path, smart, mode});
        setScheme("dynamic", path);
    }
    function wallpaperRequest(): var { return pendingWallpaper; }
    function setMode(mode, image): void { modeCalls.push({mode, image}); }
    function previewWallpaper(path, smart, request, mode): void {
        previewCalls = previewCalls.concat([{path, smart, request, mode}]);
    }
    function cancelPreview(): void {}
    function generateDisplay(targetId, key, path, smart, mode): void {
        displayCalls = displayCalls.concat([{targetId, key, path, smart, mode}]);
    }
    function cancelDisplay(targetId): void {}
}
