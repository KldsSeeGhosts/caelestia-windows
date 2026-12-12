import QtQuick
import QtTest
import Quickshell
import Caelestia
import Caelestia.Config
import qs.components
import qs.services
import qs.modules.quota as QuotaPanel

// The real quota Content and Wrapper with synthetic providers (Codex Personal/
// Work/Side project, Claude, Antigravity, OpenCode Go, Kimi): verifies always-
// visible accounts, actual provider SVG icon resolution in dark and light (or
// clean initials fallback without local assets), toggled spend breakdowns,
// limit resets timeline, More menu, narrow 280 dp layout, Priority board, and
// drawer lifecycle, capturing offscreen screenshots when CAELESTIA_STATE_DIR is set.
ShellRoot {
    id: root
    property int assertions: 0
    property var input: null
    property Component inputComponent: Component { TestCase { when: false } }
    readonly property bool hasIconsEnv: !!(Quickshell.env("CAELESTIA_PROVIDER_ICONS") ?? "")

    readonly property var lightScheme: ({
        name: "fixture-light",
        flavour: "default",
        mode: "light",
        colours: {
            background: "fff8f8",
            onBackground: "22191c",
            surface: "fff8f8",
            surfaceDim: "e6d6da",
            surfaceBright: "fff8f8",
            surfaceContainerLowest: "ffffff",
            surfaceContainerLow: "fdf0f3",
            surfaceContainer: "f7eaed",
            surfaceContainerHigh: "f1e4e7",
            surfaceContainerHighest: "ecdfe2",
            onSurface: "22191c",
            surfaceVariant: "f2dde2",
            onSurfaceVariant: "514347",
            inverseSurface: "372e30",
            inverseOnSurface: "fdedf0",
            outline: "837377",
            outlineVariant: "d5c2c6",
            primary: "8b4a62",
            onPrimary: "ffffff",
            primaryContainer: "ffd9e3",
            onPrimaryContainer: "39071f",
            secondary: "74565f",
            onSecondary: "ffffff",
            secondaryContainer: "ffd9e3",
            onSecondaryContainer: "2b151d",
            tertiary: "7c5635",
            onTertiary: "ffffff",
            tertiaryContainer: "ffdcc3",
            onTertiaryContainer: "2f1500",
            error: "ba1a1a",
            onError: "ffffff",
            errorContainer: "ffdad6",
            onErrorContainer: "410002",
            success: "3b6939",
            onSuccess: "ffffff",
            successContainer: "bcf0b4",
            onSuccessContainer: "002204"
        }
    })

    readonly property var darkScheme: ({
        name: "fixture-dark",
        flavour: "default",
        mode: "dark",
        colours: {
            background: "191114",
            onBackground: "efdfe2",
            surface: "191114",
            surfaceDim: "191114",
            surfaceBright: "403739",
            surfaceContainerLowest: "130c0e",
            surfaceContainerLow: "22191c",
            surfaceContainer: "261d20",
            surfaceContainerHigh: "31282a",
            surfaceContainerHighest: "3c3235",
            onSurface: "efdfe2",
            surfaceVariant: "514347",
            onSurfaceVariant: "d5c2c6",
            inverseSurface: "efdfe2",
            inverseOnSurface: "372e30",
            outline: "9e8c91",
            outlineVariant: "514347",
            primary: "ffb0ca",
            onPrimary: "541d34",
            primaryContainer: "6f334a",
            onPrimaryContainer: "ffd9e3",
            secondary: "e2bdc7",
            onSecondary: "422932",
            secondaryContainer: "5a3f48",
            onSecondaryContainer: "ffd9e3",
            tertiary: "f0bc95",
            onTertiary: "48290c",
            tertiaryContainer: "b58763",
            onTertiaryContainer: "000000",
            error: "ffb4ab",
            onError: "690005",
            errorContainer: "93000a",
            onErrorContainer: "ffdad6",
            success: "b5ccba",
            onSuccess: "213528",
            successContainer: "374b3e",
            onSuccessContainer: "d1e9d6"
        }
    })

    Component {
        id: drawerComponent
        QuotaPanel.Wrapper {
            anchors.top: parent.top
            screenState: ScreenState { modelData: Quickshell.screens[0] }
            property real firstHeight: 0
            property real minSlideHeight: 0
            property real maxSlideHeight: 0
            onVisibleChanged: {
                if (visible) {
                    firstHeight = height;
                    minSlideHeight = height;
                    maxSlideHeight = height;
                }
            }
            onHeightChanged: {
                if (visible) {
                    if (firstHeight === 0) {
                        firstHeight = height;
                        minSlideHeight = height;
                        maxSlideHeight = height;
                    } else {
                        if (height < minSlideHeight) minSlideHeight = height;
                        if (height > maxSlideHeight) maxSlideHeight = height;
                    }
                }
            }
        }
    }
    property int panelWidth: 384
    property int panelHeight: 520

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 384
        implicitHeight: 520
        color: Colours.palette.m3surface
        contentItem.Config.screen: Quickshell.screens[0]?.name ?? ""
        Item {
            id: panelFrame
            width: root.panelWidth
            height: root.panelHeight
            Rectangle {
                anchors.fill: parent
                color: Colours.palette.m3surface
            }
            QuotaPanel.Content {
                id: content
                x: 12
                y: 12
                width: panelFrame.width - 24
                height: panelFrame.height - 24
            }
        }
    }
    function check(value, message): void {
        assertions++;
        if (!value) throw new Error(message);
    }
    function item(name): var {
        return CUtils.findChildren(content, name)[0];
    }
    function inDetail(name): var {
        const detail = item("quotaPopover").detailItem;
        return detail ? CUtils.findChildren(detail, name)[0] : null;
    }
    function section(provider): var {
        return CUtils.findChildren(content, "quotaSection").find(s => s.modelData.provider === provider);
    }
    function centreX(target): real {
        return target.mapToItem(content, target.width / 2, 0).x;
    }
    function resizePanel(w, h): void {
        root.panelWidth = w;
        root.panelHeight = h;
    }
    function verifyIcons(expectedMap, label): void {
        const logos = CUtils.findChildren(content, "quotaProviderLogo");
        if (hasIconsEnv) {
            input.tryVerify(() => logos.length === Object.keys(expectedMap).length && logos.every(l => l.hasMark), 3000);
            for (const provider of Object.keys(expectedMap)) {
                const sec = section(provider);
                const logo = CUtils.findChildren(sec, "quotaProviderLogo")[0];
                const img = CUtils.findChildren(logo, "quotaLogoImage")[0];
                const fb = CUtils.findChildren(logo, "quotaLogoFallback")[0];
                check(logo.hasMark && logo.imageStatus === Image.Ready, label + " " + provider + " SVG ready");
                check(logo.selectedFile === expectedMap[provider],
                      label + " " + provider + " selected " + logo.selectedFile + " expected " + expectedMap[provider]);
                check(img.visible && !fb.visible && !logo.tinted, label + " " + provider + " renders untinted SVG");
            }
        } else {
            check(logos.every(l => !l.hasMark), label + " CI fallback has no local SVGs");
            check(CUtils.findChildren(content, "quotaLogoFallback").every(f => f.visible), label + " CI initials visible");
        }
    }
    function verifyPriorityIcons(expectedMap, label): void {
        const rows = CUtils.findChildren(content, "quotaPriorityRow").concat(CUtils.findChildren(content, "quotaUsedUpRow"));
        const noticeLogos = CUtils.findChildren(content, "quotaNoticeLogo");
        const logos = rows.map(r => CUtils.findChildren(r, "quotaPriorityLogo")[0]).concat(noticeLogos);
        if (hasIconsEnv) {
            input.tryVerify(() => logos.length > 0 && logos.every(l => l.hasMark), 3000);
            for (const row of rows) {
                const logo = CUtils.findChildren(row, "quotaPriorityLogo")[0];
                const expected = expectedMap[row.entry.account.provider];
                check(logo.hasMark && logo.selectedFile === expected,
                      label + " priority " + row.entry.account.provider + " selected " + logo.selectedFile + " expected " + expected);
            }
            for (const nl of noticeLogos) {
                check(nl.hasMark && nl.selectedFile === expectedMap["kimi"],
                      label + " notice icon selected " + nl.selectedFile);
            }
        } else {
            check(logos.every(l => !l.hasMark), label + " priority CI initials fallback");
        }
    }

    readonly property string captureDir: (Quickshell.env("CAELESTIA_STATE_DIR") ?? "").replace(/\\/g, "/")
    function capture(name, then): void {
        if (!captureDir) {
            then();
            return;
        }
        CUtils.saveItem(panelFrame, Qt.resolvedUrl("file:///" + captureDir + "/quota-" + name + ".png"), () => {
            console.log("CAELESTIA_QUOTA_POPOVER_CAPTURE " + name);
            then();
        }, () => fail("capture " + name));
    }
    function fail(error): void {
        console.error("CAELESTIA_QUOTA_POPOVER_FAIL " + error);
        Qt.exit(1);
    }
    function step(fn): void {
        try {
            fn();
        } catch (error) {
            fail(error + (error.lineNumber ? " (line " + error.lineNumber + ")" : ""));
        }
    }
    // The shell's fonts, so the screenshots show text (offscreen has none).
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
        Qt.callLater(() => step(runDarkShots));
    }

    readonly property var expectedDarkIcons: ({
        "codex": "codex.svg",
        "claude": "claude.svg",
        "antigravity": "antigravity.svg",
        "opencode-go": "opencode-go.svg",
        "kimi": "kimi-dark.svg"
    })
    readonly property var expectedLightIcons: ({
        "codex": "codex-light.svg",
        "claude": "claude.svg",
        "antigravity": "antigravity-light.svg",
        "opencode-go": "opencode-go-light.svg",
        "kimi": "kimi-light.svg"
    })

    function runDarkShots(): void {
        input = inputComponent.createObject(win.contentItem);
        Colours.usePalette(darkScheme, false);
        resizePanel(384, 520);
        input.wait(280);

        // Every account is visible immediately without any accordion click.
        const sections = CUtils.findChildren(content, "quotaSection");
        check(sections.length === 5, "all five providers present");
        const accounts = CUtils.findChildren(content, "quotaAccount");
        check(accounts.length === 8 && accounts.every(a => a.visible), "every account visible immediately on open");
        check(CUtils.findChildren(content, "quotaSpend").length === 0, "spend details start collapsed");
        verifyIcons(expectedDarkIcons, "dark-384");

        // The footer band keeps the drawer's transparency.
        const footerBacking = item("quotaFooterBacking");
        check(!!footerBacking && Qt.colorEqual(footerBacking.color, Colours.tPalette.m3surface),
              "the footer backing keeps the drawer's transparency");

        capture("accounts-384-dark", () => step(() => {
            // Open Claude spend and scroll to show Claude spend tiles alongside Antigravity,
            // then scroll to the bottom for Antigravity, OpenCode Go, and Kimi error.
            content.toggleSpend("claude");
            input.wait(80);
            check(CUtils.findChildren(section("claude"), "quotaSpend").length === 1, "Claude spend opens");
            check(CUtils.findChildren(content, "quotaAccount").length === 8
                  && CUtils.findChildren(content, "quotaAccount").every(a => a.visible),
                  "toggling spend never hides accounts");
            const body = item("quotaBody");
            const claudeSpend = CUtils.findChildren(section("claude"), "quotaSpend")[0];
            body.contentY = Math.max(0, Math.min(body.contentHeight - body.height,
                claudeSpend.mapToItem(body.contentItem, 0, 0).y - 160));
            input.wait(60);
            capture("accounts-384-dark-spend", () => step(() => {
                body.contentY = Math.max(0, body.contentHeight - body.height);
                input.wait(60);
                capture("accounts-384-dark-scrolled", () => step(() => {
                    content.toggleSpend("claude");
                    body.contentY = 0;

                    // Priority at 384 dark.
                    Quota.usageView = "priority";
                    input.wait(280);
                    verifyPriorityIcons(expectedDarkIcons, "dark-384");
                    capture("priority-384-dark", () => step(() => {
                        // Narrow 280 dark: Priority then Accounts.
                        resizePanel(280, 520);
                        input.wait(280);
                        capture("priority-280-dark", () => step(() => {
                            Quota.usageView = "all";
                            input.wait(280);
                            check(item("quotaColumnHeader").visible && item("quotaColumnHeader").height === 34,
                                  "fixed column header visible at 280 dp");
                            capture("accounts-280-dark", () => step(() => {
                                const narrowBody = item("quotaBody");
                                narrowBody.contentY = Math.max(0, narrowBody.contentHeight - narrowBody.height);
                                input.wait(60);
                                capture("accounts-280-dark-scrolled", () => step(() => {
                                    narrowBody.contentY = 0;
                                    runLightShots();
                                }));
                            }));
                        }));
                    }));
                }));
            }));
        }));
    }

    function runLightShots(): void {
        Colours.usePalette(lightScheme, false);
        resizePanel(384, 520);
        Quota.usageView = "all";
        item("quotaBody").contentY = 0;
        input.wait(320);
        verifyIcons(expectedLightIcons, "light-384");

        capture("accounts-384-light", () => step(() => {
            content.toggleSpend("claude");
            input.wait(80);
            const body = item("quotaBody");
            body.contentY = Math.max(0, body.contentHeight - body.height);
            input.wait(60);
            capture("accounts-384-light-scrolled", () => step(() => {
                content.toggleSpend("claude");
                body.contentY = 0;

                Quota.usageView = "priority";
                input.wait(280);
                verifyPriorityIcons(expectedLightIcons, "light-384");
                capture("priority-384-light", () => step(() => {
                    resizePanel(280, 520);
                    input.wait(280);
                    capture("priority-280-light", () => step(() => {
                        Quota.usageView = "all";
                        input.wait(280);
                        check(item("quotaColumnHeader").visible && item("quotaColumnHeader").height === 34,
                              "fixed column header visible at 280 dp light");
                        capture("accounts-280-light", () => step(() => {
                            const narrowBody = item("quotaBody");
                            narrowBody.contentY = Math.max(0, narrowBody.contentHeight - narrowBody.height);
                            input.wait(60);
                            capture("accounts-280-light-scrolled", () => step(() => {
                                narrowBody.contentY = 0;
                                runPopovers();
                            }));
                        }));
                    }));
                }));
            }));
        }));
    }

    function runPopovers(): void {
        Colours.usePalette(darkScheme, false);
        resizePanel(384, 520);
        Quota.usageView = "all";
        content.toggleSpend("codex");
        content.toggleSpend("claude");
        input.wait(280);

        const popover = item("quotaPopover");
        check(!!popover && !popover.open, "the popover starts closed");
        check(CUtils.findChildren(section("codex"), "quotaSpendTitle")[0].text === "Spend · all accounts",
              "several accounts share one spend block");
        const yesterday = CUtils.findChildren(section("claude"), "quotaSpendTile").find(t => t.label === "Yesterday");
        check(!!yesterday && yesterday.hasDetail && yesterday.value === "$6.20",
              "Claude's Yesterday tile has its cost and a detail");

        // Park pointer outside content so scroll does not hover another tile.
        input.mouseMove(win.contentItem, 1, 1);
        input.wait(20);
        const body = item("quotaBody");
        body.contentY = Math.max(0, yesterday.mapToItem(body.contentItem, 0, 0).y - body.height + 160);
        yesterday.detailHover(yesterday.figure, true);
        input.wait(200);
        check(!popover.open, "not before the reveal delay");
        input.wait(300);
        check(popover.open && popover.anchorItem === yesterday.figure, "hover opens the breakdown");
        check(yesterday.lit, "the tile stays lit while its detail is open");
        const breakdown = popover.detailItem;
        check(breakdown.width === 288, "the breakdown is 288 dp");
        check(inDetail("quotaBreakdownTitle").text === "Yesterday", "caption names the range");
        check(inDetail("quotaBreakdownHeadline").text === "$6.20", "headline is Claude's own cost");
        check(!inDetail("quotaTokenMix").visible && !inDetail("quotaTopModels").visible,
              "no token mix or models are invented from a cost");
        const arrow = popover.arrowItem;
        const tip = popover.x + arrow.x + arrow.width / 2;
        check(Math.abs(tip - centreX(yesterday.figure)) <= 1, "the arrow points at the figure");
        check(Qt.colorEqual(popover.arrowStroke, Colours.palette.m3outline)
              && Qt.colorEqual(popover.arrowFill, Colours.palette.m3surfaceContainerHigh),
              "the arrow carries the theme outline on a raised surface");
        yesterday.detailHover(yesterday.figure, false);
        input.wait(250);
        check(!popover.open, "leaving closes it after the hide grace");

        // Full breakdown structure from synthetic fixture data.
        yesterday.detailClicked(yesterday.figure);
        check(popover.open && popover.explicit, "a click opens it explicitly");
        popover.detailData = {
            title: "Yesterday",
            figures: ["348.7M tokens"],
            tokenParts: [
                { title: "Cache Read", number: 331.4e6 },
                { title: "Input", number: 16.1e6 },
                { title: "Output", number: 1.2e6 }
            ],
            fillsTotal: true,
            models: [
                { name: "fixture-model-a", value: "55%" },
                { name: "fixture-model-b", value: "33%" },
                { name: "fixture-model-c", value: "13%" }
            ]
        };
        check(inDetail("quotaTokenMix").visible && inDetail("quotaTopModels").visible,
              "token mix and Top Models show when the data has them");
        check(CUtils.findChildren(item("quotaPopover").detailItem, "quotaTokenPart").length === 3,
              "one bar segment per token kind");
        input.wait(260);
        capture("breakdown", () => step(() => {
            // Closing spend clears a popover anchored to a spend tile while keeping all accounts visible.
            content.toggleSpend("claude");
            input.wait(0);
            check(CUtils.findChildren(section("claude"), "quotaSpend").length === 0, "toggling Spend closes spend details");
            check(!popover.open && !popover.explicit, "closing Spend clears its open popover");
            check(CUtils.findChildren(section("claude"), "quotaAccount").length === 2
                  && CUtils.findChildren(section("claude"), "quotaAccount").every(a => a.visible),
                  "closing Spend preserves every Claude account");
            resets();
        }));
    }

    function resets(): void {
        const popover = item("quotaPopover");
        popover.dismiss();
        const rows = CUtils.findChildren(content, "quotaLimitResets");
        check(rows.filter(r => r.visible).length === 1, "Limit Resets shows only on the account with credits");
        const row = rows.find(r => r.visible);
        check(row.value === "3 available" && row.severity === "warning",
              "3 available, warning: the next expires within 7 days");
        const body = item("quotaBody");
        body.contentY = Math.max(0, row.mapToItem(body.contentItem, 0, 0).y - 40);
        row.detailClicked(row.figure);
        const detail = popover.detailItem;
        check(popover.open && detail.width === 250, "the resets detail is 250 dp");
        const entries = CUtils.findChildren(detail, "quotaResetEntry");
        check(entries.length === 3 && entries.every(e => e.height === 30), "three 30 dp entries");
        check(entries.map(e => e.modelData.number).join(",") === "1,2,3", "numbered earliest first");
        check(entries[0].modelData.severity === "warning" && entries[1].modelData.severity === "normal", "expiry colours");
        check(/^[A-Z][a-z]{2} \d+ at \d+:\d\d [AP]M$/.test(entries[1].modelData.time), "an OpenUsage date: " + entries[1].modelData.time);
        check(/^2[56]d \d+h$/.test(entries[1].modelData.countdown), "a countdown: " + entries[1].modelData.countdown);
        detail.hovered = 0;
        const uses = CUtils.findChildren(detail, "quotaResetUse");
        check(uses[0].visible && !uses[1].visible && !uses[2].visible, "Use shows on the hovered row only");
        const before = [Quota.refreshes, Quota.keepalives];
        uses[0].click();
        check(Quota.refreshes === before[0] && Quota.keepalives === before[1] && popover.open, "Use is a stub: nothing happens");
        input.wait(50);
        capture("resets", () => step(runNarrowPopovers));
    }

    function runNarrowPopovers(): void {
        const popover = item("quotaPopover");
        popover.dismiss();
        Colours.usePalette(darkScheme, false);
        resizePanel(280, 520);
        Quota.usageView = "all";
        content.toggleSpend("claude");
        input.wait(260);

        const narrowTiles = CUtils.findChildren(section("claude"), "quotaSpendTile");
        check(narrowTiles.length === 3, "280 dp Spend shows all three tiles");
        for (const t of narrowTiles) {
            const lbl = CUtils.findChildren(t, "quotaSpendLabel")[0];
            const val = CUtils.findChildren(t, "quotaSpendValue")[0];
            check(!lbl.truncated && !val.truncated, "280 dp spend tile fits without truncation: " + t.label + " " + t.value);
        }
        const yesterday = narrowTiles.find(t => t.label === "Yesterday");
        const body = item("quotaBody");
        body.contentY = Math.max(0, Math.min(body.contentHeight - body.height,
            yesterday.mapToItem(body.contentItem, 0, 0).y - body.height + 100));
        input.wait(60);
        yesterday.detailClicked(yesterday.figure);
        popover.detailData = {
            title: "Yesterday",
            figures: ["348.7M tokens"],
            tokenParts: [
                { title: "Cache Read", number: 331.4e6 },
                { title: "Input", number: 16.1e6 },
                { title: "Output", number: 1.2e6 }
            ],
            fillsTotal: true,
            models: [
                { name: "fixture-model-a", value: "55%" },
                { name: "fixture-model-b", value: "33%" },
                { name: "fixture-model-c", value: "13%" }
            ]
        };
        input.wait(120);
        const breakdown = popover.detailItem;
        check(popover.open && breakdown.width === content.width && popover.width <= content.width,
              "280 dp breakdown fits within 256 dp content (" + breakdown.width + " vs " + content.width + ")");
        check(popover.x >= 0 && popover.x + popover.width <= content.width + 0.5,
              "280 dp breakdown stays inside horizontal bounds: x=" + popover.x + " w=" + popover.width);
        check(popover.y >= 0 && popover.y + popover.height <= content.height + 0.5,
              "280 dp breakdown stays inside vertical bounds: y=" + popover.y + " h=" + popover.height);
        const legendCols = CUtils.findChildren(breakdown, "quotaTokenLegendColumn");
        check(legendCols.length === 1, "280 dp breakdown reflows legend into 1 column: " + legendCols.length);
        const legendRows = CUtils.findChildren(breakdown, "quotaTokenLegendRow");
        check(legendRows.length === 3, "280 dp legend renders all three token rows");
        for (const lr of legendRows) {
            const lrRight = lr.mapToItem(breakdown, lr.width, 0).x;
            check(lrRight <= breakdown.width + 0.5, "280 dp legend row fits inside breakdown: " + lrRight + " <= " + breakdown.width);
            const titleItem = CUtils.findChildren(lr, "quotaTokenLegendTitle")[0];
            check(!titleItem.truncated, "280 dp legend label not truncated: " + titleItem.text);
        }
        const narrowArrow = popover.arrowItem;
        check(narrowArrow.x >= 0 && narrowArrow.x + narrowArrow.width <= popover.width + 0.5,
              "280 dp breakdown arrow stays inside popover bounds");
        const narrowTip = popover.x + narrowArrow.x + narrowArrow.width / 2;
        check(Math.abs(narrowTip - centreX(yesterday.figure)) <= 1, "280 dp breakdown arrow points at Yesterday tile");
        capture("breakdown-280", () => step(() => {
            content.toggleSpend("claude");
            popover.dismiss();
            input.wait(40);

            // Narrow 280 dp Limit Resets popover.
            const resetRow = CUtils.findChildren(content, "quotaLimitResets").find(r => r.visible);
            check(!!resetRow, "Limit Resets row visible at 280 dp");
            body.contentY = Math.max(0, Math.min(body.contentHeight - body.height,
                resetRow.mapToItem(body.contentItem, 0, 0).y - 60));
            input.wait(60);
            resetRow.detailClicked(resetRow.figure);
            input.wait(80);
            const resetsDetailItem = popover.detailItem;
            check(popover.open && resetsDetailItem.width === 250 && popover.width <= content.width,
                  "280 dp resets detail fits within 256 dp content (" + resetsDetailItem.width + " vs " + content.width + ")");
            check(popover.x >= 0 && popover.x + popover.width <= content.width + 0.5,
                  "280 dp resets stays inside horizontal bounds: x=" + popover.x + " w=" + popover.width);
            check(popover.y >= 0 && popover.y + popover.height <= content.height + 0.5,
                  "280 dp resets stays inside vertical bounds: y=" + popover.y + " h=" + popover.height);
            resetsDetailItem.hovered = 0;
            input.wait(40);
            const useBtn = CUtils.findChildren(resetsDetailItem, "quotaResetUse")[0];
            check(useBtn.visible && useBtn.mapToItem(resetsDetailItem, useBtn.width, 0).x <= resetsDetailItem.width + 0.5,
                  "280 dp resets Use button fits inside detail bounds");
            const resetsArrow = popover.arrowItem;
            check(resetsArrow.x >= 0 && resetsArrow.x + resetsArrow.width <= popover.width + 0.5,
                  "280 dp resets arrow stays inside popover bounds");
            capture("resets-280", () => step(() => {
                popover.dismiss();
                resizePanel(384, 520);
                input.wait(60);
                menuStep();
            }));
        }));
    }

    function menuStep(): void {
        item("quotaPopover").dismiss();
        item("quotaBody").contentY = Math.max(0, item("quotaBody").contentHeight - item("quotaBody").height);
        item("quotaMore").click();
        check(item("quotaMenu").visible, "the menu opens");
        const label = CUtils.findChildren(item("quotaMenu"), "quotaMenuLabel")[0];
        check(!!label && Qt.colorEqual(label.color, Colours.palette.m3onSecondaryContainer),
              "the selected label takes the highlight colour in the same frame");
        input.wait(50);
        capture("menu", () => step(() => {
            item("quotaMenu").hide();
            checkDrawer();
            console.log("CAELESTIA_QUOTA_POPOVER_PASS " + assertions);
            Qt.quit();
        }));
    }

    function checkDrawerCase(label, providerSlice, expectSaturated): void {
        Quota.providers = providerSlice;
        Quota.usageView = "all";
        QuotaConfig.settingPresent = true;
        QuotaConfig.settingEnabled = true;
        Quota.refreshes = 0;
        Quota.lastUpdatedAt = Date.now() - 60000;
        const drawer = drawerComponent.createObject(win.contentItem);
        const loaded = () => CUtils.findChildren(drawer, "quotaContent")[0];
        check(!drawer.visible && !loaded(), label + ": the untouched drawer stays unloaded");

        drawer.screenState.quota = true;
        drawer.screenState.quota = false;
        check(!drawer.visible && Quota.clockHolders === 0 && Quota.refreshes === 0, label + ": a canceled opening stays closed");

        drawer.screenState.quota = true;
        check(Quota.clockHolders === 1 && Quota.refreshes === 0, label + ": opening keeps time but does not refresh yet");
        input.tryVerify(() => drawer.visible && !!loaded());
        check(drawer.firstHeight > 100, label + ": the drawer starts sliding at its content height (first=" + drawer.firstHeight + ")");
        input.tryVerify(() => drawer.offsetScale === 0);
        if (expectSaturated) {
            check(Math.abs(drawer.height - QuotaConfig.panelHeight) < 0.5,
                  label + ": full list reaches panelHeight (" + drawer.height + " vs " + QuotaConfig.panelHeight + ")");
        } else {
            check(drawer.height < QuotaConfig.panelHeight - 20,
                  label + ": unsaturated case stays below panelHeight (height=" + drawer.height + ", panelHeight=" + QuotaConfig.panelHeight + ")");
        }
        check(Math.abs(drawer.firstHeight - drawer.height) < 0.5
              && Math.abs(drawer.maxSlideHeight - drawer.minSlideHeight) < 0.5,
              label + ": the drawer does not resize during the slide (first=" + drawer.firstHeight
              + ", end=" + drawer.height + ", min=" + drawer.minSlideHeight + ", max=" + drawer.maxSlideHeight + ")");
        check(Quota.refreshes === 1, label + ": stale quota refreshes once the slide ends");
        check(CUtils.findChildren(loaded(), "quotaAccount").length === providerSlice.length,
              label + ": every account is visible on open and after refresh");

        drawer.screenState.quota = false;
        input.tryVerify(() => !drawer.visible && !loaded());
        check(Quota.clockHolders === 0, label + ": closing releases the relative-time clock");

        Quota.lastUpdatedAt = Date.now();
        drawer.firstHeight = 0;
        drawer.minSlideHeight = 0;
        drawer.maxSlideHeight = 0;
        drawer.screenState.quota = true;
        input.tryVerify(() => drawer.visible && drawer.offsetScale === 0);
        check(Math.abs(drawer.firstHeight - drawer.height) < 0.5
              && Math.abs(drawer.maxSlideHeight - drawer.minSlideHeight) < 0.5,
              label + ": the drawer does not resize during reopen slide (first=" + drawer.firstHeight
              + ", end=" + drawer.height + ", min=" + drawer.minSlideHeight + ", max=" + drawer.maxSlideHeight + ")");
        check(Quota.refreshes === 1 && !!loaded(), label + ": reopen displays fresh cached quota without refreshing");
        check(CUtils.findChildren(loaded(), "quotaAccount").length === providerSlice.length
              && CUtils.findChildren(loaded(), "quotaAccount").every(a => a.visible),
              label + ": every account stays visible on reopen without interaction");
        drawer.screenState.quota = false;
        input.tryVerify(() => !drawer.visible && !loaded());
        drawer.destroy();
    }

    function checkDrawer(): void {
        content.visible = false;
        const allProviders = Quota.providers;
        const origWidth = QuotaConfig.panelWidth;
        try {
            // Small unsaturated cached data cases (exercise real initial layout without clamping to panelHeight):
            // 1) single account with reflowed scoped windows (Antigravity) at 384 dp
            checkDrawerCase("unsaturated-scoped", [allProviders[5]], false);
            // 2) two accounts including an inline notice (Codex Personal + Kimi) at 384 dp
            checkDrawerCase("unsaturated-notice", [allProviders[0], allProviders[7]], false);
            // 3) narrow 280 dp unsaturated case (Codex Personal + Kimi notice)
            QuotaConfig.panelWidth = 280;
            checkDrawerCase("unsaturated-280", [allProviders[0], allProviders[7]], false);
            QuotaConfig.panelWidth = origWidth;
            // Full 8-account saturated case at 384 dp.
            checkDrawerCase("full-8", allProviders, true);
        } finally {
            QuotaConfig.panelWidth = origWidth;
            Quota.providers = allProviders;
        }
    }
}
