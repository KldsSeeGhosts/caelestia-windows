pragma Singleton
import QtQuick
// Lock surface fixture double; no SystemMonitor sampling. Set gpu to null to
// model a machine without GPU data.
QtObject {
    property var gpu: ({ name: "Fixture GPU" })
    readonly property int type: gpu ? 2 : 3
    readonly property string name: gpu?.name ?? "Unavailable"
    property bool detecting: false
    property real percentage: gpu ? 0.41 : NaN
    property real temperature: NaN
    property real vramUsed: NaN
    property real vramTotal: NaN
}
