pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.services
import "QuotaLogic.js" as Logic

// One window of an account in the Accounts list: a ~21 dp single-line meter for
// standard windows (window label, 5 dp proportional bar, tabular remaining % and
// compact reset countdown), reflowing long or model-scoped labels onto a compact
// line above while keeping the % and reset columns aligned. Missing is not zero.
Item {
    id: root
    objectName: "quotaMeter"

    required property var limit
    required property double nowMs
    property string provider: ""
    property string accountLabel: ""
    property string family: ""
    property Item boundsItem: root
    property int windowColWidth: 36
    property int pctColWidth: 38
    property int resetColWidth: 48
    property int columnSpacing: 5
    property bool preferFullTitle: false

    readonly property var remaining: Logic.remaining(limit)
    readonly property string label: Logic.title(limit)
    readonly property bool scoped: label.indexOf("·") >= 0
    readonly property string baseCompactLabel: {
        if (!scoped)
            return Logic.shortTitle(limit);
        const parts = label.split("·");
        const scope = parts[0].trim();
        const period = Logic.shortTitle({ title: parts.slice(1).join(" · ").trim() });
        return scope && period ? scope + " · " + period : label;
    }
    readonly property string compactLabel: preferFullTitle ? label : baseCompactLabel
    readonly property string reset: Logic.resetShort(limit.resetsAt, nowMs)
    readonly property string severity: Logic.severity(remaining)
    readonly property bool usedUp: Logic.isUsedUp(remaining)
    readonly property bool needsReflow: scoped || compactLabel.length > 6

    readonly property color muted: Colours.paletteFor(Config.screen).m3onSurfaceVariant
    readonly property color severityColour: (usedUp || severity === "critical") ? Colours.paletteFor(Config.screen).m3error
        : severity === "warning" ? Colours.paletteFor(Config.screen).m3tertiary : Colours.paletteFor(Config.screen).m3primary
    readonly property color valueColour: remaining === null ? muted
        : (usedUp || severity !== "normal") ? severityColour : Colours.paletteFor(Config.screen).m3onSurface
    readonly property string displayPercent: remaining === null ? "—" : Math.round(remaining * 100) + "%"
    readonly property string displayReset: reset === "soon" ? qsTr("soon") : reset

    readonly property string tooltipText: {
        const valuePart = remaining === null
            ? qsTr("Not reported")
            : usedUp
                ? qsTr("0% left (used up)")
                : qsTr("%1% left (%2% used)").arg(Math.round(remaining * 100)).arg(100 - Math.round(remaining * 100));
        const clockText = resetClock(limit.resetsAt || "");
        const resetPart = reset === "soon"
            ? qsTr("Resets soon")
            : reset
                ? (clockText ? qsTr("Resets in %1 (%2)").arg(reset).arg(clockText) : qsTr("Resets in %1").arg(reset))
                : "";
        return [label + ": " + valuePart, resetPart].filter(s => s).join(" · ");
    }

    implicitHeight: needsReflow ? 35 : 21
    height: implicitHeight
    Accessible.role: Accessible.StaticText
    Accessible.name: [provider, accountLabel, label,
        remaining === null ? qsTr("not reported") : usedUp ? qsTr("used up") : qsTr("%1 percent left").arg(Math.round(remaining * 100)),
        reset ? qsTr("resets in %1").arg(Logic.resetSpoken(limit.resetsAt, nowMs)) : ""].filter(s => s).join(", ")

    function resetClock(resetAt: string): string {
        const d = new Date(resetAt);
        if (!Number.isFinite(d.getTime()))
            return "";
        const now = new Date(root.nowMs);
        const days = Math.round((new Date(d.getFullYear(), d.getMonth(), d.getDate()) - new Date(now.getFullYear(), now.getMonth(), now.getDate())) / 86400000);
        if (days <= 0)
            return Qt.formatTime(d, "h:mm AP");
        if (days < 7)
            return Qt.formatDateTime(d, "ddd h AP");
        return Qt.formatDate(d, "MMM d");
    }

    Column {
        anchors.fill: parent
        spacing: 1

        // Reflowed label line for model-specific or long window titles.
        StyledText {
            id: scopedLabel
            objectName: "quotaMeterScopedLabel"
            visible: root.needsReflow
            width: parent.width
            height: root.needsReflow ? 14 : 0
            verticalAlignment: Text.AlignVCenter
            text: root.compactLabel
            elide: Text.ElideRight
            color: root.muted
            font.family: root.family
            font.pixelSize: 11
            font.weight: Font.Medium
        }

        RowLayout {
            id: line
            width: parent.width
            height: root.needsReflow ? 20 : 21
            spacing: root.columnSpacing

            StyledText {
                id: meterLabel
                objectName: "quotaMeterLabel"
                visible: !root.needsReflow
                Layout.preferredWidth: root.windowColWidth
                Layout.alignment: Qt.AlignVCenter
                horizontalAlignment: Text.AlignLeft
                text: root.compactLabel
                elide: Text.ElideRight
                color: root.muted
                font.family: root.family
                font.pixelSize: 11
            }

            QuotaBar {
                id: bar
                objectName: "quotaBar"
                Layout.fillWidth: true
                Layout.minimumWidth: 20
                Layout.preferredHeight: 5
                Layout.alignment: Qt.AlignVCenter
                height: 5
                fraction: root.remaining
                severity: root.usedUp ? "critical" : root.severity
            }

            StyledText {
                id: valueText
                objectName: "quotaMeterLeft"
                Layout.preferredWidth: root.pctColWidth
                Layout.alignment: Qt.AlignVCenter
                horizontalAlignment: Text.AlignRight
                text: root.displayPercent
                color: root.valueColour
                font.family: root.family
                font.pixelSize: 13
                font.weight: root.remaining === null ? Font.Normal : (root.usedUp || root.severity !== "normal") ? Font.DemiBold : Font.Medium
                font.features: ({"tnum": 1})
            }

            StyledText {
                id: resetText
                objectName: "quotaMeterReset"
                Layout.preferredWidth: root.resetColWidth
                Layout.alignment: Qt.AlignVCenter
                horizontalAlignment: Text.AlignRight
                text: root.displayReset
                elide: Text.ElideRight
                color: root.muted
                font.family: root.family
                font.pixelSize: 12
                font.features: ({"tnum": 1})
            }
        }
    }

    HoverHandler { id: meterHover }
    QuotaToolTip {
        visible: meterHover.hovered
        text: root.tooltipText
        boundsItem: root.boundsItem
        family: root.family
    }
}
