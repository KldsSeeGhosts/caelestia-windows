pragma Singleton

import QtQuick
import qs.services

QtObject {
    readonly property bool outputControlsAvailable: false
    readonly property bool outputVolumeControlsAvailable: false
    Component.onCompleted: Probe.audioCreated++
}
