pragma Singleton

import QtQml

QtObject {
    id: root

    property var managedFocusFollowsMouseSupported: true
    property bool focusFollowsMouse: false
    property int focusFollowsMouseDelayMs: 0
    property bool raiseOnFocus: false
    property list<string> writes

    onFocusFollowsMouseChanged: root.writes.push("enabled:" + root.focusFollowsMouse)
    onFocusFollowsMouseDelayMsChanged: root.writes.push("delay:" + root.focusFollowsMouseDelayMs)
    onRaiseOnFocusChanged: root.writes.push("raise:" + root.raiseOnFocus)
}
