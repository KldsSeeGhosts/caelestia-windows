pragma Singleton

import QtQuick
import "TestConfig.js" as Config

QtObject {
    property var windows: JSON.parse(JSON.stringify(Config.WINDOWS ?? {}))
}
