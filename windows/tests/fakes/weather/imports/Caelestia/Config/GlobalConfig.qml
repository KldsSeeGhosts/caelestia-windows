pragma Singleton

import QtQuick

QtObject {
    property QtObject services: QtObject {
        property string weatherLocation
        property int weatherUnits
    }
}
