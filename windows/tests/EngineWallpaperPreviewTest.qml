import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.modules.background
import qs.services

// The production preview window on offscreen displays, with a recording
// desktop host. Stacking inside the real desktop host is the backend's job.
ShellRoot {
    id: root

    property int assertions: 0
    property int step: 0
    property int waited: 0
    readonly property string first: Quickshell.shellPath("assets/wallpaper.webp")
    readonly property string second: Quickshell.shellPath("assets/dino.png")
    readonly property var left: Quickshell.screens[0]
    readonly property var right: Quickshell.screens[1]
    property var keptWindow: null

    QtObject {
        id: host

        property bool active: true
        property bool underlayActive: true
        property bool embedRefused: false
    }

    EngineWallpaperPreview {
        id: subject

        desktopLayer: host
        screens: Quickshell.screens
    }

    function windowFor(screen): var {
        return subject.instances.find(loader => loader.modelData === screen)?.item ?? null;
    }
    function show(screen, path): void {
        Wallpapers.previews = path ? {[screen.name]: path} : {};
    }
    function check(value, description): void {
        assertions++;
        if (!value)
            throw new Error(description);
    }

    // Each step waits for its condition, then checks and starts the next one.
    readonly property var steps: [
        [() => subject.instances.length === Quickshell.screens.length, () => {
            check(!windowFor(left) && !windowFor(right), "a window exists with nothing to preview");
            show(right, first);
        }],
        [() => windowFor(right)?.visible, () => {
            const win = windowFor(right);
            check(!windowFor(left), "the preview reached another display");
            check(win.screen === right, "the preview opened on the wrong display");
            check(win.WlrLayershell.layer === WlrLayer.Bottom, "only a Bottom panel sits above the engine and below the icons");
            check(win.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None, "the preview can take the keyboard");
            check(win.exclusionMode === ExclusionMode.Ignore, "the preview reserves space");
            keptWindow = win;
            // A gap between two tiles must not close the window.
            show(right, "");
            show(right, second);
        }],
        [() => waited > 20, () => {
            check(windowFor(right) === keptWindow && keptWindow.visible, "moving between tiles closed the preview");
            show(right, "");
        }],
        [() => !windowFor(right), () => {
            show(right, first);
        }],
        [() => windowFor(right)?.visible, () => {
            host.embedRefused = true;
            check(!windowFor(right), "a refused embed left a window over the icons");
            host.embedRefused = false;
            host.underlayActive = false;
            check(!windowFor(right), "a preview window opened without the engine");
            console.log("CAELESTIA_ENGINE_PREVIEW_PASS " + assertions);
            Qt.quit();
        }]
    ]

    Timer {
        interval: 25
        repeat: true
        running: true
        onTriggered: {
            try {
                root.waited++;
                if (root.steps[root.step][0]()) {
                    root.steps[root.step][1]();
                    root.step++;
                    root.waited = 0;
                    if (root.step === root.steps.length)
                        stop();
                } else if (root.waited > 200) {
                    throw new Error("timed out at step " + root.step);
                }
            } catch (error) {
                stop();
                console.log("CAELESTIA_ENGINE_PREVIEW_FAIL " + error);
                Qt.exit(1);
            }
        }
    }
}