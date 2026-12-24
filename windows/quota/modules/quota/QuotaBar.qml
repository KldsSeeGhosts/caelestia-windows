import QtQuick
import Caelestia.Config
import qs.components
import qs.services

// A window's share left as a slim proportional horizontal meter: a calm neutral
// capsule track with a rounded fill in the severity colour. Missing (null) draws
// only a dimmed empty track, distinct from 0%.
Item {
    id: root

    // 0..1 to draw, or null when CPA reported nothing.
    property var fraction: null
    property string severity: "normal"
    // Skip animating the initial layout pass so meters paint at their real
    // share immediately when the drawer opens or switches views.
    property bool ready: false
    readonly property real filled: fraction === null || fraction <= 0 ? 0
        : Math.max(height, Math.round(width * Math.min(1, fraction)))
    readonly property color colour: severity === "critical" ? Colours.paletteFor(Config.screen).m3error
        : severity === "warning" ? Colours.paletteFor(Config.screen).m3tertiary : Colours.paletteFor(Config.screen).m3primary

    function markReady(): void {
        ready = true;
    }

    implicitHeight: 5
    Component.onCompleted: Qt.callLater(root.markReady)

    Rectangle {
        objectName: "quotaBarTrack"
        anchors.fill: parent
        radius: height / 2
        color: Qt.alpha(Colours.paletteFor(Config.screen).m3onSurface, Colours.light ? 0.11 : 0.13)
        opacity: root.fraction === null ? 0.5 : 1
    }
    Rectangle {
        objectName: "quotaBarFill"
        visible: root.filled > 0
        width: root.filled
        height: root.height
        radius: height / 2
        color: root.colour
        Behavior on width {
            enabled: root.ready && root.visible
            Anim {}
        }
    }
}
