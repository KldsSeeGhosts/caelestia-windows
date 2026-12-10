pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.services
import "QuotaLogic.js" as Logic

// One Priority limit as a list row: a 44 dp ring gauge round the provider's
// mark or initials, the window (14 medium) over the provider, account and plan
// (12, muted), and on the right what is left in its severity colour over the
// reset. Rows of one group join into a list: 24 dp corners at its ends, 6 dp
// between rows.
Rectangle {
    id: root
    objectName: "quotaPriorityRow"

    required property var entry
    required property double nowMs
    property url logo
    property string providerLabel: ""
    property string accountLabel: ""
    property string planLabel: ""
    property string family: ""
    property bool first: true
    property bool last: true
    readonly property var limit: entry.limit
    readonly property var remaining: entry.remaining
    readonly property bool usedUp: Logic.isUsedUp(remaining)
    readonly property string reset: Logic.resetShort(limit.resetsAt, nowMs)
    readonly property color colour: entry.severity === "critical" ? Colours.paletteFor(Config.screen).m3error
        : entry.severity === "warning" ? Colours.paletteFor(Config.screen).m3tertiary : Colours.paletteFor(Config.screen).m3primary

    implicitHeight: 64
    topLeftRadius: first ? 24 : 6
    topRightRadius: first ? 24 : 6
    bottomLeftRadius: last ? 24 : 6
    bottomRightRadius: last ? 24 : 6
    color: Colours.paletteFor(Config.screen).m3surfaceContainer
    Accessible.role: Accessible.StaticText
    Accessible.name: [providerLabel, accountLabel, Logic.title(limit),
        usedUp ? qsTr("used up") : qsTr("%1 percent left").arg(Math.round(remaining * 100)),
        reset ? qsTr("resets in %1").arg(Logic.resetSpoken(limit.resetsAt, nowMs)) : ""].filter(s => s).join(", ")

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 16
        spacing: 12

        QuotaGauge {
            Layout.preferredWidth: 44
            Layout.preferredHeight: 44
            remaining: root.remaining
            showText: false
            QuotaLogo {
                anchors.centerIn: parent
                implicitWidth: 20
                implicitHeight: 20
                source: root.logo
                fallback: root.providerLabel
                textColour: Colours.paletteFor(Config.screen).m3onSurface
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 2
            StyledText {
                objectName: "quotaPriorityTitle"
                Layout.fillWidth: true
                text: Logic.title(root.limit)
                elide: Text.ElideRight
                color: Colours.paletteFor(Config.screen).m3onSurface
                font.family: root.family
                font.pixelSize: 14
                font.weight: Font.Medium
            }
            StyledText {
                objectName: "quotaPriorityAccount"
                Layout.fillWidth: true
                text: [root.providerLabel, root.accountLabel, root.planLabel].filter(s => s).join(" · ")
                elide: Text.ElideMiddle
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font.family: root.family
                font.pixelSize: 12
            }
        }
        ColumnLayout {
            spacing: 2
            StyledText {
                objectName: "quotaMeterLeft"
                Layout.alignment: Qt.AlignRight
                text: root.usedUp ? qsTr("Used up") : qsTr("%1% left").arg(Math.round(root.remaining * 100))
                color: root.colour
                font.family: root.family
                font.pixelSize: 13
                font.weight: Font.Medium
                font.features: ({"tnum": 1})
            }
            StyledText {
                objectName: "quotaMeterReset"
                Layout.alignment: Qt.AlignRight
                visible: root.reset !== ""
                text: root.reset === "soon" ? qsTr("soon") : root.usedUp ? qsTr("back in %1").arg(root.reset) : root.reset
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font.family: root.family
                font.pixelSize: 12
                font.features: ({"tnum": 1})
            }
        }
    }
}
