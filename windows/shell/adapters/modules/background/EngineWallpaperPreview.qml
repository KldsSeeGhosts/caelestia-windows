pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Windows as Native
import Caelestia.Multimedia
import qs.components.containers
import qs.services

// Shows a picker preview while Wallpaper Engine owns the desktop. The shell's
// own wallpaper is held below the engine's window, so previewing there would
// be invisible. The backend embeds a Bottom panel in the same desktop host
// without adding it to that held group, which leaves it above the engine and
// below the desktop icons. It never touches the engine or its saved wallpaper.
Variants {
    id: root

    property list<ShellScreen> screens
    // Outside the desktop host the panel would be an ordinary window over the
    // icons, so it needs the host to be live and to have accepted our panels.
    readonly property bool allowed: "underlayActive" in desktopLayer && desktopLayer.active
        && desktopLayer.underlayActive && !desktopLayer.embedRefused
    // Injectable for the offscreen fixture.
    property var desktopLayer: Native.DesktopLayer

    model: allowed ? screens : []

    LazyLoader {
        id: loader

        required property ShellScreen modelData
        readonly property string source: Wallpapers.enginePreviewForScreen(modelData)

        // Moving between tiles can end one preview just before the next
        // starts. Hold the last one briefly so the engine does not flash.
        property string shownSource: ""
        onSourceChanged: {
            if (source) {
                hold.stop();
                shownSource = source;
            } else {
                hold.restart();
            }
        }
        Component.onCompleted: shownSource = source

        property Timer hold: Timer {
            id: hold

            interval: 150
            onTriggered: loader.shownSource = ""
        }

        active: shownSource !== ""

        StyledWindow {
            id: win

            // Stay hidden until the first picture is decoded. Later ones
            // replace it in place.
            property bool primed: false

            screen: loader.modelData
            name: "wallpaper-preview"
            visible: primed
            color: "black"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Bottom
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            mask: Region {}

            anchors.top: true
            anchors.bottom: true
            anchors.left: true
            anchors.right: true

            Visual {
                // Sized from the screen: the window has no size until shown.
                width: loader.modelData.width
                height: loader.modelData.height
                source: loader.shownSource
                animate: false
                onReadyChanged: if (ready) win.primed = true
                Component.onCompleted: if (ready) win.primed = true
            }
        }
    }
}