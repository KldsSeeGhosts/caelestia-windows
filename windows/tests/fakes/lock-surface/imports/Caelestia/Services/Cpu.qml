pragma Singleton
import QtQuick
// Lock surface fixture double; no SystemMonitor sampling.
QtObject {
    property string name: "Fixture CPU"
    property real percentage: 0.23
    property real temperature: 54
}
