pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Caelestia.Config
import qs.components
import qs.services

// One provider in the drawer: its mark, name and account count over its pooled
// limits, two to a row. Activating the heading opens the accounts and spend
// underneath, which `details` supplies.
Item {
    id: root
    objectName: "quotaSection"

    required property string provider
    required property string label
    // QuotaLogic.pooledLimits(), already cut to what the closed block shows.
    required property var pools
    required property double nowMs
    property string note: ""
    property string problem: ""
    property var logoSources: []
    property string family: ""
    property bool first: false
    property bool expanded: false
    // No account can take a request: the figures are kept but drawn faint.
    property bool faint: false
    property Component details: null

    readonly property int columnGap: 18
    readonly property int headerHeight: 32
    readonly property int limitHeight: 50
    readonly property int rowGap: 6
    readonly property bool wide: pools.length === 1
    readonly property int rows: Math.ceil(pools.length / 2)

    signal toggled()
    signal limitHover(Item anchor, var pool, bool active)
    signal controlFocused(Item control)

    implicitHeight: detailLoader.y + detailLoader.height + 8
    height: implicitHeight

    Rectangle {
        visible: !root.first
        width: parent.width
        height: 1
        color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, Colours.light ? 0.5 : 0.35)
    }

    AbstractButton {
        id: heading
        objectName: "quotaProviderHeading"
        y: 6
        width: parent.width
        height: root.headerHeight
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        Accessible.role: Accessible.Button
        Accessible.name: [root.label, root.note, root.expanded ? qsTr("hide accounts") : qsTr("show accounts")].filter(s => s).join(", ")
        onClicked: root.toggled()
        onActiveFocusChanged: if (activeFocus) root.controlFocused(root)
        Keys.onReturnPressed: heading.click()
        Keys.onEnterPressed: heading.click()

        background: Rectangle {
            anchors.fill: parent
            anchors.leftMargin: -6
            anchors.rightMargin: -6
            radius: Tokens.rounding.small
            color: Qt.alpha(Colours.paletteFor(Config.screen).m3onSurface, heading.down ? 0.1 : heading.hovered ? 0.06 : 0)
            border.width: heading.visualFocus ? 2 : 0
            border.color: Colours.paletteFor(Config.screen).m3primary
        }
        contentItem: Item {
            QuotaLogo {
                id: logo
                objectName: "quotaProviderLogo"
                anchors.verticalCenter: parent.verticalCenter
                width: 18
                height: 18
                implicitWidth: 18
                implicitHeight: 18
                sources: root.logoSources
                fallback: root.label
                family: root.family
                textColour: Colours.paletteFor(Config.screen).m3onSurface
            }
            StyledText {
                objectName: "quotaProviderName"
                anchors.left: logo.right
                anchors.leftMargin: 9
                anchors.right: noteText.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: root.label
                elide: Text.ElideRight
                color: Colours.paletteFor(Config.screen).m3onSurface
                font.family: root.family
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            StyledText {
                id: noteText
                objectName: "quotaProviderNote"
                anchors.right: chevron.left
                anchors.rightMargin: 2
                anchors.verticalCenter: parent.verticalCenter
                text: root.note
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font.family: root.family
                font.pixelSize: 12
            }
            MaterialIcon {
                id: chevron
                objectName: "quotaProviderChevron"
                anchors.right: parent.right
                anchors.rightMargin: -3
                anchors.verticalCenter: parent.verticalCenter
                text: "expand_more"
                rotation: root.expanded ? 180 : 0
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                fontStyle: Tokens.font.icon.builders.small.scale(0.9).build()
                Accessible.ignored: true
                Behavior on rotation {
                    Anim {}
                }
            }
        }
    }

    Item {
        id: limits
        y: heading.y + heading.height + 2
        width: parent.width
        height: Math.max(0, root.rows * (root.limitHeight + root.rowGap) - root.rowGap)
        opacity: root.faint ? 0.5 : 1
        Repeater {
            model: root.pools.length
            delegate: QuotaLimit {
                required property int index
                x: index % 2 ? width + root.columnGap : 0
                y: Math.floor(index / 2) * (root.limitHeight + root.rowGap)
                width: root.wide ? limits.width : (limits.width - root.columnGap) / 2
                pool: root.pools[index] ?? ({ label: "", title: "", segments: [], remaining: null, severity: "normal", next: null })
                nowMs: root.nowMs
                provider: root.label
                family: root.family
                onDetailHover: (anchor, active) => root.limitHover(anchor, pool, active)
            }
        }
    }

    Item {
        id: problemLine
        objectName: "quotaProblem"
        readonly property bool shown: root.problem !== "" && !root.expanded
        visible: shown
        y: limits.y + limits.height
        width: parent.width
        height: shown ? problemText.implicitHeight + 4 : 0
        Accessible.role: Accessible.StaticText
        Accessible.name: root.problem
        MaterialIcon {
            id: problemIcon
            text: "warning"
            fill: 1
            color: Colours.paletteFor(Config.screen).m3tertiary
            fontStyle: Tokens.font.icon.builders.small.scale(0.75).build()
            Accessible.ignored: true
        }
        StyledText {
            id: problemText
            anchors.left: problemIcon.right
            anchors.leftMargin: 6
            anchors.right: parent.right
            text: root.problem
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            color: Colours.paletteFor(Config.screen).m3onSurface
            font.family: root.family
            font.pixelSize: 12
        }
    }

    Loader {
        id: detailLoader
        y: problemLine.y + problemLine.height + (active ? 4 : 0)
        width: parent.width
        height: item ? item.implicitHeight : 0
        active: root.expanded
        sourceComponent: root.details
    }
}
