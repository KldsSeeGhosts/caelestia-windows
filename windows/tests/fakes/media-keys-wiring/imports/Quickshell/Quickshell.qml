pragma Singleton

import QtQuick
import "TestConfig.js" as Config

QtObject {
    property var screens: []
    function env(name) {
        const value = Config.ENV[name];
        return value === undefined ? "" : String(value);
    }
}
