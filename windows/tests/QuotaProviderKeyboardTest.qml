import QtQuick
import QtTest
import Quickshell
import Caelestia
import Caelestia.Config
import qs.services
import qs.modules.quota as QuotaPanel

// Drive the entire real quota Content, not a cropped delegate: the pooled
// limits of every provider, opening a provider for its accounts and spend, the
// 280 dp layout, the scrolling body, Refresh and the "More" menu, by keyboard
// and by pointer (without local icon assets, testing the normal CI initials
// fallback with zero missing-file diagnostics).
ShellRoot {
    id: root
    property int assertions: 0
    property int accountsRequests: 0
    property int settingsRequests: 0
    property var input: null
    property Component inputComponent: Component { TestCase { when: false } }
    property Component quotaBarComponent: Component { QuotaPanel.QuotaBar {} }
    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 384
        implicitHeight: 520
        contentItem.Config.screen: Quickshell.screens[0]?.name ?? ""
        QuotaPanel.Content {
            id: content
            x: 12
            y: 12
            width: 360
            height: 496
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
    function section(provider): var {
        return CUtils.findChildren(content, "quotaSection").find(s => s.provider === provider);
    }
    function near(a, b): bool {
        return Math.abs(a - b) < 0.5;
    }

    function limits(provider): var {
        return CUtils.findChildren(section(provider), "quotaLimit");
    }
    function texts(limit): var {
        return ["quotaLimitLabel", "quotaLimitLeft", "quotaLimitCaption"].map(n => CUtils.findChildren(limit, n)[0].text);
    }
    function heading(provider): var {
        return CUtils.findChildren(section(provider), "quotaProviderHeading")[0];
    }
    function openAccounts(provider): var {
        if (content.openProvider !== provider)
            content.toggleProvider(provider);
        input.wait(20);
        return CUtils.findChildren(section(provider), "quotaAccount");
    }
    function checkMetricsAndLayout(): void {
        // Every provider shows its limits at once, with no accounts opened.
        check(CUtils.findChildren(content, "quotaSection").length === 5, "all five synthetic providers render");
        check(CUtils.findChildren(content, "quotaAccount").length === 0, "accounts start closed");
        check(CUtils.findChildren(content, "quotaProviderNote").map(n => n.text).join("|") === "3 accounts|2 accounts|Pro|Go|Allegretto",
              "account counts, or the plan of a single account: " + CUtils.findChildren(content, "quotaProviderNote").map(n => n.text).join("|"));

        // Codex: 60, 30 and 0% left pool to 30%, one segment per account.
        const codex = limits("codex");
        check(codex.length === 2 && texts(codex[0])[0] === "5 hours" && texts(codex[1])[0] === "Week", "two limits, shortest first");
        check(texts(codex[0])[1] === "30%", "pooled 5-hour share: " + texts(codex[0])[1]);
        check(texts(codex[0])[2].indexOf("+33% in ") === 0, "the next reset and what it returns: " + texts(codex[0])[2]);
        const segments = CUtils.findChildren(codex[0], "quotaPoolSegment");
        check(segments.length === 3 && segments.map(s => Math.round(s.fraction * 100)).join(",") === "60,30,0", "one segment per account");
        check(segments.every(s => near(s.width, segments[0].width)) && near(segments[2].x + segments[2].width, codex[0].width), "equal segments fill the bar");
        check(segments[0].severity === "normal" && segments[1].severity === "warning" && segments[2].filled === 0, "each segment has its own colour");
        const left = CUtils.findChildren(codex[0], "quotaLimitLeft")[0];
        check(Qt.colorEqual(left.color, Colours.palette.m3tertiary), "30% left turns tertiary");
        check(near(codex[0].y, codex[1].y) && codex[1].x > codex[0].x + codex[0].width, "the two limits sit side by side");

        // A model-scoped limit shows in the overview only while it runs low.
        const claude = limits("claude");
        check(claude.length === 3 && texts(claude[2])[0] === "Opus · Week" && texts(claude[2])[1] === "10%",
              "Opus at 10% joins Claude's limits");
        check(texts(claude[2])[2].indexOf("Resets in ") === 0, "one account reads as a plain reset: " + texts(claude[2])[2]);

        // Missing is NOT zero (Antigravity Claude · Weekly has percent: null).
        const missing = limits("antigravity").find(l => l.share === null);
        check(!!missing && texts(missing)[1] === "—" && texts(missing)[2] === "Not reported"
              && CUtils.findChildren(missing, "quotaBar").concat(CUtils.findChildren(missing, "quotaPoolSegment")).every(s => s.fraction === null),
              "a missing figure is a dash and an empty track");
        check(missing.Accessible.name.indexOf("not reported") >= 0, "missing quota speaks not reported");

        // Kimi has to reconnect: the figures go faint and the reason shows.
        const kimi = CUtils.findChildren(section("kimi"), "quotaProblem")[0];
        check(section("kimi").faint && kimi.visible && kimi.Accessible.name.indexOf("Reconnect Kimi") >= 0, "the reconnect notice shows closed");
        check(section("kimi").wide && near(limits("kimi")[0].width, section("kimi").width), "a single limit takes the full width");
        check(!CUtils.findChildren(section("codex"), "quotaProblem")[0].visible, "a healthy provider has no notice");

        // Total spend.
        check(item("quotaTotalSpendText").text === "$3.06 today", "today's spend: " + item("quotaTotalSpendText").text);

        // Opening a provider lists its accounts and spend; one is open at a time.
        const accounts = openAccounts("codex");
        check(accounts.length === 3 && CUtils.findChildren(accounts[0], "quotaAccountName")[0].text === "Personal", "Codex lists its three accounts");
        const meters = CUtils.findChildren(accounts[0], "quotaMeter");
        check(meters.length === 2 && CUtils.findChildren(meters[0], "quotaMeterLeft")[0].text === "60%", "each account keeps its own figures");
        check(CUtils.findChildren(section("codex"), "quotaSpendTile").length === 3, "Codex spend: today, yesterday and 30 days");
        for (let i = 1; i < accounts.length; i++)
            check(accounts[i].y >= accounts[i - 1].y + accounts[i - 1].height - 0.5, "accounts do not overlap");
        const claudeAccounts = openAccounts("claude");
        check(CUtils.findChildren(content, "quotaAccount").length === 2, "opening Claude closes Codex");
        const claudeMeters = CUtils.findChildren(claudeAccounts[0], "quotaMeter");
        check(claudeMeters.length === 3 && claudeMeters[2].needsReflow
              && CUtils.findChildren(claudeMeters[2], "quotaMeterScopedLabel")[0].text === "Opus · Week", "a scoped limit has its own line");
        for (let i = 1; i < claudeMeters.length; i++)
            check(near(claudeMeters[i].y, claudeMeters[i - 1].y + claudeMeters[i - 1].height), "meters stack without gaps");
        const kimiAccounts = openAccounts("kimi");
        check(CUtils.findChildren(kimiAccounts[0], "quotaAccountNotice")[0].visible && !kimi.visible, "an opened provider moves the notice to its account");
        check(!CUtils.findChildren(section("kimi"), "quotaSpend")[0].visible, "no spend block without spend");
        content.toggleProvider("kimi");
        input.wait(20);
        check(CUtils.findChildren(content, "quotaAccount").length === 0, "closing removes the accounts");

        // 280 dp: the same two columns, and stacked account rows.
        content.width = 256;
        const narrow = openAccounts("claude");
        for (const limit of CUtils.findChildren(content, "quotaLimit")) {
            for (const name of ["quotaLimitLabel", "quotaLimitLeft", "quotaLimitCaption"]) {
                const text = CUtils.findChildren(limit, name)[0];
                check(!text.truncated || text.text.indexOf("Gemini 2.5 Pro") === 0, "280 dp fits " + text.text);
            }
        }
        const meterY = CUtils.findChildren(narrow[0], "quotaMeter")[0].mapToItem(narrow[0], 0, 0).y;
        check(meterY > CUtils.findChildren(narrow[0], "quotaAccountName")[0].height, "meters move below the name at 280 dp");
        for (const tile of CUtils.findChildren(section("claude"), "quotaSpendTile")) {
            check(!CUtils.findChildren(tile, "quotaSpendLabel")[0].truncated && !CUtils.findChildren(tile, "quotaSpendValue")[0].truncated,
                  "280 dp spend tile fits " + tile.label);
        }
        content.toggleProvider("claude");
        content.width = 360;
        input.wait(20);

        // Edge cases: a full limit, more accounts than fit as segments, unusable
        // accounts left out, and one account with both "5-hour" and "Five Hour".
        const savedProviders = Quota.providers;
        try {
            const many = [];
            for (let i = 0; i < 20; i++)
                many.push(Quota.account("codex", "Codex", "fixture-" + i, "Pro", [{ title: "5-hour", percent: 0.5, hours: 2 }]));
            Quota.providers = many.concat([
                Quota.account("claude", "Claude", "full", "Max", [{ title: "5-hour", percent: 0, hours: 2 }]),
                Quota.account("claude", "Claude", "off", "Max", [{ title: "5-hour", percent: 1, hours: 2 }], { disabled: true }),
                Quota.account("zai", "Z.ai", "both", "Pro", [{ title: "5-hour", percent: 0.1, hours: 2 }, { title: "Five Hour", percent: 0.8, hours: 2 }])
            ]);
            input.wait(20);
            check(CUtils.findChildren(limits("codex")[0], "quotaPoolSegment").length === 20, "20 accounts still fit a full-width bar");
            content.width = 200;
            input.wait(0);
            check(CUtils.findChildren(limits("codex")[0], "quotaPoolSegment").length === 1, "too many accounts fall back to one bar");
            content.width = 360;
            check(texts(limits("claude")[0]).join("|") === "5 hours|100%|Full", "a disabled account is left out of the pool: " + texts(limits("claude")[0]).join("|"));
            check(CUtils.findChildren(section("claude"), "quotaProviderNote")[0].text === "1 of 2 accounts", "the note says how many are usable");
            check(limits("zai").length === 2, "one account's two similar windows stay apart");
            Quota.providers = [];
            input.wait(20);
            check(item("quotaEmpty").visible && CUtils.findChildren(content, "quotaSection").length === 0, "the empty state replaces the list");
        } finally {
            content.width = 360;
            Quota.providers = savedProviders;
            input.wait(20);
        }

        const more = item("quotaMore");
        check(more.width === 40 && more.height === 40, "the footer buttons are 40 dp");
        check(item("quotaRefresh").width === 40, "Refresh sits beside More");
        check(item("quotaStatusText").text.indexOf("Updated ") === 0, "the footer says how old the reading is: " + item("quotaStatusText").text);
    }

    // Load the shell's fonts so text-fit assertions use real production glyph metrics.
    FontLoader {
        id: bodyFont
        source: Quickshell.shellPath("assets/google-sans-flex/GoogleSansFlex-VariableFont_GRAD,ROND,opsz,slnt,wdth,wght.ttf")
    }
    FontLoader {
        id: iconFont
        source: Quickshell.shellPath("assets/material-symbols-rounded/MaterialSymbolsRounded.ttf")
    }
    readonly property bool fontsReady: bodyFont.status !== FontLoader.Loading && iconFont.status !== FontLoader.Loading
    property bool started: false
    onFontsReadyChanged: start()
    Component.onCompleted: start()
    function start(): void {
        if (!fontsReady || started)
            return;
        started = true;
        Qt.callLater(run);
    }
    function run(): void {
        try {
            input = inputComponent.createObject(win.contentItem);
            checkMetricsAndLayout();

            const body = item("quotaBody");
            const more = item("quotaMore");
            const refresh = item("quotaRefresh");
            const headings = CUtils.findChildren(content, "quotaProviderHeading");

            // Every heading opens and closes its accounts, by each key and by pointer.
            for (const key of [Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space]) {
                headings[0].forceActiveFocus(Qt.TabFocusReason);
                input.keyClick(key);
                check(content.openProvider === "codex" && headings[0].activeFocus, "a key opens Codex and keeps focus");
                input.keyClick(key);
                check(content.openProvider === "", "the same key closes it");
            }
            check(accountsRequests === 0, "activating a heading does not trigger the Accounts shortcut");
            body.contentY = 0;
            input.mouseClick(headings[0], 40, 16);
            check(content.openProvider === "codex", "a click opens Codex");
            input.wait(20);

            // Tab order, and focus scrolls a control into view.
            check(body.contentHeight > body.height, "an opened provider scrolls");
            item("quotaTotalSpend").forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Tab);
            check(body.activeFocus, "Tab reaches the scrolling content");
            input.keyClick(Qt.Key_Tab);
            check(headings[0].activeFocus, "Tab reaches the first provider");
            input.keyClick(Qt.Key_Tab);
            check(CUtils.findChildren(section("codex"), "quotaSpendTile")[0].activeFocus, "Tab goes through the opened provider");
            body.contentY = 0;
            headings[headings.length - 1].forceActiveFocus(Qt.TabFocusReason);
            check(body.contentY > 0, "focusing a lower provider scrolls it into view");

            Quota.refreshes = 0;
            refresh.forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Return);
            check(Quota.refreshes === 1, "Return on the refresh button refreshes once");

            // Body keyboard scrolling (Down, Up, PageDown, End, Home).
            body.forceActiveFocus(Qt.TabFocusReason);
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

            const labels = CUtils.findChildren(content, "quotaMenuItem").map(i => i.modelData.label);
            check(labels.join("|") === "Refresh now|Keepalive|Accounts|Settings", "menu items: " + labels.join("|"));
            check(CUtils.findChildren(content, "quotaMenuSeparator").length === 1, "one separator");
            check(CUtils.findChildren(content, "quotaMenuItem").every(i => i.height === 44), "menu items are 44 dp");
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

            // Global popover shortcuts: Return opens Accounts, Ctrl+, opens Settings, Ctrl+R refreshes.
            body.forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Return);
            check(accountsRequests === 2, "Return opens Accounts");
            input.keyClick(Qt.Key_Comma, Qt.ControlModifier);
            check(settingsRequests === 2, "Ctrl+, opens Settings");
            Quota.refreshes = 0;
            input.keyClick(Qt.Key_R, Qt.ControlModifier);
            check(Quota.refreshes === 1, "Ctrl+R refreshes");

            // QuotaBar lifetime and animation: initial paint sets exact width without
            // animating, later updates animate once ready, and rapid provider changes or
            // delegate removals before Qt.callLater runs emit no delayed exceptions.
            const liveBar = quotaBarComponent.createObject(win.contentItem, { width: 100, fraction: 0.6 });
            const liveFill = CUtils.findChildren(liveBar, "quotaBarFill")[0];
            check(!liveBar.ready && liveBar.filled === 60 && near(liveFill.width, 60),
                  "QuotaBar paints exact initial width immediately before ready: ready=" + liveBar.ready + " width=" + liveFill.width);
            const doomedBar = quotaBarComponent.createObject(win.contentItem, { width: 100, fraction: 0.8 });
            doomedBar.destroy();
            input.wait(20);
            check(liveBar.ready, "live QuotaBar becomes ready after initial tick");
            liveBar.fraction = 0.2;
            check(liveBar.filled === 20 && liveFill.width > liveBar.filled,
                  "QuotaBar animates subsequent width updates after ready: width=" + liveFill.width + " target=" + liveBar.filled);
            input.tryVerify(() => near(liveFill.width, 20), 2000);
            check(near(liveFill.width, 20), "QuotaBar animated update settles at new target width: " + liveFill.width);
            liveBar.destroy();

            const savedForStress = Quota.providers;
            try {
                for (let i = 0; i < 4; i++) {
                    Quota.providers = [
                        Quota.account("codex", "Codex", "transient-" + i, "Pro", [
                            { title: "5-hour", percent: 0.4, hours: 2 },
                            { title: "Weekly", percent: 0.7, hours: 80 }
                        ])
                    ];
                    Quota.providers = [];
                }
                Quota.providers = savedForStress;
                input.wait(20);
                check(CUtils.findChildren(content, "quotaSection").length === 5
                      && CUtils.findChildren(content, "quotaLimit").length === 10,
                      "rapid provider replacement and removal restores the list");
            } finally {
                Quota.providers = savedForStress;
                input.wait(20);
            }

            console.log("CAELESTIA_QUOTA_PROVIDER_KEYBOARD_PASS " + assertions);
            Qt.quit();
        } catch (error) {
            console.error("CAELESTIA_QUOTA_PROVIDER_KEYBOARD_FAIL " + error);
            Qt.exit(1);
        }
    }
}
