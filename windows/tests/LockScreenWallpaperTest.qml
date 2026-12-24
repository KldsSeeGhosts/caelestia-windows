import QtQuick
import Quickshell.Windows as Native
import Caelestia.Config
import qs.services
import "FixtureAssertions.js" as Assert

QtObject {
    id: root
    property int assertions: 0
    property int step: 0
    property var calls: []
    property bool holdSetter: false
    property Connections setter: Connections {
        target: Wallpapers.lockSetter
        function onStarted(): void {
            const args = target.command;
            root.calls.push(args[args.length - 1]);
            if (root.holdSetter)
                return;
            target.running = false;
            target.exited(0);
        }
    }
    Component.onCompleted: {
        GlobalConfig.windows = {keep: true};
        WallpaperEngine.options = {enabled: false};
        Wallpapers.sourceInitialized = true;
        Native.FsUtils.existingFiles = ["C:/one.jpg", "C:/two.jpg", "C:/movie.mp4", "C:/we/full.png"];
        Wallpapers.fileCurrent = "C:/one.jpg";
        delay.start();
    }
    property Timer delay: Timer {
        interval: 1000
        repeat: true
        onTriggered: {
            try {
                switch (root.step++) {
                case 0:
                    Assert.check(root, !Wallpapers.syncLockScreen && !root.calls.length, "default off");
                    Wallpapers.setSyncLockScreen(true);
                    Assert.check(root, GlobalConfig.windows.keep, "preserve unrelated settings");
                    Wallpapers.fileCurrent = "C:/two.jpg";
                    Wallpapers.preview("C:/one.jpg");
                    break;
                case 1:
                    Assert.check(root, root.calls.length === 1 && root.calls[0] === "C:/two.jpg", "normal jpg unchanged");
                    Wallpapers.stopPreview();
                    Wallpapers.fileCurrent = "C:/movie.mp4";
                    Assert.check(root, Wallpapers.lockImage === Wallpapers.fallback, "video uses static fallback");
                    root.holdSetter = true;
                    WallpaperEngine.options = {enabled: true};
                    WallpaperEngine.running = true;
                    WallpaperEngine.monitors = {Monitor0: {
                        path: "C:/we/project.json", preview: "C:/we/preview.jpg", still: "C:/we/full.png"
                    }};
                    break;
                case 2:
                    Assert.check(root, root.calls.length === 2 && root.calls[1] === "C:/we/full.png", "image-type engine still");
                    Wallpapers.lockSetter.running = false;
                    Wallpapers.lockSetter.exited(0);
                    WallpaperEngine.monitors = {Monitor0: {path: "C:/we/scene/project.json", preview: "C:/we/scene/preview.jpg"}};
                    root.holdSetter = false;
                    break;
                case 3:
                    Assert.check(root, root.calls.length === 3 && root.calls[2] === Wallpapers.fallback, "small scene preview uses fallback");
                    root.holdSetter = true;
                    WallpaperEngine.monitors = {Monitor0: {
                        path: "C:/we/project.json", preview: "C:/we/preview.jpg", still: "C:/we/full.png"
                    }};
                    break;
                case 4:
                    Assert.check(root, root.calls.length === 4 && root.calls[3] === "C:/we/full.png", "engine still resync");
                    Assert.check(root, Wallpapers.lockSetter.running, "helper running when disabled");
                    WallpaperEngine.running = false;
                    Wallpapers.setSyncLockScreen(false);
                    Assert.check(root, !Wallpapers.lockSetter.running, "disable stops helper");
                    break;
                case 5:
                    Assert.check(root, root.calls.length === 4, "disable cancels pending sync");
                    console.log("CAELESTIA_LOCK_SCREEN_PASS " + root.assertions);
                    Qt.quit();
                }
            } catch (error) {
                console.error("CAELESTIA_LOCK_SCREEN_FAIL " + error);
                Qt.exit(1);
            }
        }
    }
}
