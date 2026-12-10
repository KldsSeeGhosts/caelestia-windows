import QtQuick
import Caelestia.Config
import qs.components
import qs.services

// A window's share left as the shell's linear progress: a 6 dp rounded fill
// in the severity colour, a gap, the secondary-container track for what is
// used, and the M3 stop dot at the end of the track.
Item {
    id: root

    // 0..1 to draw, or null when CPA reported nothing.
    property var fraction: null
    property string severity: "normal"
    readonly property int gap: 4
    readonly property real filled: fraction === null || fraction <= 0 ? 0
        : Math.max(height, Math.round(width * Math.min(1, fraction)))
    readonly property color colour: severity === "critical" ? Colours.paletteFor(Config.screen).m3error
        : severity === "warning" ? Colours.paletteFor(Config.screen).m3tertiary : Colours.paletteFor(Config.screen).m3primary

    implicitHeight: 6

    Rectangle {
        objectName: "quotaBarFill"
        width: root.filled
        height: root.height
        radius: height / 2
        color: root.colour
        Behavior on width {
            Anim {}
        }
    }
    Rectangle {
        objectName: "quotaBarTrack"
        readonly property real start: root.filled > 0 ? root.filled + root.gap : 0
        x: start
        width: Math.max(0, root.width - start)
        visible: width >= root.height
        height: root.height
        radius: height / 2
        color: Colours.paletteFor(Config.screen).m3secondaryContainer

        // The stop indicator: a dot in the fill colour where the track ends.
        Rectangle {
            objectName: "quotaBarStop"
            anchors.right: parent.right
            anchors.rightMargin: (parent.height - height) / 2
            anchors.verticalCenter: parent.verticalCenter
            width: 4
            height: 4
            radius: 2
            color: root.fraction === null ? Colours.paletteFor(Config.screen).m3onSurfaceVariant : root.colour
        }
    }
}
