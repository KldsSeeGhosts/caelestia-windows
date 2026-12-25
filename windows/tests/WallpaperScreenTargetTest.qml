import QtQuick
import Quickshell
import Quickshell.Windows as Native
import qs.services

QtObject {
    id: root
    property int assertions: 0
    function check(value, description): void {
        assertions++;
        if (!value)
            throw new Error(description);
    }
    Component.onCompleted: Qt.callLater(run)
    function run(): void {
        try {
            const primary = {name: "primary"};
            const secondary = {name: "secondary"};
            Quickshell.screens = [primary, secondary];
            // This fixture exercises targeting, so opt in as a user would and
            // follow Windows as an existing profile does. The fresh default is
            // covered by WallpaperDefaultsTest.
            WallpaperEngine.options = {enabled: true};
            WallpaperEngine.snapshotReady = true;
            WallpaperEngine.running = false;
            Wallpapers.sourceFresh = false;
            Wallpapers.sourceInitialized = true;
            Native.FsUtils.existingFiles = [Wallpapers.fallback, "C:/walls/primary.jpg",
                "C:/walls/secondary.jpg", "C:/walls/picked.jpg", "C:/walls/preview.jpg"];
            // The same fixture can demonstrate the old global-setter defect.
            if (typeof Wallpapers.currentForScreen === "function")
                Wallpapers.screenFiles = {"primary-id": "C:/walls/primary.jpg", "secondary-id": "C:/walls/secondary.jpg"};
            check(Wallpapers.setWallpaper("C:/walls/picked.jpg", secondary), "secondary selection rejected");
            check(Native.Wallpaper.calls.length === 0, "explicit target used global native setter");
            check(Native.Wallpaper.screenCalls.length === 1, "secondary setter not called once");
            check(Native.Wallpaper.screenCalls[0].screen === "secondary", "selection targeted primary");
            check(Wallpapers.currentForScreen(primary) === "C:/walls/primary.jpg", "primary image changed");
            check(Wallpapers.currentForScreen(secondary) === "C:/walls/picked.jpg", "secondary surface did not update");

            Wallpapers.preview("C:/walls/preview.jpg", secondary);
            check(Wallpapers.currentForScreen(primary) === "C:/walls/primary.jpg", "preview leaked to primary");
            check(Wallpapers.currentForScreen(secondary) === "C:/walls/preview.jpg", "secondary preview missing");
            Wallpapers.stopPreview();
            check(Wallpapers.currentForScreen(secondary) === "C:/walls/picked.jpg", "preview changed committed choice");

            const oldPicker = {};
            const nextPicker = {};
            const newDisplay = {name: "not-yet-mapped"};
            Wallpapers.previewEntry({path: "C:/walls/preview.jpg"}, secondary, oldPicker);
            Wallpapers.previewEntry({path: "C:/walls/preview.jpg"}, newDisplay, nextPicker);
            Wallpapers.stopPreview(oldPicker);
            check(Wallpapers.currentForScreen(newDisplay) === "C:/walls/preview.jpg", "old picker cleared a newer preview");
            check(Wallpapers.currentForScreen(primary) === "C:/walls/primary.jpg"
                && Wallpapers.currentForScreen(secondary) === "C:/walls/picked.jpg", "unmapped target leaked its preview");
            Wallpapers.stopPreview(nextPicker);
            check(!Wallpapers.showPreview, "active picker could not stop its own preview");

            const captured = Wallpapers.captureScreen(secondary);
            Native.Wallpaper.screenIds = {primary: "primary-id"};
            check(!Wallpapers.setWallpaper("C:/walls/picked.jpg", captured), "removed display accepted");
            check(!Wallpapers.setWallpaper("C:/walls/picked.jpg", null), "missing explicit display used primary");
            Native.Wallpaper.screenIds = {primary: "primary-id", secondary: "replacement-id"};
            check(!Wallpapers.setWallpaper("C:/walls/picked.jpg", captured), "reused screen name retargeted pending pick");
            check(Native.Wallpaper.screenCalls.length === 1, "invalid target changed a wallpaper");
            Native.Wallpaper.screenIds = {primary: "primary-id", secondary: "secondary-id"};

            check(Wallpapers.defaultPickerTarget(secondary)?.targetId === "secondary-id",
                "the launcher did not keep individual display choices");
            // Nexus passes undefined for its explicit "All displays" item,
            // even when the launcher default is a specific display.
            const nexusTarget = undefined;
            check(Wallpapers.setWallpaper("C:/walls/primary.jpg", nexusTarget), "All displays was rejected");
            check(Native.Wallpaper.calls.length === 1 && Native.Wallpaper.screenCalls.length === 1,
                "All displays went through the single-display setter");
            for (const screen of [primary, secondary]) {
                check(Wallpapers.currentForScreen(screen) === "C:/walls/primary.jpg",
                    "All displays did not update the " + screen.name + " shell image");
                check(Native.Wallpaper.screenPaths[screen.name] === "C:/walls/primary.jpg",
                    "All displays did not reach " + screen.name + " in Windows");
                check(Wallpapers.windowsStatus(screen) === "applied",
                    "All displays did not confirm " + screen.name);
            }
            check(Wallpapers.defaultPickerTarget(secondary) === undefined,
                "the launcher default did not return to sharing after All displays");
            check(Wallpapers.setWallpaper("C:/walls/picked.jpg", captured),
                "a display pick after All displays was rejected");
            check(Native.Wallpaper.screenPaths.primary === "C:/walls/primary.jpg"
                && Native.Wallpaper.screenPaths.secondary === "C:/walls/picked.jpg",
                "a display pick after All displays changed the other display");

            WallpaperEngine.running = true;
            check(Wallpapers.currentForScreen(primary) === "C:/walls/primary.jpg", "engine changed primary underlay");
            check(Wallpapers.currentForScreen(secondary) === "C:/walls/picked.jpg", "engine changed secondary underlay");

            // The engine's window covers the underlay, so its previews go to
            // a window above it, on the previewed display only.
            WallpaperEngine.displays = {"secondary-id": {path: "C:/we/playing/project.json"}};
            check(Wallpapers.enginePreviewForScreen(secondary) === "", "a preview showed over the engine unasked");
            const enginePicker = {};
            Wallpapers.previewEntry({path: "C:/walls/preview.jpg"}, secondary, enginePicker);
            check(Wallpapers.enginePreviewForScreen(secondary) === "C:/walls/preview.jpg", "local preview stayed under the engine");
            check(Wallpapers.enginePreviewForScreen(primary) === "", "engine-era preview leaked to primary");
            check(Wallpapers.currentForScreen(secondary) === "C:/walls/picked.jpg", "engine-era preview changed the underlay");
            Wallpapers.previewEntry({path: "C:/we/other/project.json", engine: true, preview: "C:/we/other/small.gif",
                still: "C:/we/other/full.png"}, secondary, enginePicker);
            check(Wallpapers.enginePreviewForScreen(secondary) === "C:/we/other/full.png", "project preview ignored its full-size still");
            check(Wallpapers.previewPath === "C:/we/other/small.gif", "project preview changed the palette source");
            Wallpapers.previewEntry({path: "C:/we/other/project.json", engine: true, preview: "C:/we/other/small2.gif"},
                secondary, enginePicker);
            check(Wallpapers.enginePreviewForScreen(secondary) === "C:/we/other/small2.gif", "project without a still had no preview");
            Wallpapers.previewEntry({path: "C:/we/playing/project.json", engine: true, preview: "C:/we/playing/small.gif"},
                secondary, enginePicker);
            check(Wallpapers.enginePreviewForScreen(secondary) === "", "a still covered the project already playing");
            Wallpapers.stopPreview(enginePicker);
            check(Wallpapers.enginePreviewForScreen(secondary) === "", "closing the picker left its preview over the engine");
            WallpaperEngine.desktopHandedBack = true;
            check(Wallpapers.currentForScreen(secondary) === "C:/walls/picked.jpg", "handback lost per-screen choice");
            WallpaperEngine.detected = true;
            WallpaperEngine.items = [{path: "C:/we/project.json"}];
            check(Wallpapers.setWallpaper("C:/we/project.json", secondary), "engine target rejected");
            check(WallpaperEngine.actionScreenTarget === "secondary-id", "engine lost the owning screen");
            WallpaperEngine.options = {monitor: "Monitor9"};
            check(WallpaperEngine.actionScreenTarget === "secondary-id", "config update retargeted in-flight action");
            check(!Wallpapers.setWallpaper("C:/we/project.json", null), "engine missing target used primary");
            console.log("CAELESTIA_WALLPAPER_SCREEN_TARGET_PASS " + assertions);
            Qt.quit();
        } catch (error) {
            console.log("CAELESTIA_WALLPAPER_SCREEN_TARGET_FAIL " + error);
            Qt.exit(1);
        }
    }
}
