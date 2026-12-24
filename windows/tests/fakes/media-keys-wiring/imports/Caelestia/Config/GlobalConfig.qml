pragma Singleton

import QtQuick

QtObject {
    property var windows: ({})
    property QtObject services: QtObject {
        property real maxVolume: 1.0
        property real audioIncrement: 0.05
        property int visualiserBars: 0
        property string defaultPlayer: ""
        property QtObject playerAliases: QtObject {
            property var values: []
        }
    }
    function forScreen(name) {
        return {
            dashboard: { enabled: false },
            background: { visualiser: { enabled: false } }
        };
    }
}
