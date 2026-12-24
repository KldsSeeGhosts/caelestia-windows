pragma ComponentBehavior: Bound

import QtQuick

// A pooled limit: one bar with an equal segment for each account, each filled
// to what that account has left. Too many accounts for the width draw as one
// plain bar of the pooled share.
Item {
    id: root
    objectName: "quotaPoolBar"

    // QuotaLogic.pooledLimits()[n].
    required property var pool
    readonly property int gap: 3
    readonly property int minSegment: 10
    readonly property bool split: pool.segments.length > 1
        && (width - gap * (pool.segments.length - 1)) / pool.segments.length >= minSegment
    readonly property int count: split ? pool.segments.length : 1
    readonly property real segmentWidth: (width - gap * (count - 1)) / count

    implicitHeight: 8

    Repeater {
        model: root.count
        delegate: QuotaBar {
            required property int index
            readonly property var segment: root.split ? (root.pool.segments[index] ?? null) : root.pool
            objectName: "quotaPoolSegment"
            x: index * (root.segmentWidth + root.gap)
            width: root.segmentWidth
            height: root.height
            fraction: segment?.remaining ?? null
            severity: segment?.severity ?? "normal"
        }
    }
}
