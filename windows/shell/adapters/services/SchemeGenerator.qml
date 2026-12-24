pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Windows adaptation: runs the profile-local scheme bridge, which uses the
// upstream caelestia CLI's own material generator and writes the scheme JSON
// that Colours.qml watches. The launcher's scheme/variant rows, the wallpaper
// picker and the light/dark actions all call this singleton.
//
// The bridge is provisioned by Install-SchemeRuntime.ps1 under the isolated
// combined profile. When it is absent every call is a reported no-op, so the
// shell keeps its fixed palette instead of failing to start.
//
// One long-lived helper answers every request over stdin/stdout. Starting an
// interpreter and importing Pillow/caelestia again for each wallpaper change
// was the dominant generation cost; the helper keeps the upstream per-image
// cache warm across changes too. A crashed helper is restarted on the next
// request, and a hung one is killed by the timeout.
Singleton {
    id: root

    readonly property string python: String(Quickshell.env("CAELESTIA_SCHEME_PYTHON") ?? "")
    readonly property string helper: String(Quickshell.env("CAELESTIA_SCHEME_HELPER") ?? "")
    readonly property bool available: python !== "" && helper !== ""

    // "light" or "dark" when the Light, Dark and Auto setting decides the
    // mode, "" when the wallpaper does. ThemeMode keeps it current, and every
    // wallpaper palette request and preview carries it.
    property string forcedMode: ""
    property var schemes: ({})
    property string currentName: ""
    property string currentFlavour: ""
    property string currentMode: "dark"
    property string currentVariant: ""
    // idle | working | ready | error | unavailable
    property string status: available ? "idle" : "unavailable"
    property string lastError: ""
    property string operation: ""
    property double operationStartedAt: 0
    property var pending: []
    property var queuedPreview: null
    // Per-display colours: the latest request for each display, by target id.
    // They wait behind saved changes and the picker preview.
    property var queuedDisplays: ({})
    property string activeDisplayId: ""
    property string activeDisplayKey: ""
    readonly property int helperTimeout: 30000
    // The helper handles one request at a time, so no id is needed.
    property var activeArgs: []
    property int activePreviewId: -1
    property bool requestSent: false
    property double workerStartedAt: 0
    property int stderrBytes: 0

    signal schemeListChanged()
    signal schemeChanged(var data)
    signal previewReady(int request, var data)
    signal displayReady(string targetId, string key, var data)
    signal failed(string message)

    readonly property string currentLabel: {
        if (!available)
            return "Fixed Windows palette";
        if (currentName === "")
            return "No scheme loaded";
        return `${currentName} ${currentFlavour}`;
    }

    function cloneArgs(args): var {
        return [...args];
    }

    function supersedes(incomingArgs: var, queuedJob: var): bool {
        if (queuedJob.kind !== "apply" && queuedJob.kind !== "set")
            return false;
        const incomingCmd = String(incomingArgs[0] ?? "");
        const queuedCmd = String(queuedJob.args?.[0] ?? "");
        if (incomingCmd === "apply-wallpaper") {
            const smartIdx = incomingArgs.indexOf("--smart");
            const isSmart = smartIdx >= 0 && incomingArgs[smartIdx + 1] === "1";
            if (isSmart)
                return true;
            return queuedCmd === "apply-wallpaper" || queuedCmd === "set";
        }
        if (incomingCmd === "set")
            return queuedCmd === "apply-wallpaper" || queuedCmd === "set";
        return incomingCmd !== "" && incomingCmd === queuedCmd;
    }

    function coalescePending(queue: var, kind: string, args: var): var {
        const cloned = cloneArgs(args);
        const filtered = (kind === "apply" || kind === "set")
            ? queue.filter(job => !supersedes(cloned, job))
            : [...queue];
        filtered.push({
            kind: kind,
            args: cloned
        });
        return filtered;
    }

    function enqueue(kind: string, args): void {
        if (!available) {
            status = "unavailable";
            return;
        }
        // Coalesce only genuinely superseded state changes so independent
        // mode/variant/scheme updates survive while bursts collapse. Explicit
        // commands such as `list` always stay queued.
        pending = coalescePending(pending, kind, args);
        pump();
    }

    function sendRequest(): void {
        if (requestSent || operation === "" || !worker.running)
            return;
        requestSent = true;
        worker.write(JSON.stringify({args: activeArgs}) + "\n");
    }

    function nextDisplayJob(): var {
        const ids = Object.keys(queuedDisplays);
        if (!ids.length)
            return null;
        const job = queuedDisplays[ids[0]];
        const rest = Object.assign({}, queuedDisplays);
        delete rest[ids[0]];
        queuedDisplays = rest;
        return job;
    }

    function pump(): void {
        if (!available || operation !== "" || (!pending.length && !queuedPreview && !Object.keys(queuedDisplays).length))
            return;
        // Persisted changes take priority. At most the latest preview waits
        // behind an in-flight request, and display palettes come last.
        const job = pending.length ? pending.shift() : queuedPreview ?? nextDisplayJob();
        if (job.kind === "preview")
            queuedPreview = null;
        activeDisplayId = job.kind === "display" ? job.targetId : "";
        activeDisplayKey = job.kind === "display" ? job.key : "";
        operation = job.kind;
        operationStartedAt = Date.now();
        if (job.kind !== "preview" && job.kind !== "display") {
            console.debug("CAELESTIA_PALETTE_TIMING stage=generate_start ts=" + operationStartedAt + " kind=" + job.kind);
            status = "working";
        }
        activeArgs = job.args;
        activePreviewId = job.request ?? -1;
        requestSent = false;
        if (worker.running) {
            sendRequest();
        } else {
            workerStartedAt = Date.now();
            worker.running = true;
        }
    }

    function updateCurrent(data): void {
        if (!data)
            return;
        currentName = String(data.name ?? currentName);
        currentFlavour = String(data.flavour ?? currentFlavour);
        currentMode = String(data.mode ?? currentMode);
        currentVariant = String(data.variant ?? currentVariant);
    }

    function finish(text: string): void {
        const kind = operation;
        const previewId = activePreviewId;
        const displayId = activeDisplayId;
        const displayKey = activeDisplayKey;
        if (kind === "")
            return; // a partial line from a helper we already failed
        const elapsed = operationStartedAt > 0 ? Date.now() - operationStartedAt : 0;
        operation = "";
        requestSent = false;
        activeArgs = [];
        let data = null;
        if (text.trim().length > 0) {
            try {
                data = JSON.parse(text.trim());
            } catch (error) {
                data = null;
            }
        }
        if (kind === "preview") {
            if (data?.ok === true)
                previewReady(previewId, data);
        } else if (kind === "display") {
            if (data?.ok === true)
                displayReady(displayId, displayKey, data);
        } else if (!data || data.ok !== true) {
            status = "error";
            lastError = String(data?.error ?? (text.trim() || "scheme generator returned no result"));
            console.warn(`CAELESTIA_SCHEME_FAIL ${kind} stderr_bytes=${stderrBytes} bytes=${lastError.length}`);
            failed(lastError);
        } else if (kind === "list") {
            schemes = data.schemes ?? {};
            updateCurrent(data.current ?? null);
            status = "ready";
            lastError = "";
            console.debug("CAELESTIA_PALETTE_TIMING stage=generate_done ts=" + Date.now() + " elapsed_ms=" + elapsed + " kind=" + kind);
            schemeListChanged();
        } else {
            updateCurrent(data);
            status = "ready";
            lastError = "";
            console.log(`CAELESTIA_SCHEME_APPLIED name=${currentName} flavour=${currentFlavour} mode=${currentMode} variant=${currentVariant} primary=${data.colours?.primary ?? data.colours?.m3primary ?? ""}`);
            console.debug("CAELESTIA_PALETTE_TIMING stage=generate_done ts=" + Date.now() + " elapsed_ms=" + elapsed + " kind=" + kind);
            schemeChanged(data);
        }
        Qt.callLater(root.pump);
    }

    function failWorker(message: string): void {
        if (operation === "")
            return;
        const kind = operation;
        operation = "";
        requestSent = false;
        activeArgs = [];
        if (kind !== "preview" && kind !== "display") {
            status = "error";
            lastError = message;
            console.warn(`CAELESTIA_SCHEME_FAIL ${kind} stderr_bytes=${stderrBytes} bytes=${message.length}`);
            failed(message);
        }
        Qt.callLater(root.pump);
    }

    function abort(message: string): void {
        if (!worker.running || operation === "")
            return;
        const kind = operation;
        operation = "";
        requestSent = false;
        activeArgs = [];
        // The exit handler advances the queue once the old helper is reaped;
        // starting a new one before that would misread its exit as a failure.
        worker.signal(9);
        worker.running = false;
        if (kind !== "preview" && kind !== "display") {
            console.warn(`CAELESTIA_SCHEME_TIMEOUT ${kind}: ${message}`);
            status = "error";
            lastError = message;
            failed(message);
        }
    }

    // The Light, Dark and Auto setting's mode ("" lets the wallpaper decide).
    function withMode(args: var, mode: string): var {
        if (mode === "light" || mode === "dark")
            args.push("--mode", mode);
        return args;
    }

    // Generate a dynamic scheme from an image (the wallpaper picker path).
    function applyWallpaper(path: string, smart: bool, mode: string): void {
        enqueue("apply", withMode(["apply-wallpaper", "--image", String(path), "--smart", smart ? "1" : "0"], mode ?? ""));
    }

    function previewWallpaper(path: string, smart: bool, request: int, mode: string): void {
        if (!available)
            return;
        queuedPreview = {kind: "preview", request,
            args: withMode(["preview-wallpaper", "--image", path, "--smart", smart ? "1" : "0"], mode ?? "")};
        pump();
    }

    function cancelPreview(): void {
        queuedPreview = null;
    }

    // A palette for one display's wallpaper, made like a preview: no scheme
    // state is saved. `key` comes back with the result so a stale answer can
    // be told apart from the latest request.
    function generateDisplay(targetId: string, key: string, path: string, smart: bool, mode: string): void {
        if (!available || !targetId)
            return;
        queuedDisplays = Object.assign({}, queuedDisplays, {[targetId]: {kind: "display", targetId, key,
            args: withMode(["preview-wallpaper", "--image", String(path), "--smart", smart ? "1" : "0"], mode ?? "")}});
        pump();
    }

    function cancelDisplay(targetId: string): void {
        if (!(targetId in queuedDisplays))
            return;
        const rest = Object.assign({}, queuedDisplays);
        delete rest[targetId];
        queuedDisplays = rest;
    }

    function wallpaperRequest(): var {
        let args = operation !== "" ? activeArgs : [];
        for (let i = pending.length - 1; i >= 0; --i) {
            const job = pending[i];
            if (job.kind === "apply" || job.kind === "set") {
                args = job.args;
                break;
            }
        }
        if (args[0] !== "apply-wallpaper")
            return null;
        const modeIndex = args.indexOf("--mode");
        return {path: args[2], smart: args[4] === "1", mode: modeIndex > 0 ? String(args[modeIndex + 1]) : ""};
    }

    function withImage(args: var, image: string): var {
        if (image && image.length > 0)
            args.push("--image", String(image));
        return args;
    }

    // Select a named scheme/flavour from the launcher row. The current Windows
    // wallpaper lets the dynamic row work before the picker has run.
    function setScheme(name: string, flavour: string, image: string): void {
        enqueue("set", withImage(["set", "--name", String(name), "--flavour", String(flavour)], image));
    }

    function setVariant(variant: string, image: string): void {
        enqueue("set", withImage(["set-variant", "--variant", String(variant)], image));
    }

    function setMode(mode: string, image: string): void {
        enqueue("set", withImage(["set-mode", "--mode", String(mode)], image));
    }

    function refresh(): void {
        if (!available)
            return;
        // The bundled scheme list is static; one successful load is enough.
        if (Object.keys(schemes).length > 0 && status !== "error")
            return;
        if (worker.running && operation === "list")
            return;
        for (const job of pending) {
            if (job.kind === "list")
                return;
        }
        enqueue("list", ["list"]);
    }

    Process {
        id: worker

        command: [root.python, root.helper, "serve"]
        // Windows defaults Python to cp1252. CJK and other non-ASCII paths in
        // the profile or wallpaper must survive every helper process.
        environment: ({
            "PYTHONUTF8": "1",
            "PYTHONIOENCODING": "utf-8"
        })
        stdinEnabled: true
        stdout: SplitParser {
            onRead: data => root.finish(data)
        }
        // The response carries errors; stderr is tracebacks only. Drain it and
        // report a byte count instead of retaining it.
        stderr: SplitParser {
            onRead: data => root.stderrBytes += data.length + 1
        }
        onStarted: root.sendRequest()
        onRunningChanged: {
            if (worker.running) {
                console.debug("CAELESTIA_PALETTE_TIMING stage=worker_ready ts=" + Date.now() + " elapsed_ms=" + (root.workerStartedAt > 0 ? Date.now() - root.workerStartedAt : 0));
                root.sendRequest();
            } else {
                root.requestSent = false;
                // FailedToStart emits only runningChanged, and a helper that
                // dies with a request in flight never answers it.
                root.failWorker("scheme generator stopped before answering");
            }
        }
        onExited: (code, exitStatus) => {
            if (root.operation === "") {
                root.stderrBytes = 0;
                Qt.callLater(root.pump);
                return;
            }
            root.failWorker(`scheme generator exited ${code}`);
            root.stderrBytes = 0;
        }
    }

    // A hung helper would otherwise block every later wallpaper and theme
    // change, because the queue only advances on its response.
    Timer {
        interval: root.helperTimeout
        running: worker.running && root.operation !== ""
        onTriggered: root.abort(`Scheme generation timed out after ${root.helperTimeout / 1000}s; the helper was stopped.`)
    }
}
