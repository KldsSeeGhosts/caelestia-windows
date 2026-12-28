import QtQuick
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.services

// The unified search's action menu (Ctrl+K). The search field keeps keyboard
// focus; UnifiedSearch moves `index`.
StyledRect {
    id: root

    // [{ id, icon, label, keys }]
    required property var actions
    property int index: 0

    signal triggered(string id)

    implicitWidth: 320
    implicitHeight: column.implicitHeight + Tokens.padding.small * 2
    color: Colours.paletteFor(Config.screen).m3surfaceContainerHigh
    radius: Tokens.rounding.largeIncreased
    border.width: 1
    border.color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, 0.5)

    Accessible.role: Accessible.PopupMenu
    Accessible.name: Tr.tr("Actions")

    // Keep presses beside the entries from reaching the rows below.
    MouseArea {
        anchors.fill: parent
    }

    Column {
        id: column

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Tokens.padding.small

        Repeater {
            model: root.actions

            StyledRect {
                id: entry

                required property var modelData
                required property int index
                readonly property bool current: index === root.index
                readonly property color onColour: current ? Colours.paletteFor(Config.screen).m3onPrimaryContainer
                    : Colours.paletteFor(Config.screen).m3onSurface

                width: parent?.width ?? 0
                implicitHeight: label.implicitHeight + Tokens.padding.medium * 2
                radius: Tokens.rounding.medium
                color: current ? Colours.paletteFor(Config.screen).m3primaryContainer : "transparent"

                Accessible.role: Accessible.MenuItem
                Accessible.name: modelData.label
                Accessible.selected: current

                StateLayer {
                    radius: entry.radius
                    color: entry.onColour
                    onClicked: root.triggered(entry.modelData.id)
                }

                MaterialIcon {
                    id: icon

                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.padding.medium
                    anchors.verticalCenter: parent.verticalCenter
                    text: entry.modelData.icon
                    color: entry.onColour
                    fontStyle: Tokens.font.icon.medium
                }

                StyledText {
                    id: label

                    anchors.left: icon.right
                    anchors.leftMargin: Tokens.spacing.medium
                    anchors.right: keys.left
                    anchors.rightMargin: Tokens.spacing.small
                    anchors.verticalCenter: parent.verticalCenter
                    text: entry.modelData.label
                    color: entry.onColour
                    font: Tokens.font.body.small
                    elide: Text.ElideRight
                }

                StyledText {
                    id: keys

                    anchors.right: parent.right
                    anchors.rightMargin: Tokens.padding.medium
                    anchors.verticalCenter: parent.verticalCenter
                    text: entry.modelData.keys ?? ""
                    color: entry.current ? entry.onColour : Colours.paletteFor(Config.screen).m3outline
                    font: Tokens.font.body.small
                }
            }
        }
    }
}
