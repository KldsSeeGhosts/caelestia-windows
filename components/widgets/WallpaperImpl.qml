import QtQuick
import Quickshell
import Caelestia
import Caelestia.Config
import Caelestia.Multimedia
import Caelestia.Shaders
import Caelestia.State
import qs.services

Item {
    id: root
    objectName: "desktopWallpaper"

    readonly property transitionShader shader: {
        CUtils.dependency(Config.background.wallpaperTransition);
        let transition = CUtils.enumToString(Config.background, "wallpaperTransition");
        if (!transition)
            return Shaders.crossfade;

        transition = transition[0].toLowerCase() + transition.slice(1);
        return Shaders[transition] ?? Shaders.crossfade;
    }

    // Windows keeps each background's image with its owning display.
    property string source: Qt.platform.os === "windows" && typeof Wallpapers.currentForScreen === "function"
        ? Wallpapers.currentForScreen(root.QsWindow.window?.screen) : Wallpapers.current
    property real transitionProgress: 1
    // the Windows shell keeps Wallpaper Engine's process alive after the
    // engine closes its wallpaper. On that handback the source changes while
    // the background window may still have no frame of its own; the capture
    // below then holds a black frame, or its scheduled update never completes
    // while the window is covered, and live keeps the dead engine preview.
    // Apply the handback file directly and keep the shader out of the way. A
    // capture scheduled before the handback must not cover it later, so every
    // schedule carries the serial of the source change that asked for it.
    // Read the handback state directly: the source change can arrive in the
    // same notification that sets it, before a QML binding would update.
    function engineHandedBack(): bool {
        return Qt.platform.os === "windows" && typeof WallpaperEngine !== "undefined"
            && WallpaperEngine.desktopHandedBack;
    }
    property int captureSerial: 0
    property bool displayingPreview: false
    property bool transitionActive: false
    property bool directDecodePending: false
    property Item pendingCapture: null
    property string lastGoodSource: ""

    function destroyCapture(capture): void {
        if (!capture)
            return;
        // Invalidate a completion already posted to the event queue, detach the
        // frozen texture from every shader input, then destroy the object. A
        // live:false ShaderEffectSource keeps its frozen texture after
        // sourceItem=null; destruction is what releases that texture.
        capture.captureSerial = 0;
        capture.visible = false;
        capture.sourceItem = null;
        if (pendingCapture === capture)
            pendingCapture = null;
        if (transition.from === capture)
            transition.from = null;
        capture.destroy();
    }

    function releaseCaptures(): void {
        transitionWatchdog.stop();
        directDecodePending = false;
        const pending = pendingCapture;
        const from = transition.from;
        pendingCapture = null;
        transition.from = null;
        transition.to = null;
        if (pending)
            destroyCapture(pending);
        if (from)
            destroyCapture(from);
        transitionProgress = 1;
        transitionActive = false;
    }

    function applyDirect(): void {
        transitionAnim.stop();
        ++captureSerial;
        transitionProgress = 1;
        releaseCaptures();
        setLiveSource(source);
    }

    function applyDirectDecodeRetry(): void {
        transitionAnim.stop();
        ++captureSerial;
        transitionProgress = 1;
        releaseCaptures();
        directDecodePending = true;
        transitionWatchdog.restart();
        setLiveSource(source);
    }

    function failTransition(): void {
        transitionAnim.stop();
        const fallback = lastGoodSource;
        releaseCaptures();
        // Keep the last decoded wallpaper visible when the requested file is
        // empty, unreadable or never finishes decoding.
        if (fallback && live.source !== fallback)
            setLiveSource(fallback);
    }

    function noteLiveReady(): void {
        if (live.status !== Image.Ready)
            return;
        if (directDecodePending) {
            directDecodePending = false;
            transitionWatchdog.stop();
        }
        lastGoodSource = live.source;
        if (live.source === source && transitionProgress < 1)
            transitionAnim.start();
    }

    function setLiveSource(nextSource): void {
        live.source = nextSource;
        noteLiveReady();
    }

    function recoverCaptureTimeout(): void {
        if (pendingCapture && source) {
            applyDirectDecodeRetry();
            return;
        }
        failTransition();
    }

    function beginCapture(): void {
        if (pendingCapture)
            return;
        if (!source) {
            failTransition();
            return;
        }

        directDecodePending = false;
        transitionAnim.stop();
        const serial = ++captureSerial;
        // Create live's texture provider before the capture is scheduled and
        // keep it until releaseCaptures() after the transition or handback.
        transitionActive = true;

        // Every capture is a new object. It therefore cannot be the object
        // already sampled by transition.from, even when a transition is
        // restarted before the previous capture object is destroyed.
        const captureSource = transitionProgress < 1 && transition.from !== null ? transition : live;
        const capture = captureComponent.createObject(root, {
            "captureSerial": serial,
            "sourceItem": captureSource,
            "visible": true
        });
        if (!capture) {
            failTransition();
            return;
        }
        pendingCapture = capture;
        transitionWatchdog.restart();
        capture.scheduleUpdate();
    }

    function completeCapture(capture): void {
        capture.visible = false;
        // A handback replaced this transition with the verified source
        // directly; an older capture must not set the progress back over it.
        if (capture !== pendingCapture || capture.captureSerial !== captureSerial || engineHandedBack()) {
            destroyCapture(capture);
            return;
        }

        pendingCapture = null;
        // The scheduled copy is complete. Detach the captured scene immediately
        // so the frozen frame cannot feed back into the transition. The frozen
        // texture remains available on this object until the transition ends.
        capture.sourceItem = null;
        const previousFrom = transition.from;
        transition.from = capture;
        transition.to = live;
        if (previousFrom && previousFrom !== capture)
            destroyCapture(previousFrom);

        transitionProgress = 0;
        if (!source) {
            failTransition();
            return;
        }
        setLiveSource(source);
    }

    // Windows : the underlay retains its own source while covered.
    // Handback can interrupt a capture without another source change.
    Connections {
        target: Qt.platform.os === "windows" && typeof WallpaperEngine !== "undefined" ? WallpaperEngine : null
        function onDesktopHandedBackChanged(): void {
            if (root.engineHandedBack())
                root.applyDirect();
        }
    }

    onSourceChanged: {
        const previewing = Qt.platform.os === "windows" && typeof Wallpapers.previewsOnScreen === "function"
            && Wallpapers.previewsOnScreen(root.QsWindow.window?.screen);
        const skipCapture = previewing || displayingPreview;
        displayingPreview = previewing;
        // Browsing isn't a committed wallpaper change. Send the latest
        // source straight to the async image instead of waiting for a shader
        // capture of the previous frame before the decode can even start.
        if (engineHandedBack() || skipCapture) {
            applyDirect();
            return;
        }
        // Rapid picks share the capture already in flight. Its completion uses
        // the current value of root.source, so intermediate decodes never start.
        if (pendingCapture)
            return;
        beginCapture();
    }

    Component.onCompleted: setLiveSource(source)

    NumberAnimation on transitionProgress {
        id: transitionAnim

        running: false
        duration: root.shader.duration * Tokens.anim.durations.scale
        easing: root.shader.easing
        to: 1
        onFinished: root.releaseCaptures()
    }

    Timer {
        id: transitionWatchdog

        interval: 10000 + root.shader.duration * Tokens.anim.durations.scale
        repeat: false
        onTriggered: root.recoverCaptureTimeout()
    }

    Component {
        id: captureComponent

        ShaderEffectSource {
            id: capture

            property int captureSerial: 0

            anchors.fill: parent
            live: false
            visible: false

            onScheduledUpdateCompleted: root.completeCapture(capture)
        }
    }

    Visual {
        id: live
        objectName: "desktopWallpaperImage"

        anchors.fill: parent
        playing: PersistentState.wallpaperPlaying
        animate: false
        // Windows: the texture provider exists only for a capture/transition
        // handoff. Other platforms keep the original progress-based gating.
        layer.enabled: Qt.platform.os === "windows" ? root.transitionActive : root.transitionProgress < 1

        onReadyChanged: {
            if (ready)
                root.noteLiveReady();
        }
        onStatusChanged: {
            if (status === Image.Error && source === root.source && (root.transitionActive || root.directDecodePending))
                root.failTransition();
        }
    }

    ShaderEffect {
        id: transition

        property Item from
        property Item to
        property real progress: root.transitionProgress

        anchors.fill: parent
        visible: root.transitionProgress < 1
        fragmentShader: root.shader.url
    }
}
