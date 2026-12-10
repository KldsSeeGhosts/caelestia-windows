pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services
import "QuotaLogic.js" as Logic
import "../../utils/FileUrls.js" as FileUrls

// The agent usage drawer, in the shell's own Material 3 language: a tab bar
// (Priority | All usage) like the dashboard's, one scroll of tonal cards and a
// footer with the update status, a refresh button and the "More" menu.
// All usage has a card per provider: its header gauges the most any account
// has left in each window, and opens to the accounts' meters and reset
// credits, then the provider's spend. Priority leads with the lowest window,
// then what is running out, what is used up and what cannot be read. The
// rules behind both views follow OpenUsage (github.com/robinebers/openusage,
// MIT; see QuotaLogic.js). The Wrapper supplies the 12 dp margin round all of it.
Item {
    id: root
    objectName: "quotaContent"
    property bool loading: false
    property bool hasError: false
    property string error: ""
    property bool revealed: false
    readonly property string family: Tokens.font.body.small.family
    readonly property color muted: Colours.paletteFor(Config.screen).m3onSurfaceVariant
    readonly property double staleAfter: Math.max(180000, Quota.refreshIntervalMs * 3)
    // The chosen view lives in the service, so it outlasts the drawer closing.
    readonly property string view: Quota.usageView
    // Only Priority reads the board. All usage has its own per-provider model.
    readonly property var board: view === "priority"
        ? Logic.priorityBoard(Quota.providers, account => root.readProblem(account))
        : ({ attention: [], usedUp: [], notices: [], showsClearRow: false, summary: "" })
    // Priority's hero: the window with the least left that is not used up.
    readonly property var lowest: board.attention.length > 0 ? board.attention[0] : null

    readonly property int gap: Tokens.spacing.medium
    // Providers opened in All usage, by provider id. Kept while the drawer is
    // hidden, like the chosen view.
    property var expanded: ({})

    function toggleProvider(provider: string): void {
        const next = Object.assign({}, root.expanded);
        next[provider] = !next[provider];
        root.expanded = next;
    }
    // The line under a provider's name: how many accounts and their plans, or
    // the one account's plan (its name when no plan is reported).
    function providerSubtitle(group: var): string {
        const accounts = group.accounts || [];
        const plans = [];
        for (const account of accounts) {
            const tier = root.tierName(account);
            if (tier && plans.indexOf(tier) < 0)
                plans.push(tier);
        }
        if (accounts.length === 1)
            return plans[0] || root.accountName(accounts[0]);
        return [qsTr("%1 accounts").arg(accounts.length), plans.join(", ")].filter(s => s).join(" · ");
    }
    // The provider's worst notice for its header: a warning before a clock.
    function providerNotice(group: var): var {
        let old = null;
        for (const account of group.accounts || []) {
            const state = root.accountState(account);
            const text = root.accountNotice(account, state);
            if (!text)
                continue;
            const line = (group.accounts.length > 1 ? root.accountName(account) + ": " : "") + text;
            if (!root.onlyOld(account, state))
                return { text: line, old: false };
            old = old ?? { text: line, old: true };
        }
        return old ?? { text: "", old: false };
    }

    implicitWidth: QuotaConfig.panelWidth - Tokens.padding.medium * 2
    implicitHeight: Math.min(segments.height + root.gap + body.contentHeight + footer.height,
        QuotaConfig.panelHeight - Tokens.padding.medium * 2)

    // Accounts and Settings. The drawer has no account screen of its own:
    // quota sources and the panel switch live in Nexus, so the Wrapper closes
    // the drawer and opens Nexus there.
    signal accountsRequested()
    signal settingsRequested()

    // Called when the drawer hides: back to the top.
    function resetScroll(): void {
        body.contentY = 0;
        menu.open = false;
        popover.dismiss();
    }

    // The popover keys: Return opens Accounts, Ctrl+, Settings and Ctrl+R
    // refreshes. Keys a focused control uses itself never reach here.
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Escape && popover.open) {
            popover.dismiss();
        } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && event.modifiers === Qt.NoModifier) {
            root.accountsRequested();
        } else if (event.key === Qt.Key_Comma && event.modifiers === Qt.ControlModifier) {
            root.settingsRequested();
        } else if (event.key === Qt.Key_R && event.modifiers === Qt.ControlModifier) {
            if (!root.loading && Quota.configured)
                Quota.refresh(true);
        } else {
            return;
        }
        event.accepted = true;
    }

    // A provider's usage for one range as the breakdown detail: CPA's analytics
    // give a cost per provider and range; a hub read adds the tokens, their
    // mix and Top Models (Logic.usageDetail).
    Component {
        id: breakdownDetail
        QuotaBreakdown { family: root.family }
    }
    Component {
        id: resetsDetail
        QuotaResets { family: root.family }
    }
    function accountState(account: var): string {
        return Logic.accountState(account, Quota.nowMs, root.staleAfter, root.hasError);
    }
    function minutesAgo(time: double): string {
        if (!Number.isFinite(time) || time <= 0) return "";
        const mins = Math.max(0, Math.floor((Quota.nowMs - time) / 60000));
        if (mins < 1) return qsTr("just now");
        if (mins < 60) return qsTr("%1m ago").arg(mins);
        if (mins < 1440) return qsTr("%1h ago").arg(Math.floor(mins / 60));
        return qsTr("%1d ago").arg(Math.floor(mins / 1440));
    }
    function relativeTime(stamp: string): string {
        return root.minutesAgo(Date.parse(stamp)) || qsTr("Not reported");
    }
    function accountName(account: var): string {
        const label = String(account.accountLabel || account.name || qsTr("Account"));
        return (label.includes("@") ? label.split("@")[0] : label).replace(/\*{2,}/g, "•••");
    }
    function tierName(account: var): string {
        return String(account.tierLabel || "").split("·").pop().trim();
    }
    // A stale reading with no error behind it is only old: it is marked with a
    // clock, not the warning triangle.
    function onlyOld(account: var, state: string): bool {
        return state === "stale" && !account.unavailable && !account.quotaError && !account.errorText && !root.hasError;
    }
    // Short reason an account is not live, or "" when it is.
    function accountNotice(account: var, state: string): string {
        if (state === "cooldown")
            return qsTr("On cooldown until %1. Not routable.").arg(Qt.formatDateTime(new Date(account.cooldownUntil), "ddd h:mm AP"));
        if (state === "disabled")
            return qsTr("Disabled in CPA. Not routable.") + (account.statusMessage ? " " + account.statusMessage : "");
        if (state === "auth")
            return account.quotaError || qsTr("Reconnect this provider in CPA Manager.");
        if (state === "none")
            return qsTr("Quota has not been reported for this account.");
        if (state === "stale") {
            const stamp = account.quotaUpdatedAt || account.updatedAt || "";
            return (account.quotaError || account.errorText || account.usageStatusText || qsTr("Showing saved quota."))
                + (stamp ? " " + qsTr("Reading from %1.").arg(root.relativeTime(stamp)) : "");
        }
        return "";
    }
    // Why an account's current usage cannot be read, for Priority's Needs
    // attention (it lists accounts whose read failed, not routing states).
    function readProblem(account: var): string {
        const state = root.accountState(account);
        return state === "auth" || (state === "stale" && !root.onlyOld(account, state)) ? root.accountNotice(account, state) : "";
    }
    // Provider marks are not shipped (their redistribution terms are not
    // settled): they come from the user's own provider-icons folder as
    // <provider>.svg, with an optional <provider>-light.svg for light schemes.
    // QuotaLogo shows the provider's initials when the file is missing.
    function providerIconSource(providerId: string): url {
        const name = Logic.iconName(providerId);
        if (!name || !QuotaConfig.providerIconsDir)
            return "";
        return FileUrls.fromLocalPath(QuotaConfig.providerIconsDir + "/" + name + (Colours.light ? "-light.svg" : ".svg"));
    }
    function providerIconAlt(providerId: string): url {
        const name = Logic.iconName(providerId);
        return name && QuotaConfig.providerIconsDir && Colours.light ? FileUrls.fromLocalPath(QuotaConfig.providerIconsDir + "/" + name + ".svg") : "";
    }
    function providerName(account: var): string {
        return account.providerLabel || Quota.providerDisplayName(account.provider);
    }
    function zaiPeakText(): string {
        const now = new Date(Quota.nowMs);
        if (now.getUTCHours() < 1 || now.getUTCHours() >= 15) return "";
        const end = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate(), 15);
        const mins = Math.max(1, Math.floor((end - Quota.nowMs) / 60000));
        return qsTr("Ends in %1h %2m").arg(Math.floor(mins / 60)).arg(mins % 60);
    }
    // The footer countdown: minutes rounded up from a minute out, then seconds.
    readonly property string nextUpdateText: {
        if (Quota.nextUpdateAt <= 0) return "";
        const secs = Math.ceil((Quota.nextUpdateAt - Quota.nowMs) / 1000);
        if (secs <= 0) return qsTr("Update due");
        return secs >= 60 ? qsTr("Next update in %1m").arg(Math.ceil(secs / 60)) : qsTr("Next update in %1s").arg(secs);
    }
    // How much of the wait to the next update is left, for the footer's ring.
    readonly property real nextUpdateFraction: Quota.nextUpdateAt <= 0 || Quota.effectiveRefreshMs <= 0 ? 0
        : Math.max(0, Math.min(1, (Quota.nextUpdateAt - Quota.nowMs) / Quota.effectiveRefreshMs))
    // All clear's last line: the tightest window anywhere.
    readonly property string tightestText: {
        const t = root.view === "priority" ? Logic.tightest(Quota.providers) : null;
        return t ? qsTr("Tightest window: %1 %2, %3% left").arg(root.providerName(t.account)).arg(Logic.title(t.limit)).arg(Math.round(t.remaining * 100)) : "";
    }

    // A group of Priority rows: its name and a count badge.
    component GroupHeader: RowLayout {
        id: groupHeader
        property string text: ""
        property int count: 0
        property bool warn: false
        x: 4
        width: parent ? parent.width - 8 : 0
        height: 28
        spacing: 8
        Accessible.role: Accessible.Heading
        Accessible.name: qsTr("%1, %2").arg(text).arg(count)
        StyledText {
            text: groupHeader.text
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            font.family: root.family
            font.pixelSize: 13
            font.weight: Font.Medium
        }
        Rectangle {
            Layout.preferredHeight: 20
            Layout.preferredWidth: Math.max(20, countText.implicitWidth + 12)
            radius: 10
            color: groupHeader.warn ? Qt.alpha(Colours.paletteFor(Config.screen).m3tertiary, 0.18) : Colours.paletteFor(Config.screen).m3surfaceContainerHighest
            StyledText {
                id: countText
                anchors.centerIn: parent
                text: groupHeader.count
                color: groupHeader.warn ? Colours.paletteFor(Config.screen).m3tertiary : Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font.family: root.family
                font.pixelSize: 11
                font.weight: Font.DemiBold
                font.features: ({"tnum": 1})
            }
        }
        Item { Layout.fillWidth: true }
    }
    // A tonal text button (Open settings, Accounts, View all usage).
    component TonalButton: AbstractButton {
        id: tonal
        property string label: ""
        property bool quiet: false
        implicitHeight: 40
        implicitWidth: tonalText.implicitWidth + 32
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        Accessible.role: Accessible.Button
        Accessible.name: label
        Keys.onReturnPressed: tonal.click()
        Keys.onEnterPressed: tonal.click()
        background: Rectangle {
            radius: height / 2
            color: tonal.quiet ? "transparent" : Colours.paletteFor(Config.screen).m3secondaryContainer
            border.width: tonal.visualFocus ? 2 : 0
            border.color: Colours.paletteFor(Config.screen).m3primary
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: tonal.quiet ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3onSecondaryContainer
                opacity: tonal.down ? 0.1 : tonal.hovered ? 0.08 : 0
            }
        }
        contentItem: StyledText {
            id: tonalText
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: tonal.label
            color: tonal.quiet ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3onSecondaryContainer
            font.family: root.family
            font.pixelSize: 13
            font.weight: Font.Medium
        }
    }
    // A 40 dp round icon button for the footer.
    component RoundButton: AbstractButton {
        id: round
        property string glyph: ""
        property string label: ""
        width: 40
        height: 40
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        Accessible.role: Accessible.Button
        Accessible.name: label
        Keys.onReturnPressed: round.click()
        Keys.onEnterPressed: round.click()
        background: Rectangle {
            radius: height / 2
            color: Qt.alpha(Colours.paletteFor(Config.screen).m3onSurface, round.down ? 0.1 : round.hovered ? 0.08 : 0)
            border.width: round.visualFocus ? 2 : 0
            border.color: Colours.paletteFor(Config.screen).m3primary
        }
        contentItem: MaterialIcon {
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: round.glyph
            opacity: round.enabled ? 1 : 0.38
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            fontStyle: Tokens.font.icon.builders.small.build()
        }
        QuotaToolTip { visible: round.hovered; text: round.label; boundsItem: root; family: root.family }
    }

    QuotaSegments {
        id: segments
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        family: root.family
        current: root.view
        model: [
            { key: "priority", label: qsTr("Priority"), icon: "bolt" },
            { key: "all", label: qsTr("All usage"), icon: "donut_large" }
        ]
        onActivated: key => Quota.usageView = key
    }

    StyledFlickable {
        id: body
        objectName: "quotaBody"
        anchors.top: segments.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        // The scroll bar sits in the drawer's outer margin, not over the cards.
        anchors.rightMargin: -Tokens.padding.small
        anchors.bottom: footer.top
        clip: true
        activeFocusOnTab: true
        contentWidth: root.width
        contentHeight: stack.implicitHeight + root.gap * 2
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        // A detail belongs to the figure it points at; scrolling moves that away.
        onContentYChanged: if (!popover.explicit) popover.dismiss()
        StyledScrollBar.vertical: StyledScrollBar {
            objectName: "quotaScrollBar"
            flickable: body
        }

        // A focus ring, so the keyboard can see which part is scrolling.
        Rectangle {
            parent: body
            anchors.fill: parent
            anchors.rightMargin: Tokens.padding.small
            visible: body.activeFocus
            z: 2
            radius: Tokens.rounding.large
            color: "transparent"
            border.width: 2
            border.color: Colours.paletteFor(Config.screen).m3primary
        }

        function scrollBy(delta: real): void {
            contentY = Math.max(0, Math.min(Math.max(0, contentHeight - height), contentY + delta));
        }
        // Keeps a control the keyboard reached in view.
        function ensureVisible(target: Item): void {
            const top = target.mapToItem(contentItem, 0, 0).y;
            if (top < contentY) scrollBy(top - contentY);
            else if (top + target.height > contentY + height) scrollBy(top + target.height - contentY - height);
        }
        Keys.onUpPressed: scrollBy(-44)
        Keys.onDownPressed: scrollBy(44)
        Keys.onPressed: event => {
            if (event.key === Qt.Key_PageUp) scrollBy(-height * 0.9);
            else if (event.key === Qt.Key_PageDown) scrollBy(height * 0.9);
            else if (event.key === Qt.Key_Home) scrollBy(-contentHeight);
            else if (event.key === Qt.Key_End) scrollBy(contentHeight);
            else return;
            event.accepted = true;
        }

        Column {
            id: stack
            objectName: "quotaStack"
            y: root.gap
            width: root.width
            spacing: root.gap

            // Nothing to show: a tonal icon, what is wrong and, where the fix
            // is in Settings, a way there. Accounts live in CPA Manager.
            Column {
                objectName: "quotaEmpty"
                readonly property bool unconfigured: Quota.status === "unconfigured"
                visible: Quota.providerGroups.length === 0
                width: parent.width
                topPadding: 32
                bottomPadding: 32
                spacing: 8
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 72
                    height: 72
                    radius: 36
                    color: Quota.keyRefused ? Colours.paletteFor(Config.screen).m3errorContainer : Colours.paletteFor(Config.screen).m3secondaryContainer
                    MaterialIcon {
                        anchors.centerIn: parent
                        text: parent.parent.unconfigured ? "settings_alert" : Quota.keyRefused ? "key_off" : "data_usage"
                        color: Quota.keyRefused ? Colours.paletteFor(Config.screen).m3onErrorContainer : Colours.paletteFor(Config.screen).m3onSecondaryContainer
                        fontStyle: Tokens.font.icon.builders.large.build()
                        Accessible.ignored: true
                    }
                }
                StyledText {
                    width: parent.width
                    topPadding: 8
                    horizontalAlignment: Text.AlignHCenter
                    text: parent.unconfigured ? qsTr("Not configured")
                        : Quota.keyRefused ? qsTr("Key rejected") : qsTr("No usage yet")
                    color: Colours.paletteFor(Config.screen).m3onSurface
                    font.family: root.family
                    font.pixelSize: 20
                    font.weight: Font.Medium
                    Accessible.role: Accessible.Heading
                    Accessible.name: text
                }
                StyledText {
                    id: emptyText
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(260, parent.width - 32)
                    horizontalAlignment: Text.AlignHCenter
                    text: parent.unconfigured ? qsTr("Add cpa-agents.json to the shell config folder.")
                        : Quota.keyRefused ? root.error : qsTr("No agent usage records found.")
                    wrapMode: Text.WordWrap
                    color: root.muted
                    font.family: root.family
                    font.pixelSize: 13
                }
                Item {
                    width: 1
                    height: 8
                }
                TonalButton {
                    objectName: "quotaEmptySettings"
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: parent.unconfigured || Quota.keyRefused
                    label: qsTr("Open settings")
                    onClicked: root.settingsRequested()
                }
            }

            // Priority: the lowest window first, then what is running out,
            // what is used up and the accounts that cannot be read.
            Column {
                objectName: "quotaPriority"
                visible: root.view === "priority" && Quota.providerGroups.length > 0
                width: parent.width
                spacing: root.gap

                Rectangle {
                    objectName: "quotaPriorityHero"
                    visible: root.lowest !== null
                    width: parent.width
                    height: heroRow.implicitHeight + 32
                    radius: Tokens.rounding.extraLarge
                    color: Colours.paletteFor(Config.screen).m3surfaceContainer
                    Accessible.role: Accessible.StaticText
                    Accessible.name: root.lowest ? [qsTr("Lowest right now"), root.providerName(root.lowest.account), root.accountName(root.lowest.account),
                        Logic.title(root.lowest.limit), qsTr("%1 percent left").arg(Math.round(root.lowest.remaining * 100)),
                        heroReset.text ? qsTr("resets in %1").arg(Logic.resetSpoken(root.lowest.limit.resetsAt, Quota.nowMs)) : ""].filter(s => s).join(", ") : ""

                    RowLayout {
                        id: heroRow
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 16
                        QuotaGauge {
                            id: heroGauge
                            Layout.preferredWidth: 116
                            Layout.preferredHeight: 116
                            size: 116
                            strokeWidth: 10
                            remaining: root.lowest?.remaining ?? null
                            showText: false
                            Column {
                                anchors.centerIn: parent
                                StyledText {
                                    objectName: "quotaHeroLeft"
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: root.lowest ? Math.round(root.lowest.remaining * 100) + "%" : ""
                                    color: heroGauge.colour
                                    font.family: root.family
                                    font.pixelSize: 30
                                    font.weight: Font.Medium
                                    font.features: ({"tnum": 1})
                                }
                                StyledText {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: qsTr("left")
                                    color: root.muted
                                    font.family: root.family
                                    font.pixelSize: 11
                                }
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 2
                            StyledText {
                                text: qsTr("Lowest right now")
                                color: heroGauge.colour
                                font.family: root.family
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                            StyledText {
                                objectName: "quotaHeroTitle"
                                Layout.fillWidth: true
                                text: root.lowest ? Logic.title(root.lowest.limit) : ""
                                wrapMode: Text.WordWrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                color: Colours.paletteFor(Config.screen).m3onSurface
                                font.family: root.family
                                font.pixelSize: 18
                                font.weight: Font.Medium
                            }
                            StyledText {
                                objectName: "quotaHeroAccount"
                                Layout.fillWidth: true
                                text: root.lowest ? [root.providerName(root.lowest.account), root.accountName(root.lowest.account), root.tierName(root.lowest.account)].filter(s => s).join(" · ") : ""
                                elide: Text.ElideMiddle
                                color: root.muted
                                font.family: root.family
                                font.pixelSize: 12
                            }
                            Rectangle {
                                Layout.topMargin: 8
                                visible: heroReset.text !== ""
                                implicitWidth: heroResetRow.implicitWidth + 18
                                implicitHeight: 28
                                radius: 14
                                color: Colours.paletteFor(Config.screen).m3surfaceContainerHigh
                                Row {
                                    id: heroResetRow
                                    anchors.centerIn: parent
                                    spacing: 6
                                    MaterialIcon {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "schedule"
                                        color: Colours.paletteFor(Config.screen).m3onSurface
                                        fontStyle: Tokens.font.icon.builders.small.scale(0.8).build()
                                        Accessible.ignored: true
                                    }
                                    StyledText {
                                        id: heroReset
                                        anchors.verticalCenter: parent.verticalCenter
                                        readonly property string countdown: root.lowest ? Logic.resetShort(root.lowest.limit.resetsAt, Quota.nowMs) : ""
                                        text: countdown === "soon" ? qsTr("Resets soon") : countdown ? qsTr("Resets in %1").arg(countdown) : ""
                                        color: Colours.paletteFor(Config.screen).m3onSurface
                                        font.family: root.family
                                        font.pixelSize: 12
                                        font.weight: Font.Medium
                                        font.features: ({"tnum": 1})
                                    }
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    objectName: "quotaAllClear"
                    visible: root.lowest === null && root.board.showsClearRow
                    width: parent.width
                    height: clearColumn.implicitHeight + 48
                    radius: Tokens.rounding.extraLarge
                    color: Colours.paletteFor(Config.screen).m3surfaceContainer
                    Accessible.role: Accessible.StaticText
                    Accessible.name: [qsTr("All clear, nothing is running out."), root.tightestText].filter(s => s).join(" ")
                    Column {
                        id: clearColumn
                        anchors.centerIn: parent
                        width: parent.width - 32
                        spacing: 4
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 72
                            height: 72
                            radius: 36
                            color: Colours.paletteFor(Config.screen).m3successContainer
                            MaterialIcon {
                                anchors.centerIn: parent
                                text: "check"
                                color: Colours.paletteFor(Config.screen).m3onSuccessContainer
                                fontStyle: Tokens.font.icon.builders.large.weight(Font.DemiBold).build()
                            }
                        }
                        StyledText {
                            width: parent.width
                            topPadding: 8
                            horizontalAlignment: Text.AlignHCenter
                            text: qsTr("All clear")
                            color: Colours.paletteFor(Config.screen).m3onSurface
                            font.family: root.family
                            font.pixelSize: 20
                            font.weight: Font.Medium
                        }
                        StyledText {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: qsTr("Nothing is running out.")
                            color: root.muted
                            font.family: root.family
                            font.pixelSize: 13
                        }
                        StyledText {
                            width: parent.width
                            topPadding: 4
                            visible: text !== ""
                            horizontalAlignment: Text.AlignHCenter
                            text: root.tightestText
                            wrapMode: Text.WordWrap
                            color: root.muted
                            font.family: root.family
                            font.pixelSize: 12
                        }
                    }
                }

                // Running out: every other window at 30% left or less.
                Column {
                    readonly property var rows: root.board.attention.slice(1)
                    visible: rows.length > 0
                    width: parent.width
                    spacing: 2
                    GroupHeader {
                        text: qsTr("Running out")
                        count: parent.rows.length
                        warn: true
                    }
                    Repeater {
                        model: root.view === "priority" ? parent.rows : []
                        delegate: QuotaPriorityRow {
                            required property var modelData
                            required property int index
                            width: stack.width
                            first: index === 0
                            last: index === root.board.attention.length - 2
                            entry: modelData
                            nowMs: Quota.nowMs
                            family: root.family
                            logo: root.providerIconSource(modelData.account.provider)
                            providerLabel: root.providerName(modelData.account)
                            accountLabel: root.accountName(modelData.account)
                            planLabel: root.tierName(modelData.account)
                        }
                    }
                }

                // Used up: back once the window resets.
                Column {
                    visible: root.board.usedUp.length > 0
                    width: parent.width
                    spacing: 2
                    opacity: 0.8
                    GroupHeader {
                        text: qsTr("Used up")
                        count: root.board.usedUp.length
                    }
                    Repeater {
                        model: root.view === "priority" ? root.board.usedUp : []
                        delegate: QuotaPriorityRow {
                            required property var modelData
                            required property int index
                            objectName: "quotaUsedUpRow"
                            width: stack.width
                            first: index === 0
                            last: index === root.board.usedUp.length - 1
                            entry: modelData
                            nowMs: Quota.nowMs
                            family: root.family
                            logo: root.providerIconSource(modelData.account.provider)
                            providerLabel: root.providerName(modelData.account)
                            accountLabel: root.accountName(modelData.account)
                            planLabel: root.tierName(modelData.account)
                        }
                    }
                }

                // Needs attention: accounts whose usage cannot be read now.
                Column {
                    visible: root.board.notices.length > 0
                    width: parent.width
                    spacing: 2
                    GroupHeader {
                        text: qsTr("Needs attention")
                        count: root.board.notices.length
                        warn: true
                    }
                    Repeater {
                        model: root.view === "priority" ? root.board.notices : []
                        delegate: Rectangle {
                            id: noticeRow
                            required property var modelData
                            required property int index
                            readonly property bool first: index === 0
                            readonly property bool last: index === root.board.notices.length - 1
                            objectName: "quotaNoticeRow"
                            width: stack.width
                            height: Math.max(64, noticeLayout.implicitHeight + 20)
                            topLeftRadius: first ? 24 : 6
                            topRightRadius: first ? 24 : 6
                            bottomLeftRadius: last ? 24 : 6
                            bottomRightRadius: last ? 24 : 6
                            color: Colours.paletteFor(Config.screen).m3surfaceContainer
                            Accessible.role: Accessible.StaticText
                            Accessible.name: [root.providerName(modelData.account), root.accountName(modelData.account), modelData.message].join(", ")
                            RowLayout {
                                id: noticeLayout
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 8
                                spacing: 12
                                Rectangle {
                                    Layout.preferredWidth: 44
                                    Layout.preferredHeight: 44
                                    radius: 22
                                    color: Qt.alpha(Colours.paletteFor(Config.screen).m3tertiary, 0.16)
                                    MaterialIcon {
                                        anchors.centerIn: parent
                                        text: "warning"
                                        fill: 1
                                        color: Colours.paletteFor(Config.screen).m3tertiary
                                        fontStyle: Tokens.font.icon.builders.small.build()
                                        Accessible.ignored: true
                                    }
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 2
                                    StyledText {
                                        Layout.fillWidth: true
                                        text: [root.providerName(noticeRow.modelData.account), root.accountName(noticeRow.modelData.account)].join(" · ")
                                        elide: Text.ElideMiddle
                                        color: Colours.paletteFor(Config.screen).m3onSurface
                                        font.family: root.family
                                        font.pixelSize: 14
                                        font.weight: Font.Medium
                                    }
                                    StyledText {
                                        Layout.fillWidth: true
                                        text: noticeRow.modelData.message
                                        wrapMode: Text.WordWrap
                                        maximumLineCount: 2
                                        elide: Text.ElideRight
                                        color: root.muted
                                        font.family: root.family
                                        font.pixelSize: 12
                                    }
                                }
                                TonalButton {
                                    objectName: "quotaNoticeAccounts"
                                    quiet: true
                                    label: qsTr("Accounts")
                                    onClicked: root.accountsRequested()
                                }
                            }
                        }
                    }
                }

                // No reported limits, with a way to All usage.
                Column {
                    objectName: "quotaNoLimits"
                    visible: root.board.summary === "noReportedLimits"
                    width: parent.width
                    topPadding: 16
                    bottomPadding: 8
                    spacing: 4
                    StyledText {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: qsTr("No reported limits")
                        color: Colours.paletteFor(Config.screen).m3onSurface
                        font.family: root.family
                        font.pixelSize: 16
                        font.weight: Font.Medium
                    }
                    TonalButton {
                        anchors.horizontalCenter: parent.horizontalCenter
                        quiet: true
                        label: qsTr("View all usage")
                        onClicked: Quota.usageView = "all"
                    }
                }
            }

            // All usage: a card per provider. The header gauges the most any
            // account has left; opening it shows each account's meters and
            // reset credits, then the provider's peak hours and spend.
            Repeater {
                model: root.view === "all" ? Quota.providerGroups : []
                delegate: Rectangle {
                    id: section
                    required property var modelData
                    readonly property bool expanded: root.expanded[modelData.provider] === true
                    readonly property var notice: root.providerNotice(modelData)
                    readonly property var spendRows: [
                        { key: "today", label: qsTr("Today") },
                        { key: "yesterday", label: qsTr("Yesterday") },
                        { key: "month", label: qsTr("30 days") }
                    ].map(r => ({
                        label: r.label,
                        cost: Logic.spendFor(Quota.spend, r.key, modelData.provider),
                        usage: Logic.usageFor(modelData.accounts, r.key, Quota.nowMs)
                    })).filter(r => r.cost !== null || r.usage !== null)
                    readonly property string peak: modelData.provider === "zai" ? root.zaiPeakText() : ""
                    objectName: "quotaSection"
                    width: stack.width
                    height: sectionColumn.implicitHeight
                    radius: Tokens.rounding.extraLarge
                    color: Colours.paletteFor(Config.screen).m3surfaceContainer

                    Column {
                        id: sectionColumn
                        width: parent.width

                        QuotaProviderRow {
                            width: parent.width
                            summary: Logic.providerSummary(section.modelData.accounts)
                            nowMs: Quota.nowMs
                            label: section.modelData.label
                            subtitle: root.providerSubtitle(section.modelData)
                            provider: section.modelData.provider
                            logo: root.providerIconSource(section.modelData.provider)
                            logoAlt: root.providerIconAlt(section.modelData.provider)
                            notice: section.notice.text
                            noticeOld: section.notice.old
                            expanded: section.expanded
                            family: root.family
                            boundsItem: root
                            onClicked: root.toggleProvider(section.modelData.provider)
                            onActiveFocusChanged: if (activeFocus) body.ensureVisible(this)
                        }
                        Loader {
                            // A closed provider needs only its header.
                            active: section.expanded
                            visible: active
                            width: parent.width

                            sourceComponent: Column {
                                id: detail
                                objectName: "quotaDetail"
                                readonly property bool hasSpend: section.peak !== "" || section.spendRows.length > 0
                                leftPadding: 8
                                rightPadding: 8
                                bottomPadding: 8
                                spacing: 2

                                Repeater {
                                    model: section.modelData.accounts
                                    delegate: Rectangle {
                                        id: account
                                        required property var modelData
                                        required property int index
                                        readonly property string quotaState: root.accountState(modelData)
                                        readonly property string notice: root.accountNotice(modelData, quotaState)
                                        readonly property bool old: root.onlyOld(modelData, quotaState)
                                        readonly property bool first: index === 0
                                        readonly property bool last: index === section.modelData.accounts.length - 1 && !detail.hasSpend
                                        readonly property string plan: root.tierName(modelData)
                                        objectName: "quotaAccount"
                                        width: detail.width - 16
                                        height: accountColumn.implicitHeight
                                        topLeftRadius: first ? 20 : 6
                                        topRightRadius: first ? 20 : 6
                                        bottomLeftRadius: last ? 20 : 6
                                        bottomRightRadius: last ? 20 : 6
                                        color: Colours.paletteFor(Config.screen).m3surfaceContainerHigh

                                        Column {
                                            id: accountColumn
                                            width: parent.width
                                            padding: 14
                                            spacing: 12

                                            RowLayout {
                                                width: parent.width - 28
                                                spacing: 8
                                                StyledText {
                                                    objectName: "quotaAccountName"
                                                    Layout.minimumWidth: 0
                                                    text: root.accountName(account.modelData)
                                                    elide: Text.ElideMiddle
                                                    color: Colours.paletteFor(Config.screen).m3onSurface
                                                    font.family: root.family
                                                    font.pixelSize: 14
                                                    font.weight: Font.Medium
                                                }
                                                Rectangle {
                                                    objectName: "quotaAccountPlan"
                                                    visible: account.plan !== "" && account.plan !== root.accountName(account.modelData)
                                                    implicitWidth: planText.implicitWidth + 14
                                                    implicitHeight: 20
                                                    radius: 10
                                                    color: "transparent"
                                                    border.width: 1
                                                    border.color: Colours.paletteFor(Config.screen).m3outlineVariant
                                                    StyledText {
                                                        id: planText
                                                        anchors.centerIn: parent
                                                        text: account.plan
                                                        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                                                        font.family: root.family
                                                        font.pixelSize: 11
                                                        font.weight: Font.Medium
                                                    }
                                                }
                                                Item { Layout.fillWidth: true }
                                                StyledText {
                                                    objectName: "quotaAccountAge"
                                                    readonly property string stamp: account.modelData.quotaUpdatedAt || account.modelData.updatedAt || ""
                                                    visible: account.notice === "" && stamp !== ""
                                                    text: root.relativeTime(stamp)
                                                    color: root.muted
                                                    font.family: root.family
                                                    font.pixelSize: 11
                                                    font.features: ({"tnum": 1})
                                                }
                                            }
                                            // Why this account is not live, in a tinted strip.
                                            Rectangle {
                                                objectName: "quotaAccountNotice"
                                                visible: account.notice !== ""
                                                width: parent.width - 28
                                                height: noticeLine.implicitHeight + 16
                                                radius: Tokens.rounding.medium
                                                color: account.old ? Colours.paletteFor(Config.screen).m3surfaceContainerHighest : Qt.alpha(Colours.paletteFor(Config.screen).m3tertiary, 0.14)
                                                Accessible.role: Accessible.StaticText
                                                Accessible.name: account.notice
                                                RowLayout {
                                                    id: noticeLine
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 10
                                                    anchors.rightMargin: 10
                                                    spacing: 8
                                                    MaterialIcon {
                                                        Layout.alignment: Qt.AlignTop
                                                        text: account.old ? "schedule" : "warning"
                                                        fill: account.old ? 0 : 1
                                                        color: account.old ? root.muted : Colours.paletteFor(Config.screen).m3tertiary
                                                        fontStyle: Tokens.font.icon.builders.small.scale(0.8).build()
                                                        Accessible.ignored: true
                                                    }
                                                    StyledText {
                                                        Layout.fillWidth: true
                                                        text: account.notice
                                                        wrapMode: Text.WordWrap
                                                        color: account.old ? root.muted : Colours.paletteFor(Config.screen).m3onSurface
                                                        font.family: root.family
                                                        font.pixelSize: 12
                                                    }
                                                }
                                            }
                                            Repeater {
                                                model: Logic.accountWindows(account.modelData)
                                                delegate: QuotaMeter {
                                                    required property var modelData
                                                    width: accountColumn.width - 28
                                                    limit: modelData
                                                    nowMs: Quota.nowMs
                                                    family: root.family
                                                    provider: section.modelData.label
                                                }
                                            }
                                            // Reset credits, shown only when the data reports them.
                                            // The chip warns in the colour of the next to expire.
                                            QuotaValueRow {
                                                readonly property var credits: account.modelData.resetCredits ?? null
                                                readonly property int creditCount: Number(credits?.count ?? (credits?.expiries ?? []).length) || 0
                                                readonly property var next: Logic.resetEntries(credits?.expiries ?? [], Quota.nowMs)[0] ?? null
                                                readonly property var detailData: ({ count: creditCount, expiries: credits?.expiries ?? [], nowMs: Quota.nowMs })
                                                objectName: "quotaLimitResets"
                                                visible: creditCount > 0
                                                width: accountColumn.width - 28
                                                family: root.family
                                                glyph: "restart_alt"
                                                label: qsTr("Limit resets")
                                                value: qsTr("%1 available").arg(creditCount)
                                                severity: next && next.severity === "warning" ? "warning" : next && next.severity === "critical" ? "critical" : "normal"
                                                hasDetail: true
                                                lit: popover.open && popover.anchorItem === figure
                                                onDetailHover: (anchor, active) => popover.hover(anchor, resetsDetail, detailData, active)
                                                onDetailClicked: anchor => popover.openFor(anchor, resetsDetail, detailData)
                                                onActiveFocusChanged: if (activeFocus) body.ensureVisible(this)
                                            }
                                        }
                                    }
                                }

                                // The provider's own figures: peak hours and spend,
                                // for all of its accounts together.
                                Rectangle {
                                    objectName: "quotaSpend"
                                    visible: detail.hasSpend
                                    width: detail.width - 16
                                    height: spendColumn.implicitHeight
                                    topLeftRadius: 6
                                    topRightRadius: 6
                                    bottomLeftRadius: 20
                                    bottomRightRadius: 20
                                    color: Colours.paletteFor(Config.screen).m3surfaceContainerHigh

                                    Column {
                                        id: spendColumn
                                        width: parent.width
                                        padding: 14
                                        spacing: 10
                                        StyledText {
                                            objectName: "quotaSpendTitle"
                                            text: section.modelData.accounts.length > 1 ? qsTr("Spend · all accounts") : qsTr("Spend")
                                            color: Colours.paletteFor(Config.screen).m3onSurface
                                            font.family: root.family
                                            font.pixelSize: 14
                                            font.weight: Font.Medium
                                            Accessible.role: Accessible.Heading
                                            Accessible.name: text
                                        }
                                        QuotaValueRow {
                                            visible: section.peak !== ""
                                            width: spendColumn.width - 28
                                            family: root.family
                                            glyph: "schedule"
                                            label: qsTr("Peak hours")
                                            value: section.peak
                                        }
                                        Row {
                                            visible: section.spendRows.length > 0
                                            width: spendColumn.width - 28
                                            spacing: 8
                                            Repeater {
                                                model: section.spendRows
                                                delegate: QuotaSpendTile {
                                                    required property var modelData
                                                    readonly property var detailData: Logic.usageDetail(modelData.label, modelData.cost, modelData.usage)
                                                    width: (parent.width - parent.spacing * (section.spendRows.length - 1)) / Math.max(1, section.spendRows.length)
                                                    family: root.family
                                                    label: modelData.label
                                                    // Spend when the manager reports it; tokens from a hub read otherwise.
                                                    value: modelData.cost !== null ? Logic.money(modelData.cost) : qsTr("%1 tok").arg(Logic.count(modelData.usage.tokens))
                                                    lit: popover.open && popover.anchorItem === figure
                                                    onDetailHover: (anchor, active) => popover.hover(anchor, breakdownDetail, detailData, active)
                                                    onDetailClicked: anchor => popover.openFor(anchor, breakdownDetail, detailData)
                                                    onActiveFocusChanged: if (activeFocus) body.ensureVisible(this)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // The footer: the update status (a countdown ring, a spinner while it
    // updates, or the error), Retry after a key ban, Refresh and More.
    Item {
        id: footer
        objectName: "quotaFooter"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 56

        // The scroll content stops above this band, so the footer needs no
        // opaque backing: it keeps the drawer surface's own transparency
        // (ContentWindow paints Colours.tPaletteFor(Config.screen).m3surface).
        Rectangle {
            objectName: "quotaFooterBacking"
            anchors.fill: parent
            anchors.leftMargin: -Tokens.padding.medium
            anchors.rightMargin: -Tokens.padding.medium
            color: Colours.tPaletteFor(Config.screen).m3surface
        }
        Rectangle {
            objectName: "quotaFooterDivider"
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Colours.paletteFor(Config.screen).m3outlineVariant
        }

        // The status refreshes on a click; the keyboard has the Refresh button.
        AbstractButton {
            id: status
            objectName: "quotaStatus"
            readonly property bool failed: root.hasError && !root.loading
            readonly property string statusText: root.loading ? qsTr("Updating…")
                // A refused key is not a failed refresh: say what to change
                // (the full line is in the tooltip and the empty state).
                : Quota.keyBanExpired ? qsTr("CLIProxyAPI ban ended.")
                : Quota.keyRefused ? qsTr("Management key rejected. Update cpa-agents.json.")
                : root.hasError ? (Quota.lastUpdatedAt > 0 ? qsTr("Refresh failed · saved %1").arg(root.minutesAgo(Quota.lastUpdatedAt)) : qsTr("Refresh failed"))
                : Quota.keepaliveRunning ? qsTr("Keepalive %1/%2").arg(Quota.keepaliveDone).arg(Quota.keepaliveTotal)
                : root.nextUpdateText !== "" ? root.nextUpdateText
                : qsTr("No reading yet")
            anchors.left: parent.left
            anchors.right: retry.visible ? retry.left : refresh.left
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 2
            height: 40
            hoverEnabled: true
            focusPolicy: Qt.NoFocus
            leftPadding: 10
            rightPadding: 12
            Accessible.role: Accessible.StaticText
            Accessible.name: statusText
            onClicked: if (!root.loading && Quota.configured) Quota.refresh(true)
            background: Rectangle {
                radius: height / 2
                implicitWidth: 0
                width: Math.min(status.width, status.implicitContentWidth + status.leftPadding + status.rightPadding)
                color: Colours.paletteFor(Config.screen).m3onSurface
                opacity: status.hovered && !root.loading && Quota.configured ? (status.down ? 0.1 : 0.08) : 0
                Behavior on opacity {
                    Anim {}
                }
            }
            contentItem: RowLayout {
                spacing: 8
                Item {
                    Layout.preferredWidth: 20
                    Layout.preferredHeight: 20
                    CircularProgress {
                        objectName: "quotaStatusRing"
                        anchors.fill: parent
                        implicitSize: 20
                        visible: !root.loading && !status.failed
                        value: root.nextUpdateFraction
                        strokeWidth: 2
                        spacing: 2
                        fgColour: Colours.paletteFor(Config.screen).m3primary
                        bgColour: Colours.paletteFor(Config.screen).m3secondaryContainer
                    }
                    CircularIndicator {
                        objectName: "quotaStatusSpinner"
                        anchors.fill: parent
                        implicitSize: 20
                        strokeWidth: 2
                        visible: root.loading
                        running: root.loading
                    }
                    MaterialIcon {
                        anchors.centerIn: parent
                        visible: status.failed
                        text: "cloud_off"
                        color: Colours.paletteFor(Config.screen).m3error
                        fontStyle: Tokens.font.icon.builders.small.scale(0.85).build()
                    }
                }
                StyledText {
                    objectName: "quotaStatusText"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: status.statusText
                    elide: Text.ElideRight
                    color: status.failed ? Colours.paletteFor(Config.screen).m3error : root.muted
                    font.family: root.family
                    font.pixelSize: 12
                    font.features: ({"tnum": 1})
                }
            }
            QuotaToolTip {
                visible: status.hovered
                text: root.hasError ? root.error : qsTr("Refresh now")
                boundsItem: root
                family: root.family
            }
        }
        // A ban ends on its own, but the key stays withheld until the user asks
        // again: this is that one explicit retry, using the same key.
        AbstractButton {
            id: retry
            objectName: "quotaRetry"
            visible: Quota.keyBanExpired
            anchors.right: refresh.left
            anchors.rightMargin: 4
            anchors.verticalCenter: refresh.verticalCenter
            width: retryLabel.implicitWidth + 24
            height: 32
            hoverEnabled: true
            Accessible.name: qsTr("Retry the management key")
            onClicked: Quota.retryRefusedKey()
            Keys.onReturnPressed: retry.click()
            Keys.onEnterPressed: retry.click()
            background: Rectangle {
                radius: height / 2
                color: Colours.paletteFor(Config.screen).m3secondaryContainer
                border.width: retry.activeFocus ? 2 : 0
                border.color: Colours.paletteFor(Config.screen).m3primary
            }
            contentItem: StyledText {
                id: retryLabel
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: qsTr("Retry")
                color: Colours.paletteFor(Config.screen).m3onSecondaryContainer
                font.family: root.family
                font.pixelSize: 12
                font.weight: Font.Medium
            }
        }
        // Refresh and keepalive are explicit; opening or closing anything never refreshes.
        RoundButton {
            id: refresh
            objectName: "quotaRefresh"
            anchors.right: more.left
            anchors.verticalCenter: more.verticalCenter
            glyph: "refresh"
            label: qsTr("Refresh now")
            enabled: !root.loading && Quota.configured
            onClicked: Quota.refresh(true)
        }
        RoundButton {
            id: more
            objectName: "quotaMore"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 2
            glyph: "more_vert"
            label: qsTr("More actions")
            onClicked: menu.open ? menu.hide() : menu.show()
        }
    }

    QuotaMenu {
        id: menu
        anchors.right: parent.right
        anchors.bottom: footer.top
        anchors.bottomMargin: 4
        z: 3
        family: root.family
        returnFocusTo: more
        // Refresh now and Keepalive, then Accounts (Return) and Settings
        // (Ctrl+,). App-level items are the shell's own (updater, about page,
        // session), so they are left out.
        entries: [
            { key: "refresh", label: qsTr("Refresh now"), icon: "refresh", shortcut: qsTr("Ctrl+R"), enabled: !root.loading && Quota.configured },
            { key: "keepalive", label: qsTr("Keepalive"), icon: "ecg_heart", enabled: !Quota.keepaliveRunning && Quota.configured },
            { separator: true },
            { key: "accounts", label: qsTr("Accounts"), icon: "manage_accounts", shortcutIcon: "keyboard_return", enabled: true },
            { key: "settings", label: qsTr("Settings"), icon: "settings", shortcut: qsTr("Ctrl+,"), enabled: true }
        ]
        onChosen: key => {
            if (key === "refresh") Quota.refresh(true);
            else if (key === "keepalive") Quota.triggerKeepalive();
            else if (key === "accounts") root.accountsRequested();
            else if (key === "settings") root.settingsRequested();
        }
    }

    QuotaPopover {
        id: popover
        boundsItem: root
    }
}
