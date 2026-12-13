pragma Singleton

import QtQuick
import Quickshell

// Lock surface fixture double for the Notifs facade. It holds plain records
// only: no native server, mirror, banner helper or history file. Each record
// counts the lock/unlock calls the dock makes and records any close() call,
// which the read-only lock must never make.
Singleton {
    id: root

    property var closeCalls: []
    property var list: [
        record.createObject(root, { appName: "Discord", summary: "Alex", body: "are we still on for tonight?", timeStr: "2m" }),
        record.createObject(root, { appName: "Discord", summary: "Sam", body: "sent a photo", timeStr: "5m" }),
        record.createObject(root, { appName: "Outlook", summary: "Weekly sync moved", body: "The design review is now on Thursday at 3 PM.", timeStr: "14m", urgency: 2 }),
        record.createObject(root, { appName: "Caelestia", summary: "Wallpaper updated", body: "The colour scheme now follows the new wallpaper.", timeStr: "1h", urgency: 0 })
    ]
    readonly property var notClosed: list.filter(n => !n.closed)

    property Component record: Component {
        QtObject {
            property string appName
            property string summary
            property string body
            property string image
            property string appIcon
            property string timeStr
            property int urgency: 1
            property bool closed: false
            property int locks: 0

            function lock(item): void {
                locks++;
            }

            function unlock(item): void {
                locks--;
            }

            function close(): void {
                root.closeCalls = root.closeCalls.concat([appName]);
            }
        }
    }
}
