pragma ComponentBehavior: Bound

import QtQuick
import Caelestia.Config
import qs.components
import qs.services
import "QuotaLogic.js" as Logic

// One limit of a provider: its name and what is left, the pooled bar, and when
// capacity comes back. Hovering it asks for the per-account detail.
Item {
    id: root
    objectName: "quotaLimit"

    required property var pool
    required property double nowMs
    property string provider: ""
    property string family: ""

    readonly property var share: pool.remaining
    readonly property bool several: pool.segments.length > 1
    readonly property string percentText: share === null ? "—" : Math.round(share * 100) + "%"
    readonly property string reset: Logic.resetShort(pool.next?.resetsAt ?? "", nowMs)
    readonly property string caption: {
        if (share === null)
            return qsTr("Not reported");
        if (Math.round(share * 100) >= 100)
            return qsTr("Full");
        if (reset === "")
            return "";
        if (!several)
            return reset === "soon" ? qsTr("Resets soon") : qsTr("Resets in %1").arg(reset);
        const gain = Math.round((pool.next?.gain ?? 0) * 100);
        return reset === "soon" ? qsTr("+%1% soon").arg(gain) : qsTr("+%1% in %2").arg(gain).arg(reset);
    }
    readonly property color valueColour: pool.severity === "critical" ? Colours.paletteFor(Config.screen).m3error
        : pool.severity === "warning" ? Colours.paletteFor(Config.screen).m3tertiary
        : share === null ? Colours.paletteFor(Config.screen).m3onSurfaceVariant : Colours.paletteFor(Config.screen).m3onSurface

    signal detailHover(Item anchor, bool active)

    implicitHeight: 50
    Accessible.role: Accessible.StaticText
    Accessible.name: [provider, Logic.title(pool),
        share === null ? qsTr("not reported") : qsTr("%1 percent left").arg(Math.round(share * 100)),
        several ? qsTr("%1 accounts").arg(pool.segments.length) : "",
        share !== null && reset !== "" && caption !== "" && Math.round(share * 100) < 100
            ? qsTr("resets in %1").arg(Logic.resetSpoken(pool.next?.resetsAt ?? "", nowMs)) : ""].filter(s => s).join(", ")

    StyledText {
        objectName: "quotaLimitLabel"
        anchors.left: parent.left
        anchors.right: percent.left
        anchors.rightMargin: 6
        anchors.baseline: percent.baseline
        text: root.pool.label
        elide: Text.ElideRight
        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
        font.family: root.family
        font.pixelSize: 12
    }
    StyledText {
        id: percent
        objectName: "quotaLimitLeft"
        anchors.right: parent.right
        y: 0
        text: root.percentText
        color: root.valueColour
        font.family: root.family
        font.pixelSize: 13
        font.weight: Font.DemiBold
        font.features: ({"tnum": 1})
    }
    QuotaPoolBar {
        id: bar
        y: 21
        width: parent.width
        height: 8
        pool: root.pool
    }
    StyledText {
        objectName: "quotaLimitCaption"
        y: 34
        width: parent.width
        text: root.caption
        elide: Text.ElideRight
        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
        font.family: root.family
        font.pixelSize: 11
        font.features: ({"tnum": 1})
    }

    HoverHandler {
        onHoveredChanged: if (root.several) root.detailHover(bar, hovered)
    }
}
