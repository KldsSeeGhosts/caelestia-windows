pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.services
import "QuotaLogic.js" as Logic

// One window of an account: the window's name, what is left (in its severity
// colour) and the reset on one line, the share left as a bar under them. A
// used-up window says so, says when it is back, and fades a little.
Item {
    id: root
    objectName: "quotaMeter"

    required property var limit
    required property double nowMs
    property string provider: ""
    property string family: ""
    readonly property var remaining: Logic.remaining(limit)
    readonly property string label: Logic.title(limit)
    readonly property string reset: Logic.resetShort(limit.resetsAt, nowMs)
    readonly property string severity: Logic.severity(remaining)
    readonly property bool usedUp: Logic.isUsedUp(remaining)

    implicitHeight: line.implicitHeight + 6 + bar.implicitHeight
    opacity: usedUp ? 0.75 : 1
    Accessible.role: Accessible.StaticText
    Accessible.name: [provider, label,
        remaining === null ? qsTr("not reported") : usedUp ? qsTr("used up") : qsTr("%1 percent left").arg(Math.round(remaining * 100)),
        reset ? qsTr("resets in %1").arg(Logic.resetSpoken(limit.resetsAt, nowMs)) : ""].filter(s => s).join(", ")

    function severityColour(level: string): color {
        return level === "critical" ? Colours.paletteFor(Config.screen).m3error
            : level === "warning" ? Colours.paletteFor(Config.screen).m3tertiary : Colours.paletteFor(Config.screen).m3primary;
    }
    // The other reading of the reset: a clock time today, a weekday and hour
    // within a week, else the date.
    function resetClock(resetAt: string): string {
        const d = new Date(resetAt);
        if (!Number.isFinite(d.getTime()))
            return "";
        const now = new Date(root.nowMs);
        const days = Math.round((new Date(d.getFullYear(), d.getMonth(), d.getDate()) - new Date(now.getFullYear(), now.getMonth(), now.getDate())) / 86400000);
        if (days <= 0)
            return Qt.formatTime(d, "h:mm AP");
        if (days < 7)
            return Qt.formatDateTime(d, "ddd h AP");
        return Qt.formatDate(d, "MMM d");
    }

    RowLayout {
        id: line
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 8

        StyledText {
            id: meterLabel
            objectName: "quotaMeterLabel"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.label
            elide: Text.ElideRight
            color: Colours.paletteFor(Config.screen).m3onSurface
            font.family: root.family
            font.pixelSize: 13
            HoverHandler { id: labelHover }
            QuotaToolTip {
                visible: labelHover.hovered && meterLabel.truncated
                text: root.label
                boundsItem: root
                family: root.family
            }
        }
        // The figure reads what is left; hovering it gives the other reading.
        StyledText {
            id: valueText
            objectName: "quotaMeterLeft"
            text: root.remaining === null ? qsTr("Not reported")
                : root.usedUp ? qsTr("Used up") : qsTr("%1% left").arg(Math.round(root.remaining * 100))
            color: root.remaining === null ? Colours.paletteFor(Config.screen).m3onSurfaceVariant : root.severityColour(root.usedUp ? "critical" : root.severity)
            font.family: root.family
            font.pixelSize: 13
            font.weight: Font.Medium
            font.features: ({"tnum": 1})
            HoverHandler { id: valueHover }
            QuotaToolTip {
                visible: valueHover.hovered && root.remaining !== null
                text: qsTr("%1% used").arg(100 - Math.round(root.remaining * 100))
                boundsItem: root
                family: root.family
            }
        }
        StyledText {
            id: resetText
            objectName: "quotaMeterReset"
            visible: root.reset !== ""
            text: root.reset === "soon" ? qsTr("soon") : root.usedUp ? qsTr("back in %1").arg(root.reset) : root.reset
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            font.family: root.family
            font.pixelSize: 12
            font.features: ({"tnum": 1})
            HoverHandler { id: resetHover }
            QuotaToolTip {
                visible: resetHover.hovered && root.reset !== "soon"
                text: root.resetClock(root.limit.resetsAt || "")
                boundsItem: root
                family: root.family
            }
        }
    }
    QuotaBar {
        id: bar
        objectName: "quotaBar"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        fraction: root.remaining
        severity: root.usedUp ? "critical" : root.severity
    }
}
