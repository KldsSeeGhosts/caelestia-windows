pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Keep an accepted request alive when the Nexus page/window closes.
QtObject {
    id: root
    // A missing acknowledgement/journal is uncertainty, not evidence that
    // rollback failed or cannot still run. Never offer a duplicate request.
    property string operationState: "idle" // idle | waiting | unconfirmed | failed | complete
    readonly property bool submitted: operationState === "waiting"
    readonly property bool failed: operationState === "failed"
    readonly property bool unconfirmed: operationState === "unconfirmed"
    readonly property bool complete: operationState === "complete"
    property string operationId: ""
    property string operationKind: "rollback"
    property string step: ""
    property real progressCompleted: 0
    property real progressTotal: 0
    property string progressUnit: ""
    property string refusalMessage: ""
    property string manualCommand: ""
    readonly property bool determinate: progressTotal > 0 && progressUnit !== ""
    readonly property real progressFraction: complete ? 1 : determinate ? progressCompleted / progressTotal : 0

    function request(command: var, kind: var): void {
        if (submitted || unconfirmed || complete || process.running || Quickshell.env("CAELESTIA_SHELL_SMOKE") === "1")
            return;
        operationState = "waiting";
        operationId = "";
        operationKind = kind === "update" ? "update" : "rollback";
        step = "";
        progressCompleted = 0;
        progressTotal = 0;
        progressUnit = "";
        refusalMessage = "";
        manualCommand = "";
        deadline.restart();
        process.command = command;
        process.running = true;
    }

    function loadOperation(): void {
        if (!operationId || failed || complete)
            return;
        try {
            const data = JSON.parse(operationFile.text());
            if (data.schema === 1 && data.operationId === operationId) {
                const steps = ["checking", "downloading", "verifying", "installing", "restarting"];
                step = steps.indexOf(data.step) >= 0 ? data.step : "";
                const p = data.progress;
                // Progress is display-only. It never authorizes activation or
                // settles a request. Old/malformed journals remain indeterminate.
                const valid = p && Number.isSafeInteger(p.completed) && Number.isSafeInteger(p.total)
                    && p.completed >= 0 && p.total > 0 && p.completed <= p.total
                    && ((step === "downloading" && p.unit === "bytes")
                        || (step === "verifying" && p.unit === "entries"));
                progressCompleted = valid ? p.completed : 0;
                progressTotal = valid ? p.total : 0;
                progressUnit = valid ? p.unit : "";
            }
            if (data.schema === 1 && data.operationId === operationId && (data.phase === "failed" || data.phase === "complete")) {
                deadline.stop();
                operationState = data.phase;
            }
        } catch (error) { }
    }

    // Includes queue startup, not only the period after an ID is returned.
    // The default maintenance worker/watchdog bounds fit within ten minutes.
    // This timer changes only local UI state; it neither cancels the worker
    // nor writes a journal through another transaction's prefix lock.
    property Timer deadline: Timer {
        id: deadline
        interval: root.operationKind === "update" ? 2400000 : 600000
        onTriggered: {
            if (root.submitted)
                root.operationState = "unconfirmed";
        }
    }

    property Process process: Process {
        id: process
        stdout: StdioCollector { id: output }
        onExited: code => {
            if (code === 0) {
                try {
                    const data = JSON.parse(output.text.trim());
                    if (data.schema === 1 && data.phase === "failed" && data.code === "scheduler-policy"
                            && typeof data.message === "string" && typeof data.manualCommand === "string") {
                        root.refusalMessage = data.message;
                        root.manualCommand = data.manualCommand;
                        deadline.stop();
                        root.operationState = "failed";
                        return;
                    }
                    if (typeof data.operationId === "string" && /^[a-f0-9]{32}$/.test(data.operationId)) {
                        root.operationId = data.operationId;
                        return;
                    }
                } catch (error) { }
            }
            deadline.stop();
            root.operationState = "failed";
            console.warn(`CAELESTIA_UPDATES_ROLLBACK_FAIL exit=${code}`);
        }
    }
    // A replacement notification can arrive during an in-flight read. FileView
    // coalesces same-path reloads, and a terminal write has no later event.
    // Recheck asynchronously only while waiting, without extending the deadline.
    property Timer journalRecheck: Timer {
        interval: 2000
        repeat: true
        running: root.submitted && root.operationId !== ""
        onTriggered: operationFile.reload()
    }
    property FileView operationFile: FileView {
        id: operationFile
        path: root.operationId !== ""
            ? `${Quickshell.env("CAELESTIA_PROFILE_ROOT")}/state/update-operation.json` : ""
        watchChanges: true
        printErrors: false
        onLoaded: root.loadOperation()
        onFileChanged: reload()
    }
}
