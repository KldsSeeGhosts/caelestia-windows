pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import M3Shapes
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// Pill password field from caelestia-sddm's locklike theme and the Linux
// Caelestia lock (modules/lock/center/PasswordInput.qml and InputField.qml,
// GPL-3.0). A real, transparent TextInput keeps keyboard focus, accessibility
// and submission exactly as before; the visible layer only draws one Material
// shape per typed character, never the characters themselves.
StyledRect {
    id: root

    required property real centerScale
    required property int centerWidth
    required property bool inputOwner

    readonly property alias editor: editor
    readonly property bool hasText: editor.length > 0
    readonly property bool verifying: CaelestiaLock.verificationRunning
    readonly property bool coolingDown: CaelestiaLock.inputBusy && !CaelestiaLock.verificationRunning
    readonly property list<int> shapeQueue: {
        const shapes = [MaterialShape.Slanted, MaterialShape.Arch, MaterialShape.Fan, MaterialShape.Arrow, MaterialShape.SemiCircle, MaterialShape.Triangle, MaterialShape.Diamond, MaterialShape.ClamShell, MaterialShape.Pentagon, MaterialShape.Gem, MaterialShape.Sunny, MaterialShape.VerySunny, MaterialShape.Cookie4Sided, MaterialShape.Ghostish, MaterialShape.SoftBurst];
        for (let i = shapes.length - 1; i > 0; i--) {
            const j = Math.floor(Math.random() * (i + 1));
            [shapes[i], shapes[j]] = [shapes[j], shapes[i]];
        }
        return shapes;
    }

    function submit(): void {
        if (root.inputOwner && editor.enabled && editor.length > 0)
            CaelestiaLock.submitPassword(editor.text);
    }

    function shake(): void {
        shakeAnim.restart();
    }

    implicitWidth: {
        const w = centerWidth * 0.8;
        return hasText ? w : Math.min(w, placeholderMetrics.width + enterButton.implicitHeight * 2 + input.spacing * 2 + Tokens.padding.medium * 2);
    }
    implicitHeight: input.implicitHeight + Tokens.padding.small

    color: Colours.tPaletteFor(Config.screen).m3surfaceContainer
    radius: Tokens.rounding.full

    Behavior on implicitWidth {
        Anim {}
    }

    // The wrong-password wobble from caelestia-sddm's PasswordInput.
    SequentialAnimation {
        id: shakeAnim

        ShakeStep {
            to: -6
        }
        ShakeStep {
            to: 6
        }
        ShakeStep {
            to: -4
        }
        ShakeStep {
            to: 4
        }
        ShakeStep {
            to: -2
        }
        ShakeStep {
            to: 2
        }
        ShakeStep {
            to: 0
        }
    }

    component ShakeStep: NumberAnimation {
        target: root
        property: "rotation"
        duration: 50
    }

    Connections {
        target: CaelestiaLock.service

        function onPasswordClearRequested(): void {
            editor.clear();
        }
    }

    RowLayout {
        id: input

        anchors.fill: parent
        anchors.margins: Tokens.padding.extraSmall
        spacing: Tokens.spacing.medium

        Item {
            id: iconWrapper

            Layout.fillHeight: true
            // Square like the enter button; a height binding would loop
            // through the pill's implicit width.
            implicitWidth: enterButton.implicitHeight

            MaterialIcon {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: 1
                text: "lock"
                color: CaelestiaLock.failedAttempts > 0 && !root.verifying ? Colours.paletteFor(Config.screen).m3error : Colours.paletteFor(Config.screen).m3onSurfaceVariant
                fontStyle: Tokens.font.icon.builders.medium.scale(root.centerScale).build()
                opacity: root.verifying ? 0 : 1

                Behavior on opacity {
                    Anim {
                        type: Anim.DefaultEffects
                    }
                }
            }

            LoadingIndicator {
                anchors.centerIn: parent
                implicitSize: iconWrapper.height - Tokens.padding.small * 2
                visible: root.verifying
            }
        }

        Item {
            id: field

            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            TextMetrics {
                id: placeholderMetrics

                text: placeholder.text
                font: placeholder.font
            }

            StyledText {
                id: placeholder

                anchors.centerIn: parent
                anchors.verticalCenterOffset: 1
                text: {
                    if (root.verifying)
                        return "Verifying...";
                    if (root.coolingDown)
                        return "Please wait...";
                    return "Enter your password";
                }
                animate: true
                color: root.verifying ? Colours.paletteFor(Config.screen).m3secondary : Colours.paletteFor(Config.screen).m3outline
                font: Tokens.font.body.builders.medium.scale(root.centerScale).width(110).build()
                opacity: root.hasText ? 0 : 1

                Behavior on opacity {
                    Anim {
                        type: Anim.DefaultEffects
                    }
                }
            }

            ListView {
                id: charList

                anchors.centerIn: parent
                anchors.horizontalCenterOffset: implicitWidth > field.width ? -(implicitWidth - field.width) / 2 : 0
                implicitWidth: count * implicitHeight + Math.max(0, count - 1) * spacing + implicitHeight
                implicitHeight: Tokens.font.body.medium.pointSize
                orientation: Qt.Horizontal
                spacing: Tokens.spacing.extraSmall
                interactive: false
                model: ListModel {
                    id: charModel
                }

                delegate: CharItem {}

                Behavior on implicitWidth {
                    Anim {}
                }
            }

            TextInput {
                id: editor

                anchors.fill: parent
                enabled: root.inputOwner && !CaelestiaLock.inputBusy
                activeFocusOnTab: root.inputOwner
                echoMode: TextInput.Password
                passwordMaskDelay: 0
                color: "transparent"
                selectionColor: "transparent"
                selectedTextColor: "transparent"
                selectByMouse: false
                cursorDelegate: Item {}
                verticalAlignment: TextInput.AlignVCenter
                Accessible.role: Accessible.EditableText
                Accessible.name: "Windows account password"
                onAccepted: root.submit()
                onTextChanged: {
                    while (charModel.count < length)
                        charModel.append({});
                    while (charModel.count > length)
                        charModel.remove(charModel.count - 1);
                }
            }
        }

        Item {
            id: enterButton

            implicitWidth: implicitHeight
            implicitHeight: {
                const h = enterIcon.implicitHeight + Tokens.padding.extraSmall * 2;
                return h % 2 === 0 ? h : h + 1;
            }

            MaterialShape {
                anchors.fill: parent
                color: root.hasText ? Colours.paletteFor(Config.screen).m3primary : Colours.layer(Colours.paletteFor(Config.screen).m3surfaceContainerHigh, 2)
                shape: root.hasText ? MaterialShape.Arrow : MaterialShape.Circle
                scale: !root.hasText ? 1 : mouse.pressed ? 0.6 : mouse.containsMouse ? 0.8 : 0.7
                rotation: 90

                Behavior on scale {
                    Anim {
                        type: Anim.FastSpatial
                    }
                }

                Behavior on color {
                    CAnim {}
                }

                MouseArea {
                    id: mouse

                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: root.inputOwner
                    cursorShape: root.hasText ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.submit()
                }
            }

            MaterialIcon {
                id: enterIcon

                anchors.centerIn: parent
                text: "arrow_forward"
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                fontStyle: Tokens.font.icon.builders.medium.scale(root.centerScale * 1.2).build()
                opacity: root.hasText ? 0 : 1

                Behavior on opacity {
                    Anim {
                        type: Anim.DefaultEffects
                    }
                }
            }
        }
    }

    component CharItem: Item {
        id: char

        required property int index

        implicitWidth: charList.implicitHeight
        implicitHeight: charList.implicitHeight

        ListView.onRemove: {
            initAnim.stop();
            removeAnim.start();
        }

        SequentialAnimation {
            id: initAnim

            running: true

            ParallelAnimation {
                Anim {
                    target: char
                    property: "opacity"
                    from: 0
                    to: 1
                    type: Anim.DefaultEffects
                }
                Anim {
                    target: char
                    property: "scale"
                    from: 0
                    to: 1
                    type: Anim.FastSpatial
                }
            }
            PauseAnimation {
                duration: 180 * Tokens.anim.durations.scale
            }
            PropertyAction {
                target: charShape
                property: "shape"
                value: MaterialShape.Circle
            }
            Anim {
                target: charShape
                property: "scale"
                to: 2 / 3
                type: Anim.FastSpatial
            }
        }

        SequentialAnimation {
            id: removeAnim

            PropertyAction {
                target: char
                property: "ListView.delayRemove"
                value: true
            }
            ParallelAnimation {
                Anim {
                    target: char
                    property: "opacity"
                    to: 0
                    type: Anim.DefaultEffects
                }
                Anim {
                    target: char
                    property: "scale"
                    to: 0.5
                }
            }
            PropertyAction {
                target: char
                property: "ListView.delayRemove"
                value: false
            }
        }

        MaterialShape {
            id: charShape

            anchors.centerIn: parent
            implicitSize: charList.implicitHeight * 1.5
            shape: root.shapeQueue[char.index % root.shapeQueue.length] ?? MaterialShape.Circle
            color: Colours.paletteFor(Config.screen).m3onSurface
        }

        // The software scene graph cannot draw Material shapes; keep a dot.
        Rectangle {
            anchors.centerIn: parent
            visible: char.GraphicsInfo.api === GraphicsInfo.Software
            implicitWidth: charList.implicitHeight * 2 / 3
            implicitHeight: implicitWidth
            radius: implicitWidth / 2
            color: Colours.paletteFor(Config.screen).m3onSurface
        }
    }
}
