import QtQuick
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services
import "QuotaLogic.js" as Logic

// A window's share left as the shell's ring gauge: the dashboard's 270° arc
// (CircularProgress, open at the bottom) on the secondary-container track,
// coloured by severity, with the figure in the middle (or, with showText off,
// whatever the caller puts there). Purely visual: the row that holds it speaks for it.
Item {
    id: root
    objectName: "quotaGauge"

    // 0..1 left, or null when CPA reported nothing.
    property var remaining: null
    property int size: 44
    property int strokeWidth: 4
    // The figure inside, by default the share left.
    property string text: remaining === null ? "—" : Math.round(remaining * 100) + "%"
    property int textSize: 12
    property string family: ""
    property bool showText: true
    readonly property string severity: Logic.isUsedUp(remaining) ? "critical" : Logic.severity(remaining)
    readonly property color colour: severity === "critical" ? Colours.paletteFor(Config.screen).m3error
        : severity === "warning" ? Colours.paletteFor(Config.screen).m3tertiary : Colours.paletteFor(Config.screen).m3primary

    implicitWidth: size
    implicitHeight: size
    Accessible.ignored: true

    CircularProgress {
        objectName: "quotaGaugeArc"
        anchors.fill: parent
        implicitSize: root.size
        value: root.remaining === null ? 0 : root.remaining
        startAngle: 135
        sweepAngle: 270
        strokeWidth: root.strokeWidth
        spacing: Tokens.spacing.extraSmall
        fgColour: root.remaining === null || root.remaining <= 0 ? "transparent" : root.colour
        bgColour: Colours.paletteFor(Config.screen).m3secondaryContainer
    }
    StyledText {
        objectName: "quotaGaugeText"
        anchors.centerIn: parent
        visible: root.showText
        text: root.text
        color: root.remaining === null ? Colours.paletteFor(Config.screen).m3onSurfaceVariant : root.colour
        font.family: root.family
        font.pixelSize: root.textSize
        font.weight: Font.DemiBold
        font.features: ({"tnum": 1})
    }
}
