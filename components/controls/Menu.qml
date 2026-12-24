pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia
import Caelestia.Config
import qs.components
import qs.components.effects
import qs.services
import qs.modules.drawers

MouseArea {
    id: root

    enum Side {
        Top,
        Bottom,
        Left,
        Right
    }

    required property Item attachTo
    property int attachSideX: Menu.Right
    property int attachSideY: Menu.Bottom
    property int thisSideX: Menu.Right
    property int thisSideY: Menu.Top
    property real marginX
    property real marginY
    // Opt-in: draw the menu at attachTo's scale in the menu's parent. A menu
    // inside scaled content (the drawer dashboard shrinks on narrow screens)
    // otherwise stays full size, and its unscaled size is subtracted in the
    // anchor's scaled coordinates, which puts it over the anchor. Off by
    // default so every other menu keeps its existing geometry.
    property bool followAttachScale
    readonly property real attachScale: {
        if (!followAttachScale || !attachTo || !parent)
            return 1;
        CUtils.dependency(watcher.transform); // mapToItem is not reactive so this forces updates
        // TransformWatcher misses ancestor transform lists, so remeasure on open.
        CUtils.dependency(expanded);
        const a = attachTo.mapToItem(parent, 0, 0);
        const b = attachTo.mapToItem(parent, 1, 0);
        const s = Math.hypot(b.x - a.x, b.y - a.y);
        return s > 0 ? s : 1;
    }

    property list<MenuItem> items
    property MenuItem active: items[0] ?? null
    property bool expanded

    signal itemSelected(item: MenuItem)

    parent: {
        const win = QsWindow.window;
        const contentWin = win as ContentWindow; // If inside the drawer content window, put it inside the interaction wrapper so hover works
        // A Nexus page can finish incubating while its window is closing.
        return contentWin ? contentWin.interactionWrapper : (win as QsWindow)?.contentItem ?? null;
    }
    anchors.fill: parent

    enabled: expanded
    hoverEnabled: expanded
    cursorShape: expanded ? Qt.ArrowCursor : undefined
    onClicked: expanded = false

    opacity: expanded ? 1 : 0
    layer.enabled: opacity > 0 && opacity < 1

    Behavior on opacity {
        Anim {
            type: Anim.DefaultEffects
        }
    }

    TransformWatcher {
        id: watcher

        a: root.parent
        b: root.attachTo
    }

    Elevation {
        id: menu

        x: {
            CUtils.dependency(watcher.transform); // mapToItem is not reactive so this forces updates
            const item = root.attachTo;
            let off = root.attachSideX === Menu.Left ? 0 : item.width;
            if (root.followAttachScale) {
                // Map the anchor edge, then offset by the drawn size in parent units.
                CUtils.dependency(root.expanded);
                const s = root.attachScale;
                return item.mapToItem(root.parent, off, 0).x - (root.thisSideX === Menu.Right ? width * s : 0) + root.marginX * s;
            }
            if (root.thisSideX === Menu.Right)
                off -= width;
            return item.mapToItem(root.parent, off, 0).x + root.marginX;
        }
        y: {
            CUtils.dependency(watcher.transform); // mapToItem is not reactive so this forces updates
            const item = root.attachTo;
            let off = root.attachSideY === Menu.Top ? 0 : item.height;
            if (root.followAttachScale) {
                CUtils.dependency(root.expanded);
                const s = root.attachScale;
                return item.mapToItem(root.parent, 0, off).y - (root.thisSideY === Menu.Bottom ? height * s : 0) + root.marginY * s;
            }
            if (root.thisSideY === Menu.Bottom)
                off -= height;
            return item.mapToItem(root.parent, 0, off).y + root.marginY;
        }

        radius: Tokens.rounding.large
        level: 2

        implicitWidth: Math.max(200, column.implicitWidth + column.anchors.margins * 2)
        implicitHeight: column.implicitHeight + column.anchors.margins * 2

        // Uniform attach scale about the top-left corner; x and y above
        // already account for it. Exactly 1 unless followAttachScale is set.
        scale: root.attachScale
        transformOrigin: Item.TopLeft

        transform: Scale {
            yScale: root.expanded ? 1 : 0.1
            origin.y: root.thisSideY === Menu.Bottom ? menu.height : 0

            Behavior on yScale {
                Anim {}
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onWheel: e => e.accepted = true
        }

        StyledRect {
            anchors.fill: parent
            radius: parent.radius
            color: Colours.paletteFor(Config.screen).m3surfaceContainerLow

            ColumnLayout {
                id: column

                anchors.fill: parent
                anchors.margins: Tokens.padding.extraSmall
                spacing: 0

                Repeater {
                    id: repeater

                    model: root.items

                    StyledRect {
                        id: item

                        required property int index
                        required property MenuItem modelData
                        readonly property bool active: modelData === root?.active

                        Layout.fillWidth: true
                        implicitWidth: menuOptionRow.implicitWidth + Tokens.padding.medium * 2
                        implicitHeight: menuOptionRow.implicitHeight + Tokens.padding.medium * 2

                        radius: active ? Tokens.rounding.medium : Tokens.rounding.extraSmall
                        topLeftRadius: index === 0 ? Tokens.rounding.medium : radius
                        topRightRadius: index === 0 ? Tokens.rounding.medium : radius
                        bottomLeftRadius: index === repeater?.count - 1 ? Tokens.rounding.medium : radius
                        bottomRightRadius: index === repeater?.count - 1 ? Tokens.rounding.medium : radius

                        color: Qt.alpha(Colours.paletteFor(Config.screen).m3tertiaryContainer, active ? 1 : 0)

                        Behavior on radius {
                            Anim {}
                        }

                        StateLayer {
                            topLeftRadius: parent.topLeftRadius
                            topRightRadius: parent.topRightRadius
                            bottomLeftRadius: parent.bottomLeftRadius
                            bottomRightRadius: parent.bottomRightRadius

                            color: item.active ? Colours.paletteFor(Config.screen).m3onTertiaryContainer : Colours.paletteFor(Config.screen).m3onSurface
                            disabled: !root.expanded
                            onClicked: {
                                root.itemSelected(item.modelData);
                                root.active = item.modelData;
                                item.modelData.clicked();
                                root.expanded = false;
                            }
                        }

                        RowLayout {
                            id: menuOptionRow

                            anchors.fill: parent
                            anchors.margins: Tokens.padding.medium
                            spacing: Tokens.spacing.small

                            MaterialIcon {
                                Layout.alignment: Qt.AlignVCenter
                                text: item.modelData?.icon ?? ""
                                color: item.active ? Colours.paletteFor(Config.screen).m3onTertiaryContainer : Colours.paletteFor(Config.screen).m3onSurfaceVariant
                            }

                            StyledText {
                                Layout.alignment: Qt.AlignVCenter
                                Layout.fillWidth: true
                                text: item.modelData?.text ?? ""
                                color: item.active ? Colours.paletteFor(Config.screen).m3onTertiaryContainer : Colours.paletteFor(Config.screen).m3onSurface
                            }

                            Loader {
                                asynchronous: true
                                Layout.alignment: Qt.AlignVCenter
                                active: item.modelData?.trailingIcon.length > 0
                                visible: active

                                sourceComponent: MaterialIcon {
                                    text: item.modelData.trailingIcon
                                    color: item.active ? Colours.paletteFor(Config.screen).m3onTertiaryContainer : Colours.paletteFor(Config.screen).m3onSurfaceVariant
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
