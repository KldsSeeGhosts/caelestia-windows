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

// The agent usage drawer: every provider's limits at a glance, each pooled over
// its accounts as one segmented bar. Opening a provider lists its accounts and
// spend. The Wrapper supplies the 12 dp margin round all of it.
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
    readonly property bool narrow: width < 300
    // A provider whose accounts are all switched off in CPA has nothing to say.
    readonly property var groups: Quota.providerGroups.filter(g => g.accounts.some(a => root.accountState(a) !== "disabled"))
    readonly property var noGroup: ({ provider: "", label: "", accounts: [] })

    // The one opened provider's id, or "".
    property string openProvider: ""
    // Lowercased filename -> exact filename for verified SVGs in providerIconsDir.
    property var iconCatalog: ({})

    function toggleProvider(provider: string): void {
        popover.dismiss();
        root.openProvider = root.openProvider === provider ? "" : provider;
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
    implicitHeight: header.height + body.contentHeight + footer.height

    // Accounts and Settings. The drawer has no account screen of its own:
    // quota sources and the panel switch live in Nexus, so the Wrapper closes
    // the drawer and opens Nexus there.
    signal accountsRequested()
    signal settingsRequested()

    // Called when the drawer hides: the next opening starts from the overview.
    function resetScroll(): void {
        body.contentY = 0;
        root.openProvider = "";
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
            return qsTr("Disabled in CPA. Not routable.");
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
    // Why an account's own reading fails, or "". A failed refresh is the
    // footer's to say, not every provider's.
    function readProblem(account: var): string {
        const state = Logic.accountState(account, Quota.nowMs, root.staleAfter, false);
        return state === "auth" || (state === "stale" && (account.unavailable || account.quotaError || account.errorText))
            ? root.accountNotice(account, state) : "";
    }
    // An account that is signed out while others still serve the provider only
    // lowers the count beside the name; its own row says why.
    function providerProblem(accounts: var, usable: int): string {
        const found = (accounts || []).filter(a => usable === 0 || Logic.routable(root.accountState(a)))
            .map(a => ({ account: a, message: root.readProblem(a) })).filter(p => p.message);
        if (!found.length)
            return "";
        return accounts.length > 1 ? root.accountName(found[0].account) + ": " + found[0].message : found[0].message;
    }
    function providerNote(accounts: var, usable: int): string {
        if (accounts.length === 1)
            return root.tierName(accounts[0]);
        return usable < accounts.length ? qsTr("%1 of %2 accounts").arg(usable).arg(accounts.length)
            : qsTr("%1 accounts").arg(accounts.length);
    }
    function poolDetail(pool: var): var {
        return {
            title: pool.title + " · " + qsTr("left"),
            rows: pool.segments.map(s => ({
                name: root.accountName(s.account),
                value: Math.round(s.remaining * 100) + "%",
                note: Logic.resetShort(s.resetsAt, Quota.nowMs),
                severity: s.severity
            }))
        };
    }
    readonly property var spendTotals: [
        { key: "today", label: qsTr("Today") },
        { key: "yesterday", label: qsTr("Yesterday") },
        { key: "month", label: qsTr("30 days") }
    ].map(r => ({ name: r.label, value: Quota.spend?.[r.key] ? Logic.money(Quota.spend[r.key].total) : "" })).filter(r => r.value)
    readonly property var todayCost: Quota.todayCostUsd ?? Quota.spend?.today?.total ?? null
    function zaiPeakText(): string {
        const now = new Date(Quota.nowMs);
        if (now.getUTCHours() < 1 || now.getUTCHours() >= 15) return "";
        const end = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate(), 15);
        const mins = Math.max(1, Math.floor((end - Quota.nowMs) / 60000));
        return qsTr("Ends in %1h %2m").arg(Math.floor(mins / 60)).arg(mins % 60);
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

    Component {
        id: figuresDetail
        QuotaFigures { family: root.family }
    }

    Item {
        id: header
        objectName: "quotaHeader"
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 38

        StyledText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("Usage")
            color: Colours.paletteFor(Config.screen).m3onSurface
            font.family: root.family
            font.pixelSize: 16
            font.weight: Font.DemiBold
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        AbstractButton {
            id: spend
            objectName: "quotaTotalSpend"
            readonly property bool hasDetail: root.spendTotals.length > 1
            visible: root.todayCost !== null
            anchors.right: parent.right
            anchors.rightMargin: -8
            anchors.verticalCenter: parent.verticalCenter
            height: 28
            leftPadding: 8
            rightPadding: 8
            hoverEnabled: true
            enabled: hasDetail
            focusPolicy: Qt.StrongFocus
            Accessible.role: Accessible.Button
            Accessible.name: spendText.text
            onHoveredChanged: popover.hover(spend, figuresDetail, { title: qsTr("Spend"), rows: root.spendTotals }, hovered)
            onClicked: popover.openFor(spend, figuresDetail, { title: qsTr("Spend"), rows: root.spendTotals })
            Keys.onReturnPressed: spend.click()
            Keys.onEnterPressed: spend.click()
            background: Rectangle {
                radius: height / 2
                color: Qt.alpha(Colours.paletteFor(Config.screen).m3onSurface, spend.down ? 0.1 : spend.hovered ? 0.06 : 0)
                border.width: spend.visualFocus ? 2 : 0
                border.color: Colours.paletteFor(Config.screen).m3primary
            }
            contentItem: StyledText {
                id: spendText
                objectName: "quotaTotalSpendText"
                verticalAlignment: Text.AlignVCenter
                text: root.todayCost === null ? "" : qsTr("%1 today").arg(Logic.money(root.todayCost))
                color: root.muted
                font.family: root.family
                font.pixelSize: 12
                font.features: ({"tnum": 1})
            }
        }
    }

    StyledFlickable {
        id: body
        objectName: "quotaBody"
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        // The scroll bar sits in the drawer's outer margin, not over the groups.
        anchors.rightMargin: -Tokens.padding.small
        anchors.bottom: footer.top
        clip: true
        activeFocusOnTab: true
        contentWidth: root.width
        contentHeight: stack.implicitHeight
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
            width: root.width
            // Section heights are plain arithmetic; only this column positions
            // on a polish pass. Force it, so the Wrapper always has the final
            // height before it slides.
            onChildrenChanged: forceLayout()

            // Nothing to show: a tonal icon, what is wrong and, where the fix
            // is in Settings, a way there. Accounts live in CPA Manager.
            Column {
                objectName: "quotaEmpty"
                readonly property bool unconfigured: Quota.status === "unconfigured"
                visible: root.groups.length === 0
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

            Repeater {
                id: sections
                // By count: new readings update the rows in place.
                model: root.groups.length
                onItemAdded: stack.forceLayout()
                onItemRemoved: stack.forceLayout()
                delegate: QuotaProvider {
                    id: section
                    required property int index
                    readonly property var group: root.groups[index] ?? root.noGroup
                    // As a string, so a clock tick that changes no account's state
                    // does not pool the limits again.
                    readonly property string mask: group.accounts.map(a => Logic.routable(root.accountState(a)) ? "1" : "0").join("")
                    readonly property var usable: group.accounts.filter((a, i) => mask[i] === "1")

                    width: stack.width
                    first: index === 0
                    provider: group.provider
                    label: group.label
                    note: group.accounts.length ? root.providerNote(group.accounts, usable.length) : ""
                    problem: root.providerProblem(group.accounts, usable.length)
                    faint: usable.length === 0
                    // Model-scoped limits wait in the accounts until they run low.
                    pools: Logic.pooledLimits(usable.length ? usable : group.accounts)
                        .filter(p => !p.scoped || p.severity !== "normal")
                    nowMs: Quota.nowMs
                    logoSources: root.providerIconSources(group.provider)
                    family: root.family
                    expanded: group.provider !== "" && root.openProvider === group.provider
                    onHeightChanged: stack.forceLayout()
                    onToggled: root.toggleProvider(group.provider)
                    onLimitHover: (anchor, pool, active) => popover.hover(anchor, figuresDetail, root.poolDetail(pool), active)
                    onControlFocused: control => body.ensureVisible(control)
                    onExpandedChanged: if (expanded) Qt.callLater(() => { if (section?.expanded) body.ensureVisible(section); })
                    details: Component {
                        QuotaDetails {
                            objectName: "quotaDetails"
                            group: section.group
                        }
                    }
                }
            }
        }
    }

    // An opened provider: its accounts, then its spend.
    component QuotaDetails: Rectangle {
        id: details
        required property var group
        readonly property bool hasAnalytics: root.hasProviderSpend(group.provider)
        readonly property var spendRows: [
            { key: "today", label: qsTr("Today") },
            { key: "yesterday", label: qsTr("Yesterday") },
            { key: "month", label: qsTr("30 days") }
        ].map(r => ({
            label: r.label,
            cost: details.hasAnalytics ? Logic.spendFor(Quota.spend, r.key, details.group.provider) : null,
            usage: Logic.usageFor(details.group.accounts, r.key, Quota.nowMs)
        })).filter(r => r.cost !== null || r.usage !== null)
        readonly property string peak: group.provider === "zai" ? root.zaiPeakText() : ""

        implicitHeight: rows.implicitHeight
        radius: 16
        color: Colours.paletteFor(Config.screen).m3surfaceContainer

        Column {
            id: rows
            width: parent.width
            Repeater {
                model: details.group.accounts.length
                onItemAdded: rows.forceLayout()
                onItemRemoved: rows.forceLayout()
                delegate: QuotaAccountRow {
                    required property int index
                    readonly property string quotaState: root.accountState(account)
                    readonly property string tier: root.tierName(account)
                    width: rows.width
                    first: index === 0
                    account: details.group.accounts[index] ?? ({ limits: [] })
                    provider: details.group.label
                    name: root.accountName(account)
                    plan: tier !== name ? tier : ""
                    notice: root.accountNotice(account, quotaState)
                    quietNotice: quotaState === "disabled" || root.onlyOld(account, quotaState)
                    nowMs: Quota.nowMs
                    narrow: root.narrow
                    family: root.family
                    boundsItem: root
                    litAnchor: popover.open ? popover.anchorItem : null
                    onHeightChanged: rows.forceLayout()
                    onResetsHover: (anchor, active) => popover.hover(anchor, resetsDetail, resetDetail, active)
                    onResetsClicked: anchor => popover.openFor(anchor, resetsDetail, resetDetail)
                    onControlFocused: control => body.ensureVisible(control)
                }
            }
            Item {
                id: spendBlock
                objectName: "quotaSpend"
                visible: details.peak !== "" || details.spendRows.length > 0
                width: rows.width
                height: (peakRow.visible ? peakRow.height + 4 : 0) + (details.spendRows.length ? 52 : 0) + 12
                QuotaValueRow {
                    id: peakRow
                    visible: details.peak !== ""
                    x: 12
                    width: parent.width - 24
                    family: root.family
                    glyph: "schedule"
                    label: qsTr("Peak hours")
                    value: details.peak
                }
                Row {
                    x: 12
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 12
                    width: parent.width - 24
                    spacing: root.narrow ? 4 : 6
                    Repeater {
                        model: details.spendRows.length
                        delegate: QuotaSpendTile {
                            required property int index
                            readonly property var entry: details.spendRows[index] ?? ({ label: "", cost: 0, usage: null })
                            readonly property var detailData: Logic.usageDetail(entry.label, entry.cost, entry.usage)
                            width: (parent.width - parent.spacing * (details.spendRows.length - 1)) / Math.max(1, details.spendRows.length)
                            height: 52
                            family: root.family
                            label: entry.label
                            // Spend when the manager reports it; tokens from a hub read otherwise.
                            value: entry.cost !== null ? Logic.money(entry.cost) : qsTr("%1 tok").arg(Logic.count(entry.usage.tokens))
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

    // The footer: how old the reading is (or a spinner, or the error), Retry
    // after a key ban, Refresh and More.
    Item {
        id: footer
        objectName: "quotaFooter"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 46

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
                : Quota.lastUpdatedAt > 0 ? qsTr("Updated %1").arg(root.minutesAgo(Quota.lastUpdatedAt))
                // The first pass is still running and some providers already show.
                : root.groups.length > 0 ? qsTr("Updating…")
                : qsTr("No reading yet")
            anchors.left: parent.left
            anchors.right: Quota.keyBanExpired ? retry.left : refresh.left
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 2
            height: 40
            hoverEnabled: true
            focusPolicy: Qt.NoFocus
            anchors.leftMargin: -8
            leftPadding: 8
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
                    visible: root.loading || status.failed
                    Layout.preferredWidth: 20
                    Layout.preferredHeight: 20
                    CircularIndicator {
                        objectName: "quotaStatusSpinner"
                        anchors.fill: parent
                        implicitSize: 20
                        strokeWidth: 2
                        visible: root.loading
                        running: root.loading && root.revealed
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
            anchors.rightMargin: -8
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
