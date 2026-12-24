import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia.Config
import Caelestia.Windows
import qs.services
import qs.utils
// Offscreen integration fixture for the real FileManager singleton and a fake Arke.
ShellRoot {
    id: root
    property int assertions: 0
    property string logPath: (Quickshell.env("ARKE_FAKE_LOG") || "").replace(/\\/g, "/")
    property string fakeArkePath: ""
    property var fallbackCalls: []
    property var waitState: null
    Connections {
        target: FileManager
        function onActiveEntryChanged(): void {
            if (FileManager.activeEntry)
                console.log("ARKE_EXPECTED_RESULT " + new Date().toISOString() + " " + FileManager.activeEntry.resultFile);
        }
    }
    Timer {
        id: driver
        interval: 10
        repeat: true
        onTriggered: root.tick()
    }
    Timer {
        interval: 25000 + FileManager.brokerStartupMs
        repeat: false
        running: true
        onTriggered: root.fail("test timed out")
    }
    FileView {
        id: logView
        printErrors: false
        onLoaded: root.inspectLog(text())
        onLoadFailed: error => root.fail("fake Arke request journal did not load: " + error)
    }
    Component.onCompleted: Qt.callLater(() => {
        try {
            driver.start();
            root.waitFor(() => FileManager.detectionState !== "checking", root.runDisabledPhase, "initial Arke detection", 5000);
        } catch (error) {
            root.fail(error);
        }
    })
    function check(value, message): void {
        assertions++;
        if (!value) throw new Error(message);
    }
    function fail(error): void {
        driver.stop();
        console.error("CAELESTIA_FILE_MANAGER_FAIL " + error);
        Qt.exit(1);
    }
    function tick(): void {
        if (waitState === null)
            return;
        try {
            waitState.elapsed += driver.interval;
            const ready = waitState.condition === null ? waitState.elapsed >= waitState.timeout : waitState.condition();
            if (!ready) {
                if (waitState.condition !== null && waitState.elapsed >= waitState.timeout)
                    throw new Error("timed out waiting for " + waitState.label);
                return;
            }
            const next = waitState.next;
            waitState = null;
            next();
        } catch (error) {
            fail(error);
        }
    }
    function waitFor(condition, next, label, timeout): void {
        waitState = ({ condition: condition, next: next, label: label, timeout: timeout || 5000, elapsed: 0 });
    }
    function settle(next, label): void { waitFor(() => !FileManager.busy, next, label || "Arke request completion", FileManager.brokerStartupMs + FileManager.apiTimeoutMs + 3000); }
    function fallbackCount(kind): int { return fallbackCalls.filter(call => call.kind === kind).length; }
    function recordFallback(kind) {
        return function() {
            fallbackCalls.push({ kind: kind, path: "" });
            return true;
        };
    }
    function recordPathsFallback(kind) {
        return function(path) {
            fallbackCalls.push({ kind: kind, path: path });
            return true;
        };
    }
    function setFileManagerPreference(preferred, arkePath): void {
        const windows = JSON.parse(JSON.stringify(GlobalConfig.windows ?? {}));
        const current = windows.fileManager && typeof windows.fileManager === "object" && !Array.isArray(windows.fileManager) ? windows.fileManager : {};
        windows.fileManager = Object.assign({}, current, {
            preferred: preferred,
            arkePath: arkePath !== undefined ? arkePath : FileManager.configuredArkePath
        });
        GlobalConfig.windows = windows;
    }
    function runDisabledPhase(): void {
        check(FileManager.permitted, "fixture enables the live-gated file-manager service");
        check(FileManager.powerShellExecutable.length > 0, "no PowerShell 7 executable was resolved");
        check(/pwsh\.exe$/i.test(FileManager.powerShellExecutable),
            "the broker resolves PowerShell 7, not Windows PowerShell: " + FileManager.powerShellExecutable);
        const configuredShell = String(Quickshell.env("CAELESTIA_POWERSHELL") ?? "");
        if (configuredShell.length > 0) {
            check(FileManager.powerShellExecutable === configuredShell, "CAELESTIA_POWERSHELL was not honored");
        } else {
            check(WindowsFiles.isFile(FileManager.powerShellExecutable),
                "the resolved PowerShell 7 path was probed, not guessed: " + FileManager.powerShellExecutable);
        }
        check(FileManager.preference === "windows", "fixture starts with the default Windows preference");
        check(FileManager.detectionState === "ready" && FileManager.arkeExecutableReady, "the fake executable is detected without PATH lookup");
        check(!FileManager.arkeReady, "default-off preference is not Arke-ready");
        check(!WindowsFiles.isFile(logPath), "disabled preference did not start the fake executable");
        fakeArkePath = FileManager.configuredArkePath;
        const reveal = "D:/Work Dir/disabled snowman ☃.txt";
        check(Paths.revealFileWithFallback(reveal, recordPathsFallback("disabled-reveal")), "disabled reveal uses the Windows fallback");
        check(Paths.openFolderWithFallback("D:/Work Dir", recordPathsFallback("disabled-folder")), "disabled folder uses the Windows fallback");
        check(fallbackCount("disabled-reveal") === 1 && fallbackCalls[0].path === reveal && fallbackCount("disabled-folder") === 1, "disabled fallbacks run once with original paths");
        check(!FileManager.busy && !WindowsFiles.isFile(logPath), "disabled preference queues and launches nothing");
        setFileManagerPreference("arke");
        waitFor(() => FileManager.arkeReady, startExactUnicodeSuccess, "Arke preference activation", 3000);
    }
    function apiReveal(target, marker, kind, expectedError, expectedFallbacks, next): void {
        check(FileManager.revealFile(target, recordFallback(kind)), marker + " is accepted for asynchronous routing");
        settle(() => {
            check(fallbackCount(kind) === expectedFallbacks, marker + " fallback count is exact");
            check(FileManager.lastError === expectedError,
                marker + " expected reason '" + expectedError + "', got '" + FileManager.lastError + "'");
            next();
        }, marker);
    }
    function startExactUnicodeSuccess(): void {
        check(FileManager.arkeReady, "Arke preference becomes ready with the configured fake executable");
        apiReveal("D:/Work Dir/e\u0301 rocket \uD83D\uDE80 end\u00A0", "successful reveal", "success-reveal", "", 0, startFolderSuccess);
    }
    function startFolderSuccess(): void {
        check(Paths.openFolderWithFallback("//server/share/Dir With Spaces", recordPathsFallback("success-folder")), "UNC folder open is accepted for Arke routing");
        settle(() => {
            check(fallbackCount("success-folder") === 0, "successful folder open never uses Explorer fallback");
            apiReveal("D:/Work Dir/reject-marker.txt", "documented rejection", "clear-reject", "api-error", 1, startMalformed);
        }, "successful folder open");
    }
    function startMalformed(): void { apiReveal("D:/Work Dir/malformed-marker.txt", "malformed reply", "malformed", "malformed-reply", 0, startHang); }
    function startHang(): void {
        // Only the deliberately hung client must be killed before its 700 ms survival marker.
        const normalTimeout = FileManager.apiTimeoutMs;
        FileManager.apiTimeoutMs = 500;
        apiReveal("D:/Work Dir/hang-marker.txt", "timeout", "hang-timeout", "timeout", 0, () => {
            FileManager.apiTimeoutMs = normalTimeout;
            startMissingExecutable();
        });
    }
    function startMissingExecutable(): void {
        const missing = fakeArkePath.replace(/\/arke\.exe$/i, "/missing/arke.exe");
        check(missing !== fakeArkePath, "fixture can derive a missing fake executable path");
        setFileManagerPreference("arke", missing);
        waitFor(() => FileManager.detectionState === "missing-configured" && !FileManager.arkeReady, () => {
            const missingPath = "D:/Work Dir/missing-executable.txt";
            check(Paths.revealFileWithFallback(missingPath, recordPathsFallback("missing-executable")), "a missing executable uses the Windows fallback synchronously");
            check(fallbackCount("missing-executable") === 1 && !FileManager.busy, "missing executable falls back once and launches nothing");
            setFileManagerPreference("arke", fakeArkePath);
            waitFor(() => FileManager.arkeReady, startSettings, "fake executable restoration", 3000);
        }, "missing executable detection", 3000);
    }
    function startSettings(): void {
        check(FileManager.openArkeSettings(), "Arke settings request is accepted for asynchronous routing");
        settle(() => apiReveal("D:/Work Dir/resident-marker.txt", "resident-producing reveal", "resident", "", 0, startSwitchBack), "Arke settings request");
    }
    function startSwitchBack(): void {
        setFileManagerPreference("windows");
        const finalPath = "D:/Work Dir/final-explorer.txt";
        check(Paths.revealFileWithFallback(finalPath, recordPathsFallback("final-explorer")), "switch-back reveal uses the Windows fallback");
        check(fallbackCount("final-explorer") === 1 && fallbackCalls[fallbackCalls.length - 1].path === finalPath && !FileManager.busy, "switch-back fallback runs once and queues nothing");
        logView.path = logPath;
        logView.reload();
    }
    function requestsWithMarker(requests, marker): var { return requests.filter(request => JSON.stringify(request).indexOf(marker) !== -1); }
    function inspectLog(text): void {
        try {
            const lines = text.trim().length === 0 ? [] : text.trim().split(/\r?\n/);
            check(lines.length === 7, "exactly 7 fake process requests were written, got " + lines.length);
            const requests = lines.map(line => JSON.parse(line));
            const success = requests[0];
            const exactName = "e\u0301 rocket \uD83D\uDE80 end\u00A0";
            check(success !== undefined && success.v === 1 && success.cmd === "open" && success.path === "D:\\Work Dir", "successful reveal uses v1 open with the exact parent folder");
            check(Array.isArray(success.select) && success.select.length === 1 && success.select[0] === exactName && success.select[0].endsWith("\u00A0"), "exact Unicode and trailing NBSP selection survives");
            check(requests[1] !== undefined && requests[1].path === "\\\\server\\share\\Dir With Spaces" && requests[1].select === undefined, "UNC folder open uses the exact path without a selection");
            for (const marker of ["reject-marker", "malformed-marker", "hang-marker", "resident-marker"])
                check(requestsWithMarker(requests, marker).length === 1, marker + " was sent exactly once");
            for (const absent of ["disabled ", "missing-executable", "final-explorer"])
                check(requestsWithMarker(requests, absent).length === 0, absent + " was never sent to Arke");
            const settings = requests.filter(request => request.cmd === "run");
            check(settings.length === 1 && settings[0].v === 1 && settings[0].id === "open_settings", "settings uses documented open_settings");
            check(fallbackCount("hang-timeout") === 0 && fallbackCount("malformed") === 0, "unclear outcomes have no fallback");
            check(fallbackCount("clear-reject") === 1 && fallbackCount("missing-executable") === 1, "clear failures have exactly one fallback each");
            console.log("CAELESTIA_FILE_MANAGER_PASS " + assertions);
            Qt.quit();
        } catch (error) {
            fail(error);
        }
    }
}
