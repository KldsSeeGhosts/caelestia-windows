pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Windows as Native
import Caelestia
import Caelestia.Config
import "FileManagerLogic.js" as Logic
// Optional Arke routing for Caelestia-owned folder and reveal actions.
Singleton {
    id: root
    readonly property var windowsConfig: GlobalConfig.windows ?? ({})
    readonly property var fileManagerConfig: {
        const value = windowsConfig.fileManager;
        return value && typeof value === "object" && !Array.isArray(value) ? value : ({});
    }
    readonly property string preference: typeof fileManagerConfig.preferred === "string" && fileManagerConfig.preferred.toLowerCase() === "arke" ? "arke" : "windows"
    readonly property string configuredArkePath: typeof fileManagerConfig.arkePath === "string" ? fileManagerConfig.arkePath : ""
    readonly property bool permitted: Quickshell.env("CAELESTIA_SHELL_LIVE") === "1" && Quickshell.env("CAELESTIA_SHELL_SMOKE") !== "1"
    readonly property string systemRoot: (Quickshell.env("SystemRoot") || "C:/Windows").replace(/\\/g, "/").replace(/\/+$/, "")
    readonly property string powerShellPath: systemRoot + "/System32/WindowsPowerShell/v1.0/powershell.exe"
    readonly property string apiScriptPath: Quickshell.shellPath("services/FileManagerApi.ps1").replace(/\\/g, "/")
    readonly property string processWorkingDirectory: (Quickshell.env("TEMP") || Quickshell.env("TMP") || systemRoot + "/Temp").replace(/\\/g, "/")
    readonly property string apiWorkRoot: Quickshell.cacheDir.replace(/\\/g, "/").replace(/\/+$/, "") + "/file-manager-api"
    property string resolvedArkePath: ""
    property string detectionState: "checking"
    property string detectionSource: "detected"
    readonly property bool arkePreferred: preference === "arke"
    readonly property bool arkeExecutableReady: permitted && resolvedArkePath !== ""
    readonly property bool arkeReady: arkeExecutableReady && arkePreferred
    property var activeEntry: null
    property var pendingEntries: []
    readonly property bool busy: activeEntry !== null || pendingEntries.length > 0
    property int apiTimeoutMs: 5000
    readonly property int brokerStartupMs: 20000
    property int requestSerial: 0
    property string lastError: ""
    function probeFile(path): bool { return Native.FsUtils.classify(path) === "file"; }
    function refreshDetection(): void {
        const result = permitted ? Logic.resolveExecutable(configuredArkePath, {
            LOCALAPPDATA: Quickshell.env("LOCALAPPDATA"),
            USERPROFILE: Quickshell.env("USERPROFILE"),
            ProgramFiles: Quickshell.env("ProgramFiles")
        }, probeFile) : ({ path: "", state: "not-found", source: "detected" });
        resolvedArkePath = result.path;
        detectionState = result.state;
        detectionSource = result.source;
    }
    Component.onCompleted: refreshDetection()
    Connections {
        target: GlobalConfig
        ignoreUnknownSignals: true
        function onWindowsChanged(): void {
            root.refreshDetection();
        }
    }
    Timer {
        interval: 30000
        repeat: true
        running: root.arkePreferred
        onTriggered: root.refreshDetection()
    }
    function validExecutableInput(value): bool { return Logic.validExecutableInput(value); }
    function openFolder(path, fallback): bool { return enqueue(Logic.openRequest(path), "folder", fallback); }
    function revealFile(path, fallback): bool { return enqueue(Logic.revealRequest(path), "reveal", fallback); }
    function openArkeSettings(): bool { return enqueue(Logic.settingsRequest(), "settings", null); }
    function entryAvailable(kind): bool { return kind === "settings" ? arkeExecutableReady : arkeReady; }
    function enqueue(request, kind, fallback): bool {
        if (request === null || !entryAvailable(kind))
            return false;
        const payloadText = JSON.stringify(request);
        if (!Logic.payloadWithinLimit(payloadText))
            return false;
        if ((activeEntry && activeEntry.payloadText === payloadText) || pendingEntries.some(entry => entry.payloadText === payloadText))
            return true;
        pendingEntries = pendingEntries.concat([{ kind: kind, payloadText: payloadText, fallback: fallback }]);
        Qt.callLater(pump);
        return true;
    }
    function pump(): void {
        if (activeEntry !== null || pendingEntries.length === 0)
            return;
        const next = pendingEntries[0];
        pendingEntries = pendingEntries.slice(1);
        if (!entryAvailable(next.kind)) {
            finishOutcome(next, { outcome: "fallback", reason: "unavailable" });
            Qt.callLater(pump);
            return;
        }
        startActiveEntry(next);
    }
    function startActiveEntry(entry): void {
        requestSerial++;
        const id = String(Quickshell.processId) + "-" + String(requestSerial) + "-" + Date.now().toString(36);
        activeEntry = Object.assign({}, entry, {
            requestId: id,
            resultFile: apiWorkRoot + "/" + String(Quickshell.processId) + "-result-" + id + ".json"
        });
        detachedLauncher.environment = ({
                CAELESTIA_ARKE_EXE: resolvedArkePath,
                CAELESTIA_ARKE_PAYLOAD: entry.payloadText,
                CAELESTIA_ARKE_RESULT: activeEntry.resultFile,
                CAELESTIA_ARKE_ID: id,
                CAELESTIA_ARKE_TIMEOUT: String(apiTimeoutMs)
            });
        detachedLauncher.command = [powerShellPath, "-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", apiScriptPath];
        detachedLauncher.startDetached();
        resultReader.path = activeEntry.resultFile;
        // The broker times Arke after sending stdin. Allow a cold PowerShell
        // launch separately in this outer watchdog, plus time to publish.
        apiShellTimeout.interval = brokerStartupMs + apiTimeoutMs + 2500;
        resultPoll.restart();
        apiShellTimeout.restart();
    }
    function invokeFallback(entry): bool {
        if (!entry || typeof entry.fallback !== "function")
            return false;
        try { return entry.fallback() === true; } catch (_) { return false; }
    }
    function finishOutcome(entry, outcome): void {
        if (outcome.outcome === "accepted") {
            lastError = "";
            return;
        }
        lastError = outcome.reason;
        if (entry.kind === "settings") {
            Toaster.toast("Arke settings unavailable", "Arke could not open its Settings window.", "settings", Toast.Warning);
            return;
        }
        if (outcome.outcome === "fallback") {
            if (!invokeFallback(entry))
                Toaster.toast("File manager unavailable", "Neither Arke nor Windows could open the folder.", "folder_open", Toast.Warning);
        } else {
            console.warn("CAELESTIA_ARKE_UNCLEAR " + outcome.reason);
        }
    }
    function finishActive(outcome): void {
        const entry = activeEntry;
        if (entry === null)
            return;
        activeEntry = null;
        resultPoll.stop();
        apiShellTimeout.stop();
        resultReader.path = "";
        Native.FsUtils.removeFile(entry.resultFile);
        finishOutcome(entry, outcome);
        Qt.callLater(pump);
    }
    function resultFileLoaded(text): void {
        const entry = activeEntry;
        if (entry === null)
            return;
        let result = null;
        try {
            result = JSON.parse(text);
        } catch (_) {}
        if (result && result.id !== entry.requestId)
            return;
        finishActive(Logic.evaluateResult(result));
    }
    Process {
        id: detachedLauncher
        command: []
        workingDirectory: root.processWorkingDirectory
    }
    FileView {
        id: resultReader
        printErrors: false
        onLoaded: root.resultFileLoaded(text())
    }
    Timer {
        id: resultPoll
        interval: 50
        repeat: true
        onTriggered: {
            if (root.activeEntry === null)
                stop();
            else
                resultReader.reload();
        }
    }
    Timer {
        id: apiShellTimeout
        repeat: false
        onTriggered: {
            if (root.activeEntry !== null)
                root.finishActive({ outcome: "unclear", reason: "broker-timeout" });
        }
    }
    Component.onDestruction: {
        const entry = activeEntry;
        pendingEntries = [];
        activeEntry = null;
        resultPoll.stop();
        apiShellTimeout.stop();
        if (entry)
            Native.FsUtils.removeFile(entry.resultFile);
    }
}
