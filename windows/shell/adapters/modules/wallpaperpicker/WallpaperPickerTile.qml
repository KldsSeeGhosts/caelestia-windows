import QtQuick
import Caelestia.Config
import Caelestia.Images
import qs.components
import qs.services
import qs.utils
import "WallpaperPickerLogic.js" as Logic

// One wallpaper in the picker grid: a 16:9 thumbnail, its name, a Wallpaper
// Engine badge and, when a display already shows it, an "On Display N" chip.
// Hover only reports the pointer; it never scrolls the grid.
Item {
    id: root

    required property var modelData
    required property bool highlighted
    property string marker: ""

    signal pointed()
    signal unpointed()
    signal clicked()
    signal activated()

    objectName: "wallpaperPickerTile"
    Accessible.role: Accessible.ListItem
    Accessible.selectable: true
    Accessible.selected: highlighted
    Accessible.name: Logic.entryTitle(root.modelData)
        + (Logic.isEngine(root.modelData) ? ", Wallpaper Engine" : "")
        + (root.marker ? ", " + root.marker : "")
    Accessible.description: "Double-click or press Enter to set"
    Accessible.onPressAction: root.clicked()

    StyledRect {
        id: frame

        anchors.fill: parent
        anchors.margins: Tokens.spacing.extraSmall
        radius: Tokens.rounding.large
        color: root.highlighted ? Colours.tPaletteFor(Config.screen).m3surfaceContainerHighest : "transparent"
        border.width: root.highlighted ? 2 : 0
        border.color: Colours.paletteFor(Config.screen).m3primary
    }

    ClipRect {
        id: image

        x: frame.x + Tokens.padding.small
        y: frame.y + Tokens.padding.small
        width: frame.width - Tokens.padding.small * 2
        height: Math.max(0, Math.min(width * 9 / 16, frame.height - label.implicitHeight - Tokens.padding.small * 2 - Tokens.spacing.extraSmall))
        radius: Tokens.rounding.medium
        color: Colours.tPaletteFor(Config.screen).m3surfaceContainer

        MaterialIcon {
            anchors.centerIn: parent
            visible: thumbnail.status !== Image.Ready
            text: Logic.isEngine(root.modelData) ? "animated_images" : "image"
            color: Colours.tPaletteFor(Config.screen).m3outline
            fontStyle: Tokens.font.icon.large
        }

        Image {
            id: thumbnail

            objectName: "wallpaperPickerThumbnail"
            anchors.fill: parent
            // Paths.absolutePath percent-encodes each segment, so '#' and '%'
            // in a wallpaper name cannot truncate the file URL. A cloud
            // placeholder shows no thumbnail, so browsing never downloads it.
            // ImageThumbnails checks that again, and keeps a scaled copy on disk.
            source: ImageThumbnails.url(Paths.absolutePath(Logic.thumbnailPath(root.modelData)), Paths.cache)
            asynchronous: true
            cache: true
            // Qt multiplies this by the display scale for an image provider.
            sourceSize: Qt.size(Math.max(1, Math.ceil(width)), Math.max(1, Math.ceil(height)))
            fillMode: Image.PreserveAspectCrop
            opacity: status === Image.Ready ? 1 : 0

            Behavior on opacity {
                Anim {
                    type: Anim.FastEffects
                }
            }
        }

        StyledRect {
            id: engineBadge

            visible: Logic.isEngine(root.modelData)
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.margins: Tokens.spacing.small
            implicitWidth: badgeLabel.implicitWidth + Tokens.padding.small * 2
            implicitHeight: badgeLabel.implicitHeight + Tokens.padding.extraSmall
            radius: Tokens.rounding.small
            color: Qt.alpha(Colours.paletteFor(Config.screen).m3scrim, 0.62)

            StyledText {
                id: badgeLabel

                anchors.centerIn: parent
                text: "WE"
                color: "white"
                font: Tokens.font.label.small
            }
        }

        StyledRect {
            id: markerChip

            visible: root.marker !== ""
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: Tokens.spacing.small
            // Never wider than the thumbnail, so long markers elide on narrow
            // grids instead of spilling past the rounded corner.
            readonly property real maxWidth: Math.max(0, parent.width - Tokens.spacing.small * 2)

            implicitWidth: Math.min(markerRow.implicitWidth + Tokens.padding.small * 2, maxWidth)
            implicitHeight: markerRow.implicitHeight + Tokens.padding.extraSmall
            radius: Tokens.rounding.full
            color: Colours.paletteFor(Config.screen).m3primary

            Row {
                id: markerRow

                anchors.centerIn: parent
                spacing: Tokens.spacing.extraSmall / 2

                MaterialIcon {
                    id: markerIcon

                    anchors.verticalCenter: parent.verticalCenter
                    text: "check"
                    color: Colours.paletteFor(Config.screen).m3onPrimary
                    fontStyle: Tokens.font.icon.small
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, Math.min(implicitWidth, markerChip.maxWidth - Tokens.padding.small * 2 - markerIcon.implicitWidth - markerRow.spacing))
                    elide: Text.ElideRight
                    text: root.marker
                    color: Colours.paletteFor(Config.screen).m3onPrimary
                    font: Tokens.font.label.small
                }
            }
        }
    }

    StyledText {
        id: label

        anchors.top: image.bottom
        anchors.topMargin: Tokens.spacing.extraSmall
        anchors.left: image.left
        anchors.right: image.right
        elide: Text.ElideRight
        renderType: Text.QtRendering
        text: Logic.entryTitle(root.modelData)
        color: root.highlighted ? Colours.paletteFor(Config.screen).m3onSurface : Colours.paletteFor(Config.screen).m3onSurfaceVariant
        font: Tokens.font.label.medium
    }

    // Press feedback over the whole tile; hover already moves the highlight.
    StyledRect {
        anchors.fill: frame
        radius: frame.radius
        color: Colours.paletteFor(Config.screen).m3onSurface
        opacity: pointer.pressed ? 0.1 : 0

        Behavior on opacity {
            Anim {
                type: Anim.FastEffects
            }
        }
    }

    MouseArea {
        id: pointer

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: root.pointed()
        onPositionChanged: root.pointed()
        onExited: root.unpointed()
        onClicked: root.clicked()
        onDoubleClicked: root.activated()
    }
}
