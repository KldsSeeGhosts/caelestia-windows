import QtQuick
import Quickshell
import Quickshell.Wayland
import Caelestia.Config
import qs.services
import qs.modules.tiling

// The tiling drop preview against an injected backend: no window while idle,
// one click-through, unfocusable window on the drag's screen whose plate is
// the backend's landing rectangle, a marker telling a swap, a split and a
// move to this monitor apart (clamped into the on-screen slice for partially
// off-screen targets), responsive short transitions with synchronous badge
// sync, immediate snap to the committed plan on release, reduced-motion
// support, and a hidden 1x1 window kept for the next drag.
ShellRoot {
    id: root

    property int assertions: 0
    property var win: null
    property var drops: null
    property var plate: null
    property var ghost: null
    property var marker: null
    property var icon: null
    property bool reducedMotion: false

    property double waitStart: 0
    property var waitPredicate: null
    property var waitNext: null
    property string waitDescription: ""
    property int observedFadeInMs: -1
    property int observedRetargetMs: -1
    property int observedReleaseFadeMs: -1

    property QtObject backend: QtObject {
        property bool enabled: true
        property bool dragActive: false
        property string dragMode: ""
        property string dragScreen: ""
        property rect dragLanding: Qt.rect(0, 0, 0, 0)
        property rect dragDisplaced: Qt.rect(0, 0, 0, 0)
    }

    DragPreview {
        id: preview
    }

    Timer {
        id: waitTimer
        interval: 10
        repeat: true
        onTriggered: root.step(root.pollWait)
    }

    Timer {
        id: midFlightTimer
        interval: 20
        repeat: false
        property var callback: null
        onTriggered: {
            const cb = callback;
            callback = null;
            if (cb)
                root.step(cb);
        }
    }

    function check(value, description): void {
        assertions++;
        if (!value)
            throw new Error(description);
    }

    function sameRect(item, rect): bool {
        return item.x === rect.x && item.y === rect.y && item.width === rect.width && item.height === rect.height;
    }

    function windows(): var {
        return preview.screens.instances.map(scope => scope.window).filter(window => window);
    }

    function find(item, name): var {
        if (!item)
            return null;
        if (item.objectName === name)
            return item;
        for (const child of item.children) {
            const found = find(child, name);
            if (found)
                return found;
        }
        return null;
    }

    function waitUntil(predicate, description, next): void {
        waitStart = Date.now();
        waitPredicate = predicate;
        waitDescription = description;
        waitNext = next;
        if (predicate()) {
            const elapsed = Date.now() - waitStart;
            waitPredicate = null;
            waitNext = null;
            next(elapsed);
            return;
        }
        waitTimer.start();
    }

    function pollWait(): void {
        if (!waitPredicate) {
            waitTimer.stop();
            return;
        }
        const elapsed = Date.now() - waitStart;
        if (waitPredicate()) {
            waitTimer.stop();
            const next = waitNext;
            waitPredicate = null;
            waitNext = null;
            next(elapsed);
            return;
        }
        if (elapsed > 1500) {
            waitTimer.stop();
            throw new Error("Timed out waiting for: " + waitDescription);
        }
    }

    function step(body): void {
        try {
            body();
        } catch (error) {
            waitTimer.stop();
            midFlightTimer.stop();
            Tiling.backend = null;
            console.error("CAELESTIA_DRAG_PREVIEW_FAIL " + error);
            Qt.exit(1);
        }
    }

    Component.onCompleted: Qt.callLater(() => step(run))

    function run(): void {
        Tiling._nativeLoader.active = false;
        Tiling.backend = backend;
        reducedMotion = Tokens.anim.durations.scale === 0;
        check(preview.supported, "a backend with a drop plan is supported");
        check(preview.screens.instances.length === Quickshell.screens.length, "one scope per screen");
        check(windows().length === 0, "no window while idle");

        const screen = Quickshell.screens[0];
        backend.dragScreen = screen.name;
        backend.dragLanding = Qt.rect(100, 50, 400, 300);
        backend.dragDisplaced = Qt.rect(520, 50, 400, 300);
        backend.dragMode = "swap";
        backend.dragActive = true;

        const list = windows();
        check(list.length === 1, "one window, on the drag's screen");
        win = list[0];
        check(win.screen.name === screen.name, "the window is on the drag's screen");
        check(win.visible, "visible while a swap is planned");
        check(win.mask !== null, "click-through");
        check(win.exclusionMode === ExclusionMode.Ignore, "reserves no space");
        check(win.WlrLayershell.layer === WlrLayer.Overlay, "drawn above windows");
        check(win.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None, "never takes keyboard focus");
        check(!win.focusable, "the window is not focusable");
        check(win.anchors.left && win.anchors.right && win.anchors.top && win.anchors.bottom, "covers the screen");

        plate = find(win.contentItem, "tilingDropPlate");
        ghost = find(win.contentItem, "tilingDropGhost");
        marker = find(win.contentItem, "tilingDropMarker");
        icon = find(win.contentItem, "tilingDropMarkerIcon");
        check(plate !== null && ghost !== null, "plate and ghost exist");
        check(marker !== null && icon !== null, "marker exists");
        drops = plate.parent;
        check(drops !== null, "drops container exists");

        // Deterministic latency bounds proportional to Tokens.anim.durations.
        if (reducedMotion) {
            check(win.retargetDuration === 0, "reduced motion disables retarget geometry animation");
            check(win.fadeFastDuration === 0, "reduced motion disables fast fade animation");
            check(win.fadeReleaseDuration === 0, "reduced motion disables release fade animation");
            check(drops.opacity === 1, "reduced motion shows overlay synchronously");
        } else {
            check(win.retargetDuration > 0 && win.retargetDuration <= Tokens.anim.durations.small / 2,
                "retarget duration is at least 50% faster than small token");
            check(win.fadeFastDuration > 0 && win.fadeFastDuration <= Tokens.anim.durations.expressiveFastEffects / 2,
                "fast fade duration is at least 50% faster than expressiveFastEffects");
            check(win.fadeReleaseDuration > 0
                && win.fadeReleaseDuration <= Tokens.anim.durations.expressiveDefaultEffects / 2,
                "release fade duration is at least 50% faster than expressiveDefaultEffects");
            check(win.fadeReleaseDuration > win.fadeFastDuration,
                "release fade stays slightly slower than active-drag hide");
        }

        check(sameRect(plate, backend.dragLanding), "the plate snaps to the initial landing rectangle");
        check(ghost.visible && sameRect(ghost, backend.dragDisplaced), "the ghost snaps to the initial displaced rectangle");
        check(marker.visible && marker.glyph === "swap_horiz" && icon.text === "swap_horiz", "a swap shows the swap glyph");
        check(icon.opacity === 1, "marker icon stays fully opaque");

        // An insert beside the one tile it splits: badge text updates synchronously
        // with no stale wrong-glyph fade delay.
        backend.dragMode = "insert";
        backend.dragLanding = Qt.rect(100, 50, 200, 300);
        backend.dragDisplaced = Qt.rect(300, 50, 200, 300);
        check(ghost.visible, "the split tile is outlined");
        check(marker.glyph === "splitscreen_left" && icon.text === "splitscreen_left",
            "a split left of the tile updates badge synchronously");
        check(marker.glyph !== "swap_horiz", "an insert never reads as a swap");
        backend.dragLanding = Qt.rect(300, 50, 200, 300);
        backend.dragDisplaced = Qt.rect(100, 50, 200, 300);
        check(marker.glyph === "splitscreen_right" && icon.text === "splitscreen_right",
            "a split right of the tile updates badge synchronously");
        backend.dragLanding = Qt.rect(100, 50, 400, 150);
        backend.dragDisplaced = Qt.rect(100, 200, 400, 150);
        check(marker.glyph === "splitscreen_top" && icon.text === "splitscreen_top",
            "a split above the tile updates badge synchronously");
        backend.dragLanding = Qt.rect(100, 350, 400, 150);
        backend.dragDisplaced = Qt.rect(100, 50, 400, 300);
        check(marker.glyph === "splitscreen_bottom" && icon.text === "splitscreen_bottom",
            "a split below the tile updates badge synchronously");

        // Edge insertion that moves more than one other tile: no ghost, plain split badge.
        backend.dragLanding = Qt.rect(100, 50, 200, 300);
        backend.dragDisplaced = Qt.rect(0, 0, 0, 0);
        check(!ghost.visible, "no ghost without a single displaced tile");
        check(marker.glyph === "splitscreen_add" && icon.text === "splitscreen_add",
            "an edge split without a ghost updates badge synchronously");

        waitUntil(
            () => drops.opacity >= 0.99 && sameRect(plate, backend.dragLanding) && drops.width > 1 && drops.height > 1,
            "initial overlay fade-in and screen layout",
            elapsed => {
                observedFadeInMs = elapsed;
                afterFadeIn();
            }
        );
    }

    function afterFadeIn(): void {
        // Partially off-screen targets clamp the marker into the visible slice.
        const rightClipped = Qt.rect(drops.width - 220, 20, 500, Math.min(360, drops.height - 40));
        backend.dragMode = "swap";
        backend.dragLanding = rightClipped;
        backend.dragDisplaced = Qt.rect(0, 0, 0, 0);
        check(marker.glyph === "swap_horiz" && icon.text === "swap_horiz",
            "badge updates synchronously when switching to partially off-screen swap");
        if (reducedMotion) {
            check(sameRect(plate, rightClipped), "reduced motion retargets plate synchronously");
        } else {
            check(!sameRect(plate, rightClipped), "live retarget transitions smoothly instead of hard-snapping");
        }

        waitUntil(
            () => sameRect(plate, rightClipped),
            "right-clipped plate settle",
            elapsed => {
                observedRetargetMs = elapsed;
                check(sameRect(plate, rightClipped), "plate settles exactly on right-clipped target");
                check(marker.visible, "partially visible right-clipped target shows marker");
                const rightCenterX = plate.x + marker.x + marker.width / 2;
                check(Math.abs(rightCenterX - (drops.width - 110)) <= 1,
                    "right-clipped marker centers inside on-screen slice");
                check(plate.x + marker.x >= 0 && plate.x + marker.x + marker.width <= drops.width,
                    "right-clipped marker stays fully on screen");
                checkLeftClippedAndSliver();
            }
        );
    }

    function checkLeftClippedAndSliver(): void {
        const leftClipped = Qt.rect(-280, 20, 500, Math.min(360, drops.height - 40));
        backend.dragLanding = leftClipped;
        waitUntil(
            () => sameRect(plate, leftClipped),
            "left-clipped plate settle",
            () => {
                check(marker.visible, "partially visible left-clipped target shows marker");
                const leftCenterX = plate.x + marker.x + marker.width / 2;
                check(Math.abs(leftCenterX - 110) <= 1,
                    "left-clipped marker centers inside on-screen slice");
                check(plate.x + marker.x >= 0 && plate.x + marker.x + marker.width <= drops.width,
                    "left-clipped marker stays fully on screen");

                const sliver = Qt.rect(drops.width - 40, 20, 500, Math.min(360, drops.height - 40));
                backend.dragLanding = sliver;
                waitUntil(
                    () => sameRect(plate, sliver),
                    "sliver plate settle",
                    () => {
                        check(!marker.visible, "barely peeking off-screen sliver hides marker cleanly");
                        checkMoveAndGhostReappearance();
                    }
                );
            }
        );
    }

    function checkMoveAndGhostReappearance(): void {
        // Cross-monitor move draws landing with no ghost.
        const moveRect = Qt.rect(20, 20, Math.min(600, drops.width - 40), Math.min(400, drops.height - 40));
        backend.dragMode = "move";
        backend.dragLanding = moveRect;
        backend.dragDisplaced = Qt.rect(0, 0, 0, 0);
        check(win.drawing && win.visible, "a cross-monitor move draws its landing");
        check(!ghost.visible, "a move draws no ghost");
        check(marker.glyph === "move_item" && icon.text === "move_item",
            "a move updates badge synchronously");

        // Ghost appearing from a hidden state snaps directly to its target
        // rather than flying in from an earlier drag's stale rectangle.
        const splitLanding = Qt.rect(20, 50, 280, 300);
        const freshGhost = Qt.rect(320, 50, 280, 300);
        backend.dragMode = "insert";
        backend.dragLanding = splitLanding;
        backend.dragDisplaced = freshGhost;
        check(ghost.visible && sameRect(ghost, freshGhost),
            "ghost reappearing from hidden snaps directly to new displaced rect");
        check(marker.glyph === "splitscreen_left" && icon.text === "splitscreen_left",
            "split badge updates synchronously when ghost appears");

        // Monitor switch and immediate re-entry while fading snaps cleanly.
        backend.dragScreen = "fixture-other-monitor";
        check(!win.drawing, "another monitor's plan draws nothing on this one");
        check(windows().length === 1, "no window for a monitor that is not there");
        const reentryRect = Qt.rect(140, 80, 360, 260);
        backend.dragMode = "swap";
        backend.dragLanding = reentryRect;
        backend.dragDisplaced = Qt.rect(520, 80, 220, 260);
        backend.dragScreen = Quickshell.screens[0].name;
        check(win.drawing, "the plan is drawn again on its monitor");
        check(sameRect(plate, reentryRect), "re-entering this monitor snaps plate instead of flying from old rect");
        check(ghost.visible && sameRect(ghost, backend.dragDisplaced),
            "re-entering this monitor snaps ghost instead of flying from old rect");

        // Home cancellation stops drawing and fades out cleanly.
        backend.dragMode = "home";
        backend.dragLanding = Qt.rect(0, 0, 0, 0);
        backend.dragDisplaced = Qt.rect(0, 0, 0, 0);
        check(!win.drawing, "home draws nothing");
        waitUntil(
            () => !win.visible,
            "home cancellation fade-out",
            () => {
                check(!win.anchors.left && win.implicitWidth === 1 && win.implicitHeight === 1,
                    "1x1 while hidden after home cancellation");
                // Start a fresh target on screen 0 for rapid mid-animation retarget + immediate release.
                backend.dragMode = "swap";
                backend.dragLanding = Qt.rect(40, 40, 320, 260);
                backend.dragDisplaced = Qt.rect(380, 40, 320, 260);
                waitUntil(
                    () => drops.opacity >= 0.99 && sameRect(plate, backend.dragLanding),
                    "re-arm before rapid retarget and release",
                    () => Qt.callLater(() => step(checkRapidRetargetAndRelease))
                );
            }
        );
    }

    function checkRapidRetargetAndRelease(): void {
        // Trigger a live retarget so geometry is in flight, then retarget rapidly
        // and release immediately: release must show exact committed geometry and badge.
        const midLanding = Qt.rect(380, 40, 320, 260);
        const midGhost = Qt.rect(40, 40, 320, 260);
        backend.dragMode = "insert";
        backend.dragLanding = midLanding;
        backend.dragDisplaced = midGhost;
        if (!reducedMotion)
            check(!sameRect(plate, midLanding), "mid-flight retarget starts smoothly before release");

        const finishBurstAndRelease = () => {
            // Burst through insert-without-ghost -> final insert-with-ghost, then release.
            backend.dragMode = "insert";
            backend.dragLanding = Qt.rect(60, 60, 220, 240);
            backend.dragDisplaced = Qt.rect(0, 0, 0, 0);
            check(!ghost.visible && icon.text === "splitscreen_add",
                "mid-burst edge insert hides ghost and syncs badge immediately");

            const finalLanding = Qt.rect(20, 20, 360, 320);
            const finalGhost = Qt.rect(400, 20, 360, 320);
            backend.dragMode = "insert";
            backend.dragLanding = finalLanding;
            backend.dragDisplaced = finalGhost;
            backend.dragActive = false;
            backend.dragMode = "";
            backend.dragScreen = "";
            backend.dragLanding = Qt.rect(0, 0, 0, 0);
            backend.dragDisplaced = Qt.rect(0, 0, 0, 0);

            check(sameRect(plate, finalLanding),
                "immediate release snaps plate to latest plan with no stale in-between geometry");
            check(ghost.visible && sameRect(ghost, finalGhost),
                "immediate release snaps ghost to latest plan with no stale in-between geometry");
            check(marker.glyph === "splitscreen_left" && icon.text === "splitscreen_left",
                "immediate release keeps badge synced with latest plan");

            if (reducedMotion) {
                check(!win.visible && drops.opacity === 0,
                    "reduced motion hides overlay synchronously on release");
                observedReleaseFadeMs = 0;
                afterRelease();
            } else {
                check(win.visible, "the release fades instead of vanishing");
                waitUntil(
                    () => !win.visible,
                    "release fade-out completion",
                    elapsed => {
                        observedReleaseFadeMs = elapsed;
                        afterRelease();
                    }
                );
            }
        };

        if (reducedMotion) {
            finishBurstAndRelease();
        } else {
            midFlightTimer.callback = finishBurstAndRelease;
            midFlightTimer.start();
        }
    }

    function afterRelease(): void {
        check(!win.visible, "hidden after the release");
        check(!win.anchors.left && win.implicitWidth === 1 && win.implicitHeight === 1, "1x1 while hidden");
        check(windows().length === 1, "kept for the next drag");
        const payload = {
            assertions: assertions,
            reducedMotion: reducedMotion,
            retargetDuration: win.retargetDuration,
            fadeFastDuration: win.fadeFastDuration,
            fadeReleaseDuration: win.fadeReleaseDuration,
            observedFadeInMs: observedFadeInMs,
            observedRetargetMs: observedRetargetMs,
            observedReleaseFadeMs: observedReleaseFadeMs
        };
        // Drop the singleton's reference before the fixture-owned backend goes.
        Tiling.backend = null;
        console.log("CAELESTIA_DRAG_PREVIEW_PASS " + JSON.stringify(payload));
        Qt.quit();
    }
}
