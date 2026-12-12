pragma Singleton

import QtQuick
import qs.services

QtObject {
    readonly property bool activeCanTogglePlaying: false
    readonly property bool activeCanGoNext: false
    readonly property bool activeCanGoPrevious: false
    readonly property bool activeCanStop: false
    Component.onCompleted: Probe.playersCreated++
}
