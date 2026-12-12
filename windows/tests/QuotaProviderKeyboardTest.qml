import QtQuick
import QtTest
import Quickshell
import Caelestia
import Caelestia.Config
import qs.services
import qs.modules.quota as QuotaPanel

// Drive the entire real quota Content, not a cropped delegate: the Priority |
// Accounts tabs, fixed column header, always-visible grouped accounts list,
// spend toggle, narrow reflow, Priority board, scrolling body, Refresh and
// "More" menu, by keyboard and by pointer (without local icon assets, testing
// the normal CI initials fallback with zero missing-file diagnostics).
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
        return CUtils.findChildren(content, "quotaSection").find(s => s.modelData.provider === provider);
    }
    function near(a, b): bool {
        return Math.abs(a - b) < 0.5;
    }

    function checkMetricsAndLayout(): void {
        const segments = item("quotaSegments");
        check(segments.height === 48, "the tab bar is 48 dp: " + segments.height);
        check(item("quotaTabIndicator").height === 3, "the tab indicator is 3 dp");
        const tabLabels = CUtils.findChildren(segments, "quotaSegmentLabel").map(t => t.text);
        check(tabLabels.join("|") === "Priority|Accounts", "tabs read Priority | Accounts: " + tabLabels.join("|"));

        // Fixed compact 34 dp column header aligned with content in wide Accounts view.
        const colHeader = item("quotaColumnHeader");
        check(!!colHeader && colHeader.visible && colHeader.height === 34, "fixed 34 dp column header shows in wide Accounts view: " + (colHeader ? colHeader.height : "missing"));
        check(item("quotaHeaderAccount").text === "Account", "Account column header");
        check(item("quotaHeaderRemaining").text === "Remaining", "Remaining column header");
        check(item("quotaHeaderResets").text === "Resets", "Resets column header");

        // Every provider has one quiet tonal group (16 dp radius, 7 dp gap),
        // with NO accordion, NO logo discs, NO rings, and EVERY account visible immediately.
        const accountsList = item("quotaAccountsList");
        check(!!accountsList && accountsList.spacing === 7, "provider groups use 7 dp gaps: " + accountsList.spacing);
        const sections = CUtils.findChildren(content, "quotaSection");
        check(sections.length === 5, "all five synthetic providers render: " + sections.length);
        check(sections.every(s => near(s.radius, 16) && s.border.width === 0), "quiet 16 dp tonal provider groups without bulky borders");
        check(CUtils.findChildren(content, "quotaProviderMark").length === 0, "no logo discs around provider marks");
        check(CUtils.findChildren(content, "quotaGauge").length === 0, "no ring gauges");
        check(CUtils.findChildren(content, "quotaProviderChevron").length === 0, "no provider accordion chevrons");

        const headers = CUtils.findChildren(content, "quotaProviderRow");
        check(headers.length === 5 && headers.every(h => h.height >= 30 && h.height <= 38), "compact ~32 dp provider headers");
        const logos = CUtils.findChildren(content, "quotaProviderLogo");
        check(logos.length === 5 && logos.every(l => l.width >= 20 && l.width <= 22 && !l.tinted), "untinted 20-22 dp brand marks directly on group");
        // Without local assets in normal CI, logos fall back cleanly to initials.
        check(logos.every(l => !l.hasMark), "CI without local assets falls back to initials");
        check(CUtils.findChildren(content, "quotaLogoFallback").every(f => f.visible && f.text.length > 0), "initials fallback is visible without local assets");
        const providerNames = CUtils.findChildren(content, "quotaProviderName");
        check(providerNames.every(n => n.font.pixelSize === 15 && n.font.weight === Font.DemiBold), "15 dp semibold provider names");

        // Best-per-window provider summary preserved in accessible heading and hover/focus tooltip.
        const codexHeading = CUtils.findChildren(section("codex"), "quotaProviderHeading")[0];
        check(!!codexHeading && codexHeading.Accessible.name.indexOf("60 percent left") >= 0
              && codexHeading.Accessible.name.indexOf("80 percent left") >= 0,
              "provider heading exposes best-per-window summary accessibly: " + codexHeading.Accessible.name);
        check(CUtils.findChildren(section("codex"), "quotaProviderRow")[0].summaryTooltip.indexOf("60%") >= 0,
              "provider heading tooltip exposes best-per-window summary");

        // Every account is visible immediately with ZERO interaction.
        const allAccounts = CUtils.findChildren(content, "quotaAccount");
        check(allAccounts.length === 8, "every account is visible by default without clicking: " + allAccounts.length);
        check(allAccounts.every(a => a.visible && a.height > 0), "all 8 account rows are visible");

        // Typical two-window account row metrics (~50 dp, 14 dp medium name, 12 dp muted plan, ~178 dp meters, 5 dp bars).
        const codexAccounts = CUtils.findChildren(section("codex"), "quotaAccount");
        check(codexAccounts.length === 3, "Codex shows Personal, Work, Side project");
        check(codexAccounts[0].height >= 48 && codexAccounts[0].height <= 56,
              "typical two-window account row is ~50 dp: " + codexAccounts[0].height);
        const personalName = CUtils.findChildren(codexAccounts[0], "quotaAccountName")[0];
        check(personalName.text === "Personal" && personalName.font.pixelSize === 14 && personalName.font.weight === Font.Medium,
              "account label is 14 dp medium");
        const personalPlan = CUtils.findChildren(codexAccounts[0], "quotaAccountPlan")[0];
        check(personalPlan.visible && personalPlan.text === "Pro" && personalPlan.font.pixelSize === 12,
              "plan label is 12 dp muted below");
        const personalMetersWrap = CUtils.findChildren(codexAccounts[0], "quotaAccountMeters")[0];
        check(near(personalMetersWrap.width, 178), "right meters column is ~178 dp: " + personalMetersWrap.width);
        const personalMeters = CUtils.findChildren(codexAccounts[0], "quotaMeter");
        check(personalMeters.length === 2 && personalMeters.every(m => m.height === 21), "two ~21 dp standard window lines");
        const bar0 = CUtils.findChildren(personalMeters[0], "quotaBar")[0];
        check(bar0.height === 5, "meter bar is 5 dp slim: " + bar0.height);
        check(Qt.colorEqual(bar0.colour, Colours.palette.m3primary), "normal bar uses primary tint");
        const pct0 = CUtils.findChildren(personalMeters[0], "quotaMeterLeft")[0];
        check(pct0.text === "60%" && pct0.font.pixelSize === 13 && Qt.colorEqual(pct0.color, Colours.palette.m3onSurface),
              "healthy remaining % is 13 dp neutral text: " + pct0.text);
        const reset0 = CUtils.findChildren(personalMeters[0], "quotaMeterReset")[0];
        check(reset0.font.pixelSize === 12 && reset0.text !== "", "compact 12 dp reset countdown: " + reset0.text);

        // Column header aligns with account name, remaining %, and resets right edges.
        const nameLeft = personalName.mapToItem(content, 0, 0).x;
        const headerAccLeft = item("quotaHeaderAccount").mapToItem(content, 0, 0).x;
        check(Math.abs(nameLeft - headerAccLeft) <= 1, "Account header aligns with account label: " + nameLeft + " vs " + headerAccLeft);
        const pctRight = pct0.mapToItem(content, pct0.width, 0).x;
        const headerRemRight = item("quotaHeaderRemaining").mapToItem(content, item("quotaHeaderRemaining").width, 0).x;
        check(Math.abs(pctRight - headerRemRight) <= 1, "Remaining header aligns with % column: " + pctRight + " vs " + headerRemRight);
        const resetRight = reset0.mapToItem(content, reset0.width, 0).x;
        const headerResRight = item("quotaHeaderResets").mapToItem(content, item("quotaHeaderResets").width, 0).x;
        check(Math.abs(resetRight - headerResRight) <= 1, "Resets header aligns with reset column: " + resetRight + " vs " + headerResRight);

        // Severity colours: 30% left warning = tertiary, 0% left used up = error.
        const workPct = CUtils.findChildren(codexAccounts[1], "quotaMeterLeft")[0];
        check(workPct.text === "30%" && Qt.colorEqual(workPct.color, Colours.palette.m3tertiary), "30% left turns tertiary");
        const sidePct = CUtils.findChildren(codexAccounts[2], "quotaMeterLeft")[0];
        check(sidePct.text === "0%" && Qt.colorEqual(sidePct.color, Colours.palette.m3error), "0% used up shows 0% in error colour");

        // Model-specific scoped limits stay distinguishable and reflow while keeping % and Resets aligned.
        const claudeMeters = CUtils.findChildren(CUtils.findChildren(section("claude"), "quotaAccount")[0], "quotaMeter");
        check(claudeMeters.length === 3 && claudeMeters[2].needsReflow, "Opus · Weekly reflows cleanly");
        check(CUtils.findChildren(claudeMeters[2], "quotaMeterScopedLabel")[0].text === "Opus · Week",
              "scoped window stays distinguishable from Weekly: " + CUtils.findChildren(claudeMeters[2], "quotaMeterScopedLabel")[0].text);
        const scopedPct = CUtils.findChildren(claudeMeters[2], "quotaMeterLeft")[0];
        check(Math.abs(scopedPct.mapToItem(content, scopedPct.width, 0).x - pctRight) <= 1,
              "reflowed scoped window keeps % column aligned");

        // Missing is NOT zero (Antigravity Claude · Weekly has percent: null).
        const antiMeters = CUtils.findChildren(section("antigravity"), "quotaMeter");
        check(antiMeters.length === 2, "Antigravity shows both scoped windows");
        const missingPct = CUtils.findChildren(antiMeters[1], "quotaMeterLeft")[0];
        const missingBar = CUtils.findChildren(antiMeters[1], "quotaBar")[0];
        check(missingPct.text === "—" && missingBar.fraction === null && missingBar.filled === 0,
              "missing quota renders em-dash and empty track, not zero");
        check(antiMeters[1].Accessible.name.indexOf("not reported") >= 0, "missing quota speaks not reported");

        // Kimi account notice renders inline inside the account row.
        const kimiNotice = CUtils.findChildren(section("kimi"), "quotaAccountNotice")[0];
        check(!!kimiNotice && kimiNotice.visible && kimiNotice.Accessible.name.indexOf("Reconnect Kimi") >= 0,
              "account notice stays visible inline");

        // Spend › toggle appears ONLY on providers with spend (Codex, Claude), NOT on Antigravity/OpenCode Go/Kimi.
        const codexSpendBtn = CUtils.findChildren(section("codex"), "quotaSpendToggle")[0];
        const claudeSpendBtn = CUtils.findChildren(section("claude"), "quotaSpendToggle")[0];
        const antiSpendBtn = CUtils.findChildren(section("antigravity"), "quotaSpendToggle")[0];
        const ocSpendBtn = CUtils.findChildren(section("opencode-go"), "quotaSpendToggle")[0];
        const kimiSpendBtn = CUtils.findChildren(section("kimi"), "quotaSpendToggle")[0];
        check(codexSpendBtn.visible && claudeSpendBtn.visible, "Spend toggle shows on providers with spend");
        check(!antiSpendBtn.visible && !ocSpendBtn.visible && !kimiSpendBtn.visible,
              "Spend toggle hidden when provider has no spend");
        check(CUtils.findChildren(content, "quotaSpend").length === 0, "spend details start collapsed");

        // Toggling Spend by keyboard and pointer toggles ONLY spend, NEVER hides accounts.
        codexSpendBtn.forceActiveFocus(Qt.TabFocusReason);
        input.keyClick(Qt.Key_Space);
        check(CUtils.findChildren(section("codex"), "quotaSpend").length === 1, "Space opens Codex spend details");
        check(CUtils.findChildren(section("codex"), "quotaAccount").every(a => a.visible), "opening Spend never hides accounts");
        check(accountsRequests === 0, "Spend activation does not trigger Accounts shortcut");
        input.keyClick(Qt.Key_Return);
        input.wait(0);
        check(CUtils.findChildren(section("codex"), "quotaSpend").length === 0, "Return closes Codex spend details");
        check(CUtils.findChildren(section("codex"), "quotaAccount").length === 3
              && CUtils.findChildren(section("codex"), "quotaAccount").every(a => a.visible),
              "closing Spend never hides accounts");

        // Narrow 280 dp panel (content width 256 dp): fixed column header stays visible and aligned,
        // meters move below identity, plan sits beside label when room, and header stays fixed while scrolling.
        content.width = 256;
        input.wait(20);
        check(colHeader.visible && colHeader.height === 34, "column header stays visible at 280 dp: " + colHeader.height);
        const narrowIdentity = CUtils.findChildren(codexAccounts[0], "quotaAccountName")[0];
        const narrowPlan = CUtils.findChildren(codexAccounts[0], "quotaAccountPlan")[0];
        const narrowMeters = CUtils.findChildren(codexAccounts[0], "quotaAccountMeters")[0];
        const narrowPct0 = CUtils.findChildren(CUtils.findChildren(codexAccounts[0], "quotaMeter")[0], "quotaMeterLeft")[0];
        const narrowReset0 = CUtils.findChildren(CUtils.findChildren(codexAccounts[0], "quotaMeter")[0], "quotaMeterReset")[0];
        const hdrAcc = item("quotaHeaderAccount");
        const hdrRem = item("quotaHeaderRemaining");
        const hdrRes = item("quotaHeaderResets");
        check(hdrAcc.x + hdrAcc.implicitWidth < hdrRem.x + hdrRem.width - hdrRem.implicitWidth,
              "Account and Remaining headers do not overlap at 280 dp");
        check(Math.abs(narrowIdentity.mapToItem(content, 0, 0).x - hdrAcc.mapToItem(content, 0, 0).x) <= 1,
              "Account header aligns with account label at 280 dp");
        check(Math.abs(narrowPct0.mapToItem(content, narrowPct0.width, 0).x - hdrRem.mapToItem(content, hdrRem.width, 0).x) <= 1,
              "Remaining header aligns with % column at 280 dp");
        check(Math.abs(narrowReset0.mapToItem(content, narrowReset0.width, 0).x - hdrRes.mapToItem(content, hdrRes.width, 0).x) <= 1,
              "Resets header aligns with reset column at 280 dp");
        check(narrowMeters.mapToItem(codexAccounts[0], 0, 0).y > narrowIdentity.mapToItem(codexAccounts[0], 0, 0).y,
              "meters move below account identity at 280 dp");
        check(Math.abs(narrowPlan.mapToItem(codexAccounts[0], 0, 0).y - narrowIdentity.mapToItem(codexAccounts[0], 0, 0).y) <= 6,
              "plan sits beside label when room at 280 dp");
        check(narrowMeters.width <= content.width - 24, "meters stay inside group bounds at 280 dp");

        // Column header stays fixed while scrolling at 280 dp.
        const bodyNarrow = item("quotaBody");
        const narrowHeaderYBefore = colHeader.mapToItem(content, 0, 0).y;
        const narrowFirstRowYBefore = codexAccounts[0].mapToItem(content, 0, 0).y;
        bodyNarrow.contentY = 120;
        input.wait(20);
        check(Math.abs(colHeader.mapToItem(content, 0, 0).y - narrowHeaderYBefore) < 0.5,
              "column header stays fixed while scrolling at 280 dp");
        check(codexAccounts[0].mapToItem(content, 0, 0).y < narrowFirstRowYBefore - 80,
              "accounts scroll beneath fixed column header at 280 dp");
        bodyNarrow.contentY = 0;

        // Narrow Spend tiles with three values fit without clipping at 280 dp.
        content.toggleSpend("claude");
        input.wait(20);
        const narrowTiles = CUtils.findChildren(section("claude"), "quotaSpendTile");
        check(narrowTiles.length === 3, "three spend tiles render at 280 dp");
        for (const tile of narrowTiles) {
            const tLabel = CUtils.findChildren(tile, "quotaSpendLabel")[0];
            const tValue = CUtils.findChildren(tile, "quotaSpendValue")[0];
            check(tile.x >= 0 && tile.x + tile.width <= tile.parent.width + 0.5,
                  "narrow spend tile stays within row bounds: " + tile.label);
            check(!tLabel.truncated && !tValue.truncated,
                  "narrow spend tile text fits without truncation: " + tile.label + " = " + tile.value
                  + " (tileW=" + tile.width + " lblW=" + tLabel.width + "/" + tLabel.implicitWidth + " trunc=" + tLabel.truncated
                  + " valW=" + tValue.width + "/" + tValue.implicitWidth + " trunc=" + tValue.truncated + ")");
        }
        content.toggleSpend("claude");
        input.wait(20);

        content.width = 360;
        input.wait(20);
        check(colHeader.visible && colHeader.height === 34, "column header remains visible at 384 dp");
        const wideHeaderYBefore = colHeader.mapToItem(content, 0, 0).y;
        const wideFirstRowYBefore = codexAccounts[0].mapToItem(content, 0, 0).y;
        bodyNarrow.contentY = 120;
        input.wait(20);
        check(Math.abs(colHeader.mapToItem(content, 0, 0).y - wideHeaderYBefore) < 0.5,
              "column header stays fixed while scrolling at 384 dp");
        check(codexAccounts[0].mapToItem(content, 0, 0).y < wideFirstRowYBefore - 80,
              "accounts scroll beneath fixed column header at 384 dp");
        bodyNarrow.contentY = 0;

        // Column header hides on empty Accounts at both 384 dp and 280 dp.
        const savedProviders = Quota.providers;
        try {
            Quota.providers = [];
            input.wait(10);
            check(!colHeader.visible && colHeader.height === 0, "column header hidden on empty Accounts at 384 dp");
            content.width = 256;
            input.wait(10);
            check(!colHeader.visible && colHeader.height === 0, "column header hidden on empty Accounts at 280 dp");

            // Edge cases: 100% remaining, long scoped names, same-caption windows (5-hour + Five Hour),
            // missing usage, and distinguishable Priority identities.
            content.width = 360;
            Quota.providers = [
                Quota.account("codex", "Codex", "alpha-workspace", "Pro", [
                    { title: "5-hour", percent: 0.0, hours: 3 },
                    { title: "Weekly", percent: 0.8, hours: 100 },
                    { title: "Five Hour", percent: 0.85, hours: 4 }
                ]),
                Quota.account("codex", "Codex", "beta-workspace", "Team", [
                    { title: "Five Hour", percent: 0.75, hours: 2 },
                    { title: "Gemini 2.5 Pro Experimental · Weekly", percent: null, hours: null }
                ])
            ];
            input.wait(20);
            const edgeAccounts = CUtils.findChildren(content, "quotaAccount");
            const alphaMeters = CUtils.findChildren(edgeAccounts[0], "quotaMeter");
            check(alphaMeters.length === 3, "same-caption edge account renders all three windows");
            const fullPct = CUtils.findChildren(alphaMeters[0], "quotaMeterLeft")[0];
            check(fullPct.text === "100%" && fullPct.implicitWidth <= fullPct.width + 0.5,
                  "100% remaining fits without clipping (" + fullPct.implicitWidth + " <= " + fullPct.width + ")");
            check(Math.abs(fullPct.mapToItem(content, fullPct.width, 0).x - item("quotaHeaderRemaining").mapToItem(content, item("quotaHeaderRemaining").width, 0).x) <= 1,
                  "100% aligns with Remaining header at 384 dp");
            // Both "5-hour" and "Five Hour" map to "5h", so QuotaMeter disambiguates via full titles.
            check(alphaMeters[0].compactLabel === "5-hour" && alphaMeters[2].compactLabel === "Five Hour",
                  "same-caption windows disambiguate via full titles: " + alphaMeters[0].compactLabel + " / " + alphaMeters[2].compactLabel);
            check(alphaMeters[2].needsReflow, "disambiguated Five Hour reflows cleanly");
            check(alphaMeters[0].tooltipText.indexOf("5-hour") === 0 && alphaMeters[2].tooltipText.indexOf("Five Hour") === 0,
                  "same-caption tooltips show full window titles");
            // Long scoped missing window keeps full title in tooltip/Accessible.name and renders em-dash.
            const betaMeters = CUtils.findChildren(edgeAccounts[1], "quotaMeter");
            const longScoped = betaMeters[1];
            check(longScoped.needsReflow && longScoped.tooltipText.indexOf("Gemini 2.5 Pro Experimental · Weekly") === 0,
                  "long scoped window preserves full title in tooltip");
            check(CUtils.findChildren(longScoped, "quotaMeterLeft")[0].text === "—",
                  "missing usage on long scoped window renders em-dash");

            // Provider summary tooltip disambiguates colliding short captions ("5-hour" vs "Five Hour").
            Quota.providers = [
                Quota.account("codex", "Codex", "alpha-workspace", "Pro", [
                    { title: "5-hour", percent: 0.8, hours: 2 }
                ]),
                Quota.account("codex", "Codex", "beta-workspace", "Team", [
                    { title: "Five Hour", percent: 0.75, hours: 4 }
                ])
            ];
            input.wait(20);
            const tip = CUtils.findChildren(content, "quotaProviderRow")[0].summaryTooltip;
            check(tip.indexOf("5-hour:") >= 0 && tip.indexOf("Five Hour:") >= 0,
                  "provider summary tooltip disambiguates colliding short captions: " + tip);

            // Priority shows distinguishable identities and full window titles at both 384 and 280.
            Quota.usageView = "priority";
            input.wait(20);
            const edgePrio = CUtils.findChildren(item("quotaRunningOutList"), "quotaPriorityRow");
            check(edgePrio.length === 2, "Priority lists both attention accounts");
            const prioIds = edgePrio.map(r => CUtils.findChildren(r, "quotaPriorityAccount")[0].text);
            const prioTitles = edgePrio.map(r => CUtils.findChildren(r, "quotaPriorityTitle")[0].text);
            check(prioIds[0] !== prioIds[1] && prioIds.indexOf("Codex · alpha-workspace") >= 0 && prioIds.indexOf("Codex · beta-workspace") >= 0,
                  "Priority distinguishes same-provider accounts: " + prioIds.join(" | "));
            check(prioTitles.indexOf("5-hour") >= 0 && prioTitles.indexOf("Five Hour") >= 0,
                  "Priority preserves full titles for same-caption windows: " + prioTitles.join(" | "));
            content.width = 256;
            input.wait(20);
            check(!colHeader.visible && colHeader.height === 0, "column header hidden in Priority at 280 dp");
            const narrowPrioIds = edgePrio.map(r => CUtils.findChildren(r, "quotaPriorityAccount")[0].text);
            check(narrowPrioIds[0] !== narrowPrioIds[1], "Priority identities stay distinct at 280 dp");
        } finally {
            Quota.usageView = "all";
            content.width = 360;
            Quota.providers = savedProviders;
            input.wait(20);
        }

        // Footer metrics preserved.
        const more = item("quotaMore");
        check(more.width === 40 && more.height === 40, "the footer buttons are 40 dp");
        check(item("quotaRefresh").width === 40, "Refresh sits beside More");
        check(item("quotaFooter").height === 56, "the footer is 56 dp");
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
            const segments = CUtils.findChildren(content, "quotaSegment");
            check(segments.length === 2, "real content exposes two tabs");
            check(Quota.usageView === "all", "Accounts (key all) is the default");
            checkMetricsAndLayout();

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
                check(segments[1].activeFocus, "Tab reaches Accounts");
                input.keyClick(key);
                check(Quota.usageView === "all" && Quota.viewChanges === 2, "key switches back to Accounts");
                input.keyClick(Qt.Key_Tab, Qt.ShiftModifier);
                check(segments[0].activeFocus, "Shift+Tab returns to Priority");
            }

            // Priority view: no oversized hero, icon + identity first, preserves ordering and categories.
            Quota.usageView = "all";
            input.mouseClick(segments[0], segments[0].width / 2, segments[0].height / 2);
            check(Quota.usageView === "priority", "pointer switches to Priority");
            check(!item("quotaColumnHeader").visible, "column header hidden in Priority");
            check(CUtils.findChildren(content, "quotaSection").length === 0, "Priority hides Accounts provider groups");
            check(CUtils.findChildren(content, "quotaPriorityHero").length === 0, "oversized hero is gone");
            check(!item("quotaAllClear").visible, "All clear hides while limits run out");

            const runningOutList = item("quotaRunningOutList");
            const runningRows = CUtils.findChildren(runningOutList, "quotaPriorityRow");
            // Running out: Kimi 8%, Claude Opus 10%, Codex Side project 15%, Codex Work 30%, Claude three 30%.
            check(runningRows.length === 5, "Running out lists all 5 attention windows: " + runningRows.length);
            check(runningRows.map(r => Math.round(r.remaining * 100)).join(",") === "8,10,15,30,30",
                  "least left first across all running out items: " + runningRows.map(r => Math.round(r.remaining * 100)).join(","));
            check(runningRows[0].providerLabel === "Kimi" && runningRows[0].accountLabel === "research",
                  "first running out item leads with Kimi · research");
            check(CUtils.findChildren(runningRows[0], "quotaPriorityLogo")[0].width === 20, "Priority rows show 20 dp provider icons");
            check(CUtils.findChildren(runningRows[0], "quotaPriorityAccount")[0].text === "Kimi · research",
                  "Priority row leads with provider and account identity");
            check(CUtils.findChildren(runningRows[0], "quotaPriorityBar")[0].height === 5, "Priority bar is 5 dp");

            const usedUpRows = CUtils.findChildren(content, "quotaUsedUpRow");
            check(usedUpRows.length === 1 && usedUpRows[0].accountLabel === "Side project",
                  "Used up lists Codex Side project 0% window");
            const noticeRows = CUtils.findChildren(content, "quotaNoticeRow");
            check(noticeRows.length === 1 && CUtils.findChildren(noticeRows[0], "quotaNoticeLogo").length === 1,
                  "Needs attention lists Kimi with its provider icon");

            Quota.usageView = "all";

            // Tab order & scroll into view for focused controls in Accounts view.
            const body = item("quotaBody");
            const more = item("quotaMore");
            const refresh = item("quotaRefresh");
            check(body.contentHeight > body.height, "Accounts list scrolls vertically by default");

            segments[1].forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Tab);
            check(body.activeFocus, "Tab reaches the scrolling content");
            const headings = CUtils.findChildren(content, "quotaProviderHeading");
            input.keyClick(Qt.Key_Tab);
            check(headings[0].activeFocus, "Tab reaches first provider heading");
            const firstSpendBtn = CUtils.findChildren(section("codex"), "quotaSpendToggle")[0];
            input.keyClick(Qt.Key_Tab);
            check(firstSpendBtn.activeFocus, "Tab reaches Codex Spend toggle");
            // Focusing the last provider heading scrolls it into view.
            body.contentY = 0;
            headings[headings.length - 1].forceActiveFocus(Qt.TabFocusReason);
            check(body.contentY > 0, "focusing a lower provider heading scrolls it into view");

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
            // animating, later updates animate once ready, and rapid tab switches or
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
                for (let i = 0; i < 6; i++) {
                    Quota.usageView = "priority";
                    Quota.usageView = "all";
                }
                input.wait(20);
                check(Quota.usageView === "all" && CUtils.findChildren(content, "quotaAccount").length === 8,
                      "rapid tab switching keeps Accounts delegates intact");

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
                check(CUtils.findChildren(content, "quotaAccount").length === 8,
                      "rapid provider replacement and removal restores Accounts cleanly");
            } finally {
                Quota.usageView = "all";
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
