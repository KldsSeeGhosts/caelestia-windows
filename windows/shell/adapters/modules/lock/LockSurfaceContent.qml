pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import M3Shapes
import Caelestia.Config
import Caelestia.Multimedia
import qs.components
import qs.components.controls
import qs.components.effects
import qs.services
import qs.utils

// Full-screen visual content for one lock monitor. The ownership of locking,
// verification and restoration stays in CaelestiaLock; this item only renders
// state and submits the typed password.
//
// The layout follows caelestia-sddm's locklike theme
// (https://github.com/ItsABigIgloo/caelestia-sddm) and the Linux Caelestia lock
// it is styled after (caelestia-dots/shell modules/lock), both GPL-3.0: a
// blurred, dimmed wallpaper; one rounded card sized from the screen height;
// side columns of tonal cards; and a centre column with the split clock, the
// date, the ClamShell avatar and the pill password field. The input-owning
// (primary) monitor gets the card; the others show the matching backdrop.
Item {
    id: root

    objectName: "caelestia-lock-surface"

    required property bool inputOwner
    required property ShellScreen screen
    property string wallpaperSource: Wallpapers.currentForScreen(root.screen)

    // Screens taller than 1440 logical pixels (a 4K panel at 100%) scale the
    // whole card, so it keeps the proportions it has at 1080p and 1440p.
    readonly property real uiScale: Math.max(1, height / 1440)
    readonly property real layoutWidth: width / uiScale
    readonly property real layoutHeight: height / uiScale
    readonly property real cardHeight: layoutHeight * Tokens.sizes.lock.heightMult
    readonly property real cardWidth: Math.min(layoutWidth - Tokens.padding.extraLargeIncreased * 2, cardHeight * Tokens.sizes.lock.ratio)
    readonly property real centerScale: Math.min(1, layoutHeight / 1440)
    readonly property int centerWidth: Tokens.sizes.lock.centerWidth * centerScale
    readonly property alias password: passwordInput.editor
    readonly property alias baseLayer: baseLayer
    readonly property alias backdrop: backdrop

    function focusPassword(): void {
        if (inputOwner)
            passwordInput.editor.forceActiveFocus(Qt.OtherFocusReason);
    }

    // Replays the entrance whenever the overlay is shown again.
    function playIntro(): void {
        introAnim.restart();
    }

    Component.onCompleted: playIntro()

    Connections {
        target: CaelestiaLock

        function onLockedChanged(): void {
            if (CaelestiaLock.locked)
                root.playIntro();
        }
    }

    Connections {
        target: CaelestiaLock.service

        function onAuthenticationFailed(): void {
            passwordInput.shake();
            stateMessage.flash();
        }
    }

    ParallelAnimation {
        id: introAnim

        Anim {
            target: backdrop
            property: "opacity"
            from: 0
            to: 1
            type: Anim.StandardLarge
        }
        Anim {
            target: card
            property: "scale"
            from: 0.5
            to: 1
            type: Anim.FastSpatial
        }
        Anim {
            target: card
            property: "opacity"
            from: 0
            to: 1
            type: Anim.DefaultEffects
        }
    }

    // The overlay window is transparent and the backdrop fades in, so this
    // opaque layer covers the desktop from the first frame on every monitor.
    Rectangle {
        id: baseLayer

        anchors.fill: parent
        color: Qt.alpha(Colours.palette.m3surface, 1)
    }

    Item {
        id: backdrop

        anchors.fill: parent

        // As in caelestia-sddm, the blur draws over the plain wallpaper, so
        // the wallpaper still shows if the effect cannot render.
        Visual {
            id: wallpaper

            anchors.fill: parent
            source: root.wallpaperSource
            playing: false
        }

        MultiEffect {
            anchors.fill: parent
            source: wallpaper
            autoPaddingEnabled: false
            blurEnabled: true
            blur: 1
            blurMax: 64
            blurMultiplier: 1
        }

        // caelestia-sddm dims the blurred wallpaper with 40% black.
        Rectangle {
            anchors.fill: parent
            color: Qt.alpha(Colours.palette.m3scrim, 0.4)
        }
    }

    Item {
        id: card

        anchors.centerIn: parent
        width: root.cardWidth
        height: root.cardHeight
        visible: root.inputOwner
        transform: Scale {
            origin.x: card.width / 2
            origin.y: card.height / 2
            xScale: root.uiScale
            yScale: root.uiScale
        }

        RectangularShadow {
            anchors.fill: parent
            radius: cardBackground.radius
            blur: 15
            color: Qt.alpha(Colours.palette.m3shadow, 0.7)
        }

        StyledRect {
            id: cardBackground

            anchors.fill: parent
            color: Colours.tPalette.m3surface
            radius: Tokens.rounding.extraLarge * 1.5
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: Tokens.padding.extraLargeIncreased / 2
            spacing: Tokens.spacing.largeIncreased * 2

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                spacing: Tokens.spacing.medium

                GreetingCard {
                    Layout.fillWidth: true
                    Layout.preferredHeight: root.cardHeight * 0.28
                }

                FetchCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                }

                MediaCard {
                    Layout.fillWidth: true
                    visible: Players.active !== null
                }
            }

            ColumnLayout {
                id: center

                Layout.preferredWidth: root.centerWidth
                Layout.fillWidth: false
                Layout.fillHeight: true
                spacing: Tokens.spacing.largeIncreased

                LockClock {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: Tokens.padding.large
                    centerScale: root.centerScale
                }

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: Time.format("dddd • d MMM").toUpperCase()
                    color: Colours.palette.m3onSurface
                    font: Tokens.font.title.builders.medium.weight(Font.DemiBold).build()
                }

                ProfilePic {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: Tokens.spacing.extraExtraLarge * root.centerScale
                    Layout.bottomMargin: Tokens.spacing.extraLarge * root.centerScale
                }

                LockPasswordInput {
                    id: passwordInput

                    Layout.alignment: Qt.AlignHCenter
                    centerScale: Math.max(0.8, root.centerScale)
                    centerWidth: root.centerWidth
                    inputOwner: root.inputOwner
                }

                LockStateMessage {
                    id: stateMessage

                    Layout.fillWidth: true
                }

                Item {
                    Layout.fillHeight: true
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                spacing: Tokens.spacing.medium

                WeatherCard {
                    Layout.fillWidth: true
                    visible: Weather.cc !== null && Weather.cc !== undefined
                }

                NotificationsCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                }
            }
        }
    }

    component Card: StyledRect {
        color: Colours.tPalette.m3surfaceContainer
        radius: Tokens.rounding.medium
        clip: true
    }

    // caelestia-sddm's top-left welcome card.
    component GreetingCard: Card {
        id: greeting

        readonly property string phase: {
            const hour = Time.hours;
            if (hour >= 20 || hour < 4)
                return "Good night";
            if (hour < 12)
                return "Good morning";
            if (hour < 18)
                return "Good afternoon";
            return "Good evening";
        }

        radius: Tokens.rounding.extraLarge
        topLeftRadius: Tokens.rounding.extraLarge * 1.5 - Tokens.padding.extraLargeIncreased / 2

        StyledText {
            anchors.fill: parent
            anchors.margins: Tokens.padding.large
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            wrapMode: Text.WordWrap
            textFormat: Text.StyledText
            text: greeting.phase + " <font color=\"" + Colours.palette.m3primary + "\">" + (CaelestiaLock.displayName || CaelestiaLock.userName) + "</font>"
            color: Colours.palette.m3onSurface
            font: Tokens.font.headline.builders.large.scale(root.centerScale * 1.1).build()
            fontSizeMode: Text.Fit
            minimumPointSize: Tokens.font.title.medium.pointSize
        }
    }

    // caelestiafetch.sh card from the Linux lock and caelestia-sddm.
    component FetchCard: Card {
        id: fetch

        readonly property bool wide: width > Tokens.sizes.lock.largeFontWidth
        readonly property font monoFont: wide ? Tokens.font.mono.medium : Tokens.font.mono.small
        readonly property int boxSize: Tokens.font.body.medium.pointSize * 2

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Tokens.padding.extraLarge
            spacing: Tokens.spacing.small

            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spacing.medium

                StyledRect {
                    implicitWidth: prompt.implicitWidth + Tokens.padding.medium * 2
                    implicitHeight: prompt.implicitHeight + Tokens.padding.small * 2
                    color: Colours.palette.m3primary
                    radius: Tokens.rounding.medium

                    StyledText {
                        id: prompt

                        anchors.centerIn: parent
                        text: ">"
                        color: Colours.palette.m3onPrimary
                        font: fetch.monoFont
                    }
                }

                StyledText {
                    Layout.fillWidth: true
                    text: "caelestiafetch.sh"
                    elide: Text.ElideRight
                    color: Colours.palette.m3onSurface
                    font: fetch.monoFont
                }
            }

            Item {
                Layout.fillHeight: true
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spacing.extraLarge

                Logo {
                    Layout.preferredWidth: fetch.width * 0.3
                    Layout.preferredHeight: Layout.preferredWidth * implicitHeight / implicitWidth
                    Layout.alignment: Qt.AlignVCenter
                    visible: fetch.width > Tokens.sizes.lock.largeLogoWidth
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: Tokens.spacing.medium

                    Repeater {
                        model: [
                            "OS  : " + SysInfo.osPrettyName,
                            "WM  : " + SysInfo.wm,
                            "USER: " + (CaelestiaLock.userName || SysInfo.user),
                            "UP  : " + SysInfo.uptimeShort
                        ]

                        StyledText {
                            required property string modelData

                            Layout.fillWidth: true
                            text: modelData
                            elide: Text.ElideRight
                            color: Colours.palette.m3onSurface
                            font: fetch.monoFont
                        }
                    }
                }
            }

            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: Tokens.spacing.large
                spacing: Tokens.spacing.largeIncreased

                Repeater {
                    model: Math.max(0, Math.min(8, Math.floor((fetch.width - Tokens.padding.extraLarge * 2 + Tokens.spacing.largeIncreased) / (fetch.boxSize + Tokens.spacing.largeIncreased))))

                    StyledRect {
                        required property int index

                        implicitWidth: fetch.boxSize
                        implicitHeight: fetch.boxSize
                        radius: Tokens.rounding.medium
                        color: Colours.palette[`term${index}`] ?? [Colours.palette.m3primary, Colours.palette.m3secondary, Colours.palette.m3tertiary, Colours.palette.m3error, Colours.palette.m3primaryContainer, Colours.palette.m3secondaryContainer, Colours.palette.m3tertiaryContainer, Colours.palette.m3onSurface][index]
                    }
                }
            }

            Item {
                Layout.fillHeight: true
            }
        }
    }

    // Media controls kept from the first lock, restyled as the Linux lock's
    // bottom-left media card.
    component MediaCard: Card {
        radius: Tokens.rounding.medium
        bottomLeftRadius: Tokens.rounding.extraLarge * 1.5 - Tokens.padding.extraLargeIncreased / 2
        implicitHeight: mediaRow.implicitHeight + Tokens.padding.large * 2

        RowLayout {
            id: mediaRow

            anchors.fill: parent
            anchors.margins: Tokens.padding.large
            spacing: Tokens.spacing.small

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                StyledText {
                    Layout.fillWidth: true
                    text: Players.active?.trackTitle ?? ""
                    elide: Text.ElideRight
                    color: Colours.palette.m3onSurface
                    font: Tokens.font.body.builders.medium.weight(Font.Medium).build()
                }

                StyledText {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: Players.active?.trackArtist ?? ""
                    elide: Text.ElideRight
                    color: Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.small
                }
            }

            IconButton {
                icon: "skip_previous"
                type: IconButton.Text
                disabled: Players.activeCanGoPrevious !== true
                Accessible.name: "Previous track"
                onClicked: Players.active?.previous()
            }

            IconButton {
                icon: Players.active?.isPlaying === true ? "pause" : "play_arrow"
                type: IconButton.Filled
                disabled: Players.activeCanTogglePlaying !== true
                Accessible.name: Players.active?.isPlaying === true ? "Pause" : "Play"
                onClicked: Players.active?.togglePlaying()
            }

            IconButton {
                icon: "skip_next"
                type: IconButton.Text
                disabled: Players.activeCanGoNext !== true
                Accessible.name: "Next track"
                onClicked: Players.active?.next()
            }
        }
    }

    // Shows the weather the shell already has; the lock adds no weather requests.
    component WeatherCard: Card {
        radius: Tokens.rounding.extraLarge
        topRightRadius: Tokens.rounding.extraLarge * 1.5 - Tokens.padding.extraLargeIncreased / 2
        implicitHeight: weatherRow.implicitHeight + Tokens.padding.extraLarge * 2

        RowLayout {
            id: weatherRow

            anchors.centerIn: parent
            spacing: Tokens.spacing.large

            MaterialIcon {
                text: Weather.icon
                color: Colours.palette.m3secondary
                fontStyle: Tokens.font.icon.builders.extraLarge.scale(1.6 * root.centerScale).build()
            }

            ColumnLayout {
                spacing: Tokens.spacing.extraSmall

                StyledText {
                    text: Weather.temp
                    color: Colours.palette.m3primary
                    font: Tokens.font.headline.builders.large.weight(Font.Medium).build()
                }

                StyledText {
                    text: Weather.city ? Weather.description + " • " + Weather.city : Weather.description
                    color: Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.medium
                }
            }
        }
    }

    // Privacy: the lock shows only how many notifications wait, never their
    // content, like caelestia-sddm's "Unlock for notifications" card.
    component NotificationsCard: Card {
        id: notifCard

        readonly property int count: Notifs.notClosed.length

        radius: Tokens.rounding.medium
        bottomRightRadius: Tokens.rounding.extraLarge * 1.5 - Tokens.padding.extraLargeIncreased / 2

        ColumnLayout {
            anchors.centerIn: parent
            width: parent.width - Tokens.padding.extraLarge * 2
            spacing: Tokens.spacing.large

            MaterialShape {
                Layout.alignment: Qt.AlignHCenter
                implicitSize: Tokens.font.icon.extraLarge.pointSize * 3.2 * root.centerScale + Tokens.padding.large
                shape: MaterialShape.Cookie9Sided
                color: Colours.tPalette.m3surfaceContainerHigh

                MaterialIcon {
                    anchors.centerIn: parent
                    text: notifCard.count > 0 ? "notifications_unread" : "notifications"
                    color: Colours.palette.m3onSurfaceVariant
                    fill: 1
                    fontStyle: Tokens.font.icon.builders.extraLarge.scale(1.4 * root.centerScale).build()
                }
            }

            StyledText {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: {
                    const count = notifCard.count;
                    if (count === 0)
                        return "No notifications";
                    return count === 1 ? "1 notification" : count + " notifications";
                }
                color: Colours.palette.m3onSurface
                font: Tokens.font.title.builders.medium.weight(Font.Medium).build()
            }

            StyledText {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: "Unlock for notifications"
                color: Colours.palette.m3outline
                font: Tokens.font.mono.small
            }
        }
    }

    // The Linux lock's ClamShell avatar (modules/lock/center/ProfilePic.qml).
    component ProfilePic: Item {
        id: pic

        implicitWidth: Math.round(root.centerWidth * 0.7)
        implicitHeight: Math.round(root.centerWidth * 0.7)

        MaterialShape {
            id: avatarShape

            anchors.centerIn: parent
            implicitSize: pic.implicitWidth
            shape: MaterialShape.ClamShell
            color: Colours.tPalette.m3surfaceContainerHighest
            layer.enabled: true
        }

        MaterialIcon {
            anchors.centerIn: parent
            text: "person"
            color: Colours.palette.m3onSurfaceVariant
            fontStyle: Tokens.font.icon.size(root.centerWidth / 4).build()
            visible: !accountPicture.ready
        }

        Image {
            id: accountPicture

            readonly property bool ready: status === Image.Ready

            anchors.fill: avatarShape
            fillMode: Image.PreserveAspectCrop
            source: Quickshell.env("CAELESTIA_ACCOUNT_PICTURE") || ""
            sourceSize: Qt.size(pic.implicitWidth * 2 * root.uiScale, pic.implicitWidth * 2 * root.uiScale)
            visible: ready
            layer.enabled: true
            layer.effect: Mask {
                maskSource: avatarShape
            }
        }
    }
}
