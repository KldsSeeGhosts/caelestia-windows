pragma Singleton

import QtQuick

QtObject {
    property var calls: []

    function get(url, succeed, fail, headers): void {
        calls.push({url, succeed, fail, headers});
    }
}
