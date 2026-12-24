pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Notifications
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.components.effects
import qs.services
import qs.utils

// Port of the Linux lock's notification dock (caelestia-dots/shell
// modules/lock/NotifDock.qml and NotifGroup.qml, GPL-3.0): open notifications
// grouped by app, newest first, with the first few lines of each group.
// It is read-only. There are no actions, no dismiss and nothing that opens an
// app or a panel; the only interaction is expanding a group in place. The
// text renders as escaped plain text, so a notification cannot carry a link.
// lock.hideNotifs keeps the reference's privacy option.
StyledRect {
    id: root

    readonly property bool hidden: Config.lock.hideNotifs
    readonly property var groups: {
        const seen = new Map();
        for (const n of Notifs.notClosed)
            seen.set(n.appName, null);
        return [...seen.keys()];
    }
    readonly property int count: Notifs.notClosed.length

    radius: Tokens.rounding.medium
    color: Colours.tPaletteFor(Config.screen).m3surfaceContainer

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.padding.large
        spacing: Tokens.spacing.medium

        StyledText {
            objectName: "lock-notif-header"
            Layout.fillWidth: true
            text: root.count > 0 ? (root.count === 1 ? "1 notification" : `${root.count} notifications`) : "Notifications"
            color: Colours.paletteFor(Config.screen).m3outline
            font: Tokens.font.mono.builders.small.weight(Font.Medium).build()
            elide: Text.ElideRight
        }

        Item {
            id: body

            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            ColumnLayout {
                anchors.centerIn: parent
                width: parent.width
                visible: root.hidden || root.count === 0
                spacing: Tokens.spacing.largeIncreased

                Image {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: Math.min(body.width * 0.8, implicitWidth)
                    Layout.preferredHeight: Math.min(body.height * 0.5, implicitHeight)
                    asynchronous: true
                    source: Paths.absolutePath(Config.paths.lockNoNotifsPic)
                    fillMode: Image.PreserveAspectFit
                    sourceSize.width: body.width * 0.8
                    layer.enabled: true
                    layer.effect: Colouriser {
                        colorizationColor: Colours.paletteFor(Config.screen).m3outlineVariant
                        brightness: 1
                    }
                }

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: root.hidden ? "Unlock for notifications" : "No notifications"
                    color: Colours.paletteFor(Config.screen).m3outlineVariant
                    font: Tokens.font.mono.builders.large.weight(Font.Medium).build()
                }
            }

            ListView {
                id: list

                objectName: "lock-notif-list"
                anchors.fill: parent
                visible: !root.hidden
                spacing: Tokens.spacing.small
                boundsBehavior: Flickable.StopAtBounds
                activeFocusOnTab: false
                model: root.hidden ? [] : root.groups

                delegate: NotifGroup {}
            }
        }
    }

    component NotifGroup: StyledRect {
        id: group

        required property string modelData
        required property int index

        readonly property var notifs: Notifs.notClosed.filter(n => n.appName === modelData)
        readonly property var props: {
            let img = "";
            let icon = "";
            let critical = false;
            let normal = false;
            for (const n of notifs) {
                if (!img && n.image && !/^https?:/i.test(n.image))
                    img = n.image;
                if (!icon && n.appIcon)
                    icon = n.appIcon;
                if (n.urgency === NotificationUrgency.Critical)
                    critical = true;
                else if (n.urgency === NotificationUrgency.Normal)
                    normal = true;
            }
            return {
                img,
                icon,
                urgency: critical ? NotificationUrgency.Critical : normal ? NotificationUrgency.Normal : NotificationUrgency.Low
            };
        }
        readonly property int urgency: props.urgency
        readonly property bool critical: urgency === NotificationUrgency.Critical
        readonly property bool low: urgency === NotificationUrgency.Low
        readonly property int previewNum: Math.max(1, Config.notifs.groupPreviewNum)
        readonly property color onIconColour: critical ? Colours.paletteFor(Config.screen).m3onError : low ? Colours.paletteFor(Config.screen).m3onSurface : Colours.paletteFor(Config.screen).m3onSecondaryContainer
        property bool expanded

        width: ListView.view?.width ?? 0
        implicitHeight: content.implicitHeight + Tokens.padding.medium * 2
        clip: true
        radius: Tokens.rounding.large
        color: critical ? Colours.paletteFor(Config.screen).m3secondaryContainer : Colours.layer(Colours.paletteFor(Config.screen).m3surfaceContainerHigh, 2)

        RowLayout {
            id: content

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Tokens.padding.medium
            spacing: Tokens.spacing.medium

            Item {
                Layout.alignment: Qt.AlignLeft | Qt.AlignTop
                implicitWidth: TokenConfig.sizes.notifs.image
                implicitHeight: TokenConfig.sizes.notifs.image

                StyledRect {
                    anchors.fill: parent
                    color: group.critical ? Colours.paletteFor(Config.screen).m3error : group.low ? Colours.layer(Colours.paletteFor(Config.screen).m3surfaceContainerHighest, 3) : Colours.paletteFor(Config.screen).m3secondaryContainer
                    radius: Tokens.rounding.full

                    ColouredIcon {
                        anchors.centerIn: parent
                        visible: !group.props.img && group.props.icon.length > 0
                        implicitSize: Math.round(TokenConfig.sizes.notifs.image * 0.6)
                        source: group.props.icon && !group.props.img ? Quickshell.iconPath(group.props.icon) : ""
                        colour: group.onIconColour
                        layer.enabled: group.props.icon.endsWith("symbolic")
                    }

                    MaterialIcon {
                        anchors.centerIn: parent
                        visible: !group.props.img && !group.props.icon
                        text: Icons.getNotifIcon(group.notifs[0]?.summary ?? "", group.urgency)
                        color: group.onIconColour
                        fontStyle: Tokens.font.icon.large
                    }
                }

                // Only the image needs the round mask.
                ClipRect {
                    anchors.fill: parent
                    visible: group.props.img.length > 0
                    radius: Tokens.rounding.full

                    Image {
                        anchors.fill: parent
                        source: group.props.img ? Qt.resolvedUrl(group.props.img) : ""
                        fillMode: Image.PreserveAspectCrop
                        sourceSize: Qt.size(TokenConfig.sizes.notifs.image * 2, TokenConfig.sizes.notifs.image * 2)
                        cache: false
                        asynchronous: true
                    }
                }

                StyledRect {
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    visible: group.props.img.length > 0 && group.props.icon.length > 0
                    implicitWidth: Tokens.sizes.notifs.badge
                    implicitHeight: Tokens.sizes.notifs.badge
                    color: group.critical ? Colours.paletteFor(Config.screen).m3error : group.low ? Colours.paletteFor(Config.screen).m3surfaceContainerHighest : Colours.paletteFor(Config.screen).m3secondaryContainer
                    radius: Tokens.rounding.full

                    ColouredIcon {
                        anchors.centerIn: parent
                        implicitSize: Math.round(Tokens.sizes.notifs.badge * 0.6)
                        source: parent.visible ? Quickshell.iconPath(group.props.icon) : ""
                        colour: group.onIconColour
                        layer.enabled: group.props.icon.endsWith("symbolic")
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: -Tokens.padding.extraSmall
                spacing: Math.round(Tokens.spacing.extraSmall)

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.medium

                    StyledText {
                        Layout.fillWidth: true
                        text: group.modelData
                        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                        font: Tokens.font.body.small
                        elide: Text.ElideRight
                    }

                    StyledText {
                        text: group.notifs[0]?.timeStr ?? ""
                        color: Colours.paletteFor(Config.screen).m3outline
                        font: Tokens.font.body.small
                    }

                    // Expands the group in place; it never opens anything.
                    StyledRect {
                        visible: group.notifs.length > group.previewNum
                        implicitWidth: expandRow.implicitWidth + Tokens.padding.large
                        implicitHeight: groupCount.implicitHeight + Tokens.padding.extraSmall
                        color: group.critical ? Colours.paletteFor(Config.screen).m3error : Colours.layer(Colours.paletteFor(Config.screen).m3surfaceContainerHighest, 2)
                        radius: Tokens.rounding.full

                        StateLayer {
                            color: group.critical ? Colours.paletteFor(Config.screen).m3onError : Colours.paletteFor(Config.screen).m3onSurface
                            onClicked: group.expanded = !group.expanded
                        }

                        RowLayout {
                            id: expandRow

                            anchors.centerIn: parent
                            spacing: Tokens.spacing.extraSmall

                            StyledText {
                                id: groupCount

                                text: group.notifs.length
                                color: group.critical ? Colours.paletteFor(Config.screen).m3onError : Colours.paletteFor(Config.screen).m3onSurface
                                font: Tokens.font.body.small
                            }

                            MaterialIcon {
                                text: group.expanded ? "expand_less" : "expand_more"
                                color: group.critical ? Colours.paletteFor(Config.screen).m3onError : Colours.paletteFor(Config.screen).m3onSurface
                            }
                        }
                    }
                }

                Repeater {
                    model: group.expanded ? group.notifs : group.notifs.slice(0, group.previewNum)

                    NotifLine {}
                }
            }
        }
    }

    component NotifLine: StyledText {
        id: line

        required property var modelData

        function plain(text): string {
            return String(text ?? "").replace(/\n/g, " ").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
        }

        Layout.fillWidth: true
        textFormat: Text.StyledText
        elide: Text.ElideRight
        maximumLineCount: 1
        text: {
            const summary = plain(modelData?.summary);
            const body = plain(modelData?.body);
            if (!body)
                return summary;
            return `${summary} <font color="${Colours.paletteFor(Config.screen).m3outline}">${body}</font>`;
        }
        color: Colours.paletteFor(Config.screen).m3onSurface
        font: Tokens.font.body.small

        // Keep the record alive while it is shown, as the reference does.
        Component.onCompleted: modelData?.lock?.(line)
        Component.onDestruction: modelData?.unlock?.(line)
    }
}
