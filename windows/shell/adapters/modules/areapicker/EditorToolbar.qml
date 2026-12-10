pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import Quickshell
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.components.effects
import qs.services
import "EditorLogic.js" as Logic

// The editor's toolbar and its colour and size popover (windows.capture.ui =
// "shell"). Every button is a Caelestia control (IconButton, IconTextButton,
// TextButton, ButtonBase) with the shell's fonts, padding and state layers. The
// sizes come from those controls and from Tokens. EditorLogic.js takes the
// measured sizes, decides where everything goes (below, above or inside the
// selection, clamped to the screen, draggable) and rounds each position to a
// whole device pixel, so text stays sharp at any display scaling.
//
// The surfaces are glass: a blur of the frozen frame under them, a tint of
// surfaceContainer, an outline edge and an elevation shadow.
Item {
    id: root

    // The EditorState, the selection and the area the bar may use. All are
    // rectangles in this item's coordinates, which are the screen's.
    required property var editor
    required property var region
    required property var work
    // The frozen frame. The glass blurs the part of it under a surface.
    required property Item backdrop
    // An export is under way. Nothing responds until it ends.
    property bool busy
    property bool canFinish
    property bool savedOriginal

    signal copyRequested
    signal saveRequested
    signal doneRequested
    signal closeRequested

    // The device pixel ratio of the window this toolbar is in, as Qt renders it
    // now. Positions and labels snap to it. `editor.scale` is the ratio when
    // editing began and belongs to the export; the screen can change after that,
    // and the window announces the change.
    readonly property real windowDpr: (QsWindow.window as QsWindow)?.devicePixelRatio ?? 1
    readonly property real dpr: windowDpr > 0 ? windowDpr : 1
    readonly property var metrics: ({
        scale: dpr,
        padding: Tokens.padding.small,
        spacing: Tokens.spacing.extraSmall,
        groupSpacing: Tokens.spacing.small,
        separatorSpacing: Tokens.spacing.small,
        separatorInset: Tokens.spacing.small,
        gap: Tokens.spacing.small,
        margin: Tokens.spacing.small
    })
    readonly property var buttonSize: ({ width: probe.implicitWidth, height: probe.implicitHeight })

    readonly property var layout: Logic.barLayout({
        metrics: metrics,
        button: buttonSize,
        clear: { width: clearButton.implicitWidth, height: clearButton.implicitHeight },
        copy: { width: copyButton.implicitWidth, height: copyButton.implicitHeight },
        done: canFinish ? { width: doneButton.implicitWidth, height: doneButton.implicitHeight } : null
    })
    readonly property var barPlace: Logic.barPosition(work, region, layout, editor.barPosition, metrics)
    readonly property var ink: Logic.inkPopover({
        metrics: metrics,
        cell: buttonSize,
        segment: { width: segmentProbe.implicitWidth, height: segmentProbe.implicitHeight },
        fillSegment: {
            width: Math.max(fillProbeOutline.implicitWidth, fillProbeFilled.implicitWidth),
            height: Math.max(fillProbeOutline.implicitHeight, fillProbeFilled.implicitHeight)
        }
    })
    readonly property var inkAnchor: Logic.itemRect(layout, "color")
    readonly property var inkPlace: Logic.popoverPosition(work,
        { x: barPlace.x, y: barPlace.y, width: layout.width, height: layout.height },
        { x: barPlace.x + inkAnchor.x, y: barPlace.y + inkAnchor.y, width: inkAnchor.width, height: inkAnchor.height },
        ink, metrics)
    readonly property var toolMenuLayout: editor.toolMenu >= 0 ? Logic.toolFlyout({ metrics: metrics, group: editor.toolMenu, button: buttonSize }) : null
    readonly property var toolMenuAnchor: editor.toolMenu >= 0 ? Logic.itemRect(layout, "group:" + editor.toolMenu) : null
    readonly property var toolMenuPlace: toolMenuLayout && toolMenuAnchor ? Logic.popoverPosition(work,
        { x: barPlace.x, y: barPlace.y, width: layout.width, height: layout.height },
        { x: barPlace.x + toolMenuAnchor.x, y: barPlace.y + toolMenuAnchor.y, width: toolMenuAnchor.width, height: toolMenuAnchor.height },
        toolMenuLayout, metrics) : ({ x: 0, y: 0 })

    enabled: !busy
    opacity: busy ? 0.6 : 1

    // Unseen copies of a button and a segment. Their implicit sizes are what
    // the layout measures, so every icon button on the bar has the same size.
    IconButton {
        id: probe

        visible: false
        type: IconButton.Text
        icon: "edit"
    }

    TextButton {
        id: segmentProbe

        visible: false
        type: TextButton.Tonal
        text: "M"
    }

    TextButton {
        id: fillProbeOutline

        visible: false
        type: TextButton.Tonal
        text: Tr.tr("Outline")
    }

    TextButton {
        id: fillProbeFilled

        visible: false
        type: TextButton.Tonal
        text: Tr.tr("Filled")
    }

    // ---- bar -----------------------------------------------------------

    Glass {
        id: bar

        objectName: "editorToolbar"
        x: root.barPlace.x
        y: root.barPlace.y
        width: root.layout.width
        height: root.layout.height

        // Empty space on the bar moves it. The buttons are above this area.
        MouseArea {
            id: dragArea

            property point origin
            property point grab

            anchors.fill: parent
            cursorShape: pressed ? Qt.SizeAllCursor : Qt.ArrowCursor

            onPressed: mouse => {
                root.editor.closePopovers();
                grab = mapToItem(root, mouse.x, mouse.y);
                origin = Qt.point(bar.x, bar.y);
            }
            onPositionChanged: mouse => {
                if (!pressed)
                    return;
                const now = mapToItem(root, mouse.x, mouse.y);
                root.editor.barPosition = { x: origin.x + now.x - grab.x, y: origin.y + now.y - grab.y };
            }
        }

        // The chosen tool has a tonal container that glides to it.
        StyledRect {
            id: indicator

            readonly property string activeCell: root.editor.tool === "select" ? "tool:select" : "group:" + Logic.groupForTool(root.editor.tool)
            readonly property var target: Logic.itemRect(root.layout, activeCell)

            x: target ? target.x : 0
            y: target ? target.y : 0
            width: target ? target.width : 0
            height: target ? target.height : 0
            radius: Tokens.rounding.medium
            color: Colours.paletteFor(Config.screen).m3secondaryContainer

            Behavior on x {
                Anim {
                    type: Anim.DefaultSpatial
                }
            }
        }

        // The colour button has a container while its popover is open.
        StyledRect {
            readonly property var target: Logic.itemRect(root.layout, "color")

            visible: root.editor.inkOpen
            x: target ? target.x : 0
            y: target ? target.y : 0
            width: target ? target.width : 0
            height: target ? target.height : 0
            radius: Tokens.rounding.medium
            color: Colours.paletteFor(Config.screen).m3surfaceContainerHighest
        }

        // An open tool flyout marks its group button even before another tool in
        // that group is chosen.
        StyledRect {
            readonly property var target: root.editor.toolMenu >= 0 ? Logic.itemRect(root.layout, "group:" + root.editor.toolMenu) : null

            visible: root.editor.toolMenu >= 0
            x: target ? target.x : 0
            y: target ? target.y : 0
            width: target ? target.width : 0
            height: target ? target.height : 0
            radius: Tokens.rounding.medium
            color: Colours.paletteFor(Config.screen).m3surfaceContainerHighest
        }

        Repeater {
            model: root.layout.items.filter(item => item.id === "separator")

            Rectangle {
                required property var modelData

                x: modelData.x
                y: modelData.y
                width: modelData.width
                height: modelData.height
                color: Colours.paletteFor(Config.screen).m3outlineVariant
            }
        }

        BarIcon {
            cellId: "tool:select"
            objectName: "editorTool-select"
            tip: Tr.tr("Select")
            icon: "select"
            checked: root.editor.tool === "select"
            activeOnColour: Colours.paletteFor(Config.screen).m3onSecondaryContainer
            onClicked: root.editor.setTool("select")
        }

        Repeater {
            model: Logic.GROUPS

            BarIcon {
                id: groupButton

                required property var modelData
                readonly property var shownTool: Logic.groupTool(modelData.group, root.editor.tool)
                readonly property bool selected: Logic.groupForTool(root.editor.tool) === modelData.group

                cellId: "group:" + modelData.group
                objectName: "editorToolGroup-" + modelData.group
                tip: Tr.tr(modelData.label)
                icon: shownTool ? shownTool.icon : "edit"
                checked: selected || root.editor.toolMenu === modelData.group
                activeOnColour: Colours.paletteFor(Config.screen).m3onSecondaryContainer
                onClicked: root.editor.toggleToolMenu(modelData.group)

                label.rotation: shownTool?.rotation ?? 0
            }
        }

        BarIcon {
            cellId: "color"
            objectName: "editorColor"
            tip: Tr.tr("Colour, size and fill")
            onClicked: root.editor.toggleInk()

            // The dot shows the colour, and its size the line size. Its edge keeps
            // it visible on any colour.
            Rectangle {
                anchors.centerIn: parent
                width: Logic.dotDiameter(root.editor.size, root.buttonSize.height, root.dpr)
                height: width
                radius: width / 2
                color: root.editor.color
                border.width: 1 / root.dpr
                border.color: Colours.paletteFor(Config.screen).m3outline
            }

            // The small square means new shapes are filled. Outline leaves it off.
            Rectangle {
                visible: root.editor.fill
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: Tokens.spacing.extraSmall / 2
                width: Tokens.spacing.extraSmall * 1.5
                height: width
                radius: Tokens.rounding.small / 2
                color: root.editor.color
                border.width: 1 / root.dpr
                border.color: Colours.paletteFor(Config.screen).m3outline
            }
        }

        BarIcon {
            cellId: "undo"
            objectName: "editor-undo"
            tip: Tr.tr("Undo")
            icon: "undo"
            disabled: !root.editor.canUndo
            onClicked: root.editor.undo()
        }

        BarIcon {
            cellId: "redo"
            objectName: "editor-redo"
            tip: Tr.tr("Redo")
            icon: "redo"
            disabled: !root.editor.canRedo
            onClicked: root.editor.redo()
        }

        // One button for both states, so the pointer stays on the same control
        // while it grows. A second control swapped in would make the first lose
        // the pointer and disarm at once.
        BarText {
            id: clearButton

            readonly property bool armed: root.editor.clearArmed

            cellId: "clear"
            objectName: "editor-clear"
            tip: armed ? Tr.tr("Click again to clear") : Tr.tr("Clear all")
            icon: "delete"
            text: armed ? Tr.tr("Clear all?") : ""
            spacing: armed ? Tokens.spacing.small : 0
            horizontalPadding: armed ? Tokens.padding.small : Tokens.padding.extraSmall / 2
            type: armed ? IconTextButton.Filled : IconTextButton.Text
            inactiveColour: Colours.paletteFor(Config.screen).m3error
            inactiveOnColour: armed ? Colours.paletteFor(Config.screen).m3onError : Colours.paletteFor(Config.screen).m3onSurfaceVariant
            implicitWidth: Math.max(probe.implicitWidth,
                iconLabel.implicitWidth + (armed ? spacing + label.implicitWidth : 0) + horizontalPadding * 2)
            onClicked: root.editor.pressClear()

            // Moving off the button disarms it, as the classic tool does.
            Connections {
                target: clearButton.stateLayer

                function onExited(): void {
                    root.editor.disarmClear();
                }
            }
        }

        BarIcon {
            cellId: "save"
            objectName: "editor-save"
            tip: root.savedOriginal ? Tr.tr("Save a copy") : Tr.tr("Save to file")
            icon: "download"
            onClicked: root.saveRequested()
        }

        BarText {
            id: copyButton

            cellId: "copy"
            objectName: "editor-copy"
            tip: Tr.tr("Copy")
            icon: "content_copy"
            text: Tr.tr("Copy")
            type: root.canFinish ? IconTextButton.Tonal : IconTextButton.Filled
            onClicked: root.copyRequested()
        }

        BarText {
            id: doneButton
            cellId: "done"
            objectName: "editor-done"
            visible: root.canFinish
            tip: Tr.tr("Keep edits and return to the thumbnail")
            icon: "check"
            text: Tr.tr("Done")
            type: IconTextButton.Filled
            onClicked: root.doneRequested()
        }

        BarIcon {
            cellId: "close"
            objectName: "editor-close"
            tip: Tr.tr("Close")
            icon: "close"
            onClicked: root.closeRequested()
        }
    }

    // ---- colour and size popover ---------------------------------------

    Glass {
        id: popover

        objectName: "editorInkPopover"
        x: root.inkPlace.x
        y: root.inkPlace.y
        width: root.ink.width
        height: root.ink.height
        visible: root.editor.inkOpen

        // A press on the popover's own space is not a click outside.
        MouseArea {
            anchors.fill: parent
        }

        Rectangle {
            x: root.ink.divider.x
            y: root.ink.divider.y
            width: root.ink.divider.width
            height: root.ink.divider.height
            color: Colours.paletteFor(Config.screen).m3outlineVariant
        }

        Rectangle {
            x: root.ink.fillDivider.x
            y: root.ink.fillDivider.y
            width: root.ink.fillDivider.width
            height: root.ink.fillDivider.height
            color: Colours.paletteFor(Config.screen).m3outlineVariant
        }

        Repeater {
            model: root.ink.colors

            ButtonBase {
                id: dot

                required property var modelData
                readonly property string value: Logic.COLORS[modelData.index]
                readonly property bool selected: root.editor.color === value

                objectName: "editorColor-" + modelData.index
                x: modelData.x
                y: modelData.y
                width: modelData.width
                height: modelData.height
                implicitWidth: modelData.width
                implicitHeight: modelData.height
                type: ButtonBase.Text
                isRound: true
                inactiveOnColour: Colours.paletteFor(Config.screen).m3onSurface
                activeOnColour: Colours.paletteFor(Config.screen).m3onSurface
                onClicked: root.editor.setColor(modelData.index)

                Accessible.role: Accessible.Button
                Accessible.name: dot.value
                Accessible.onPressAction: dot.clicked()

                // The chosen colour has a ring in the foreground colour.
                Rectangle {
                    anchors.fill: parent
                    visible: dot.selected
                    radius: width / 2
                    color: "transparent"
                    border.width: Tokens.spacing.extraSmall / 2
                    border.color: Colours.paletteFor(Config.screen).m3onSurface
                }

                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width - Tokens.spacing.extraSmall * 2
                    height: width
                    radius: width / 2
                    color: dot.value
                    border.width: 1 / root.dpr
                    border.color: Colours.paletteFor(Config.screen).m3outline
                }
            }
        }

        Repeater {
            model: root.ink.sizes

            TextButton {
                id: segment

                required property var modelData
                readonly property bool selected: root.editor.size === modelData.size

                objectName: "editorSize-" + modelData.label
                x: modelData.x
                y: modelData.y
                width: modelData.width
                height: modelData.height
                type: TextButton.Tonal
                checked: selected
                text: modelData.label
                onClicked: root.editor.setSize(modelData.index)

                label.transform: PixelSnap {
                    target: segment.label
                    surface: popover
                    dpr: root.dpr
                }

                ToolTip.visible: hovered
                ToolTip.delay: 500
                ToolTip.text: [Tr.tr("Thin line"), Tr.tr("Medium line"), Tr.tr("Thick line")][modelData.index] ?? ""
                Accessible.role: Accessible.Button
                Accessible.name: ToolTip.text
                Accessible.onPressAction: segment.clicked()
            }
        }

        Repeater {
            model: root.ink.fills

            TextButton {
                id: fillSegment

                required property var modelData
                readonly property bool filled: modelData.id === "filled"
                readonly property bool selected: root.editor.fill === filled
                readonly property string labelText: filled ? Tr.tr("Filled") : Tr.tr("Outline")
                readonly property string tipText: filled ? Tr.tr("Fill shapes") : Tr.tr("Outline shapes")

                objectName: "editorFill-" + modelData.id
                x: modelData.x
                y: modelData.y
                width: modelData.width
                height: modelData.height
                type: TextButton.Tonal
                checked: selected
                text: labelText
                onClicked: root.editor.setFill(filled)

                label.transform: PixelSnap {
                    target: fillSegment.label
                    surface: popover
                    dpr: root.dpr
                }

                ToolTip.visible: hovered
                ToolTip.delay: 500
                ToolTip.text: tipText
                Accessible.role: Accessible.Button
                Accessible.name: tipText
                Accessible.onPressAction: fillSegment.clicked()
            }
        }
    }

    // ---- tool group flyout ---------------------------------------------

    Glass {
        id: toolFlyout

        objectName: "editorToolFlyout"
        x: root.toolMenuPlace.x
        y: root.toolMenuPlace.y
        width: root.toolMenuLayout?.width ?? 0
        height: root.toolMenuLayout?.height ?? 0
        opacity: root.editor.toolMenu >= 0 ? 1 : 0
        visible: opacity > 0

        Behavior on opacity {
            Anim {
                type: Anim.Standard
            }
        }

        // A press on the flyout's own space is not a click outside.
        MouseArea {
            anchors.fill: parent
        }

        Repeater {
            model: root.toolMenuLayout?.items ?? []

            IconButton {
                id: flyoutButton

                required property var modelData
                readonly property var tool: Logic.toolById(modelData.tool)

                objectName: "editorTool-" + modelData.tool
                x: modelData.x
                y: modelData.y
                width: modelData.width
                height: modelData.height
                type: IconButton.Text
                icon: tool?.icon ?? ""
                checked: root.editor.tool === modelData.tool
                activeOnColour: Colours.paletteFor(Config.screen).m3onSecondaryContainer
                onClicked: root.editor.setTool(modelData.tool)

                label.rotation: tool?.rotation ?? 0
                label.transform: PixelSnap {
                    target: flyoutButton.label
                    surface: toolFlyout
                    dpr: root.dpr
                }

                ToolTip.visible: hovered
                ToolTip.delay: 500
                ToolTip.text: tool ? Tr.tr(tool.label) : ""
                Accessible.role: Accessible.Button
                Accessible.name: ToolTip.text
                Accessible.onPressAction: flyoutButton.clicked()
            }
        }
    }

    // ---- parts ---------------------------------------------------------

    // A glass surface: elevation, blurred backdrop, tint, edge and a top highlight.
    component Glass: Item {
        id: glass

        readonly property real cornerRadius: Tokens.rounding.large

        Elevation {
            anchors.fill: parent
            radius: glass.cornerRadius
            level: 3
        }

        ShaderEffectSource {
            id: copy

            anchors.fill: parent
            visible: false
            live: true
            sourceItem: root.backdrop
            sourceRect: Qt.rect(glass.x, glass.y, glass.width, glass.height)
        }

        Item {
            id: shape

            anchors.fill: parent
            layer.enabled: true
            visible: false

            Rectangle {
                anchors.fill: parent
                radius: glass.cornerRadius
            }
        }

        MultiEffect {
            anchors.fill: parent
            source: copy
            blurEnabled: true
            blur: 1
            blurMax: 32
            maskEnabled: true
            maskSource: shape
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1
        }

        StyledRect {
            anchors.fill: parent
            radius: glass.cornerRadius
            color: Qt.alpha(Colours.paletteFor(Config.screen).m3surfaceContainer, 0.88)
            border.width: 1
            border.color: Qt.alpha(Colours.paletteFor(Config.screen).m3outline, 0.6)
        }

        Rectangle {
            x: glass.cornerRadius
            y: 1
            width: glass.width - glass.cornerRadius * 2
            height: 1 / root.dpr
            color: Qt.alpha(Colours.paletteFor(Config.screen).m3onSurface, 0.07)
        }
    }

    // An IconButton placed where EditorLogic.barLayout() puts the item `cellId`.
    component BarIcon: IconButton {
        id: button

        required property string cellId
        // The tooltip and the accessible name.
        property string tip
        readonly property var spot: Logic.itemRect(root.layout, cellId)

        x: spot ? spot.x : 0
        y: spot ? spot.y : 0
        width: spot ? spot.width : implicitWidth
        height: spot ? spot.height : implicitHeight
        type: IconButton.Text

        // The control offsets its icon by logical pixels. The icon goes to a
        // whole device pixel (see PixelSnap).
        label.transform: PixelSnap {
            target: button.label
            surface: bar
            dpr: root.dpr
        }

        ToolTip.visible: hovered
        ToolTip.delay: 500
        ToolTip.text: tip
        Accessible.role: Accessible.Button
        Accessible.name: tip
        Accessible.onPressAction: button.clicked()
    }

    // An IconTextButton placed like BarIcon. It takes the height of the icon
    // buttons and their icon size, so a row of both reads as one.
    component BarText: IconTextButton {
        id: button

        required property string cellId
        property string tip
        readonly property var spot: Logic.itemRect(root.layout, cellId)

        x: spot ? spot.x : 0
        y: spot ? spot.y : 0
        width: spot ? spot.width : implicitWidth
        height: spot ? spot.height : implicitHeight
        iconLabel.fontStyle: Tokens.font.icon.medium
        verticalPadding: Tokens.padding.extraSmall / 2
        implicitHeight: Math.max(probe.implicitHeight, Math.max(iconLabel.implicitHeight, label.implicitHeight) + verticalPadding * 2)

        // The row of icon and label is centred, and the label is nudged down by
        // a pixel, so both can be between device pixels. Each goes to a whole one.
        iconLabel.transform: PixelSnap {
            target: button.iconLabel
            surface: bar
            dpr: root.dpr
        }
        label.transform: PixelSnap {
            target: button.label
            surface: bar
            dpr: root.dpr
        }

        ToolTip.visible: hovered
        ToolTip.delay: 500
        ToolTip.text: tip
        Accessible.role: Accessible.Button
        Accessible.name: tip
        Accessible.onPressAction: button.clicked()
    }
}
