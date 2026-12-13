pragma Singleton

import QtQuick
import Quickshell

// Lock surface fixture double for the Players facade. No GSMTC backend,
// artwork cache or transport request exists behind it; the fixture sets the
// active player and records each control press.
Singleton {
    id: root

    property var presses: []
    property var active: player
    readonly property bool activeCanGoPrevious: active !== null
    readonly property bool activeCanGoNext: active !== null
    readonly property bool activeCanTogglePlaying: active !== null

    function getArtUrl(player): string {
        return player?.trackArtUrl ?? "";
    }

    readonly property QtObject player: QtObject {
        property string trackTitle: "Midnight City"
        property string trackArtist: "M83"
        property string trackArtUrl: Quickshell.shellPath("assets/wallpaper.webp")
        property bool isPlaying: false
        property bool positionSupported: true
        property real position: 83
        property real length: 244

        function previous(): void {
            root.presses = root.presses.concat(["previous"]);
        }

        function next(): void {
            root.presses = root.presses.concat(["next"]);
        }

        function togglePlaying(): void {
            root.presses = root.presses.concat(["toggle"]);
        }
    }
}
