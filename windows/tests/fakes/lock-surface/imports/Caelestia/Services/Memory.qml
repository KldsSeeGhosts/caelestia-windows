pragma Singleton
import QtQuick
// Lock surface fixture double; no SystemMonitor sampling.
QtObject {
    property real total: 32 * 1024 * 1024
    property real used: 13.4 * 1024 * 1024
    readonly property real percentage: total > 0 ? used / total : 0
}
