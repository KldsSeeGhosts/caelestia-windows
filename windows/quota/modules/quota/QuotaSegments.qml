pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Caelestia.Config
import qs.components
import qs.services

// The view switcher as the dashboard's tab bar draws it: a 48 dp row of icon
// and label tabs, the chosen one in primary, a 3 dp primary indicator under
// its content that slides on the expressive spatial curve, and a hairline
// under the whole row.
Item {
    id: root
    objectName: "quotaSegments"

    // [{ key, label, icon }]
    property var model: []
    property string current: ""
    property string family: ""
    readonly property int index: Math.max(0, model.findIndex(m => m.key === current))
    readonly property real segment: width / Math.max(1, model.length)
    // The chosen tab's icon and label together, for the indicator's width.
    property real chosenContent: 0

    signal activated(string key)

    implicitHeight: 48

    Row {
        anchors.fill: parent
        Repeater {
            id: tabs
            model: root.model
            delegate: AbstractButton {
                id: tab

                required property var modelData
                readonly property bool selected: root.current === modelData.key
                readonly property color tint: selected ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3onSurfaceVariant

                objectName: "quotaSegment"
                width: root.segment
                height: root.height
                hoverEnabled: true
                onClicked: root.activated(modelData.key)
                // Windows AbstractButton activates on Space, not Return/Enter.
                Keys.onReturnPressed: tab.click()
                Keys.onEnterPressed: tab.click()
                Accessible.role: Accessible.PageTab
                Accessible.name: modelData.label
                Accessible.checkable: true
                Accessible.checked: selected
                background: Rectangle {
                    anchors.fill: parent
                    anchors.margins: 4
                    radius: Tokens.rounding.medium
                    color: Qt.alpha(Colours.paletteFor(Config.screen).m3onSurface, tab.down ? 0.1 : tab.hovered ? 0.08 : 0)
                    border.width: tab.visualFocus ? 2 : 0
                    border.color: Colours.paletteFor(Config.screen).m3primary
                }
                contentItem: Item {
                    Row {
                        id: tabContent
                        anchors.centerIn: parent
                        spacing: 8
                        onImplicitWidthChanged: if (tab.selected) root.chosenContent = implicitWidth
                        MaterialIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !!tab.modelData.icon
                            text: tab.modelData.icon ?? ""
                            fill: tab.selected ? 1 : 0
                            color: tab.tint
                            fontStyle: Tokens.font.icon.builders.small.build()
                            Accessible.ignored: true
                        }
                        StyledText {
                            objectName: "quotaSegmentLabel"
                            anchors.verticalCenter: parent.verticalCenter
                            text: tab.modelData.label
                            color: tab.tint
                            font.family: root.family
                            font.pixelSize: 14
                            font.weight: Font.Medium
                        }
                    }
                }
                onSelectedChanged: if (selected) root.chosenContent = tabContent.implicitWidth
                Component.onCompleted: if (selected) root.chosenContent = tabContent.implicitWidth
            }
        }
    }

    // The indicator spans the chosen tab's icon and label, like the dashboard's.
    Rectangle {
        objectName: "quotaTabIndicator"
        readonly property real span: Math.max(24, root.chosenContent + 8)
        anchors.bottom: divider.top
        x: root.segment * root.index + (root.segment - span) / 2
        width: span
        height: 3
        topLeftRadius: 3
        topRightRadius: 3
        color: Colours.paletteFor(Config.screen).m3primary

        Behavior on x {
            Anim {
                type: Anim.DefaultSpatial
            }
        }
        Behavior on width {
            Anim {
                type: Anim.DefaultSpatial
            }
        }
    }
    Rectangle {
        id: divider
        objectName: "quotaTabDivider"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 1
        color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, Colours.light ? 0.6 : 0.45)
    }
}
