pragma Singleton

import QtQuick
import "TestConfig.js" as Config

QtObject {
    property string clipboardText: ""
    function env(name) {
        const value = Config.ENV[name];
        return value === undefined ? "" : String(value);
    }
}
