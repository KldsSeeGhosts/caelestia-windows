pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.components.containers
import qs.services

// One overlay per physical monitor. Windows owns z-order and focus, so the
// backend lockSurface contract reasserts both; this module only keeps the
// password editor focused inside the input-owning window.
Variants {
    id: root

    model: Quickshell.screens

    StyledWindow {
        id: window

        required property ShellScreen modelData
        readonly property bool inputOwner: modelData === (Quickshell.screens[0] ?? null)

        screen: modelData
        name: "lock"
        visible: CaelestiaLock.locked
        lockSurface: CaelestiaLock.locked
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: visible && inputOwner ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        LockSurfaceContent {
            id: content

            anchors.fill: parent
            inputOwner: window.inputOwner
            screen: modelData
        }

        Timer {
            interval: 500
            repeat: true
            running: window.visible && window.inputOwner
            triggeredOnStart: true
            onTriggered: content.focusPassword()
        }
    }
}
