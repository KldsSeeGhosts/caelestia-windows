pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.services
import "QuotaLogic.js" as Logic

// One Priority limit row: leads with the actual untinted provider icon plus
// provider and account identity, followed by the limit name, remaining figure
// and time to reset, over a slim 5 dp severity bar.
Item {
    id: root
    objectName: "quotaPriorityRow"

    required property var entry
    required property double nowMs
    property var logoSources: []
    property url logo
    property url logoAlt
    property string providerLabel: ""
    property string accountLabel: ""
    property string planLabel: ""
    property string family: ""
    property bool first: true
    property bool last: true
    property Item boundsItem: root

    readonly property var limit: entry.limit
    readonly property var remaining: entry.remaining
    readonly property bool usedUp: Logic.isUsedUp(remaining)
    readonly property string reset: Logic.resetShort(limit.resetsAt, nowMs)
    readonly property string severity: usedUp ? "critical" : entry.severity
    readonly property color colour: severity === "critical" ? Colours.paletteFor(Config.screen).m3error
        : severity === "warning" ? Colours.paletteFor(Config.screen).m3tertiary : Colours.paletteFor(Config.screen).m3primary
    readonly property string identityText: accountLabel && accountLabel !== providerLabel
        ? providerLabel + " · " + accountLabel
        : (providerLabel || accountLabel)

    implicitHeight: rowColumn.implicitHeight + 20
    height: implicitHeight
    Accessible.role: Accessible.StaticText
    Accessible.name: [providerLabel, accountLabel, planLabel, Logic.title(limit),
        usedUp ? qsTr("used up") : qsTr("%1 percent left").arg(Math.round(remaining * 100)),
        reset ? qsTr("resets in %1").arg(Logic.resetSpoken(limit.resetsAt, nowMs)) : ""].filter(s => s).join(", ")

    Rectangle {
        visible: !root.first
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        height: 1
        color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, Colours.light ? 0.45 : 0.30)
    }

    ColumnLayout {
        id: rowColumn
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        anchors.topMargin: 10
        spacing: 5

        // Lead with actual provider icon + provider and account identity.
        RowLayout {
            id: identityRow
            Layout.fillWidth: true
            spacing: 8

            TextMetrics {
                id: identityMetrics
                font.family: root.family
                font.pixelSize: 14
                font.weight: Font.Medium
                text: root.identityText
            }
            TextMetrics {
                id: planMetrics
                font.family: root.family
                font.pixelSize: 12
                text: root.planLabel
            }

            QuotaLogo {
                objectName: "quotaPriorityLogo"
                Layout.preferredWidth: 20
                Layout.preferredHeight: 20
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 20
                implicitHeight: 20
                tinted: false
                sources: root.logoSources
                source: root.logo
                altSource: root.logoAlt
                fallback: root.providerLabel
                family: root.family
                textColour: Colours.paletteFor(Config.screen).m3onSurface
            }

            StyledText {
                id: identityLabel
                objectName: "quotaPriorityAccount"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignVCenter
                text: root.identityText
                elide: Text.ElideMiddle
                color: Colours.paletteFor(Config.screen).m3onSurface
                font.family: root.family
                font.pixelSize: 14
                font.weight: Font.Medium
            }

            StyledText {
                objectName: "quotaPriorityPlan"
                readonly property real availableForText: Math.max(0, identityRow.width - 28)
                readonly property bool hasDistinctPlan: root.planLabel !== "" && root.planLabel !== root.accountLabel && root.planLabel !== root.providerLabel
                visible: hasDistinctPlan && (root.width >= 270 || identityMetrics.width + Math.min(planMetrics.width, 64) + 8 <= availableForText)
                Layout.alignment: Qt.AlignVCenter
                Layout.maximumWidth: root.width < 270 ? 64 : 84
                text: root.planLabel
                elide: Text.ElideRight
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font.family: root.family
                font.pixelSize: 12
            }
        }

        // Limit name, remaining percentage/status and reset countdown.
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            StyledText {
                id: limitTitle
                objectName: "quotaPriorityTitle"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: Logic.title(root.limit)
                elide: Text.ElideRight
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font.family: root.family
                font.pixelSize: 13
            }

            StyledText {
                objectName: "quotaMeterLeft"
                text: root.usedUp ? qsTr("Used up") : qsTr("%1% left").arg(Math.round(root.remaining * 100))
                color: root.colour
                font.family: root.family
                font.pixelSize: 13
                font.weight: Font.DemiBold
                font.features: ({"tnum": 1})
            }

            StyledText {
                objectName: "quotaMeterReset"
                visible: root.reset !== ""
                text: root.reset === "soon" ? qsTr("soon") : root.usedUp ? qsTr("back in %1").arg(root.reset) : root.reset
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font.family: root.family
                font.pixelSize: 12
                font.features: ({"tnum": 1})
            }
        }

        QuotaBar {
            objectName: "quotaPriorityBar"
            Layout.fillWidth: true
            Layout.preferredHeight: 5
            height: 5
            fraction: root.remaining
            severity: root.severity
        }
    }

    HoverHandler { id: rowHover }
    QuotaToolTip {
        visible: rowHover.hovered && (limitTitle.truncated || identityLabel.truncated)
        text: [root.identityText, root.planLabel, Logic.title(root.limit)].filter(s => s).join(" · ")
        boundsItem: root.boundsItem
        family: root.family
    }
}
