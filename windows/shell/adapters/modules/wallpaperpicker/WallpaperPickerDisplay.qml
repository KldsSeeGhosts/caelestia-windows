import QtQuick
import Quickshell
import Caelestia.Config
import qs.components
import qs.services
import qs.utils

// One display in the picker's display row: a small screen-shaped thumbnail of
// what it shows, its label and size. Selecting it makes it the target of the
// next pick. While a wallpaper is highlighted, the targeted cards show that
// wallpaper dimmed with a "Preview" label instead of the applied one.
Item {
    id: root

    required property string label
    property string detail: ""
    property string image: ""
    property string previewImage: ""
    property bool selected
    property bool allDisplays
    property real aspect: 16 / 9

    signal clicked()

    objectName: "wallpaperPickerDisplay"
    implicitWidth: card.implicitWidth
    implicitHeight: card.implicitHeight

    Accessible.role: Accessible.RadioButton
    Accessible.checkable: true
    Accessible.checked: root.selected
    Accessible.name: root.label + (root.detail ? ", " + root.detail : "")
    Accessible.description: pending.visible ? "Previewing the highlighted wallpaper" : ""
    Accessible.onPressAction: root.clicked()

    StyledRect {
        id: card

        anchors.fill: parent
        implicitWidth: Math.max(screenShape.width, textColumn.implicitWidth) + Tokens.padding.medium * 2
        implicitHeight: screenShape.height + textColumn.implicitHeight + Tokens.spacing.small + Tokens.padding.medium * 2
        radius: Tokens.rounding.large
        color: root.selected ? Colours.paletteFor(Config.screen).m3secondaryContainer : Colours.tPaletteFor(Config.screen).m3surfaceContainer
        border.width: root.selected ? 2 : 0
        border.color: Colours.paletteFor(Config.screen).m3primary

        StateLayer {
            radius: card.radius
            color: root.selected ? Colours.paletteFor(Config.screen).m3onSecondaryContainer : Colours.paletteFor(Config.screen).m3onSurface
            onClicked: root.clicked()
        }

        ClipRect {
            id: screenShape

            x: (parent.width - width) / 2
            y: Tokens.padding.medium
            height: 52
            width: root.allDisplays ? height * 16 / 9 : Math.round(height * Math.max(0.5, Math.min(root.aspect, 3.6)))
            radius: Tokens.rounding.small
            color: Colours.tPaletteFor(Config.screen).m3surfaceContainerHighest

            MaterialIcon {
                anchors.centerIn: parent
                visible: root.allDisplays || (applied.status !== Image.Ready && pending.status !== Image.Ready)
                text: root.allDisplays ? "select_all" : "monitor"
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                fontStyle: Tokens.font.icon.medium
            }

            Image {
                id: applied

                anchors.fill: parent
                visible: !root.allDisplays && root.previewImage === ""
                source: root.allDisplays ? "" : Paths.absolutePath(root.image)
                asynchronous: true
                sourceSize: {
                    const dpr = (QsWindow.window as QsWindow)?.devicePixelRatio ?? 1;
                    return Qt.size(Math.max(1, Math.round(width * dpr)), Math.max(1, Math.round(height * dpr)));
                }
                fillMode: Image.PreserveAspectCrop
            }

            Image {
                id: pending

                anchors.fill: parent
                visible: !root.allDisplays && root.previewImage !== ""
                opacity: 0.85
                source: Paths.absolutePath(root.previewImage)
                asynchronous: true
                sourceSize: {
                    const dpr = (QsWindow.window as QsWindow)?.devicePixelRatio ?? 1;
                    return Qt.size(Math.max(1, Math.round(width * dpr)), Math.max(1, Math.round(height * dpr)));
                }
                fillMode: Image.PreserveAspectCrop
            }

            StyledRect {
                visible: pending.visible
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                anchors.margins: Tokens.spacing.extraSmall
                implicitWidth: previewText.implicitWidth + Tokens.padding.small * 2
                implicitHeight: previewText.implicitHeight + Tokens.padding.extraSmall
                radius: Tokens.rounding.extraSmall
                color: Qt.alpha(Colours.paletteFor(Config.screen).m3scrim, 0.6)

                StyledText {
                    id: previewText

                    anchors.centerIn: parent
                    text: "Preview"
                    color: "white"
                    font: Tokens.font.label.small
                }
            }
        }

        Column {
            id: textColumn

            anchors.top: screenShape.bottom
            anchors.topMargin: Tokens.spacing.small
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 0

            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.label
                color: root.selected ? Colours.paletteFor(Config.screen).m3onSecondaryContainer : Colours.paletteFor(Config.screen).m3onSurface
                font: Tokens.font.label.large
            }

            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.detail !== ""
                text: root.detail
                color: root.selected ? Colours.paletteFor(Config.screen).m3onSecondaryContainer : Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.label.small
            }
        }
    }
}
