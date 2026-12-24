import QtQuick
import qs.services

QtObject {
    id: root
    property string name: ""
    property string description: ""
    signal pressed()
    signal released()
    Component.onCompleted: Probe.recordShortcut(root.name)
}
