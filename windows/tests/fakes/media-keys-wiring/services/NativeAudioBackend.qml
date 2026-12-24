import QtQuick
import qs.services

QtObject {
    readonly property var backend: Probe.audioBackend
    Component.onCompleted: Probe.nativeAudioCreated++
}
