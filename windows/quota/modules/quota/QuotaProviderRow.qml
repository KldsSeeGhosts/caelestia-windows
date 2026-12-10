pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Caelestia.Config
import qs.components
import qs.services
import "QuotaLogic.js" as Logic

// A provider's header in All Usage: its mark (or initials) on a tonal disc,
// the provider over its accounts and plans, up to two ring gauges (the most
// any account has left in each window) captioned with the window, and a
// chevron. Activating it opens the provider's accounts and spend below it
// (Content owns that part).
AbstractButton {
    id: root
    objectName: "quotaProviderRow"

    // QuotaLogic.providerSummary
    required property var summary
    required property double nowMs
    property string label: ""
    property string subtitle: ""
    property string provider: ""
    property url logo
    property url logoAlt
    property string notice: ""
    property bool noticeOld: false
    property bool expanded: false
    property string family: ""
    property Item boundsItem: root

    readonly property color muted: Colours.paletteFor(Config.screen).m3onSurfaceVariant

    implicitHeight: Math.max(76, implicitContentHeight + topPadding + bottomPadding)
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    padding: 0
    topPadding: 8
    bottomPadding: 8
    leftPadding: 16
    rightPadding: 12
    Accessible.role: Accessible.Button
    Accessible.name: [label, subtitle].concat(summary.columns.map(c => c.remaining === null
            ? qsTr("%1 not reported").arg(c.title)
            : qsTr("%1 %2 percent left").arg(c.title).arg(Math.round(c.remaining * 100))
              + (Logic.resetShort(c.resetsAt, nowMs) ? ", " + qsTr("resets in %1").arg(Logic.resetSpoken(c.resetsAt, nowMs)) : "")),
        notice, expanded ? qsTr("expanded") : qsTr("collapsed")).filter(s => s).join(", ")
    Keys.onReturnPressed: root.click()
    Keys.onEnterPressed: root.click()

    background: Rectangle {
        topLeftRadius: Tokens.rounding.extraLarge
        topRightRadius: Tokens.rounding.extraLarge
        bottomLeftRadius: root.expanded ? Tokens.rounding.small : Tokens.rounding.extraLarge
        bottomRightRadius: root.expanded ? Tokens.rounding.small : Tokens.rounding.extraLarge
        color: Qt.alpha(Colours.paletteFor(Config.screen).m3onSurface, root.down ? 0.1 : root.hovered ? 0.06 : 0)
        border.width: root.visualFocus ? 2 : 0
        border.color: Colours.paletteFor(Config.screen).m3primary
        Behavior on color {
            CAnim {}
        }
    }

    contentItem: RowLayout {
        spacing: 12

        Rectangle {
            objectName: "quotaProviderMark"
            Layout.preferredWidth: 44
            Layout.preferredHeight: 44
            radius: 22
            color: Colours.paletteFor(Config.screen).m3secondaryContainer
            Accessible.ignored: true
            QuotaLogo {
                objectName: "quotaProviderLogo"
                anchors.centerIn: parent
                implicitWidth: 22
                implicitHeight: 22
                tinted: false
                source: root.logo
                altSource: root.logoAlt
                fallback: root.label
                textColour: Colours.paletteFor(Config.screen).m3onSecondaryContainer
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 2
            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                StyledText {
                    objectName: "quotaProviderName"
                    Layout.minimumWidth: 0
                    Layout.fillWidth: !noticeGlyph.visible
                    text: root.label
                    elide: Text.ElideRight
                    color: Colours.paletteFor(Config.screen).m3onSurface
                    font.family: root.family
                    font.pixelSize: 16
                    font.weight: Font.Medium
                }
                MaterialIcon {
                    id: noticeGlyph
                    objectName: "quotaNotice"
                    visible: root.notice !== ""
                    text: root.noticeOld ? "schedule" : "warning"
                    fill: root.noticeOld ? 0 : 1
                    color: root.noticeOld ? root.muted : Colours.paletteFor(Config.screen).m3tertiary
                    fontStyle: Tokens.font.icon.builders.small.scale(0.75).build()
                    Accessible.ignored: true
                    HoverHandler { id: noticeHover }
                    QuotaToolTip { visible: noticeHover.hovered; text: root.notice; boundsItem: root.boundsItem; family: root.family }
                }
                Item { Layout.fillWidth: noticeGlyph.visible }
            }
            StyledText {
                objectName: "quotaProviderPlan"
                Layout.fillWidth: true
                visible: text !== ""
                text: root.subtitle
                elide: Text.ElideRight
                color: root.muted
                font.family: root.family
                font.pixelSize: 12
            }
        }

        Repeater {
            model: root.summary.columns
            delegate: Column {
                id: figure
                required property var modelData
                readonly property string reset: Logic.resetShort(modelData.resetsAt, root.nowMs)
                objectName: "quotaProviderFigure"
                spacing: 2
                QuotaGauge {
                    objectName: "quotaProviderGauge"
                    anchors.horizontalCenter: parent.horizontalCenter
                    remaining: figure.modelData.remaining
                    family: root.family
                }
                StyledText {
                    objectName: "quotaProviderWindow"
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(implicitWidth, 52)
                    horizontalAlignment: Text.AlignHCenter
                    text: Logic.shortTitle(figure.modelData)
                    elide: Text.ElideRight
                    color: root.muted
                    font.family: root.family
                    font.pixelSize: 11
                }
                HoverHandler { id: figureHover }
                QuotaToolTip {
                    visible: figureHover.hovered && figure.modelData.remaining !== null
                    text: qsTr("%1: %2% used").arg(figure.modelData.title).arg(100 - Math.round(figure.modelData.remaining * 100))
                        + (figure.reset ? " · " + (figure.reset === "soon" ? qsTr("resets soon") : qsTr("resets in %1").arg(figure.reset)) : "")
                    boundsItem: root.boundsItem
                    family: root.family
                }
            }
        }
        MaterialIcon {
            objectName: "quotaProviderChevron"
            text: "expand_more"
            rotation: root.expanded ? 180 : 0
            color: root.muted
            fontStyle: Tokens.font.icon.builders.small.build()
            Accessible.ignored: true
            Behavior on rotation {
                Anim {
                    type: Anim.DefaultSpatial
                }
            }
        }
    }
}
