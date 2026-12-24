pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.services

// Windows-only preview of where a dragged tiled window will land. The tiler
// plans the drop from the cursor on every move of the window and publishes
// the result on `Tiling` (TilingService.qml); this draws exactly that: the
// plate where the dragged window lands, a marker on it saying what the
// release does (swap, split, or move to this monitor) and, when exactly one
// other tile moves, a ghost where that one goes. A drop that changes nothing
// draws nothing. Nothing here decides the drop; it only reads the plan.
//
// One click-through overlay per screen, because screens can differ in DPI.
// It is created on the first drag on its screen, kept afterwards, and is a
// hidden 1x1 window between drags.
Scope {
    id: root

    // Older backends have no drop plan; tiling off has no drags.
    readonly property bool supported: Tiling.backendEnabled && typeof Tiling.dragActive === "boolean"
    readonly property alias screens: perScreen

    Variants {
        id: perScreen

        model: root.supported ? Quickshell.screens : []

        Scope {
            id: screenScope

            required property ShellScreen modelData
            readonly property bool here: Tiling.dragActive && Tiling.dragScreen === modelData.name
            readonly property var window: loader.item
            property bool used: false

            onHereChanged: if (here) used = true

            LazyLoader {
                id: loader

                active: screenScope.used

                StyledWindow {
                    id: win

                    readonly property bool drawing: screenScope.here
                        && (Tiling.dragMode === "swap" || Tiling.dragMode === "insert" || Tiling.dragMode === "move")
                        && Tiling.dragLanding.width > 0
                    readonly property bool ghostDrawn: drawing && Tiling.dragDisplaced.width > 0
                    // Keep transitions snappy and proportional to the user's animation
                    // scale (0 under reduced motion) so fast retargets do not lag.
                    readonly property int retargetDuration: Math.round(Tokens.anim.durations.small * 0.4)
                    readonly property int fadeFastDuration: Math.round(Tokens.anim.durations.expressiveFastEffects * 0.5)
                    readonly property int fadeReleaseDuration: Math.round(Tokens.anim.durations.expressiveDefaultEffects * 0.5)
                    property rect landing
                    property rect displaced
                    property bool hasGhost
                    property string mode
                    property bool _plateArmed: false
                    property bool _ghostArmed: false
                    property bool _releaseFade: false

                    // An insert's side is where the plate lies against the one
                    // tile it splits; without that ghost the split is shown plain.
                    function markerGlyph(): string {
                        if (mode === "swap")
                            return "swap_horiz";
                        if (mode === "move")
                            return "move_item";
                        if (!hasGhost)
                            return "splitscreen_add";
                        const dx = (landing.x + landing.width / 2) - (displaced.x + displaced.width / 2);
                        const dy = (landing.y + landing.height / 2) - (displaced.y + displaced.height / 2);
                        if (Math.abs(dx) >= Math.abs(dy))
                            return dx < 0 ? "splitscreen_left" : "splitscreen_right";
                        return dy < 0 ? "splitscreen_top" : "splitscreen_bottom";
                    }

                    screen: screenScope.modelData
                    name: "tiling-drop-preview"
                    visible: drawing || drops.opacity > 0
                    mask: Region {}
                    exclusionMode: ExclusionMode.Ignore
                    WlrLayershell.layer: WlrLayer.Overlay
                    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

                    // Full screen only while it draws; 1x1 when hidden.
                    anchors.top: visible
                    anchors.bottom: visible
                    anchors.left: visible
                    anchors.right: visible
                    implicitWidth: 1
                    implicitHeight: 1

                    // Hold the last plan through the fade after a release. Updating all
                    // fields from one guarded helper avoids QML Binding evaluation-order
                    // races when `dragActive` clears `dragDisplaced` before `drawing`.
                    function hasValidPlan(): bool {
                        return Tiling.dragActive
                            && Tiling.dragScreen === screenScope.modelData.name
                            && (Tiling.dragMode === "swap" || Tiling.dragMode === "insert" || Tiling.dragMode === "move")
                            && Tiling.dragLanding.width > 0;
                    }

                    function syncPlan(): void {
                        if (!hasValidPlan())
                            return;
                        const nextGhost = Tiling.dragDisplaced.width > 0;
                        landing = Tiling.dragLanding;
                        mode = Tiling.dragMode;
                        hasGhost = nextGhost;
                        if (nextGhost)
                            displaced = Tiling.dragDisplaced;
                    }

                    Connections {
                        target: Tiling

                        function onDragActiveChanged(): void { win.syncPlan(); }
                        function onDragModeChanged(): void { win.syncPlan(); }
                        function onDragScreenChanged(): void { win.syncPlan(); }
                        function onDragLandingChanged(): void { win.syncPlan(); }
                        function onDragDisplacedChanged(): void { win.syncPlan(); }
                    }

                    function armPlate(): void {
                        if (drawing)
                            _plateArmed = true;
                    }

                    function armGhost(): void {
                        if (ghostDrawn)
                            _ghostArmed = true;
                    }

                    function applyPlate(target: rect, smooth: bool): void {
                        plateAnim.stop();
                        if (!smooth || retargetDuration <= 0
                                || (plate.x === target.x && plate.y === target.y
                                    && plate.width === target.width && plate.height === target.height)) {
                            plate.x = target.x;
                            plate.y = target.y;
                            plate.width = target.width;
                            plate.height = target.height;
                            return;
                        }
                        plateXAnim.to = target.x;
                        plateYAnim.to = target.y;
                        plateWAnim.to = target.width;
                        plateHAnim.to = target.height;
                        plateAnim.start();
                    }

                    function applyGhost(target: rect, smooth: bool): void {
                        ghostAnim.stop();
                        if (!smooth || retargetDuration <= 0
                                || (ghost.x === target.x && ghost.y === target.y
                                    && ghost.width === target.width && ghost.height === target.height)) {
                            ghost.x = target.x;
                            ghost.y = target.y;
                            ghost.width = target.width;
                            ghost.height = target.height;
                            return;
                        }
                        ghostXAnim.to = target.x;
                        ghostYAnim.to = target.y;
                        ghostWAnim.to = target.width;
                        ghostHAnim.to = target.height;
                        ghostAnim.start();
                    }

                    // Started from the change handler, which runs after the drag
                    // state settled, so a release always gets the slower fade.
                    function fadeTo(shown: bool): void {
                        fader.stop();
                        win._releaseFade = !shown && !Tiling.dragActive;
                        const duration = win._releaseFade ? win.fadeReleaseDuration : win.fadeFastDuration;
                        if (duration <= 0) {
                            drops.opacity = shown ? 1 : 0;
                            return;
                        }
                        fader.to = shown ? 1 : 0;
                        fader.start();
                    }

                    onLandingChanged: applyPlate(landing, _plateArmed && drops.opacity > 0)
                    onDisplacedChanged: applyGhost(displaced, _ghostArmed && drops.opacity > 0)
                    onDrawingChanged: {
                        if (drawing) {
                            syncPlan();
                            applyPlate(landing, false);
                            if (hasGhost)
                                applyGhost(displaced, false);
                            Qt.callLater(armPlate);
                            if (ghostDrawn)
                                Qt.callLater(armGhost);
                        } else {
                            _plateArmed = false;
                            _ghostArmed = false;
                            // Lock onto the latest plan before fading out so a mid-animation
                            // release or cancel never lingers on stale in-between geometry.
                            applyPlate(landing, false);
                            if (hasGhost)
                                applyGhost(displaced, false);
                            else
                                ghostAnim.stop();
                        }
                        fadeTo(drawing);
                    }
                    onGhostDrawnChanged: {
                        if (ghostDrawn) {
                            syncPlan();
                            applyGhost(displaced, false);
                            Qt.callLater(armGhost);
                        } else {
                            _ghostArmed = false;
                            ghostAnim.stop();
                        }
                    }
                    Component.onCompleted: {
                        syncPlan();
                        applyPlate(landing, false);
                        if (hasGhost)
                            applyGhost(displaced, false);
                        if (drawing) {
                            fadeTo(true);
                            Qt.callLater(armPlate);
                        }
                        if (ghostDrawn)
                            Qt.callLater(armGhost);
                    }

                    NumberAnimation {
                        id: fader

                        target: drops
                        property: "opacity"
                        duration: win._releaseFade ? win.fadeReleaseDuration : win.fadeFastDuration
                        easing: win._releaseFade ? Tokens.anim.expressiveDefaultEffects : Tokens.anim.expressiveFastEffects
                    }

                    ParallelAnimation {
                        id: plateAnim

                        NumberAnimation { id: plateXAnim; target: plate; property: "x"; duration: win.retargetDuration; easing: Tokens.anim.standardDecel }
                        NumberAnimation { id: plateYAnim; target: plate; property: "y"; duration: win.retargetDuration; easing: Tokens.anim.standardDecel }
                        NumberAnimation { id: plateWAnim; target: plate; property: "width"; duration: win.retargetDuration; easing: Tokens.anim.standardDecel }
                        NumberAnimation { id: plateHAnim; target: plate; property: "height"; duration: win.retargetDuration; easing: Tokens.anim.standardDecel }
                    }

                    ParallelAnimation {
                        id: ghostAnim

                        NumberAnimation { id: ghostXAnim; target: ghost; property: "x"; duration: win.retargetDuration; easing: Tokens.anim.standardDecel }
                        NumberAnimation { id: ghostYAnim; target: ghost; property: "y"; duration: win.retargetDuration; easing: Tokens.anim.standardDecel }
                        NumberAnimation { id: ghostWAnim; target: ghost; property: "width"; duration: win.retargetDuration; easing: Tokens.anim.standardDecel }
                        NumberAnimation { id: ghostHAnim; target: ghost; property: "height"; duration: win.retargetDuration; easing: Tokens.anim.standardDecel }
                    }

                    Item {
                        id: drops

                        anchors.fill: parent
                        opacity: 0

                        Rectangle {
                            id: ghost

                            objectName: "tilingDropGhost"
                            visible: win.hasGhost
                            color: "transparent"
                            radius: Tokens.rounding.medium
                            border.width: 1.5
                            border.color: Qt.alpha(Colours.paletteFor(Config.screen).m3onSurfaceVariant, 0.5)
                        }

                        Rectangle {
                            id: plate

                            objectName: "tilingDropPlate"
                            color: Qt.alpha(Colours.paletteFor(Config.screen).m3primary, 0.14)
                            radius: Tokens.rounding.medium
                            border.width: 2
                            border.color: Qt.alpha(Colours.paletteFor(Config.screen).m3primary, 0.9)

                            // What the release does: swap, split on a side, or move.
                            // Keep the badge centered in the on-screen intersection so
                            // partially off-screen scrolling columns do not clip it.
                            StyledRect {
                                id: marker

                                objectName: "tilingDropMarker"

                                readonly property string glyph: win.markerGlyph()
                                readonly property bool clampToScreen: drops.width > 1 && drops.height > 1
                                readonly property real visibleLeft: clampToScreen ? Math.max(0, plate.x) : plate.x
                                readonly property real visibleRight: clampToScreen
                                    ? Math.min(drops.width, plate.x + plate.width) : plate.x + plate.width
                                readonly property real visibleTop: clampToScreen ? Math.max(0, plate.y) : plate.y
                                readonly property real visibleBottom: clampToScreen
                                    ? Math.min(drops.height, plate.y + plate.height) : plate.y + plate.height
                                readonly property real visibleWidth: Math.max(0, visibleRight - visibleLeft)
                                readonly property real visibleHeight: Math.max(0, visibleBottom - visibleTop)

                                x: Math.round((visibleLeft + visibleRight) / 2 - plate.x - width / 2)
                                y: Math.round((visibleTop + visibleBottom) / 2 - plate.y - height / 2)
                                implicitWidth: icon.implicitHeight + Tokens.padding.large * 2
                                implicitHeight: implicitWidth
                                visible: visibleWidth >= implicitWidth * 2 && visibleHeight >= implicitHeight * 2
                                radius: Tokens.rounding.full
                                color: Colours.paletteFor(Config.screen).m3primary

                                MaterialIcon {
                                    id: icon

                                    objectName: "tilingDropMarkerIcon"
                                    anchors.centerIn: parent
                                    animate: false
                                    text: marker.glyph
                                    color: Colours.paletteFor(Config.screen).m3onPrimary
                                    fontStyle: Tokens.font.icon.large
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
