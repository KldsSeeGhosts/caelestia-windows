pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// Port of the Linux lock's media card (caelestia-dots/shell
// modules/lock/Media.qml, GPL-3.0) over the Windows Players service: the
// cached album art behind a scrim, the title and artist, track progress and
// the previous/play-pause/next controls. Only the native artwork cache is
// used, so the lock never fetches a remote cover. The controls stay behind
// the service's can* gates and take no keyboard focus.
StyledRect {
    id: root

    property bool active: true
    readonly property var player: Players.active
    readonly property string artUrl: {
        const url = player?.trackArtUrl ?? "";
        return typeof url === "string" && !/^https?:/i.test(url) ? url : "";
    }
    readonly property bool hasProgress: (player?.length ?? 0) > 0 && player?.positionSupported !== false
    readonly property real progress: hasProgress ? Math.max(0, Math.min(1, (player.position % player.length) / player.length)) : 0

    function formatTime(seconds): string {
        const total = Math.max(0, Math.floor(seconds || 0));
        const hours = Math.floor(total / 3600);
        const mins = Math.floor(total / 60) % 60;
        const secs = String(total % 60).padStart(2, "0");
        return hours > 0 ? `${hours}:${String(mins).padStart(2, "0")}:${secs}` : `${mins}:${secs}`;
    }

    implicitHeight: layout.implicitHeight + Tokens.padding.extraLarge * 2
    radius: Tokens.rounding.extraLarge
    color: Colours.tPaletteFor(Config.screen).m3surfaceContainer

    // Position updates only while the lock is up and the track is playing.
    Timer {
        running: root.active && root.visible && (root.player?.isPlaying ?? false)
        interval: 1000
        repeat: true
        triggeredOnStart: true
        onTriggered: root.player?.positionChanged()
    }

    // Only the art is clipped to the card's corners, so the card and its text
    // still draw where the rounded mask cannot (the software scene graph).
    ClipRect {
        anchors.fill: parent
        topLeftRadius: root.topLeftRadius
        topRightRadius: root.topRightRadius
        bottomLeftRadius: root.bottomLeftRadius
        bottomRightRadius: root.bottomRightRadius
        visible: art.opacity > 0

        Image {
            id: art

            anchors.fill: parent
            source: root.artUrl
            asynchronous: true
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(width, height)
            opacity: status === Image.Ready ? 1 : 0

            StyledRect {
                anchors.fill: parent
                color: Colours.paletteFor(Config.screen).m3surface
                opacity: 0.7
            }

            Behavior on opacity {
                Anim {
                    type: Anim.StandardExtraLarge
                }
            }
        }
    }

    ColumnLayout {
        id: layout

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Tokens.padding.extraLarge
        spacing: Tokens.spacing.extraSmall

        StyledText {
            objectName: "lock-media-title"
            Layout.fillWidth: true
            text: root.player?.trackTitle || "Unknown track"
            color: Colours.paletteFor(Config.screen).m3primary
            horizontalAlignment: Text.AlignHCenter
            font: Tokens.font.title.medium
            elide: Text.ElideRight
        }

        StyledText {
            objectName: "lock-media-artist"
            Layout.fillWidth: true
            text: root.player?.trackArtist || "Unknown artist"
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            horizontalAlignment: Text.AlignHCenter
            font: Tokens.font.body.small
            elide: Text.ElideRight
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: Tokens.spacing.small
            visible: root.hasProgress
            spacing: Tokens.spacing.medium

            StyledText {
                text: root.formatTime(root.player?.position)
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.body.small
            }

            StyledRect {
                id: track

                objectName: "lock-media-progress"
                Layout.fillWidth: true
                implicitHeight: Tokens.padding.small
                radius: Tokens.rounding.full
                color: Qt.alpha(Colours.paletteFor(Config.screen).m3onSurface, 0.15)

                StyledRect {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: Math.max(parent.height, parent.width * root.progress)
                    radius: Tokens.rounding.full
                    color: Colours.paletteFor(Config.screen).m3primary

                    Behavior on width {
                        Anim {
                            type: Anim.StandardLarge
                        }
                    }
                }
            }

            StyledText {
                text: root.formatTime(root.player?.length)
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.body.small
            }
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: Tokens.spacing.medium
            spacing: Tokens.spacing.extraSmall

            IconButton {
                type: IconButton.Tonal
                icon: "skip_previous"
                isRound: true
                disabled: Players.activeCanGoPrevious !== true
                Accessible.name: "Previous track"
                onClicked: Players.active?.previous()
            }

            IconButton {
                icon: Players.active?.isPlaying === true ? "pause" : "play_arrow"
                isRound: true
                disabled: Players.activeCanTogglePlaying !== true
                Accessible.name: Players.active?.isPlaying === true ? "Pause" : "Play"
                implicitWidth: implicitHeight + Tokens.padding.largeIncreased * 2
                onClicked: Players.active?.togglePlaying()
            }

            IconButton {
                type: IconButton.Tonal
                icon: "skip_next"
                isRound: true
                disabled: Players.activeCanGoNext !== true
                Accessible.name: "Next track"
                onClicked: Players.active?.next()
            }
        }
    }
}
