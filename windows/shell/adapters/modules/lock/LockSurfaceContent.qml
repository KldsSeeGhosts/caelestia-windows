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
import qs.components.widgets
import qs.services

// Full-screen visual content for one lock monitor. The ownership of locking,
// verification and restoration stays in CaelestiaLock; this item only renders
// state and submits the typed password.
Item {
    id: root

    objectName: "caelestia-lock-surface"

    required property bool inputOwner
    required property ShellScreen screen

    function focusPassword(): void {
        if (inputOwner)
            password.forceActiveFocus(Qt.OtherFocusReason);
    }

    Item {
        id: wallpaperLayer

        anchors.fill: parent
        layer.enabled: true
        layer.effect: MultiEffect {
            blurEnabled: true
            blur: 1
            blurMax: 48
            autoPaddingEnabled: false
        }

        Visual {
            anchors.fill: parent
            source: Wallpapers.currentForScreen(root.screen)
            playing: false
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Qt.alpha(Colours.palette.m3scrim, 0.48)
    }

    ColumnLayout {
        id: clockColumn

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: Math.max(56, parent.height * 0.11)
        spacing: Tokens.spacing.small

        StyledText {
            Layout.alignment: Qt.AlignHCenter
            text: Time.hourStr + ":" + Time.minuteStr + (Time.amPmStr ? " " + Time.amPmStr : "")
            color: Colours.palette.m3primary
            font: Tokens.font.clock.size(Tokens.font.headline.medium.pointSize * 3.4).weight(Font.Bold).build()
        }

        StyledText {
            Layout.alignment: Qt.AlignHCenter
            text: Time.format("dddd, MMMM d")
            color: Colours.palette.m3secondary
            font: Tokens.font.headline.builders.medium.weight(Font.Medium).build()
        }
    }

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(360, Math.max(280, parent.width * 0.28))
        y: Math.max((parent.height - height) / 2, clockColumn.y + clockColumn.height + Tokens.spacing.large)
        spacing: Tokens.spacing.large

        Item {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: 112
            implicitHeight: 112

            MaterialShape {
                id: avatarMask

                anchors.fill: parent
                shape: MaterialShape.Pill
                color: Colours.layer(Colours.palette.m3surfaceContainerHighest, 2)
            }

            Item {
                anchors.fill: parent
                layer.enabled: true
                layer.effect: Mask {
                    maskSource: avatarMask
                }

                Image {
                    id: accountPicture

                    readonly property bool ready: status === Image.Ready

                    anchors.fill: parent
                    fillMode: Image.PreserveAspectCrop
                    source: Quickshell.env("CAELESTIA_ACCOUNT_PICTURE") || ""
                    sourceSize: Qt.size(224, 224)
                }

                Loader {
                    anchors.centerIn: parent
                    active: !accountPicture.ready

                    sourceComponent: MaterialIcon {
                        text: "person"
                        color: Colours.palette.m3onSurfaceVariant
                        fontStyle: Tokens.font.icon.extraLarge
                        fill: 1
                    }
                }
            }
        }

        StyledText {
            Layout.alignment: Qt.AlignHCenter
            text: CaelestiaLock.displayName || CaelestiaLock.userName
            color: Colours.palette.m3onSurface
            font: Tokens.font.headline.builders.small.weight(Font.Medium).build()
        }

        StyledTextField {
            id: password

            Layout.fillWidth: true
            enabled: root.inputOwner && !CaelestiaLock.inputBusy
            activeFocusOnTab: root.inputOwner
            echoMode: TextInput.Password
            placeholderText: "Password"
            leadingIcon: "lock"
            horizontalPadding: Tokens.padding.largeIncreased
            verticalPadding: Tokens.padding.medium
            radius: Tokens.rounding.extraLarge
            type: StyledTextField.Filled
            Accessible.role: Accessible.EditableText
            Accessible.name: "Windows account password"
            onAccepted: CaelestiaLock.submitPassword(text)

            Connections {
                target: CaelestiaLock.service

                function onPasswordClearRequested(): void {
                    password.clear();
                }
            }
        }

        StyledText {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            visible: text.length > 0
            text: CaelestiaLock.verificationRunning ? "Verifying..." : CaelestiaLock.statusMessage
            color: CaelestiaLock.failedAttempts > 0 && !CaelestiaLock.verificationRunning
                ? Colours.palette.m3error : Colours.palette.m3onSurfaceVariant
        }
    }

    StyledRect {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.padding.extraLargeIncreased
        visible: Players.active !== null
        implicitWidth: mediaRow.implicitWidth + Tokens.padding.extraLarge * 2
        implicitHeight: mediaRow.implicitHeight + Tokens.padding.medium * 2
        radius: Tokens.rounding.extraLarge
        color: Qt.alpha(Colours.palette.m3surfaceContainer, 0.72)

        RowLayout {
            id: mediaRow

            anchors.centerIn: parent
            spacing: Tokens.spacing.medium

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

            ColumnLayout {
                Layout.maximumWidth: 320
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
        }
    }

    StyledRect {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Tokens.padding.extraLarge
        visible: Notifs.notClosed.length > 0
        implicitWidth: notificationRow.implicitWidth + Tokens.padding.large * 2
        implicitHeight: notificationRow.implicitHeight + Tokens.padding.small * 2
        radius: Tokens.rounding.full
        color: Qt.alpha(Colours.palette.m3surfaceContainer, 0.72)

        RowLayout {
            id: notificationRow

            anchors.centerIn: parent
            spacing: Tokens.spacing.small

            MaterialIcon {
                text: "notifications"
                color: Colours.palette.m3primary
                fill: 1
            }

            StyledText {
                text: Notifs.notClosed.length === 1 ? "1 notification" : Notifs.notClosed.length + " notifications"
                color: Colours.palette.m3onSurface
                font: Tokens.font.body.medium
            }
        }
    }
}
