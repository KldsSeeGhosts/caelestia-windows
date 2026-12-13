pragma Singleton
import QtQuick
// Lock surface fixture double; no SystemMonitor sampling.
QtObject {
    property var disks: []
    property var primaryDisk: null
    property real percentage: 0.62
}
