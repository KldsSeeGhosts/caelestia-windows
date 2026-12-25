import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Windows as Native
import qs.services
import "FixtureAssertions.js" as FixtureAssertions

// A killed scan starts again from zero. A scan slower than the watchdog must
// therefore get a longer limit on each retry instead of being killed forever.
QtObject {
    id: root

    readonly property string configPath: Quickshell.env("CAELESTIA_CONFIG_DIR") + "/windows.json"
    readonly property string snapshot: JSON.stringify({ok: true, running: true, detected: true,
        monitors: {}, displays: {}, items: []})
    property int assertions: 0
    property var scan
    property var restartTimer
    property var watchdog
    property bool seeded: {
        Quickshell.environment = {CAELESTIA_COMBINED_LIVE: "1",
            CAELESTIA_WE_PYTHON: "C:/fake/python.exe"};
        Files.contents[configPath] = JSON.stringify({windows: {wallpaperEngine: {enabled: false}}});
        return true;
    }

    function check(value, message): void {
        FixtureAssertions.check(root, value, message);
    }
    function later(step): void {
        Qt.callLater(() => {
            try { step(); }
            catch (error) {
                console.error("CAELESTIA_WALLPAPER_ENGINE_SLOW_SCAN_FAIL " + error);
                Qt.exit(1);
            }
        });
    }
    function childNamed(parent, name) {
        for (const child of (parent.data ?? parent.children ?? [])) {
            if (child.objectName === name)
                return child;
            const found = childNamed(child, name);
            if (found)
                return found;
        }
        return null;
    }
    function timeOut(): void {
        watchdog.triggered();
        check(!scan.running, "the watchdog did not kill the scan");
        scan.exited(1);
        restartTimer.stop();
    }
    function startFullScan(limit): void {
        WallpaperEngine.startScan(false);
        check(scan.running && WallpaperEngine.scanInFlight, "the full scan did not start");
        check(watchdog.running && watchdog.interval === limit,
            "the scan limit is " + watchdog.interval + " ms instead of " + limit);
    }

    Component.onCompleted: later(run)
    function run(): void {
        scan = childNamed(WallpaperEngine, "wallpaperEngineScan");
        restartTimer = childNamed(WallpaperEngine, "wallpaperEngineScanRestart");
        watchdog = childNamed(WallpaperEngine, "wallpaperEngineScanWatchdog");
        check(scan && scan.running && restartTimer && watchdog, "startup discovery worker did not start");
        check(watchdog.interval === 10000, "the first scan limit is not ten seconds");
        // A running engine keeps the worker wanted while integration is off.
        WallpaperEngine.running = true;

        timeOut();
        check(WallpaperEngine.snapshotReady, "the first timeout still holds the desktop");
        for (const limit of [20000, 40000, 80000, 160000, 160000]) {
            startFullScan(limit);
            timeOut();
        }

        // A slow success keeps the limit, so the next catalogue refresh does
        // not start the kill and retry cycle again.
        startFullScan(160000);
        WallpaperEngine.scanStartedAt = Date.now() - 30000;
        scan.stdout.read(snapshot);
        check(WallpaperEngine.haveSnapshot && !watchdog.running, "the slow scan was not accepted");
        check(watchdog.interval === 160000, "a slow scan lost its longer limit");

        // A quick status scan says nothing about the catalogue.
        WallpaperEngine.startScan(true);
        scan.stdout.read(snapshot);
        check(watchdog.interval === 160000, "a status scan reset the full scan limit");

        // Neither does a full scan that failed early on a partly written config.
        startFullScan(160000);
        scan.stdout.read(JSON.stringify({ok: true, running: true, discoveryError: "partial config"}));
        check(watchdog.interval === 160000, "a failed scan reset the full scan limit");

        startFullScan(160000);
        scan.stdout.read(snapshot);
        check(watchdog.interval === 10000, "a quick full scan did not restore the normal limit");

        console.log("CAELESTIA_WALLPAPER_ENGINE_SLOW_SCAN_PASS " + assertions);
        Qt.quit();
    }
}
