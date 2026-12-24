pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Mpris
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.services

// Windows port of modules/dashboard/media/LyricsAndSelector.qml. It keeps the
// upstream column: a header row, a section filling the middle and the tonal
// player SplitButton at the bottom. Session details remain the default until
// the user pastes timed lyrics for this track.
//
// Windows differences:
// - The selector menu shows at most maxMenuItems sessions, a window around the
//   active one, so many sessions cannot grow it past the dashboard. The header
//   steppers and the arrow keys reach every session.
// - Selecting a menu item restores the button's binding to Players.active.
//   Menu assigns its active item directly, which upstream leaves detached, so
//   a removed session would otherwise stay shown on the button.
// - The selector takes keyboard focus and exposes an accessible combo box.
// - The selector menu follows the dashboard's content scale (Menu
//   followAttachScale), so it stays above its button inside the drawer.
Item {
    id: root

    readonly property var players: Players.list
    readonly property var activePlayer: Players.active
    readonly property int activeIndex: activePlayer ? players.indexOf(activePlayer) : -1
    readonly property bool hasLyrics: Players.lyricLines.length > 0
    readonly property var track: Players.lyricTrack
    property bool editing: false
    onTrackChanged: editing = false

    readonly property int maxMenuItems: 5
    readonly property int menuStart: {
        const count = players.length;
        if (count <= maxMenuItems)
            return 0;
        const centred = Math.max(0, activeIndex) - Math.floor(maxMenuItems / 2);
        return Math.max(0, Math.min(centred, count - maxMenuItems));
    }
    readonly property var menuPlayers: players.slice(menuStart, menuStart + maxMenuItems)
    // Room for a menu row's name: the selector width less the row and menu
    // padding, the check icon, the trailing hint icon and their spacing.
    readonly property real menuTextWidth: Math.max(0, layout.width - Tokens.padding.medium * 2 - Tokens.padding.extraSmall * 2
        - (iconProbe.implicitWidth + Tokens.spacing.small) * 2)

    readonly property alias selector: selector
    readonly property alias selectorFocus: selectorFocus

    function playerName(player): string {
        return Players.getIdentity(player) || Tr.tr("Unknown player");
    }

    function playbackText(player): string {
        if (!player)
            return "";
        if (player.isPlaying)
            return Tr.trCtx("Playing", "media playback state");
        if (player.playbackState === MprisPlaybackState.Stopped)
            return Tr.trCtx("Stopped", "media playback state");
        return Tr.trCtx("Paused", "media playback state");
    }

    function select(player): void {
        if (Players.isListed(player))
            Players.manualActive = player;
    }

    function step(delta: int): void {
        const count = players.length;
        if (count < 2)
            return;
        const from = activeIndex < 0 ? 0 : activeIndex;
        select(players[(from + delta + count) % count]);
    }

    MaterialIcon {
        id: iconProbe

        visible: false
        text: "check"
    }

    ColumnLayout {
        id: layout

        anchors.fill: parent
        anchors.leftMargin: Tokens.padding.medium
        spacing: Tokens.spacing.medium

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.medium

            MaterialIcon {
                Layout.topMargin: Math.round(fontInfo.pointSize * 0.12)
                text: root.hasLyrics || root.editing ? "lyrics" : "graphic_eq"
                fontStyle: Tokens.font.icon.medium
            }

            StyledText {
                Layout.fillWidth: true
                text: root.hasLyrics || root.editing ? Tr.tr("Lyrics") : Tr.trCtx("Session", "active media session")
                font: Tokens.font.title.medium
                elide: Text.ElideRight
            }

            StyledText {
                objectName: "mediaSessionCount"
                visible: root.players.length > 1
                text: `${root.activeIndex + 1} / ${root.players.length}`
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.label.medium
            }

            IconButton {
                objectName: "mediaSessionPrevious"
                visible: root.players.length > 1
                type: IconButton.Text
                icon: "chevron_left"
                font: Tokens.font.icon.small
                onClicked: root.step(-1)
            }

            IconButton {
                objectName: "mediaSessionNext"
                visible: root.players.length > 1
                type: IconButton.Text
                icon: "chevron_right"
                font: Tokens.font.icon.small
                onClicked: root.step(1)
            }
        }

        Loader {
            objectName: "mediaLyricsEditor"
            Layout.fillWidth: true
            Layout.fillHeight: true
            active: root.editing
            visible: active
            sourceComponent: ColumnLayout {
                id: editor
                property bool invalid: false
                StyledText {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: editor.invalid ? Tr.tr("No timed lines found. Try [00:12.34]Words")
                                         : Tr.tr("Paste LRC text for this track only")
                    font: Tokens.font.label.medium
                }
                TextEdit {
                    id: draft
                    objectName: "mediaLyricsDraft"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 0
                    Layout.preferredHeight: 0
                    clip: true
                    textFormat: TextEdit.PlainText
                    color: Colours.paletteFor(Config.screen).m3onSurface
                    font: Tokens.font.body.medium
                    selectByMouse: true
                    Accessible.name: Tr.tr("Timed lyrics")
                    Component.onCompleted: forceActiveFocus()
                }
                RowLayout {
                    TextButton {
                        objectName: "mediaLyricsApply"
                        text: Tr.tr("Apply")
                        onClicked: {
                            if (Players.attachLyrics(root.track, draft.text))
                                root.editing = false;
                            else
                                editor.invalid = true;
                        }
                    }
                    TextButton {
                        type: TextButton.Text
                        text: Tr.tr("Cancel")
                        onClicked: root.editing = false
                    }
                }
            }
        }

        ListView {
            id: lyrics
            objectName: "mediaLyrics"
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.hasLyrics
            clip: true
            model: Players.lyricLines
            spacing: Tokens.spacing.small
            preferredHighlightBegin: height * 0.35
            preferredHighlightEnd: height * 0.65
            highlightRangeMode: ListView.ApplyRange
            highlightMoveDuration: 160
            highlightMoveVelocity: -1
            interactive: false
            // Details already refreshes positionChanged while playing.
            currentIndex: Players.lyricIndex(root.activePlayer?.position ?? -1)
            onCurrentIndexChanged: if (currentIndex < 0) positionViewAtBeginning()
            delegate: StyledText {
                required property var modelData
                width: lyrics.width
                textFormat: Text.PlainText
                text: modelData.text
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                font: Tokens.font.body.medium
                color: ListView.isCurrentItem ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3onSurfaceVariant
            }
        }

        ColumnLayout {
            objectName: "mediaSessionInfo"
            visible: !root.hasLyrics && !root.editing

            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Tokens.spacing.small
            clip: true

            InfoRow {
                objectName: "mediaSessionSource"
                icon: "apps"
                label: Tr.trCtx("Source", "media session app")
                value: root.activePlayer ? root.playerName(root.activePlayer) : ""
                highlight: true
            }

            InfoRow {
                objectName: "mediaSessionState"
                icon: root.activePlayer?.isPlaying ? "play_circle" : "pause_circle"
                label: Tr.trCtx("Status", "media playback state")
                value: root.playbackText(root.activePlayer)
            }

            InfoRow {
                objectName: "mediaSessionControls"
                icon: "tune"
                label: Tr.trCtx("Controls", "media transport controls")
                value: Players.canControl(root.activePlayer) ? Tr.trCtx("Available", "media controls") : Tr.trCtx("Read only", "media controls")
            }

            Item {
                Layout.fillHeight: true
            }
        }

        TextButton {
            objectName: "mediaLyricsToggle"
            Layout.alignment: Qt.AlignHCenter
            visible: !!root.track && !root.editing
            type: TextButton.Text
            text: root.hasLyrics ? Tr.tr("Clear lyrics") : Tr.tr("Add local lyrics")
            onClicked: {
                if (root.hasLyrics)
                    Players.lyricLines = [];
                else
                    root.editing = true;
            }
        }

        Item {
            id: selectorFocus

            objectName: "mediaPlayerSelector"

            Layout.alignment: Qt.AlignHCenter
            implicitWidth: selector.implicitWidth
            implicitHeight: selector.implicitHeight

            activeFocusOnTab: !selector.disabled

            Accessible.role: Accessible.ComboBox
            Accessible.name: Tr.tr("Media player")
            Accessible.description: selector.label.text
            Accessible.focusable: true
            Accessible.onPressAction: selector.expanded = !selector.expanded

            Keys.onPressed: event => {
                switch (event.key) {
                case Qt.Key_Left:
                case Qt.Key_Up:
                    root.step(-1);
                    break;
                case Qt.Key_Right:
                case Qt.Key_Down:
                    root.step(1);
                    break;
                case Qt.Key_Return:
                case Qt.Key_Enter:
                case Qt.Key_Space:
                    if (!selector.disabled)
                        selector.expanded = !selector.expanded;
                    break;
                case Qt.Key_Escape:
                    if (!selector.expanded)
                        return;
                    selector.expanded = false;
                    break;
                default:
                    return;
                }
                event.accepted = true;
            }

            onActiveFocusChanged: {
                if (!activeFocus)
                    selector.expanded = false;
            }

            SplitButton {
                id: selector

                type: SplitButton.Tonal
                disabled: !root.players.length
                active: root.activeMenuItem()

                // Variants appends new instances, so order them by session.
                menuItems: playerList.instances.slice().sort((a, b) => a.sessionIndex - b.sessionIndex)
                fallbackIcon: "music_off"
                fallbackText: Tr.trCtx("No players", "no media players active")

                minLeftWidth: layout.width - expandBtn.implicitWidth - spacing
                label.Layout.maximumWidth: minLeftWidth - iconLabel.implicitWidth - textRow.spacing - textRow.anchors.horizontalCenterOffset / 2 - horizontalPadding * 2
                label.elide: Text.ElideRight

                stateLayer.disabled: true
                menuOnTop: true
                // The drawer dashboard scales its content down on narrow
                // screens while the menu lives in the unscaled interaction
                // wrapper; draw it at the dashboard's scale above the button.
                menu.followAttachScale: true

                Variants {
                    id: playerList

                    model: root.menuPlayers

                    PlayerItem {
                        owner: root
                    }
                }
            }

            FocusRing {
                showing: selectorFocus.activeFocus
                radius: height / 2 * Math.min(1, Tokens.rounding.scale)
                color: "transparent"
            }
        }
    }

    // Menu assigns its clicked item as active before the item's clicked
    // signal, replacing the button's binding. Select, then rebind here: a
    // binding created inside a menu item would die with that item.
    function choose(player): void {
        select(player);
        selector.active = Qt.binding(() => activeMenuItem());
    }

    function activeMenuItem(): var {
        const items = playerList.instances;
        return items.find(item => item.modelData === Players.active) ?? null;
    }

    component InfoRow: RowLayout {
        id: row

        property string icon
        property string label
        property string value
        property bool highlight

        Layout.fillWidth: true
        spacing: Tokens.spacing.small
        visible: value.length > 0

        MaterialIcon {
            text: row.icon
            color: row.highlight ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3onSurfaceVariant
            fontStyle: Tokens.font.icon.small
        }

        StyledText {
            text: row.label
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            font: Tokens.font.label.medium
        }

        StyledText {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignRight
            text: row.value
            color: row.highlight ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3onSurface
            font: Tokens.font.body.medium
            elide: Text.ElideRight
            maximumLineCount: 1
        }
    }

    // Inline components cannot see this file's ids; the delegate passes root.
    component PlayerItem: MenuItem {
        id: playerItem

        required property var modelData
        required property Item owner
        readonly property int sessionIndex: owner.players.indexOf(modelData)

        // Menu sizes itself to its widest row, so menu rows are elided to the
        // selector width. The button label elides itself from the full name.
        readonly property TextMetrics metrics: TextMetrics {
            text: playerItem.owner.playerName(playerItem.modelData)
            font: Tokens.font.body.small
            elide: Text.ElideRight
            elideWidth: playerItem.owner.menuTextWidth
        }

        icon: modelData === Players.active ? "check" : ""
        text: metrics.elidedText
        activeText: metrics.text
        activeIcon: "animated_images"
        trailingIcon: {
            const start = owner.menuStart;
            if (sessionIndex === start && start > 0)
                return "keyboard_arrow_up";
            if (sessionIndex === start + owner.menuPlayers.length - 1 && sessionIndex < owner.players.length - 1)
                return "keyboard_arrow_down";
            return "";
        }

        onClicked: owner.choose(modelData)
    }
}
