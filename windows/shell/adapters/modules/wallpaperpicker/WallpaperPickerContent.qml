pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.components.wallpaper
import qs.services
import qs.utils
import "WallpaperPickerLogic.js" as Logic

// The scrim and the picker card. State and actions live on `picker`
// (WallpaperPicker.qml); this file only lays them out, so the card can also be
// rendered on its own by the offscreen preview fixture.
FocusScope {
    id: root

    required property var picker
    property string initialSearch: ""

    readonly property Item searchBar: search
    readonly property GridView grid: tiles
    readonly property bool windowActive: Window.active

    function handleKey(event): void {
        if (!root.picker.opened)
            return;
        const horizontal = event.key === Qt.Key_Left || event.key === Qt.Key_Right;
        const editing = search.activeFocus && search.text.length > 0;
        const plain = !(event.modifiers & (Qt.ShiftModifier | Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier));
        let key = "";
        if (horizontal && plain && !editing)
            key = event.key === Qt.Key_Left ? "left" : "right";
        else if (event.key === Qt.Key_Up)
            key = "up";
        else if (event.key === Qt.Key_Down)
            key = "down";
        else if (event.key === Qt.Key_PageUp)
            key = "pageUp";
        else if (event.key === Qt.Key_PageDown)
            key = "pageDown";
        else if (event.key === Qt.Key_Home && (event.modifiers & Qt.ControlModifier))
            key = "home";
        else if (event.key === Qt.Key_End && (event.modifiers & Qt.ControlModifier))
            key = "end";
        if (key) {
            root.picker.move(key);
            event.accepted = true;
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.picker.apply(root.picker.highlightedEntry);
            event.accepted = true;
        } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
            root.picker.cycleTarget(event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) ? -1 : 1);
            event.accepted = true;
        } else if (event.key === Qt.Key_Escape) {
            if (search.text)
                search.clear();
            else
                root.picker.close();
            event.accepted = true;
        }
    }

    function reveal(index: int): void {
        tiles.reveal(index);
    }

    function chooseDisplay(target): void {
        card.forceActiveFocus(Qt.MouseFocusReason);
        root.picker.setTarget(target);
    }

    Keys.onPressed: event => root.handleKey(event)

    Component.onCompleted: search.text = root.initialSearch

    Rectangle {
        anchors.fill: parent
        color: Qt.alpha(Colours.paletteFor(Config.screen).m3scrim, 0.32)
        opacity: root.picker.openAnimProg

        MouseArea {
            anchors.fill: parent
            onClicked: root.picker.close()
        }
    }

    StyledRect {
        id: card

        objectName: "wallpaperPickerCard"
        anchors.centerIn: parent
        width: Math.min(1240, root.width - Tokens.padding.large * 4)
        height: Math.min(820, root.height - Tokens.padding.large * 4)
        color: Colours.paletteFor(Config.screen).m3surface
        radius: Tokens.rounding.extraLarge
        border.color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, 0.35)
        border.width: 1

        opacity: root.picker.openAnimProg
        transform: Translate {
            y: (1 - root.picker.openAnimProg) * 8
        }

        // Only the static silhouette gets an offscreen shadow texture, not the
        // changing grid on every frame.
        Rectangle {
            objectName: "wallpaperPickerShadow"
            anchors.fill: parent
            radius: card.radius
            color: card.color
            z: -1
            layer.enabled: root.picker.opened || root.picker.openAnimProg > 0.001
            layer.effect: MultiEffect {
                shadowEnabled: true
                blurMax: 32
                shadowColor: Qt.alpha(Colours.paletteFor(Config.screen).m3shadow, 0.4)
                shadowVerticalOffset: 8
            }
        }

        // Swallow clicks so they do not reach the scrim.
        MouseArea {
            anchors.fill: parent
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Tokens.padding.extraLarge
            spacing: Tokens.spacing.large

            // Title, search, source filter and close
            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spacing.medium

                MaterialIcon {
                    text: "wallpaper"
                    color: Colours.paletteFor(Config.screen).m3primary
                    fontStyle: Tokens.font.icon.large
                }

                Column {
                    Layout.alignment: Qt.AlignVCenter

                    StyledText {
                        text: "Wallpapers"
                        color: Colours.paletteFor(Config.screen).m3onSurface
                        font: Tokens.font.title.large
                    }

                    StyledText {
                        objectName: "wallpaperPickerCount"
                        text: {
                            const shown = root.picker.entries.length;
                            const total = root.picker.counts.all;
                            const noun = total === 1 ? "wallpaper" : "wallpapers";
                            return shown === total ? `${total} ${noun}` : `${shown} of ${total} ${noun}`;
                        }
                        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                        font: Tokens.font.body.small
                    }
                }

                Item {
                    Layout.preferredWidth: Tokens.spacing.large
                }

                SearchBar {
                    id: search

                    objectName: "wallpaperPickerSearch"
                    Layout.fillWidth: true
                    Layout.maximumWidth: 460
                    placeholderText: "Search wallpapers…"
                    Accessible.name: "Search wallpapers"

                    // Let the overlay handle shortcuts before TextField does.
                    // Unhandled keys still go to the editor, including Left/Right.
                    Keys.onPressed: event => root.handleKey(event)
                }

                Item {
                    Layout.fillWidth: true
                }

                Row {
                    id: sourceChips

                    objectName: "wallpaperPickerSources"
                    // Only worth offering when both kinds are listed.
                    visible: root.picker.counts.images > 0 && root.picker.counts.engine > 0
                    spacing: Tokens.spacing.small

                    Chip {
                        text: "All"
                        count: root.picker.counts.all
                        selected: root.picker.activeSource === "all"
                        onClicked: root.picker.source = "all"
                    }

                    Chip {
                        text: "Images"
                        count: root.picker.counts.images
                        selected: root.picker.activeSource === "images"
                        onClicked: root.picker.source = "images"
                    }

                    Chip {
                        text: "Wallpaper Engine"
                        count: root.picker.counts.engine
                        selected: root.picker.activeSource === "engine"
                        onClicked: root.picker.source = "engine"
                    }
                }

                IconButton {
                    objectName: "wallpaperPickerClose"
                    icon: "close"
                    type: IconButton.Text
                    onClicked: root.picker.close()
                    Accessible.name: "Close wallpaper picker"
                }
            }

            // Which display the next pick goes to
            RowLayout {
                objectName: "wallpaperPickerDisplays"
                Layout.fillWidth: true
                visible: !root.picker.singleDisplay
                spacing: Tokens.spacing.medium

                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    text: "Apply to"
                    color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                    font: Tokens.font.label.large
                }

                WallpaperPickerDisplay {
                    label: "All displays"
                    detail: `${root.picker.displays.length} displays`
                    allDisplays: true
                    selected: root.picker.applyTarget === undefined
                    onClicked: root.chooseDisplay(undefined)
                }

                Repeater {
                    model: root.picker.displays

                    WallpaperPickerDisplay {
                        required property var modelData

                        label: modelData.label
                        detail: modelData.detail
                        aspect: modelData.aspect
                        image: modelData.image
                        selected: root.picker.applyTarget?.targetId === modelData.target.targetId
                        previewImage: (selected || root.picker.applyTarget === undefined)
                            && root.picker.highlightedEntry
                            && !Paths.samePath(root.picker.highlightedEntry.path, modelData.path)
                            ? Logic.thumbnailPath(root.picker.highlightedEntry) : ""
                        onClicked: root.chooseDisplay(modelData.target)
                    }
                }

                Item {
                    Layout.fillWidth: true
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: Tokens.spacing.extraLarge

                // Grid and folder actions
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: Tokens.spacing.medium

                    Row {
                        objectName: "wallpaperPickerKinds"
                        visible: root.picker.kinds.length > 1
                        spacing: Tokens.spacing.small

                        Chip {
                            text: "Any type"
                            selected: root.picker.kinds.indexOf(root.picker.kind) < 0
                            onClicked: root.picker.kind = "any"
                        }

                        Repeater {
                            model: root.picker.kinds

                            Chip {
                                required property string modelData

                                text: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                                selected: root.picker.kind === modelData
                                onClicked: root.picker.kind = modelData
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        GridView {
                            id: tiles

                            objectName: "wallpaperPickerGrid"
                            anchors.fill: parent
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            keyNavigationEnabled: false
                            reuseItems: true
                            cacheBuffer: cellHeight * 2

                            readonly property int columns: Math.max(2, Math.floor(width / 232))
                            cellWidth: Math.floor(width / columns)
                            // 16:9 thumbnail plus one label line and the tile's padding.
                            cellHeight: Math.round((cellWidth - Tokens.padding.small * 2 - Tokens.spacing.extraSmall * 2) * 9 / 16
                                + Tokens.padding.small * 2 + Tokens.spacing.extraSmall * 3 + 20)

                            model: root.picker.entries
                            Accessible.role: Accessible.List
                            Accessible.name: "Wallpapers"

                            delegate: WallpaperPickerTile {
                                id: tile

                                required property int index

                                width: tiles.cellWidth
                                height: tiles.cellHeight
                                highlighted: root.picker.highlightedIndex === index
                                marker: root.picker.markerFor(tile.modelData)
                                onPointed: root.picker.hoveredIndex = index
                                onUnpointed: {
                                    if (root.picker.hoveredIndex === index)
                                        root.picker.hoveredIndex = -1;
                                }
                                onClicked: {
                                    card.forceActiveFocus(Qt.MouseFocusReason);
                                    root.picker.selectIndex(index);
                                }
                                onActivated: root.picker.apply(tile.modelData)
                                GridView.onPooled: {
                                    if (root.picker.hoveredIndex === index)
                                        root.picker.hoveredIndex = -1;
                                }
                            }

                            StyledScrollBar.vertical: StyledScrollBar {
                                flickable: tiles
                            }

                            // Flickable's own wheel step is a few logical
                            // pixels, so 250 wallpapers took dozens of notches.
                            // One notch moves one row, eased like the shell's
                            // other short motions; quick notches add up.
                            function wheelScroll(angleY: real, pixelY: real): void {
                                const from = wheelAnim.running ? wheelAnim.to : contentY;
                                const to = Logic.wheelTarget(from, angleY, pixelY, cellHeight,
                                    originY, originY + contentHeight - height);
                                wheelAnim.stop();
                                if (pixelY) {
                                    contentY = to;
                                    return;
                                }
                                wheelAnim.from = contentY;
                                wheelAnim.to = to;
                                wheelAnim.start();
                            }

                            // Keyboard selection takes over from a wheel scroll
                            // that is still easing.
                            function reveal(index: int): void {
                                wheelAnim.stop();
                                positionViewAtIndex(index, GridView.Contain);
                            }

                            NumberAnimation {
                                id: wheelAnim

                                target: tiles
                                property: "contentY"
                                duration: Tokens.anim.durations.small
                                easing.type: Easing.OutCubic
                            }

                            WheelHandler {
                                target: null
                                onWheel: event => {
                                    tiles.wheelScroll(event.angleDelta.y, event.pixelDelta.y);
                                    event.accepted = true;
                                }
                            }
                        }

                        Column {
                            anchors.centerIn: parent
                            visible: root.picker.entries.length === 0
                            spacing: Tokens.spacing.small

                            MaterialIcon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "wallpaper_slideshow"
                                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                                fontStyle: Tokens.font.icon.extraLarge
                            }

                            StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                visible: !emptyState.visible
                                text: "No wallpapers match"
                                color: Colours.paletteFor(Config.screen).m3onSurface
                                font: Tokens.font.title.medium
                            }

                            StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                visible: !emptyState.visible
                                text: search.text ?"Try another search, or press Esc to clear it" : "Try another filter"
                                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                                font: Tokens.font.body.medium
                            }

                            WallpaperEmptyState {
                                id: emptyState

                                width: Math.min(420, tiles.width)
                                visible: emptyState.folderEmpty && root.picker.counts.engine === 0
                            }
                        }
                    }

                    WallpaperFolder {
                        objectName: "wallpaperPickerFolder"
                        Layout.fillWidth: true
                    }
                }

                // Preview of the highlighted wallpaper and the apply action
                ColumnLayout {
                    objectName: "wallpaperPickerPreview"
                    Layout.preferredWidth: Math.round(card.width * 0.3)
                    Layout.maximumWidth: 380
                    Layout.fillHeight: true
                    spacing: Tokens.spacing.medium

                    ClipRect {
                        id: previewFrame

                        Layout.fillWidth: true
                        Layout.preferredHeight: width * 9 / 16
                        radius: Tokens.rounding.large
                        color: Colours.tPaletteFor(Config.screen).m3surfaceContainer

                        readonly property string image: Logic.thumbnailPath(root.picker.highlightedEntry)

                        MaterialIcon {
                            anchors.centerIn: parent
                            visible: stillPreview.status !== Image.Ready && animatedPreview.status !== AnimatedImage.Ready
                            text: "image"
                            color: Colours.tPaletteFor(Config.screen).m3outline
                            fontStyle: Tokens.font.icon.extraLarge
                        }

                        Image {
                            id: stillPreview

                            objectName: "wallpaperPickerStillPreview"
                            anchors.fill: parent
                            visible: !Logic.isAnimated(previewFrame.image)
                            source: visible ? Paths.absolutePath(previewFrame.image) : ""
                            asynchronous: true
                            sourceSize: {
                                const dpr = (QsWindow.window as QsWindow)?.devicePixelRatio ?? 1;
                                return Qt.size(Math.max(1, Math.round(width * dpr)), Math.max(1, Math.round(height * dpr)));
                            }
                            fillMode: Image.PreserveAspectCrop
                        }

                        // Wallpaper Engine previews are often animated.
                        AnimatedImage {
                            id: animatedPreview

                            anchors.fill: parent
                            visible: Logic.isAnimated(previewFrame.image)
                            // The picker outlives its window, so do not keep every
                            // decoded frame of the last preview in memory.
                            cache: false
                            source: visible && (root.picker.opened || root.picker.openAnimProg > 0.001) ? Paths.absolutePath(previewFrame.image) : ""
                            asynchronous: true
                            playing: visible && root.picker.opened
                            fillMode: Image.PreserveAspectCrop
                        }
                    }

                    StyledText {
                        objectName: "wallpaperPickerTitle"
                        Layout.fillWidth: true
                        text: Logic.entryTitle(root.picker.highlightedEntry) || "Nothing selected"
                        elide: Text.ElideMiddle
                        color: Colours.paletteFor(Config.screen).m3onSurface
                        font: Tokens.font.title.medium
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.topMargin: -Tokens.spacing.small
                        text: {
                            const entry = root.picker.highlightedEntry;
                            if (!entry)
                                return "";
                            const marker = root.picker.markerFor(entry);
                            return Logic.kindLabel(entry) + (marker ? ` · ${marker.replace(/^On /, "on ")}` : "");
                        }
                        elide: Text.ElideRight
                        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                        font: Tokens.font.body.small
                    }

                    // The colours the shell is previewing for this wallpaper.
                    // While a wallpaper is highlighted the shell palette is
                    // the preview palette, so this row and the whole card
                    // already show the result.
                    StyledRect {
                        objectName: "wallpaperPickerPalette"
                        Layout.fillWidth: true
                        implicitHeight: paletteColumn.implicitHeight + Tokens.padding.medium * 2
                        radius: Tokens.rounding.large
                        color: Colours.tPaletteFor(Config.screen).m3surfaceContainer

                        Column {
                            id: paletteColumn

                            anchors.fill: parent
                            anchors.margins: Tokens.padding.medium
                            spacing: Tokens.spacing.small

                            StyledText {
                                objectName: "wallpaperPickerPaletteLabel"
                                // Without the scheme runtime neither the preview
                                // nor a pick can recolour the shell. Say so
                                // instead of showing swatches that never change.
                                text: !SchemeGenerator.available ? "Shell colours (dynamic colours unavailable)"
                                    : Colours.showPreview ? "Shell colours (preview)" : "Shell colours"
                                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                                font: Tokens.font.label.medium
                            }

                            Row {
                                spacing: Tokens.spacing.small

                                Repeater {
                                    model: [
                                        Colours.paletteFor(Config.screen).m3primary, Colours.paletteFor(Config.screen).m3secondary, Colours.paletteFor(Config.screen).m3tertiary,
                                        Colours.paletteFor(Config.screen).m3primaryContainer, Colours.paletteFor(Config.screen).m3surfaceContainerHighest
                                    ]

                                    Rectangle {
                                        required property color modelData

                                        width: 30
                                        height: 30
                                        radius: 15
                                        color: modelData
                                        border.width: 1
                                        border.color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, 0.6)
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillHeight: true
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spacing.small

                        TextButton {
                            objectName: "wallpaperPickerApply"
                            Layout.fillWidth: true
                            type: TextButton.Filled
                            text: root.picker.applyLabel
                            disabled: !root.picker.highlightedEntry
                            verticalPadding: Tokens.padding.medium
                            font: Tokens.font.label.large
                            onClicked: {
                                card.forceActiveFocus(Qt.MouseFocusReason);
                                root.picker.apply(root.picker.highlightedEntry);
                            }
                            Accessible.role: Accessible.Button
                            Accessible.name: root.picker.applyLabel
                        }

                        IconButton {
                            objectName: "wallpaperPickerRandom"
                            icon: "shuffle"
                            type: IconButton.Tonal
                            disabled: root.picker.counts.all === 0
                            onClicked: {
                                card.forceActiveFocus(Qt.MouseFocusReason);
                                root.picker.applyRandom();
                            }
                            Accessible.name: "Set a random wallpaper"
                        }
                    }

                    StyledText {
                        objectName: "wallpaperPickerHint"
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: root.picker.singleDisplay
                            ? "Enter or double-click to set · Esc to close"
                            : "Enter or double-click to set · Tab to switch display · Esc to close"
                        color: Colours.paletteFor(Config.screen).m3outline
                        font: Tokens.font.label.small
                    }
                }
            }
        }
    }

    component Chip: StyledRect {
        id: chip

        property string text
        property int count: -1
        property bool selected

        signal clicked()

        implicitWidth: chipRow.implicitWidth + Tokens.padding.medium * 2
        implicitHeight: chipRow.implicitHeight + Tokens.padding.small * 1.5
        radius: Tokens.rounding.small
        color: selected ? Colours.paletteFor(Config.screen).m3secondaryContainer : "transparent"
        border.width: selected ? 0 : 1
        border.color: Colours.paletteFor(Config.screen).m3outlineVariant

        Accessible.role: Accessible.RadioButton
        Accessible.checkable: true
        Accessible.checked: chip.selected
        Accessible.name: chip.count >= 0 ? `${chip.text}, ${chip.count}` : chip.text
        Accessible.onPressAction: chip.clicked()

        StateLayer {
            radius: chip.radius
            color: chip.selected ? Colours.paletteFor(Config.screen).m3onSecondaryContainer : Colours.paletteFor(Config.screen).m3onSurfaceVariant
            onClicked: {
                card.forceActiveFocus(Qt.MouseFocusReason);
                chip.clicked();
            }
        }

        Row {
            id: chipRow

            anchors.centerIn: parent
            spacing: Tokens.spacing.extraSmall

            MaterialIcon {
                anchors.verticalCenter: parent.verticalCenter
                visible: chip.selected
                text: "check"
                color: Colours.paletteFor(Config.screen).m3onSecondaryContainer
                fontStyle: Tokens.font.icon.small
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.text
                color: chip.selected ? Colours.paletteFor(Config.screen).m3onSecondaryContainer : Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.label.large
            }

            // The count reads as secondary to the label.
            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                visible: chip.count >= 0
                leftPadding: Tokens.spacing.extraSmall / 2
                text: chip.count
                color: Qt.alpha(chip.selected ? Colours.paletteFor(Config.screen).m3onSecondaryContainer : Colours.paletteFor(Config.screen).m3onSurfaceVariant, 0.72)
                font: Tokens.font.label.medium
            }
        }
    }
}
