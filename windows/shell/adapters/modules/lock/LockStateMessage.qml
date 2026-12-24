pragma ComponentBehavior: Bound

import QtQuick
import Caelestia.Config
import qs.components
import qs.services

// Message line under the password field, from the Linux Caelestia lock
// (modules/lock/center/StateMessage.qml, GPL-3.0). Errors scale in and flash
// in the error colour; otherwise Caps Lock and Num Lock hints appear.
Item {
    id: root

    readonly property string msg: CaelestiaLock.verificationRunning ? "" : CaelestiaLock.statusMessage
    readonly property bool msgIsError: CaelestiaLock.failedAttempts > 0
    readonly property string stateMsg: {
        if (Hypr.capsLock && Hypr.numLock)
            return "Caps Lock and Num Lock are on.";
        if (Hypr.capsLock)
            return "Caps Lock is on.";
        return "";
    }

    function flash(): void {
        exitAnim.stop();
        if (message.scale < 1)
            appearAnim.restart();
        else
            flashAnim.restart();
    }

    onMsgChanged: {
        if (msg) {
            message.text = msg;
            flash();
        } else {
            appearAnim.stop();
            flashAnim.stop();
            exitAnim.start();
        }
    }

    Component.onCompleted: {
        if (msg) {
            message.text = msg;
            message.scale = 1;
            message.opacity = 1;
        }
    }

    implicitHeight: Math.max(message.implicitHeight, stateMessage.implicitHeight)

    StyledText {
        id: stateMessage

        anchors.left: parent.left
        anchors.right: parent.right
        text: root.stateMsg
        scale: root.stateMsg && !root.msg ? 1 : 0.7
        opacity: root.stateMsg && !root.msg ? 1 : 0
        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
        font: Tokens.font.body.small
        horizontalAlignment: Qt.AlignHCenter
        wrapMode: Text.WrapAtWordBoundaryOrAnywhere

        Behavior on scale {
            Anim {}
        }

        Behavior on opacity {
            Anim {
                type: Anim.DefaultEffects
            }
        }
    }

    StyledText {
        id: message

        anchors.left: parent.left
        anchors.right: parent.right
        scale: 0.7
        opacity: 0
        color: root.msgIsError ? Colours.paletteFor(Config.screen).m3error : Colours.paletteFor(Config.screen).m3onSurfaceVariant
        font: Tokens.font.body.small
        horizontalAlignment: Qt.AlignHCenter
        wrapMode: Text.WrapAtWordBoundaryOrAnywhere

        Anim {
            id: appearAnim

            type: Anim.DefaultEffects
            target: message
            properties: "scale,opacity"
            to: 1
            onFinished: flashAnim.restart()
        }

        SequentialAnimation {
            id: flashAnim

            loops: 2

            FlashAnim {
                to: 0.3
            }
            FlashAnim {
                to: 1
            }
        }

        ParallelAnimation {
            id: exitAnim

            Anim {
                target: message
                property: "scale"
                to: 0.7
                type: Anim.StandardLarge
            }
            Anim {
                target: message
                property: "opacity"
                to: 0
                type: Anim.StandardLarge
            }
        }
    }

    component FlashAnim: NumberAnimation {
        target: message
        property: "opacity"
        duration: Tokens.anim.durations.small
        easing.type: Easing.Linear
    }
}
