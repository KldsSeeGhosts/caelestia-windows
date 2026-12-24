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
// date, the ClamShell avatar and the pill password field. The side cards show
// the reference's live information: fetch, media, weather, resource gauges
// and the read-only notification dock (LockFetch, LockMedia, LockWeather,
// LockResources, LockNotifDock). The input-owning (primary) monitor gets the
// card; the others show the matching backdrop.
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
        color: Qt.alpha(Colours.paletteFor(Config.screen).m3surface, 1)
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
            color: Qt.alpha(Colours.paletteFor(Config.screen).m3scrim, 0.4)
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
            color: Qt.alpha(Colours.paletteFor(Config.screen).m3shadow, 0.7)
        }

        StyledRect {
            id: cardBackground

            anchors.fill: parent
            color: Colours.tPaletteFor(Config.screen).m3surface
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
                    Layout.preferredHeight: root.cardHeight * 0.22
                }

                LockFetch {
                    id: fetch

                    objectName: "lock-fetch"
                    Layout.fillWidth: true
                    Layout.fillHeight: !media.visible
                    rootHeight: root.cardHeight
                    userName: CaelestiaLock.userName
                }

                LockMedia {
                    id: media

                    objectName: "lock-media"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    bottomLeftRadius: Tokens.rounding.extraLarge * 1.5 - Tokens.padding.extraLargeIncreased / 2
                    visible: Players.active !== null && Players.active !== undefined
                    active: root.inputOwner && CaelestiaLock.locked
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
                    color: Colours.paletteFor(Config.screen).m3onSurface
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

                LockWeather {
                    objectName: "lock-weather"
                    Layout.fillWidth: true
                    topRightRadius: Tokens.rounding.extraLarge * 1.5 - Tokens.padding.extraLargeIncreased / 2
                    rootHeight: root.cardHeight
                    visible: Weather.cc !== null && Weather.cc !== undefined
                }

                LockResources {
                    objectName: "lock-resources"
                    Layout.fillWidth: true
                }

                LockNotifDock {
                    objectName: "lock-notifications"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    bottomRightRadius: Tokens.rounding.extraLarge * 1.5 - Tokens.padding.extraLargeIncreased / 2
                }
            }
        }
    }

    component Card: StyledRect {
        color: Colours.tPaletteFor(Config.screen).m3surfaceContainer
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
            text: greeting.phase + " <font color=\"" + Colours.paletteFor(Config.screen).m3primary + "\">" + (CaelestiaLock.displayName || CaelestiaLock.userName) + "</font>"
            color: Colours.paletteFor(Config.screen).m3onSurface
            font: Tokens.font.headline.builders.large.scale(root.centerScale * 1.1).build()
            fontSizeMode: Text.Fit
            minimumPointSize: Tokens.font.title.medium.pointSize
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
            color: Colours.tPaletteFor(Config.screen).m3surfaceContainerHighest
            layer.enabled: true
        }

        MaterialIcon {
            anchors.centerIn: parent
            text: "person"
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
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
