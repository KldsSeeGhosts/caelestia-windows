pragma ComponentBehavior: Bound

import QtQuick
import Caelestia.Config
import qs.components
import qs.services
import "QuotaLogic.js" as Logic

// One account of an opened provider: its name and plan, a meter per window,
// and, only when there is something to say, a notice and its limit resets.
Item {
    id: root
    objectName: "quotaAccount"

    required property var account
    required property double nowMs
    property string provider: ""
    property string name: ""
    property string plan: ""
    // Why the account is not live, or "". `quietNotice` is a reading that is only old.
    property string notice: ""
    property bool quietNotice: false
    property bool first: false
    property bool narrow: false
    property string family: ""
    property Item boundsItem: root
    property Item litAnchor: null

    readonly property var windows: Logic.accountWindows(account)
    // Two windows of one account that shorten to the same caption keep their full titles.
    readonly property var repeated: {
        const seen = {};
        const twice = {};
        for (const w of windows) {
            const caption = Logic.windowLabel(w);
            twice[caption] = seen[caption] === true;
            seen[caption] = true;
        }
        return twice;
    }
    readonly property var credits: account.resetCredits ?? null
    readonly property int creditCount: Number(credits?.count ?? (credits?.expiries ?? []).length) || 0
    readonly property var nextCredit: Logic.resetEntries(credits?.expiries ?? [], nowMs)[0] ?? null
    readonly property var resetDetail: ({ count: creditCount, expiries: credits?.expiries ?? [], nowMs: nowMs })

    readonly property int inset: 12
    readonly property int pad: 8
    readonly property real innerWidth: width - inset * 2
    readonly property real metersWidth: narrow ? innerWidth : 188
    readonly property color muted: Colours.paletteFor(Config.screen).m3onSurfaceVariant

    signal resetsHover(Item anchor, bool active)
    signal resetsClicked(Item anchor)
    signal controlFocused(Item control)

    implicitHeight: resets.y + resets.height + pad
    height: implicitHeight

    Rectangle {
        visible: !root.first
        x: root.inset
        width: root.innerWidth
        height: 1
        color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, Colours.light ? 0.45 : 0.30)
    }

    Item {
        id: identity
        readonly property real blockHeight: nameText.implicitHeight + (planText.visible && !root.narrow ? planText.implicitHeight : 0)
        x: root.inset
        y: root.narrow ? root.pad : root.pad + Math.max(0, Math.round((body.height - blockHeight) / 2))
        width: root.narrow ? root.innerWidth : root.innerWidth - root.metersWidth - 10
        height: blockHeight

        StyledText {
            id: nameText
            objectName: "quotaAccountName"
            width: root.narrow && planText.visible ? Math.min(implicitWidth, parent.width - planText.width - 6) : parent.width
            text: root.name
            elide: Text.ElideMiddle
            color: Colours.paletteFor(Config.screen).m3onSurface
            font.family: root.family
            font.pixelSize: 13
            font.weight: Font.Medium
        }
        StyledText {
            id: planText
            objectName: "quotaAccountPlan"
            visible: root.plan !== ""
            x: root.narrow ? nameText.width + 6 : 0
            y: root.narrow ? nameText.implicitHeight - implicitHeight : nameText.implicitHeight
            width: root.narrow ? Math.min(implicitWidth, parent.width / 2) : parent.width
            text: root.plan
            elide: Text.ElideRight
            color: root.muted
            font.family: root.family
            font.pixelSize: 11
        }
        HoverHandler { id: identityHover }
        QuotaToolTip {
            visible: identityHover.hovered && (nameText.truncated || planText.truncated)
            text: [root.name, root.plan].filter(s => s).join(" · ")
            boundsItem: root.boundsItem
            family: root.family
        }
    }

    Item {
        id: body
        // Meter heights are fixed, so the row knows its height before any
        // layout pass and the drawer never resizes while it slides.
        readonly property real metersHeight: {
            let sum = 0;
            for (const w of root.windows)
                sum += meterHeight(w);
            return root.windows.length ? sum : 21;
        }
        function meterReflows(w: var): bool {
            const caption = root.repeated[Logic.windowLabel(w)] === true ? Logic.title(w) : Logic.shortTitle(w);
            return Logic.title(w).includes("·") || caption.length > 6;
        }
        function meterHeight(w: var): real {
            return meterReflows(w) ? 35 : 21;
        }
        function meterY(index: int): real {
            let y = 0;
            for (let i = 0; i < index && i < root.windows.length; i++)
                y += meterHeight(root.windows[i]);
            return y;
        }
        x: root.narrow ? root.inset : root.width - root.inset - root.metersWidth
        y: root.narrow ? root.pad + identity.height + 4 : root.pad
        width: root.metersWidth
        height: root.narrow ? metersHeight : Math.max(metersHeight, identity.blockHeight)

        Repeater {
            model: root.windows
            delegate: QuotaMeter {
                required property var modelData
                required property int index
                y: body.meterY(index) + (root.narrow ? 0 : Math.round((body.height - body.metersHeight) / 2))
                width: body.width
                limit: modelData
                nowMs: root.nowMs
                family: root.family
                provider: root.provider
                accountLabel: root.name
                boundsItem: root.boundsItem
                resetColWidth: 52
                preferFullTitle: root.repeated[Logic.windowLabel(modelData)] === true
            }
        }
        StyledText {
            objectName: "quotaAccountNoLimits"
            visible: root.windows.length === 0
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            horizontalAlignment: root.narrow ? Text.AlignLeft : Text.AlignRight
            text: qsTr("No limits reported")
            color: root.muted
            font.family: root.family
            font.pixelSize: 12
        }
    }

    Item {
        id: noticeLine
        objectName: "quotaAccountNotice"
        readonly property bool shown: root.notice !== ""
        visible: shown
        x: root.inset
        y: body.y + body.height + (shown ? 6 : 0)
        width: root.innerWidth
        height: shown ? noticeText.implicitHeight : 0
        Accessible.role: Accessible.StaticText
        Accessible.name: root.notice
        MaterialIcon {
            id: noticeIcon
            text: root.quietNotice ? "schedule" : "warning"
            fill: root.quietNotice ? 0 : 1
            color: root.quietNotice ? root.muted : Colours.paletteFor(Config.screen).m3tertiary
            fontStyle: Tokens.font.icon.builders.small.scale(0.75).build()
            Accessible.ignored: true
        }
        StyledText {
            id: noticeText
            anchors.left: noticeIcon.right
            anchors.leftMargin: 6
            anchors.right: parent.right
            text: root.notice
            wrapMode: Text.WordWrap
            color: root.quietNotice ? root.muted : Colours.paletteFor(Config.screen).m3onSurface
            font.family: root.family
            font.pixelSize: 12
        }
    }

    QuotaValueRow {
        id: resets
        objectName: "quotaLimitResets"
        visible: root.creditCount > 0
        x: root.inset
        y: noticeLine.y + noticeLine.height + (visible ? 4 : 0)
        width: root.innerWidth
        height: visible ? implicitHeight : 0
        family: root.family
        glyph: "restart_alt"
        label: qsTr("Limit resets")
        value: qsTr("%1 available").arg(root.creditCount)
        severity: root.nextCredit?.severity ?? "normal"
        hasDetail: true
        lit: root.litAnchor === figure
        onDetailHover: (anchor, active) => root.resetsHover(anchor, active)
        onDetailClicked: anchor => root.resetsClicked(anchor)
        onActiveFocusChanged: if (activeFocus) root.controlFocused(this)
    }
}
