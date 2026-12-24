pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services
import qs.modules.nexus

ColumnLayout {
    id: root

    required property string title
    required property NexusState nState
    property bool isSubPage
    readonly property int cappedWidth: Math.min(Tokens.sizes.nexus.maxContentWidth, width)
    readonly property alias flickable: flickable

    default property Item contentChild

    // Windows port: Nexus search opens a page at one settings row. Find the
    // visible row by objectName or label, scroll it to the middle and fade the
    // accent over it. Rows declare `searchKeywords` (ConnectedRect/ToggleRow),
    // which tells them apart from other items with a `text`.
    function findSearchRow(item: Item, target: var): Item {
        if (!item || !item.visible)
            return null;
        if ("searchKeywords" in item && item.height > 0
                && ((target.key && item.objectName === target.key) || item.text === target.label || item.label === target.label))
            return item;
        for (const child of item.children) {
            const hit = root.findSearchRow(child, target);
            if (hit)
                return hit;
        }
        return null;
    }

    function revealSearchRow(target: var): bool {
        const row = root.findSearchRow(root.contentChild, target);
        if (!row)
            return false;
        const pos = row.mapToItem(flickable.contentItem, 0, 0);
        const min = -flickable.topMargin;
        const max = Math.max(min, flickable.contentHeight + flickable.bottomMargin - flickable.height);
        const to = Math.max(min, Math.min(max, pos.y - (flickable.height - row.height) / 2));
        revealAnim.stop();
        if (to !== flickable.contentY) {
            flickable.revealTo = flickable.contentY;
            revealAnim.from = flickable.contentY;
            revealAnim.to = to;
            revealAnim.restart();
        }
        const shape = row.bg ?? row;
        searchHighlight.x = pos.x;
        searchHighlight.y = pos.y;
        searchHighlight.width = row.width;
        searchHighlight.height = row.height;
        searchHighlight.topLeftRadius = shape.topLeftRadius ?? Tokens.rounding.small;
        searchHighlight.topRightRadius = shape.topRightRadius ?? Tokens.rounding.small;
        searchHighlight.bottomLeftRadius = shape.bottomLeftRadius ?? Tokens.rounding.small;
        searchHighlight.bottomRightRadius = shape.bottomRightRadius ?? Tokens.rounding.small;
        searchHighlight.target = row;
        highlightAnim.restart();
        return true;
    }

    spacing: Tokens.spacing.extraLargeIncreased

    StyledRect {
        id: searchHighlight

        property Item target

        objectName: "nexusSearchHighlight"
        parent: flickable.contentItem
        z: 1
        opacity: 0
        visible: opacity > 0
        color: Colours.paletteFor(Config.screen).m3primary
    }

    SequentialAnimation {
        id: highlightAnim

        Anim {
            target: searchHighlight
            property: "opacity"
            from: 0
            to: 0.24
            type: Anim.DefaultEffects
        }
        PauseAnimation {
            duration: Tokens.anim.durations.extraLarge
        }
        Anim {
            target: searchHighlight
            property: "opacity"
            to: 0
            type: Anim.SlowEffects
        }
    }

    MouseArea { // Prevent clicks from reaching flickable
        z: 1
        implicitWidth: header.implicitWidth
        implicitHeight: header.implicitHeight - Layout.bottomMargin
        Layout.bottomMargin: -flickable.topMargin // Extra height to block clicks on flickable top margin
        onClicked: focus = true

        RowLayout {
            id: header

            spacing: Tokens.spacing.largeIncreased

            Loader {
                visible: active
                active: root.isSubPage
                asynchronous: true
                sourceComponent: IconButton {
                    icon: "arrow_back"
                    font: Tokens.font.icon.medium
                    type: IconButton.Tonal
                    isRound: true
                    inactiveColour: Colours.tPaletteFor(Config.screen).m3surfaceContainerHigh
                    inactiveOnColour: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                    onClicked: root.nState.closeSubPage()
                }
            }

            StyledText {
                Layout.fillWidth: true
                text: root.title
                font: Tokens.font.title.large
                elide: Text.ElideRight
            }
        }
    }

    VerticalFadeFlickable {
        id: flickable

        Layout.fillWidth: true
        Layout.fillHeight: true

        Layout.topMargin: -topMargin
        topMargin: Tokens.padding.large
        bottomMargin: Tokens.padding.extraLarge

        contentHeight: root.contentChild?.implicitHeight ?? 0
        contentItem.children: [root.contentChild]

        TapHandler {
            onTapped: flickable.focus = true
        }

        // Windows port: Tab moves focus but the flickable does not
        // follow it. Scroll a keyboard-focused control in this page into view.
        // The animation writes revealTo, and only that write may set contentY.
        // A pointer scroll writes some other contentY and cancels it. Focus
        // that leaves this page, including the flickable's own tap focus,
        // cancels it too and does not start another.
        property bool revealWrite: false
        property real revealTo: 0

        onRevealToChanged: {
            revealWrite = true;
            contentY = revealTo;
            revealWrite = false;
        }
        // The flickable echoes contentY while applying the reveal's write.
        // That echo stays within a pixel of revealTo and must not cancel it.
        onContentYChanged: {
            if (revealWrite || !revealAnim.running || Math.abs(contentY - revealTo) < 1)
                return;
            revealAnim.stop();
        }

        Anim {
            id: revealAnim

            target: flickable
            property: "revealTo"
        }

        Connections {
            function onActiveFocusItemChanged(): void {
                if (!root) // the window can move focus while this page tears down
                    return;
                revealAnim.stop();
                const item = root.Window.activeFocusItem;
                if (!item)
                    return;
                let p = item;
                while (p && p !== flickable.contentItem)
                    p = p.parent;
                if (!p)
                    return;
                const y = item.mapToItem(flickable.contentItem, 0, 0).y;
                const pad = root.Tokens.padding.large;
                const min = -flickable.topMargin;
                const max = Math.max(min, flickable.contentHeight + flickable.bottomMargin - flickable.height);
                let to = flickable.contentY;
                if (y - pad < to)
                    to = y - pad;
                else if (y + item.height + pad > to + flickable.height)
                    to = y + item.height + pad - flickable.height;
                to = Math.max(min, Math.min(max, to));
                if (to !== flickable.contentY) {
                    flickable.revealTo = flickable.contentY;
                    revealAnim.from = flickable.contentY;
                    revealAnim.to = to;
                    revealAnim.restart();
                }
            }

            target: root.Window.window
        }
    }
}
