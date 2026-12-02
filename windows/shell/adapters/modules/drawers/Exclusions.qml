pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Windows
import Caelestia.Config

// Windows stand-in for modules/drawers/Exclusions.qml, staged only by the
// combined and installed shell. Preserve upstream's four per-edge exclusions:
// the left edge reserves the bar, the other edges reserve the border. Unlike
// the former rendering-window fixtures, each AppBarExclusion is only a hidden Win32
// message window around the native AppBar reservation. No QQuickWindow,
// scene-graph render thread, graphics device or swapchain is created.
// Fullscreen keeps the reservations registered so the work area does not
// change while applications save and restore their window placement; the
// native object answers ABN_FULLSCREENAPP by lowering its helper HWND instead.
Scope {
    id: root

    required property ShellScreen screen
    required property int zone
    property bool active: true
    property bool fullscreen: false
    // Optional deterministic border reservation for the isolated frame
    // fixture. The staged shell keeps the configured border thickness.
    property int borderZone: -1
    readonly property int effectiveBorderZone: root.borderZone >= 0
        ? root.borderZone : (root.screen ? GlobalConfig.forScreen(root.screen.name).border.thickness : 0)

    AppBarExclusion {
        screen: root.screen
        edge: Qt.LeftEdge
        exclusiveZone: root.zone
        enabled: root.active && root.zone > 0
    }

    AppBarExclusion {
        screen: root.screen
        edge: Qt.TopEdge
        exclusiveZone: root.effectiveBorderZone
        enabled: root.active && root.effectiveBorderZone > 0
    }

    AppBarExclusion {
        screen: root.screen
        edge: Qt.RightEdge
        exclusiveZone: root.effectiveBorderZone
        enabled: root.active && root.effectiveBorderZone > 0
    }

    AppBarExclusion {
        screen: root.screen
        edge: Qt.BottomEdge
        exclusiveZone: root.effectiveBorderZone
        enabled: root.active && root.effectiveBorderZone > 0
    }
}
