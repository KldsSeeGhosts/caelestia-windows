import QtQuick
import QtTest
import Quickshell
import Caelestia
import Caelestia.Config
import qs.services
import qs.modules.quota as QuotaPanel

// Drive the entire real quota Content, not a cropped delegate: the Priority |
// All usage tabs, the scrolling body and the footer's Refresh and "More" menu,
// by keyboard and by pointer.
ShellRoot {
    id: root
    property int assertions: 0
    property int accountsRequests: 0
    property int settingsRequests: 0
    property var input: null
    property Component inputComponent: Component { TestCase { when: false } }
    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 420
        implicitHeight: 720
        contentItem.Config.screen: Quickshell.screens[0]?.name ?? ""
        QuotaPanel.Content {
            id: content
            width: 400
            height: 500
            onAccountsRequested: root.accountsRequests++
            onSettingsRequested: root.settingsRequests++
        }
    }
    function check(value, message): void {
        assertions++;
        if (!value) throw new Error(message);
    }
    function item(name): var {
        return CUtils.findChildren(content, name)[0];
    }
    function menuItem(key): var {
        return CUtils.findChildren(content, "quotaMenuItem").find(i => i.modelData.key === key);
    }
    function near(a, b): bool {
        return Math.abs(a - b) < 0.5;
    }
    // The layout that matters most, measured on the real Content: the tab bar,
    // a card per provider with ring gauges, the accounts' meters and the footer.
    function checkMetrics(): void {
        const segments = item("quotaSegments");
        check(segments.height === 48, "the tab bar is 48 dp: " + segments.height);
        check(item("quotaTabIndicator").height === 3, "the tab indicator is 3 dp");
        // All usage: a card per provider, closed at first.
        const sections = () => CUtils.findChildren(content, "quotaSection");
        const providerRows = CUtils.findChildren(content, "quotaProviderRow");
        check(providerRows.length === 3 && providerRows.every(r => r.height >= 76), "one header of at least 76 dp per provider: " + providerRows.length);
        check(CUtils.findChildren(content, "quotaProviderGauge").every(g => g.width === 44 && g.height === 44), "the gauges are 44 dp");
        check(CUtils.findChildren(content, "quotaDetail").length === 0, "providers start closed");
        check(sections().every(s => near(s.radius, Tokens.rounding.extraLarge)), "cards take the extra-large rounding");
        // Codex: "one" has 60% and 80% left, "two" 30% and 50%; CPA can route
        // to either, so the header gauges the most any account has left.
        const gauges = row => CUtils.findChildren(row, "quotaProviderGauge");
        check(gauges(providerRows[0]).map(g => Math.round(g.remaining * 100)).join("|") === "60|80", "the most any account has left: "
              + gauges(providerRows[0]).map(g => Math.round(g.remaining * 100)).join("|"));
        check(CUtils.findChildren(providerRows[0], "quotaGaugeText").map(t => t.text).join("|") === "60%|80%", "each gauge shows its figure");
        check(CUtils.findChildren(providerRows[0], "quotaProviderWindow").map(w => w.text).join("|") === "5h|Week", "each gauge names its window");
        check(CUtils.findChildren(providerRows[0], "quotaProviderName")[0].text === "Codex", "the header names the provider");
        check(CUtils.findChildren(providerRows[0], "quotaProviderPlan")[0].text === "2 accounts · Pro, Plus", "several accounts: the count and plans");
        check(CUtils.findChildren(providerRows[2], "quotaProviderPlan")[0].text === "GLM", "a single account shows its plan");
        check(Qt.colorEqual(gauges(providerRows[0])[0].colour, Colours.palette.m3primary), "a healthy gauge is primary");
        // Space opens a provider and closes it again; the pointer does the same.
        providerRows[0].forceActiveFocus(Qt.TabFocusReason);
        input.keyClick(Qt.Key_Space);
        check(sections()[0].expanded && !sections()[1].expanded, "Space opens that provider only");
        input.keyClick(Qt.Key_Return);
        check(!sections()[0].expanded, "Return closes it");
        input.mouseClick(providerRows[0], 20, 30);
        check(sections()[0].expanded, "a click opens it");
        check(accountsRequests === 0, "Return on a header does not open Accounts");
        input.wait(50);

        const accounts = CUtils.findChildren(sections()[0], "quotaAccount");
        check(accounts.length === 2, "an open provider shows each account");
        check(near(accounts[0].topLeftRadius, 20) && near(accounts[0].bottomLeftRadius, 6) && near(accounts[1].bottomLeftRadius, 20),
              "the accounts join into one list");
        check(CUtils.findChildren(accounts[0], "quotaAccountPlan")[0].visible, "the account's plan shows as a chip");
        const meters = CUtils.findChildren(accounts[0], "quotaMeter");
        check(meters.length === 2, "the account shows a meter per window");
        const bar = CUtils.findChildren(meters[0], "quotaBar")[0];
        check(bar.height === 6, "the bar is 6 dp: " + bar.height);
        check(near(bar.width, meters[0].width), "the bar spans the meter");
        check(CUtils.findChildren(meters[0], "quotaMeterLeft")[0].text === "60% left", "the meter reads what is left");
        check(Math.abs(CUtils.findChildren(bar, "quotaBarFill")[0].width - Math.round(bar.width * 0.6)) <= 1, "the bar fills with the share left");
        const low = CUtils.findChildren(accounts[1], "quotaMeterLeft")[0];
        check(low.text === "30% left" && Qt.colorEqual(low.color, Colours.palette.m3tertiary), "30% left turns tertiary");
        const more = item("quotaMore");
        check(more.width === 40 && more.height === 40, "the footer buttons are 40 dp");
        check(item("quotaRefresh").width === 40, "Refresh sits beside More");
        check(item("quotaFooter").height === 56, "the footer is 56 dp");
    }
    Component.onCompleted: Qt.callLater(run)
    function run(): void {
        try {
            input = inputComponent.createObject(win.contentItem);
            const segments = CUtils.findChildren(content, "quotaSegment");
            check(segments.length === 2, "real content exposes two tabs");
            check(CUtils.findChildren(content, "quotaProviderTab").length === 0, "the provider strip is gone");
            check(Quota.usageView === "all", "All Usage is the default");
            check(CUtils.findChildren(content, "quotaSection").length === 3, "All usage has a card per provider");
            checkMetrics();

            // Segments: Tab reaches them, focus alone does not switch, each key does.
            for (const key of [Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space]) {
                Quota.usageView = "all";
                Quota.viewChanges = 0;
                segments[0].forceActiveFocus(Qt.TabFocusReason);
                check(segments[0].activeFocus, "first segment takes focus");
                check(Quota.usageView === "all", "focus alone does not switch");
                input.keyClick(key);
                check(Quota.usageView === "priority", "key switches to Priority");
                check(Quota.viewChanges === 1, "one switch per key");
                check(segments[0].activeFocus, "activation retains focus");
                input.keyClick(Qt.Key_Tab);
                check(segments[1].activeFocus, "Tab reaches All Usage");
                input.keyClick(key);
                check(Quota.usageView === "all" && Quota.viewChanges === 2, "key switches back to All Usage");
                input.keyClick(Qt.Key_Tab, Qt.ShiftModifier);
                check(segments[0].activeFocus, "Shift+Tab returns to Priority");
            }
            Quota.usageView = "all";
            input.mouseClick(segments[0], segments[0].width / 2, segments[0].height / 2);
            check(Quota.usageView === "priority", "pointer switches to Priority");
            check(CUtils.findChildren(content, "quotaSection").length === 0, "Priority hides the provider cards");
            // OpenUsage's rule: every window at 30% left or less, least left
            // first. The lowest leads as the hero; the rest are Running out.
            const hero = item("quotaPriorityHero");
            check(hero.visible && item("quotaHeroLeft").text === "10%", "the hero shows the lowest window: " + item("quotaHeroLeft").text);
            check(item("quotaHeroTitle").text === "Opus · Weekly" && item("quotaHeroAccount").text === "Claude · three · Max", "the hero names the window and account");
            check(!item("quotaAllClear").visible, "All clear hides while something runs out");
            const rows = CUtils.findChildren(content, "quotaPriorityRow");
            check(rows.length === 2, "Running out lists the other windows at 30% left or less: " + rows.length);
            check(rows.map(r => Math.round(r.remaining * 100)).join(",") === "30,30", "least left first");
            check(rows[0].accountLabel === "two" && rows[1].accountLabel === "three", "ties keep the drawer order");
            check(rows.every(r => r.height === 64), "Priority rows are 64 dp");
            check(near(rows[0].topLeftRadius, 24) && near(rows[0].bottomLeftRadius, 6) && near(rows[1].bottomLeftRadius, 24), "the rows join into one list");
            check(CUtils.findChildren(rows[0], "quotaMeterLeft")[0].text === "30% left", "Priority reads what is left: 30% left");
            check(rows.every(r => CUtils.findChildren(r, "quotaGauge").every(g => g.width === 44 && g.height === 44)), "the row gauge is 44 dp");
            Quota.usageView = "all";

            // Tab order: segments, then the scrolling content, then the more button.
            const body = item("quotaBody");
            const more = item("quotaMore");
            segments[1].forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Tab);
            check(body.activeFocus, "Tab reaches the scrolling content");
            const providerRows = CUtils.findChildren(content, "quotaProviderRow");
            for (const row of providerRows) {
                input.keyClick(Qt.Key_Tab);
                check(row.activeFocus, "Tab steps through the provider headers");
            }
            const refresh = item("quotaRefresh");
            input.keyClick(Qt.Key_Tab);
            check(refresh.activeFocus, "Tab reaches the refresh button");
            input.keyClick(Qt.Key_Tab);
            check(more.activeFocus, "Tab reaches the more button");
            input.keyClick(Qt.Key_Tab, Qt.ShiftModifier);
            input.keyClick(Qt.Key_Tab, Qt.ShiftModifier);
            check(providerRows[providerRows.length - 1].activeFocus, "Shift+Tab returns to the last header");
            Quota.refreshes = 0;
            refresh.forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Return);
            check(Quota.refreshes === 1, "Return on the refresh button refreshes once");
            // Every provider open, so the fixture drawer scrolls.
            for (const s of CUtils.findChildren(content, "quotaSection"))
                if (!s.expanded)
                    content.toggleProvider(s.modelData.provider);
            body.forceActiveFocus(Qt.TabFocusReason);
            input.wait(50);
            check(body.contentHeight > body.height, "the fixture drawer scrolls");
            body.contentY = 0;
            input.keyClick(Qt.Key_Down);
            check(body.contentY > 0, "Down scrolls");
            const stepped = body.contentY;
            input.keyClick(Qt.Key_Up);
            check(body.contentY < stepped, "Up scrolls back");
            input.keyClick(Qt.Key_PageDown);
            check(body.contentY > stepped, "Page Down scrolls");
            input.keyClick(Qt.Key_End);
            check(Math.abs(body.contentY - (body.contentHeight - body.height)) < 1, "End reaches the bottom");
            input.keyClick(Qt.Key_Home);
            check(body.contentY === 0, "Home returns to the top");

            // The "..." menu: open, move, act, close, by key and by pointer.
            const menu = item("quotaMenu");
            check(!menu.visible, "the menu starts closed");
            for (const key of [Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space]) {
                more.forceActiveFocus(Qt.TabFocusReason);
                input.keyClick(key);
                check(menu.visible, "key opens the menu");
                check(menuItem("refresh").activeFocus, "the menu opens on Refresh now");
                input.keyClick(Qt.Key_Down);
                check(menuItem("keepalive").activeFocus, "Down moves to Keepalive");
                input.keyClick(Qt.Key_Down);
                check(menuItem("accounts").activeFocus, "Down steps over the separator to Accounts");
                input.keyClick(Qt.Key_Down);
                check(menuItem("settings").activeFocus, "Down moves to Settings");
                input.keyClick(Qt.Key_Down);
                check(menuItem("settings").activeFocus, "Down stops at the last entry");
                input.keyClick(Qt.Key_Up);
                input.keyClick(Qt.Key_Up);
                check(menuItem("keepalive").activeFocus, "Up steps back over the separator");
                input.keyClick(Qt.Key_Up);
                check(menuItem("refresh").activeFocus, "Up moves back");
                input.keyClick(Qt.Key_Escape);
                check(!menu.visible, "Escape closes the menu");
                check(more.activeFocus, "Escape returns focus to the button");
            }
            Quota.refreshes = 0;
            Quota.keepalives = 0;
            more.forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Return);
            input.keyClick(Qt.Key_Return);
            check(Quota.refreshes === 1 && Quota.keepalives === 0, "Return on Refresh now refreshes once");
            check(!menu.visible && more.activeFocus, "acting closes the menu and returns focus");
            input.keyClick(Qt.Key_Return);
            input.keyClick(Qt.Key_Down);
            input.keyClick(Qt.Key_Enter);
            check(Quota.keepalives === 1 && Quota.refreshes === 1, "Enter on Keepalive runs it once");
            input.keyClick(Qt.Key_Return);
            input.keyClick(Qt.Key_Tab);
            check(!menu.visible, "tabbing away closes the menu");
            input.mouseClick(more, more.width / 2, more.height / 2);
            check(menu.visible, "pointer opens the menu");
            input.mouseClick(menuItem("refresh"), 20, 10);
            check(Quota.refreshes === 2 && !menu.visible, "pointer on Refresh now refreshes and closes");
            Quota.refreshes = 0;
            Quota.keepaliveRunning = true;
            more.forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Return);
            check(!menuItem("keepalive").enabled, "Keepalive is off while it runs");
            menuItem("keepalive").click();
            check(Quota.keepalives === 1, "a disabled entry does not activate");
            input.keyClick(Qt.Key_Escape);
            Quota.keepaliveRunning = false;

            // OpenUsage's menu: our two actions, a separator, then Accounts and
            // Settings with their shortcut hints; app-level items are left out.
            const labels = CUtils.findChildren(content, "quotaMenuItem").map(i => i.modelData.label);
            check(labels.join("|") === "Refresh now|Keepalive|Accounts|Settings", "menu items: " + labels.join("|"));
            check(CUtils.findChildren(content, "quotaMenuSeparator").length === 1, "one separator");
            check(CUtils.findChildren(content, "quotaMenuItem").every(i => i.height === 44), "menu items are 44 dp");
            // The menu is closed here, so count the symbols rather than what shows.
            check(CUtils.findChildren(content, "quotaMenuIcon").filter(i => i.text !== "").length === 4, "every entry has its icon");
            const hints = CUtils.findChildren(content, "quotaMenuShortcut").map(s => s.text).filter(s => s !== "");
            check(hints.join("|") === "Ctrl+R|Ctrl+,", "shortcut hints: " + hints.join("|"));
            check(menuItem("accounts") && CUtils.findChildren(menuItem("accounts"), "quotaMenuShortcutIcon")[0].text === "keyboard_return", "Accounts shows the Return key");
            more.forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Return);
            input.keyClick(Qt.Key_Down);
            input.keyClick(Qt.Key_Down);
            input.keyClick(Qt.Key_Return);
            check(accountsRequests === 1 && !menu.visible, "Accounts asks for Nexus and closes the menu");
            input.keyClick(Qt.Key_Return);
            for (let i = 0; i < 3; i++)
                input.keyClick(Qt.Key_Down);
            input.keyClick(Qt.Key_Return);
            check(settingsRequests === 1 && accountsRequests === 1, "Settings asks for Nexus");
            // The popover keys: Return on the content opens Accounts, Ctrl+,
            // Settings and Ctrl+R refreshes.
            body.forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Return);
            check(accountsRequests === 2, "Return opens Accounts");
            input.keyClick(Qt.Key_Comma, Qt.ControlModifier);
            check(settingsRequests === 2, "Ctrl+, opens Settings");
            Quota.refreshes = 0;
            input.keyClick(Qt.Key_R, Qt.ControlModifier);
            check(Quota.refreshes === 1, "Ctrl+R refreshes");
            console.log("CAELESTIA_QUOTA_PROVIDER_KEYBOARD_PASS " + assertions);
            Qt.quit();
        } catch (error) {
            console.error("CAELESTIA_QUOTA_PROVIDER_KEYBOARD_FAIL " + error);
            Qt.exit(1);
        }
    }
}
