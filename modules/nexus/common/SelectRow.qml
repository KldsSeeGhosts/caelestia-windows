import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as Controls
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services
import qs.modules.nexus.common

ConnectedRect {
    id: root

    property alias label: label.text
    property string subtext
    property list<MenuItem> menuItems
    property MenuItem active: menuItems[0] ?? null
    property string fallbackText
    property string fallbackIcon
    property bool menuOnTop
    readonly property alias selector: selector

    signal selected(item: MenuItem)

    Layout.fillWidth: true
    implicitHeight: rowLayout.implicitHeight + rowLayout.anchors.margins * 2
    opacity: enabled ? 1 : 0.38

    RowLayout {
        id: rowLayout

        anchors.fill: parent
        anchors.margins: Tokens.padding.medium
        anchors.leftMargin: Tokens.padding.largeIncreased
        anchors.rightMargin: Tokens.padding.largeIncreased
        spacing: Tokens.spacing.medium

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            StyledText {
                id: label

                Layout.fillWidth: true
                font: Tokens.font.body.small
                wrapMode: Text.Wrap
            }

            StyledText {
                Layout.fillWidth: true
                visible: root.subtext
                text: root.subtext
                color: Colours.paletteFor(Config.screen).m3outline
                font: Tokens.font.label.small
                wrapMode: Text.Wrap
            }
        }

        Controls.ComboBox {
            id: selector

            Layout.maximumWidth: rowLayout.width * 0.6
            Layout.preferredWidth: Math.max(140, implicitContentWidth + leftPadding + rightPadding)
            enabled: count > 0
            activeFocusOnTab: enabled && visible
            Accessible.role: Accessible.ComboBox
            Accessible.name: root.label
            Accessible.description: root.subtext
            model: root.menuItems
            textRole: "text"
            currentIndex: root.menuItems.indexOf(root.active)
            displayText: root.active?.activeText ?? root.fallbackText
            onActivated: index => root.selected(root.menuItems[index])

            font: Tokens.font.body.small
            padding: Tokens.padding.small
            spacing: Tokens.spacing.small
            palette.window: Colours.paletteFor(Config.screen).m3surfaceContainerHigh
            palette.text: Colours.paletteFor(Config.screen).m3onSurface
            palette.highlight: Colours.paletteFor(Config.screen).m3tertiaryContainer
            palette.highlightedText: Colours.paletteFor(Config.screen).m3onTertiaryContainer
            palette.mid: "transparent"
            popup.y: root.menuOnTop ? -popup.height - spacing : height + spacing
            popup.width: Math.min(Window.width, Math.max(width, 200))
            popup.x: width - popup.width
            popup.padding: Tokens.padding.extraSmall
            popup.height: Math.min(popup.contentItem.implicitHeight + popup.padding * 2, Window.height - 12)
            popup.background: Rectangle {
                radius: Tokens.rounding.medium
                color: Colours.paletteFor(Config.screen).m3surfaceContainerHigh
            }

            delegate: Controls.ItemDelegate {
                id: option

                required property int index
                width: ListView.view.width
                text: selector.textAt(index)
                highlighted: selector.highlightedIndex === index
                font.bold: selector.currentIndex === index
                contentItem: StyledText {
                    text: option.text
                    font: option.font
                    color: option.highlighted ? Colours.paletteFor(Config.screen).m3onTertiaryContainer : Colours.paletteFor(Config.screen).m3onSurface
                    wrapMode: Text.Wrap
                }
                background: Rectangle {
                    radius: Tokens.rounding.small
                    color: option.highlighted ? Colours.paletteFor(Config.screen).m3tertiaryContainer : "transparent"
                }
            }

            contentItem: RowLayout {
                spacing: Tokens.spacing.small
                MaterialIcon {
                    text: root.active?.activeIcon ?? root.fallbackIcon
                    visible: text !== ""
                    color: Colours.paletteFor(Config.screen).m3onSecondaryContainer
                }
                StyledText {
                    Layout.fillWidth: true
                    text: selector.displayText
                    font: selector.font
                    color: Colours.paletteFor(Config.screen).m3onSecondaryContainer
                    elide: Text.ElideRight
                }
            }

            indicator: MaterialIcon {
                x: selector.width - width - selector.padding
                anchors.verticalCenter: parent.verticalCenter
                text: selector.down ? "expand_less" : "expand_more"
                color: Colours.paletteFor(Config.screen).m3onSecondaryContainer
            }

            background: Rectangle {
                radius: height / 2
                color: Colours.paletteFor(Config.screen).m3secondaryContainer
                border.width: selector.visualFocus ? 2 : 0
                border.color: Colours.paletteFor(Config.screen).m3primary
            }
        }
    }
}
