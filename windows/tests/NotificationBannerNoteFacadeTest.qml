pragma ComponentBehavior: Bound
import QtQuick
import StagedFixture
import qs.services as Services

// Drives the real staged Notifs facade through synthetic banner-helper
// transitions. Process, FileView and NotificationServer are recording fakes:
// no helper, PowerShell, registry write, consent prompt or toast is reachable.
QtObject {
    id: test
    property int assertions: 0
    property int phase: 0
    property var cases: []
    readonly property string configPath: Driver.profile + "/config/windows.json"

    function check(id, condition, detail): void {
        if (!condition)
            throw new Error(id + (detail === undefined ? "" : ": " + JSON.stringify(detail)));
        assertions++;
    }

    function state(): var {
        const n = Services.Notifs;
        return {
            failed: n.bannerFailed, recovered: n.bannerRecoveryComplete,
            failures: n.bannerConsecutiveFailures, wanted: n.bannerWanted,
            allowed: n.service.bannerSuppressionAllowed, note: n.bannerReplacementFailed
        };
    }

    function loadConfig(options): void {
        Driver.files[configPath] = JSON.stringify({windows: {notifications: options}});
        Services.Notifs._bannerConfig.loaded();
    }

    function finishRecovery(code): void {
        const recovery = Services.Notifs._bannerRecovery;
        check("recovery.requested", recovery.running, state());
        recovery.running = false;
        recovery.exited(code);
    }

    // One helper lifetime that dies unexpectedly: started, then exit 1.
    function failWorker(): void {
        const worker = Services.Notifs._bannerProcess;
        check("worker.requested", worker.running, state());
        worker.started();
        worker.running = false;
        worker.exited(1);
    }

    readonly property Timer steps: Timer {
        interval: 10
        repeat: true
        running: true
        onTriggered: {
            try {
                // The singleton is constructed only after phase 0 seeds the
                // synthetic environment, so its startup recovery sees the helper.
                const n = test.phase === 0 ? null : Services.Notifs;
                switch (test.phase++) {
                case 0:
                    Driver.profile = decodeURIComponent(Qt.resolvedUrl("profile").toString().replace(/^file:\/\/\//, ""));
                    Driver.environment = {
                        CAELESTIA_WINDOWS_NOTIFICATIONS: "1",
                        CAELESTIA_WINDOWS_NOTIFICATION_MIRROR: "1",
                        CAELESTIA_BANNER_HELPER: "C:/synthetic/banner-helper.ps1",
                        CAELESTIA_POWERSHELL: "C:/synthetic/pwsh.exe",
                        CAELESTIA_CONFIG_DIR: Driver.profile + "/config"
                    };
                    test.check("startup.facade", Services.Notifs.enabled && Services.Notifs.mirrorOptIn);
                    break;
                case 1:
                    if (!n.backend?.ready) { test.phase--; break; }
                    // Startup: config not read yet, recovery pending.
                    test.check("startup.hidden", !n.bannerReplacementFailed, test.state());
                    test.loadConfig({replaceSystemBanners: true});
                    test.check("startup.recovery-pending-hidden", !n.bannerReplacementFailed && !n.bannerRecoveryComplete);
                    test.finishRecovery(0);
                    test.check("normal.replacing", n.service.bannerSuppressionAllowed && n.bannerWanted
                        && !n.bannerFailed, test.state());
                    test.check("normal.hidden", !n.bannerReplacementFailed);
                    test.loadConfig({replaceSystemBanners: true, keepSystemBanners: ["Synthetic.App"]});
                    test.check("kept-apps.hidden", !n.bannerReplacementFailed && n.bannerWanted, test.state());
                    test.cases.push("normal-startup-kept-apps");
                    break;
                case 2:
                    // First failure: recovery pending, then recovery itself fails.
                    test.failWorker();
                    test.check("transient.failed-awaiting-recovery", n.bannerFailed && !n.bannerRecoveryComplete);
                    test.check("transient.hidden", !n.bannerReplacementFailed, test.state());
                    test.finishRecovery(1);
                    test.check("recovery-failed.hidden", n.bannerFailed && !n.bannerReplacementFailed, test.state());
                    // A later successful recovery below the limit retries the helper.
                    n.recoverBanners();
                    test.finishRecovery(0);
                    test.check("retry.below-limit-hidden", !n.bannerFailed && n.bannerWanted
                        && !n.bannerReplacementFailed, test.state());
                    test.cases.push("transient-and-recovery-failure");
                    break;
                case 3:
                    test.failWorker();
                    test.finishRecovery(0);
                    test.check("second-failure.hidden", !n.bannerReplacementFailed && n.bannerConsecutiveFailures === 2, test.state());
                    test.failWorker();
                    test.check("limit.recovery-pending-hidden", !n.bannerReplacementFailed, test.state());
                    test.finishRecovery(0);
                    test.check("limit.stopped", n.bannerFailed && n.bannerRecoveryComplete && !n.bannerWanted
                        && n.bannerConsecutiveFailures === 3, test.state());
                    test.check("limit.visible", n.bannerReplacementFailed, test.state());
                    test.check("limit.no-restart", !n._bannerProcess.running);
                    test.cases.push("failure-limit-visible");
                    break;
                case 4:
                    test.loadConfig({replaceSystemBanners: false});
                    test.check("opt-out.hidden", !n.bannerReplacementFailed, test.state());
                    test.loadConfig({replaceSystemBanners: true, keepSystemBanners: ["Synthetic.App"]});
                    test.check("opt-in.visible-again", n.bannerReplacementFailed, test.state());
                    Driver.access = 3;
                    test.check("no-permission.hidden", !n.bannerReplacementFailed && n.mirrorAccessState === "Denied", test.state());
                    Driver.access = 2;
                    test.check("permission-restored.visible", n.bannerReplacementFailed, test.state());
                    const env = Object.assign({}, Driver.environment);
                    delete env.CAELESTIA_WINDOWS_NOTIFICATION_MIRROR;
                    Driver.environment = env;
                    test.check("mirror-inactive.hidden", !n.mirrorOptIn && !n.bannerReplacementFailed, test.state());
                    test.cases.push("opt-out-permission-mirror-clear");
                    break;
                case 5:
                    test.check("no-consent-prompt", Driver.accessRequests === 0);
                    test.check("no-file-writes", Driver.writes.length === 0, Driver.writes);
                    console.log("CAELESTIA_BANNER_NOTE_FACADE_PASS " + JSON.stringify({
                        assertions: test.assertions, cases: test.cases,
                        fakeProcessRequests: Driver.forbiddenCalls
                    }));
                    stop();
                    Qt.exit(0);
                }
            } catch (error) {
                console.error("CAELESTIA_BANNER_NOTE_FACADE_FAIL " + String(error));
                stop();
                Qt.exit(1);
            }
        }
    }
}
