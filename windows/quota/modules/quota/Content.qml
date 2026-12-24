pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Qt.labs.folderlistmodel
import Quickshell
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services
import "QuotaLogic.js" as Logic
import "../../utils/FileUrls.js" as FileUrls

// The agent usage drawer, in Caelestia's Material 3 language: a tab bar
// (Priority | Accounts), a fixed compact column header in Accounts view, one
// vertically scrolling list where every account is visible immediately inside
// quiet tonal provider groups (with optional toggled Spend details), a compact
// icon-led Priority board, and a 56 dp footer with update status, Refresh and
// the "More" menu. The Wrapper supplies the 12 dp margin round all of it.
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
    // Only Priority reads the board. Accounts has its own per-provider model.
    readonly property var board: view === "priority"
        ? Logic.priorityBoard(Quota.providers, account => root.readProblem(account))
        : ({ attention: [], usedUp: [], notices: [], showsClearRow: false, summary: "" })

    readonly property bool narrow: width < 300
    readonly property int groupInset: 12
    readonly property int groupGap: 7
    readonly property int metersWidth: 178
    readonly property int windowColWidth: 36
    readonly property int pctColWidth: 38
    readonly property int resetColWidth: 48
    readonly property int meterSpacing: 5
    readonly property int gap: Tokens.spacing.medium

    // Per-provider toggled spend details (never hides accounts).
    property var spendExpanded: ({})
    // Lowercased filename -> exact filename for verified SVGs in providerIconsDir.
    property var iconCatalog: ({})

    function toggleSpend(provider: string): void {
        const next = Object.assign({}, root.spendExpanded);
        next[provider] = !next[provider];
        root.spendExpanded = next;
    }

    function hasProviderSpend(provider: string): bool {
        const key = Logic.spendKey(provider);
        for (const range of ["today", "yesterday", "month"]) {
            const bucket = Quota.spend ? Quota.spend[range] : null;
            if (bucket && (bucket.rows || []).some(r => Logic.spendKey(r.provider) === key))
                return true;
        }
        return false;
    }

    function sanitizeIconStem(name: string): string {
        const clean = String(name || "").trim().toLowerCase().replace(/_/g, "-");
        return /^[a-z0-9][a-z0-9-]{0,63}$/.test(clean) ? clean : "";
    }

    function refreshIconCatalog(): void {
        const next = {};
        if (QuotaConfig.providerIconsDir) {
            for (let i = 0; i < iconFiles.count; i++) {
                const fileName = String(iconFiles.get(i, "fileName") || "");
                if (/^[a-z0-9][a-z0-9-]{0,63}\.svg$/i.test(fileName))
                    next[fileName.toLowerCase()] = fileName;
            }
        }
        root.iconCatalog = next;
    }

    // Prefer exact themed/unsuffixed SVG over alias marks; check against the
    // scanned folder catalog so missing legitimate variants never emit QML
    // missing-file diagnostics.
    function providerIconCandidates(providerId: string): var {
        const exact = root.sanitizeIconStem(providerId);
        const alias = root.sanitizeIconStem(Logic.iconName(providerId));
        const stems = [];
        if (exact)
            stems.push(exact);
        if (alias && alias !== exact)
            stems.push(alias);
        const suffixes = Colours.light ? ["-light.svg", ".svg"] : ["-dark.svg", ".svg"];
        const names = [];
        for (const stem of stems) {
            for (const suffix of suffixes) {
                const candidate = stem + suffix;
                if (names.indexOf(candidate) < 0)
                    names.push(candidate);
            }
        }
        return names;
    }

    function providerIconSources(providerId: string): var {
        const catalog = root.iconCatalog;
        const dir = QuotaConfig.providerIconsDir;
        if (!dir)
            return [];
        const urls = [];
        for (const candidate of root.providerIconCandidates(providerId)) {
            const actual = catalog[candidate];
            if (actual)
                urls.push(FileUrls.fromLocalPath(dir + "/" + actual));
        }
        return urls;
    }

    function providerIconSource(providerId: string): url {
        const urls = root.providerIconSources(providerId);
        return urls.length > 0 ? urls[0] : "";
    }

    function providerIconAlt(providerId: string): url {
        const urls = root.providerIconSources(providerId);
        return urls.length > 1 ? urls[1] : "";
    }

    FolderListModel {
        id: iconFiles
        folder: QuotaConfig.providerIconsDir ? FileUrls.fromLocalPath(QuotaConfig.providerIconsDir) : ""
        showDirs: false
        showFiles: true
        showDotAndDotDot: false
        showHidden: false
        nameFilters: ["*.svg"]
        onFolderChanged: root.refreshIconCatalog()
        onStatusChanged: if (status === FolderListModel.Ready) root.refreshIconCatalog()
        onCountChanged: root.refreshIconCatalog()
    }

    implicitWidth: QuotaConfig.panelWidth - Tokens.padding.medium * 2
    implicitHeight: Math.min(segments.height + columnHeader.height + body.contentHeight + footer.height,
        QuotaConfig.panelHeight - Tokens.padding.medium * 2)

    // Column positioners defer implicitHeight updates to the next polish pass,
    // so force bottom-up layout on completion before Wrapper starts sliding.
    function syncLayout(): void {
        if (root.view === "all") {
            for (let i = 0; i < accountsRepeater.count; i++) {
                const sec = accountsRepeater.itemAt(i);
                if (sec)
                    sec.syncLayout();
            }
            accountsList.forceLayout();
        } else if (root.view === "priority") {
            runningOutColumn.forceLayout();
            usedUpColumn.forceLayout();
            noticeListColumn.forceLayout();
            runningOutGroup.forceLayout();
            usedUpGroup.forceLayout();
            noticesGroup.forceLayout();
            priorityColumn.forceLayout();
        }
        stack.forceLayout();
    }
    Component.onCompleted: root.syncLayout()

    // Accounts and Settings. The drawer has no account screen of its own:
    // quota sources and the panel switch live in Nexus, so the Wrapper closes
    // the drawer and opens Nexus there.
    signal accountsRequested()
    signal settingsRequested()

    // Called when the drawer hides: back to the top. Accounts remain visible on reopen.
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
        height: 26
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
    // A tonal text button (Open settings, Accounts, View accounts).
    component TonalButton: AbstractButton {
        id: tonal
        property string label: ""
        property bool quiet: false
        implicitHeight: quiet ? 30 : 40
        implicitWidth: tonalText.implicitWidth + (quiet ? 18 : 32)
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
                opacity: tonal.down ? 0.10 : tonal.hovered ? 0.08 : 0
            }
        }
        contentItem: StyledText {
            id: tonalText
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: tonal.label
            color: tonal.quiet ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3onSecondaryContainer
            font.family: root.family
            font.pixelSize: tonal.quiet ? 12 : 13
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
            { key: "all", label: qsTr("Accounts"), icon: "donut_large" }
        ]
        onActivated: key => Quota.usageView = key
    }

    function meterCaption(limit: var): string {
        const label = Logic.title(limit);
        if (label.indexOf("·") < 0)
            return Logic.shortTitle(limit);
        const parts = label.split("·");
        const scope = parts[0].trim();
        const period = Logic.shortTitle({ title: parts.slice(1).join(" · ").trim() });
        return scope && period ? scope + " · " + period : label;
    }

    function duplicateMeterCaptions(windows: var): var {
        const seen = {};
        const dup = {};
        for (const w of windows || []) {
            const cap = root.meterCaption(w);
            const raw = Logic.title(w);
            if (seen[cap] !== undefined && seen[cap] !== raw)
                dup[cap] = true;
            else
                seen[cap] = raw;
        }
        return dup;
    }

    // Fixed, compact 34 dp column header aligned with account row content,
    // shown for non-empty Accounts at both wide and narrow widths.
    Item {
        id: columnHeader
        objectName: "quotaColumnHeader"
        readonly property bool shown: root.view === "all" && Quota.providerGroups.length > 0
        visible: shown
        anchors.top: segments.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: shown ? 34 : 0
        Accessible.ignored: true

        StyledText {
            id: headerAccount
            objectName: "quotaHeaderAccount"
            anchors.left: parent.left
            anchors.leftMargin: root.groupInset
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("Account")
            color: root.muted
            font.family: root.family
            font.pixelSize: 11
            font.weight: Font.Medium
        }

        StyledText {
            id: headerRemaining
            objectName: "quotaHeaderRemaining"
            anchors.left: headerAccount.right
            anchors.leftMargin: 8
            anchors.right: headerResets.left
            anchors.rightMargin: root.meterSpacing
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
            text: qsTr("Remaining")
            color: root.muted
            font.family: root.family
            font.pixelSize: 11
            font.weight: Font.Medium
        }

        StyledText {
            id: headerResets
            objectName: "quotaHeaderResets"
            anchors.right: parent.right
            anchors.rightMargin: root.groupInset
            anchors.verticalCenter: parent.verticalCenter
            width: root.resetColWidth
            horizontalAlignment: Text.AlignRight
            text: qsTr("Resets")
            color: root.muted
            font.family: root.family
            font.pixelSize: 11
            font.weight: Font.Medium
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, Colours.light ? 0.45 : 0.30)
        }
    }

    StyledFlickable {
        id: body
        objectName: "quotaBody"
        anchors.top: columnHeader.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        // The scroll bar sits in the drawer's outer margin, not over the groups.
        anchors.rightMargin: -Tokens.padding.small
        anchors.bottom: footer.top
        clip: true
        activeFocusOnTab: true
        contentWidth: root.width
        contentHeight: stack.implicitHeight + stack.topPad + stack.bottomPad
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
            readonly property int topPad: root.view === "all" && Quota.providerGroups.length > 0 ? 8 : root.gap
            readonly property int bottomPad: root.gap
            y: topPad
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

            // Priority: no oversized hero. Leads directly with Running out,
            // Used up and Needs attention rows, each leading with actual
            // provider icon + provider/account identity, then limit, remaining
            // and time to reset.
            Column {
                id: priorityColumn
                objectName: "quotaPriority"
                visible: root.view === "priority" && Quota.providerGroups.length > 0
                width: parent.width
                spacing: 10

                Rectangle {
                    objectName: "quotaAllClear"
                    visible: root.board.showsClearRow
                    width: parent.width
                    implicitHeight: clearColumn.implicitHeight + 36
                    height: implicitHeight
                    radius: 16
                    color: Colours.paletteFor(Config.screen).m3surfaceContainer
                    border.width: 0
                    Accessible.role: Accessible.StaticText
                    Accessible.name: [qsTr("All clear, nothing is running out."), root.tightestText].filter(s => s).join(" ")
                    Column {
                        id: clearColumn
                        anchors.centerIn: parent
                        width: parent.width - 32
                        spacing: 4
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 48
                            height: 48
                            radius: 24
                            color: Colours.paletteFor(Config.screen).m3successContainer
                            MaterialIcon {
                                anchors.centerIn: parent
                                text: "check"
                                color: Colours.paletteFor(Config.screen).m3onSuccessContainer
                                fontStyle: Tokens.font.icon.builders.medium.weight(Font.DemiBold).build()
                            }
                        }
                        StyledText {
                            width: parent.width
                            topPadding: 6
                            horizontalAlignment: Text.AlignHCenter
                            text: qsTr("All clear")
                            color: Colours.paletteFor(Config.screen).m3onSurface
                            font.family: root.family
                            font.pixelSize: 17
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

                // Running out: every window at 30% left or less, least left first.
                Column {
                    id: runningOutGroup
                    readonly property var rows: root.board.attention
                    visible: rows.length > 0
                    width: parent.width
                    spacing: 6
                    GroupHeader {
                        text: qsTr("Running out")
                        count: runningOutGroup.rows.length
                        warn: true
                    }
                    Rectangle {
                        objectName: "quotaRunningOutList"
                        width: parent.width
                        implicitHeight: runningOutColumn.implicitHeight
                        height: implicitHeight
                        radius: 16
                        color: Colours.paletteFor(Config.screen).m3surfaceContainer
                        border.width: 0
                        Column {
                            id: runningOutColumn
                            width: parent.width
                            Repeater {
                                id: runningOutRepeater
                                model: root.view === "priority" ? runningOutGroup.rows : []
                                onItemAdded: root.syncLayout()
                                delegate: QuotaPriorityRow {
                                    required property var modelData
                                    required property int index
                                    width: runningOutColumn.width
                                    first: index === 0
                                    last: index === runningOutGroup.rows.length - 1
                                    entry: modelData
                                    nowMs: Quota.nowMs
                                    family: root.family
                                    boundsItem: root
                                    logoSources: root.providerIconSources(modelData.account.provider)
                                    providerLabel: root.providerName(modelData.account)
                                    accountLabel: root.accountName(modelData.account)
                                    planLabel: root.tierName(modelData.account)
                                }
                            }
                        }
                    }
                }

                // Used up: back once the window resets.
                Column {
                    id: usedUpGroup
                    visible: root.board.usedUp.length > 0
                    width: parent.width
                    spacing: 6
                    opacity: 0.88
                    GroupHeader {
                        text: qsTr("Used up")
                        count: root.board.usedUp.length
                    }
                    Rectangle {
                        objectName: "quotaUsedUpList"
                        width: parent.width
                        implicitHeight: usedUpColumn.implicitHeight
                        height: implicitHeight
                        radius: 16
                        color: Colours.paletteFor(Config.screen).m3surfaceContainer
                        border.width: 0
                        Column {
                            id: usedUpColumn
                            width: parent.width
                            Repeater {
                                id: usedUpRepeater
                                model: root.view === "priority" ? root.board.usedUp : []
                                onItemAdded: root.syncLayout()
                                delegate: QuotaPriorityRow {
                                    required property var modelData
                                    required property int index
                                    objectName: "quotaUsedUpRow"
                                    width: usedUpColumn.width
                                    first: index === 0
                                    last: index === root.board.usedUp.length - 1
                                    entry: modelData
                                    nowMs: Quota.nowMs
                                    family: root.family
                                    boundsItem: root
                                    logoSources: root.providerIconSources(modelData.account.provider)
                                    providerLabel: root.providerName(modelData.account)
                                    accountLabel: root.accountName(modelData.account)
                                    planLabel: root.tierName(modelData.account)
                                }
                            }
                        }
                    }
                }

                // Needs attention: accounts whose usage cannot be read now.
                Column {
                    id: noticesGroup
                    visible: root.board.notices.length > 0
                    width: parent.width
                    spacing: 6
                    GroupHeader {
                        text: qsTr("Needs attention")
                        count: root.board.notices.length
                        warn: true
                    }
                    Rectangle {
                        objectName: "quotaNoticeList"
                        width: parent.width
                        implicitHeight: noticeListColumn.implicitHeight
                        height: implicitHeight
                        radius: 16
                        color: Colours.paletteFor(Config.screen).m3surfaceContainer
                        border.width: 0
                        Column {
                            id: noticeListColumn
                            width: parent.width
                            Repeater {
                                id: noticeRepeater
                                model: root.view === "priority" ? root.board.notices : []
                                onItemAdded: root.syncLayout()
                                delegate: Item {
                                    id: noticeRow
                                    required property var modelData
                                    required property int index
                                    readonly property bool first: index === 0
                                    objectName: "quotaNoticeRow"
                                    width: noticeListColumn.width
                                    implicitHeight: noticeLayout.implicitHeight + 20
                                    height: implicitHeight
                                    Accessible.role: Accessible.StaticText
                                    Accessible.name: [root.providerName(modelData.account), root.accountName(modelData.account), modelData.message].join(", ")

                                    Rectangle {
                                        visible: !noticeRow.first
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 12
                                        height: 1
                                        color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, Colours.light ? 0.45 : 0.30)
                                    }

                                    ColumnLayout {
                                        id: noticeLayout
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 8
                                        anchors.topMargin: 10
                                        spacing: 4

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8
                                            QuotaLogo {
                                                objectName: "quotaNoticeLogo"
                                                Layout.preferredWidth: 20
                                                Layout.preferredHeight: 20
                                                Layout.alignment: Qt.AlignVCenter
                                                implicitWidth: 20
                                                implicitHeight: 20
                                                tinted: false
                                                sources: root.providerIconSources(noticeRow.modelData.account.provider)
                                                fallback: root.providerName(noticeRow.modelData.account)
                                                family: root.family
                                                textColour: Colours.paletteFor(Config.screen).m3onSurface
                                            }
                                            StyledText {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                Layout.alignment: Qt.AlignVCenter
                                                text: [root.providerName(noticeRow.modelData.account), root.accountName(noticeRow.modelData.account)].join(" · ")
                                                elide: Text.ElideMiddle
                                                color: Colours.paletteFor(Config.screen).m3onSurface
                                                font.family: root.family
                                                font.pixelSize: 14
                                                font.weight: Font.Medium
                                            }
                                            TonalButton {
                                                objectName: "quotaNoticeAccounts"
                                                quiet: true
                                                label: qsTr("Accounts")
                                                onClicked: root.accountsRequested()
                                                onActiveFocusChanged: if (activeFocus) body.ensureVisible(this)
                                            }
                                        }

                                        RowLayout {
                                            Layout.fillWidth: true
                                            Layout.rightMargin: 4
                                            spacing: 6
                                            MaterialIcon {
                                                Layout.alignment: Qt.AlignTop
                                                Layout.topMargin: 1
                                                text: "warning"
                                                fill: 1
                                                color: Colours.paletteFor(Config.screen).m3tertiary
                                                fontStyle: Tokens.font.icon.builders.small.scale(0.75).build()
                                                Accessible.ignored: true
                                            }
                                            StyledText {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                text: noticeRow.modelData.message
                                                wrapMode: Text.WordWrap
                                                maximumLineCount: 3
                                                elide: Text.ElideRight
                                                color: root.muted
                                                font.family: root.family
                                                font.pixelSize: 12
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // No reported limits, with a way to Accounts.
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
                        label: qsTr("View accounts")
                        onClicked: Quota.usageView = "all"
                    }
                }
            }

            // Accounts: every account present immediately in one vertically
            // scrolling list, grouped by provider in quiet tonal surfaces
            // (~16 dp rounding, 7 dp gaps). No provider accordion; optional
            // "Spend ›" toggles spend details only and never hides accounts.
            Column {
                id: accountsList
                objectName: "quotaAccountsList"
                visible: root.view === "all" && Quota.providerGroups.length > 0
                width: stack.width
                spacing: root.groupGap

                Repeater {
                    id: accountsRepeater
                    model: root.view === "all" ? Quota.providerGroups : []
                    onItemAdded: root.syncLayout()
                    Component.onCompleted: root.syncLayout()
                    delegate: Rectangle {
                        id: section
                        required property var modelData
                        required property int index
                        function syncLayout(): void {
                            for (let i = 0; i < sectionAccountsRepeater.count; i++) {
                                const acc = sectionAccountsRepeater.itemAt(i);
                                if (acc)
                                    acc.syncLayout();
                            }
                            sectionColumn.forceLayout();
                        }
                        readonly property bool providerHasAnalytics: root.hasProviderSpend(modelData.provider)
                        readonly property var spendRows: [
                            { key: "today", label: qsTr("Today") },
                            { key: "yesterday", label: qsTr("Yesterday") },
                            { key: "month", label: qsTr("30 days") }
                        ].map(r => ({
                            label: r.label,
                            cost: section.providerHasAnalytics ? Logic.spendFor(Quota.spend, r.key, modelData.provider) : null,
                            usage: Logic.usageFor(modelData.accounts, r.key, Quota.nowMs)
                        })).filter(r => r.cost !== null || r.usage !== null)
                        readonly property string peak: modelData.provider === "zai" ? root.zaiPeakText() : ""
                        readonly property bool hasSpend: peak !== "" || spendRows.length > 0
                        readonly property bool spendOpen: hasSpend && root.spendExpanded[modelData.provider] === true

                        objectName: "quotaSection"
                        width: accountsList.width
                        implicitHeight: sectionColumn.implicitHeight
                        height: implicitHeight
                        radius: 16
                        color: Colours.paletteFor(Config.screen).m3surfaceContainer
                        border.width: 0

                        Column {
                            id: sectionColumn
                            width: parent.width
                            topPadding: 4
                            bottomPadding: 4

                            QuotaProviderRow {
                                width: parent.width
                                summary: Logic.providerSummary(section.modelData.accounts)
                                nowMs: Quota.nowMs
                                label: section.modelData.label
                                provider: section.modelData.provider
                                accountCount: (section.modelData.accounts || []).length
                                logoSources: root.providerIconSources(section.modelData.provider)
                                hasSpend: section.hasSpend
                                spendOpen: section.spendOpen
                                family: root.family
                                boundsItem: root
                                onSpendToggled: root.toggleSpend(section.modelData.provider)
                                onControlFocused: control => body.ensureVisible(control)
                            }

                            Repeater {
                                id: sectionAccountsRepeater
                                model: section.modelData.accounts
                                onItemAdded: {
                                    section.syncLayout();
                                    accountsList.forceLayout();
                                    stack.forceLayout();
                                }
                                Component.onCompleted: {
                                    section.syncLayout();
                                    accountsList.forceLayout();
                                    stack.forceLayout();
                                }
                                delegate: Item {
                                    id: account
                                    required property var modelData
                                    required property int index
                                    function syncLayout(): void {
                                        metersBlock.forceLayout();
                                        accountColumn.forceLayout();
                                    }
                                    readonly property string displayName: root.accountName(modelData)
                                    readonly property string quotaState: root.accountState(modelData)
                                    readonly property string notice: root.accountNotice(modelData, quotaState)
                                    readonly property bool old: root.onlyOld(modelData, quotaState)
                                    readonly property string rawPlan: root.tierName(modelData)
                                    readonly property string plan: rawPlan !== "" && rawPlan !== displayName ? rawPlan : ""
                                    readonly property string stamp: modelData.quotaUpdatedAt || modelData.updatedAt || ""
                                    readonly property string ageText: notice === "" && stamp !== "" ? root.relativeTime(stamp) : ""
                                    readonly property var windows: Logic.accountWindows(modelData)
                                    readonly property var duplicateCaptions: root.duplicateMeterCaptions(windows)
                                    readonly property var credits: modelData.resetCredits ?? null
                                    readonly property int creditCount: Number(credits?.count ?? (credits?.expiries ?? []).length) || 0
                                    readonly property var nextCredit: Logic.resetEntries(credits?.expiries ?? [], Quota.nowMs)[0] ?? null
                                    readonly property var resetDetailData: ({ count: creditCount, expiries: credits?.expiries ?? [], nowMs: Quota.nowMs })

                                    objectName: "quotaAccount"
                                    width: sectionColumn.width
                                    implicitHeight: accountColumn.implicitHeight
                                    height: implicitHeight

                                    Rectangle {
                                        objectName: "quotaAccountDivider"
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.leftMargin: root.groupInset
                                        anchors.rightMargin: root.groupInset
                                        height: 1
                                        color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant,
                                            account.index === 0
                                                ? (Colours.light ? 0.32 : 0.22)
                                                : (Colours.light ? 0.45 : 0.30))
                                    }

                                    Column {
                                        id: accountColumn
                                        width: parent.width
                                        leftPadding: root.groupInset
                                        rightPadding: root.groupInset
                                        topPadding: 4
                                        bottomPadding: 4
                                        spacing: 6

                                        // Wide: identity on left, ~178 dp meters on right.
                                        // Narrow (e.g. 280 dp): identity on top (plan beside label when room), meters below.
                                        Item {
                                            id: mainRow
                                            readonly property real innerWidth: accountColumn.width - root.groupInset * 2
                                            width: innerWidth
                                            implicitHeight: root.narrow
                                                ? identityBlock.implicitHeight + 5 + metersBlock.implicitHeight
                                                : Math.max(40, identityBlock.implicitHeight, metersBlock.implicitHeight)
                                            height: implicitHeight

                                            TextMetrics {
                                                id: nameMetrics
                                                font.family: root.family
                                                font.pixelSize: 14
                                                font.weight: Font.Medium
                                                text: account.displayName
                                            }
                                            TextMetrics {
                                                id: planMetrics
                                                font.family: root.family
                                                font.pixelSize: 12
                                                text: account.plan
                                            }
                                            TextMetrics {
                                                id: ageMetrics
                                                font.family: root.family
                                                font.pixelSize: 11
                                                text: account.ageText
                                            }

                                            Item {
                                                id: identityBlock
                                                readonly property bool planBeside: root.narrow && account.plan !== ""
                                                    && (nameMetrics.width + 6 + planMetrics.width <= width)
                                                readonly property bool ageFitsTop: root.narrow && account.ageText !== ""
                                                    && ((planBeside
                                                        ? nameMetrics.width + 6 + planMetrics.width
                                                        : nameMetrics.width) + 8 + ageMetrics.width <= width)
                                                readonly property bool showSecondLine: (!planBeside && account.plan !== "")
                                                    || (!ageFitsTop && account.ageText !== "")
                                                x: 0
                                                y: root.narrow ? 0 : Math.max(0, Math.round((mainRow.height - implicitHeight) / 2))
                                                width: root.narrow ? mainRow.innerWidth : Math.max(48, mainRow.innerWidth - root.metersWidth - 10)
                                                implicitHeight: identityTop.height + (showSecondLine ? 2 + identitySub.height : 0)
                                                height: implicitHeight

                                                Item {
                                                    id: identityTop
                                                    width: parent.width
                                                    height: accountNameText.implicitHeight

                                                    StyledText {
                                                        id: accountNameText
                                                        objectName: "quotaAccountName"
                                                        anchors.left: parent.left
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: identityBlock.planBeside
                                                            ? Math.min(implicitWidth, Math.max(40, identityTop.width - planBesideText.implicitWidth - 6 - (identityBlock.ageFitsTop ? ageTopText.implicitWidth + 8 : 0)))
                                                            : Math.min(implicitWidth, Math.max(40, identityTop.width - (identityBlock.ageFitsTop ? ageTopText.implicitWidth + 8 : 0)))
                                                        text: account.displayName
                                                        elide: Text.ElideMiddle
                                                        color: Colours.paletteFor(Config.screen).m3onSurface
                                                        font.family: root.family
                                                        font.pixelSize: 14
                                                        font.weight: Font.Medium
                                                    }

                                                    StyledText {
                                                        id: planBesideText
                                                        objectName: identityBlock.planBeside ? "quotaAccountPlan" : "quotaAccountPlanHidden"
                                                        visible: identityBlock.planBeside
                                                        anchors.left: accountNameText.right
                                                        anchors.leftMargin: 6
                                                        anchors.baseline: accountNameText.baseline
                                                        width: Math.min(implicitWidth, Math.max(0, identityTop.width - accountNameText.width - 6 - (identityBlock.ageFitsTop ? ageTopText.implicitWidth + 8 : 0)))
                                                        text: account.plan
                                                        elide: Text.ElideRight
                                                        color: root.muted
                                                        font.family: root.family
                                                        font.pixelSize: 12
                                                    }

                                                    StyledText {
                                                        id: ageTopText
                                                        objectName: identityBlock.ageFitsTop ? "quotaAccountAge" : "quotaAccountAgeHidden"
                                                        visible: identityBlock.ageFitsTop
                                                        anchors.right: parent.right
                                                        anchors.baseline: accountNameText.baseline
                                                        text: account.ageText
                                                        color: root.muted
                                                        font.family: root.family
                                                        font.pixelSize: 11
                                                        font.features: ({"tnum": 1})
                                                    }
                                                }

                                                Item {
                                                    id: identitySub
                                                    visible: identityBlock.showSecondLine
                                                    y: identityTop.height + 2
                                                    width: parent.width
                                                    height: identityBlock.showSecondLine ? Math.max(planBelowText.implicitHeight, ageBelowText.implicitHeight) : 0
                                                    readonly property bool showPlanHere: !identityBlock.planBeside && account.plan !== ""
                                                    readonly property bool showAgeHere: !identityBlock.ageFitsTop && account.ageText !== ""

                                                    RowLayout {
                                                        anchors.left: parent.left
                                                        anchors.right: parent.right
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        spacing: 4

                                                        StyledText {
                                                            id: planBelowText
                                                            objectName: !identityBlock.planBeside ? "quotaAccountPlan" : "quotaAccountPlanSubHidden"
                                                            visible: identitySub.showPlanHere
                                                            Layout.maximumWidth: Math.max(0, identitySub.width
                                                                - (identitySub.showAgeHere ? Math.min(ageBelowText.implicitWidth, 64) + 14 : 0))
                                                            Layout.alignment: Qt.AlignBaseline
                                                            text: account.plan
                                                            elide: Text.ElideRight
                                                            color: root.muted
                                                            font.family: root.family
                                                            font.pixelSize: 12
                                                        }

                                                        StyledText {
                                                            visible: identitySub.showPlanHere && identitySub.showAgeHere
                                                            Layout.alignment: Qt.AlignBaseline
                                                            text: "·"
                                                            color: root.muted
                                                            font.family: root.family
                                                            font.pixelSize: 12
                                                        }

                                                        StyledText {
                                                            id: ageBelowText
                                                            objectName: !identityBlock.ageFitsTop ? "quotaAccountAge" : "quotaAccountAgeSubHidden"
                                                            visible: identitySub.showAgeHere
                                                            Layout.fillWidth: true
                                                            Layout.minimumWidth: 0
                                                            Layout.alignment: Qt.AlignBaseline
                                                            text: account.ageText
                                                            elide: Text.ElideRight
                                                            color: root.muted
                                                            font.family: root.family
                                                            font.pixelSize: 11
                                                            font.features: ({"tnum": 1})
                                                        }
                                                    }
                                                }

                                                HoverHandler { id: identityHover }
                                                QuotaToolTip {
                                                    visible: identityHover.hovered && (accountNameText.truncated || planBelowText.truncated || planBesideText.truncated)
                                                    text: [account.displayName, account.plan, account.ageText ? qsTr("Updated %1").arg(account.ageText) : ""].filter(s => s).join(" · ")
                                                    boundsItem: root
                                                    family: root.family
                                                }
                                            }

                                            Column {
                                                id: metersBlock
                                                objectName: "quotaAccountMeters"
                                                x: root.narrow ? 0 : mainRow.innerWidth - root.metersWidth
                                                y: root.narrow ? identityBlock.implicitHeight + 5 : Math.max(0, Math.round((mainRow.height - implicitHeight) / 2))
                                                width: root.narrow ? mainRow.innerWidth : root.metersWidth
                                                spacing: 2

                                                Repeater {
                                                    id: metersRepeater
                                                    model: account.windows
                                                    onItemAdded: {
                                                        account.syncLayout();
                                                        sectionColumn.forceLayout();
                                                        accountsList.forceLayout();
                                                        stack.forceLayout();
                                                    }
                                                    Component.onCompleted: {
                                                        account.syncLayout();
                                                        sectionColumn.forceLayout();
                                                        accountsList.forceLayout();
                                                        stack.forceLayout();
                                                    }
                                                    delegate: QuotaMeter {
                                                        required property var modelData
                                                        width: metersBlock.width
                                                        limit: modelData
                                                        nowMs: Quota.nowMs
                                                        family: root.family
                                                        provider: section.modelData.label
                                                        accountLabel: account.displayName
                                                        boundsItem: root
                                                        windowColWidth: root.windowColWidth
                                                        pctColWidth: root.pctColWidth
                                                        resetColWidth: root.resetColWidth
                                                        columnSpacing: root.meterSpacing
                                                        preferFullTitle: account.duplicateCaptions[root.meterCaption(modelData)] === true
                                                    }
                                                }

                                                StyledText {
                                                    objectName: "quotaAccountNoLimits"
                                                    visible: account.windows.length === 0
                                                    width: parent.width
                                                    horizontalAlignment: root.narrow ? Text.AlignLeft : Text.AlignRight
                                                    text: qsTr("No limits")
                                                    color: root.muted
                                                    font.family: root.family
                                                    font.pixelSize: 12
                                                }
                                            }
                                        }

                                        // Why this account is not live, in a compact tinted strip.
                                        Rectangle {
                                            objectName: "quotaAccountNotice"
                                            readonly property bool shown: account.notice !== ""
                                            visible: shown
                                            width: accountColumn.width - root.groupInset * 2
                                            implicitHeight: noticeLine.implicitHeight + 12
                                            height: shown ? implicitHeight : 0
                                            radius: Tokens.rounding.small
                                            color: account.old ? Colours.paletteFor(Config.screen).m3surfaceContainerHigh : Qt.alpha(Colours.paletteFor(Config.screen).m3tertiary, Colours.light ? 0.14 : 0.16)
                                            Accessible.role: Accessible.StaticText
                                            Accessible.name: account.notice
                                            RowLayout {
                                                id: noticeLine
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.verticalCenter: parent.verticalCenter
                                                anchors.leftMargin: 8
                                                anchors.rightMargin: 8
                                                spacing: 6
                                                MaterialIcon {
                                                    Layout.alignment: Qt.AlignTop
                                                    Layout.topMargin: 1
                                                    text: account.old ? "schedule" : "warning"
                                                    fill: account.old ? 0 : 1
                                                    color: account.old ? root.muted : Colours.paletteFor(Config.screen).m3tertiary
                                                    fontStyle: Tokens.font.icon.builders.small.scale(0.75).build()
                                                    Accessible.ignored: true
                                                }
                                                StyledText {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    text: account.notice
                                                    wrapMode: Text.WordWrap
                                                    color: account.old ? root.muted : Colours.paletteFor(Config.screen).m3onSurface
                                                    font.family: root.family
                                                    font.pixelSize: 12
                                                }
                                            }
                                        }

                                        // Reset credits, shown only when the data reports them.
                                        QuotaValueRow {
                                            objectName: "quotaLimitResets"
                                            visible: account.creditCount > 0
                                            width: accountColumn.width - root.groupInset * 2
                                            family: root.family
                                            glyph: "restart_alt"
                                            label: qsTr("Limit resets")
                                            value: qsTr("%1 available").arg(account.creditCount)
                                            severity: account.nextCredit && account.nextCredit.severity === "warning" ? "warning"
                                                : account.nextCredit && account.nextCredit.severity === "critical" ? "critical" : "normal"
                                            hasDetail: true
                                            lit: popover.open && popover.anchorItem === figure
                                            onDetailHover: (anchor, active) => popover.hover(anchor, resetsDetail, account.resetDetailData, active)
                                            onDetailClicked: anchor => popover.openFor(anchor, resetsDetail, account.resetDetailData)
                                            onActiveFocusChanged: if (activeFocus) body.ensureVisible(this)
                                        }
                                    }
                                }
                            }

                            // Toggled provider spend details (Peak hours + Today/Yesterday/30 days).
                            // Opening or closing this never hides any account rows above.
                            Loader {
                                active: section.spendOpen
                                visible: active
                                width: parent.width

                                sourceComponent: Item {
                                    id: spendContainer
                                    objectName: "quotaSpend"
                                    width: sectionColumn.width
                                    implicitHeight: spendColumn.implicitHeight
                                    height: implicitHeight

                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.leftMargin: root.groupInset
                                        anchors.rightMargin: root.groupInset
                                        height: 1
                                        color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, Colours.light ? 0.45 : 0.30)
                                    }

                                    Column {
                                        id: spendColumn
                                        width: parent.width
                                        leftPadding: root.groupInset
                                        rightPadding: root.groupInset
                                        topPadding: 8
                                        bottomPadding: 6
                                        spacing: 6

                                        StyledText {
                                            objectName: "quotaSpendTitle"
                                            text: section.modelData.accounts.length > 1 ? qsTr("Spend · all accounts") : qsTr("Spend")
                                            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                                            font.family: root.family
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                            Accessible.role: Accessible.Heading
                                            Accessible.name: text
                                        }

                                        QuotaValueRow {
                                            visible: section.peak !== ""
                                            width: spendColumn.width - root.groupInset * 2
                                            family: root.family
                                            glyph: "schedule"
                                            label: qsTr("Peak hours")
                                            value: section.peak
                                        }

                                        Row {
                                            visible: section.spendRows.length > 0
                                            width: spendColumn.width - root.groupInset * 2
                                            spacing: root.narrow ? 4 : 6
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
            color: Qt.alpha(Colours.paletteFor(Config.screen).m3outlineVariant, Colours.light ? 0.6 : 0.45)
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
            anchors.right: Quota.keyBanExpired ? retry.left : refresh.left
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
                        anchors.centerIn: parent
                        implicitSize: 16
                        width: 16
                        height: 16
                        visible: !root.loading && !status.failed
                        value: root.nextUpdateFraction
                        strokeWidth: 2
                        spacing: 2
                        fgColour: Colours.paletteFor(Config.screen).m3primary
                        bgColour: Qt.alpha(Colours.paletteFor(Config.screen).m3onSurface, Colours.light ? 0.12 : 0.15)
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
