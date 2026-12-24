import QtQuick
import qs.services

QtObject {
    readonly property bool ready: Probe.mediaBackend.ready
    readonly property string lastError: Probe.mediaBackend.lastError
    readonly property var players: Probe.mediaBackend.players
    Component.onCompleted: Probe.nativeMediaCreated++
}
