import QtQuick

// Dashboard media fixture backend. It replaces the staged native facade so the
// Players singleton never references the Mpris singleton: no GSMTC worker, no
// artwork cache and no transport request. The fixture writes players directly.
QtObject {
    property bool ready: true
    property string lastError: ""
    property var players: ({
            values: []
        })
}
