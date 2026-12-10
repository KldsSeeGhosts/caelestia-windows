import QtQuick
import QtTest
import Quickshell
import Quickshell.Wayland
import Caelestia
import Caelestia.Config
import qs.components
import qs.services
import qs.modules.quota as QuotaPanel
import qs.modules.drawers

// The real quota Content with synthetic spend and reset credits: the hover
// details on a spend tile and on "Limit resets", and the "More" menu.
// Checks the hover timing, the arrow, what each detail shows and that "Use"
// does nothing yet, and saves fixture screenshots to the profile's state
// folder for the PR. No reset endpoint exists here, and none is called.
ShellRoot {
    id: root
    property int assertions: 0
    property var input: null
    property Component inputComponent: Component { TestCase { when: false } }
    Component {
        id: drawerComponent
        QuotaPanel.Wrapper {
            anchors.top: parent.top
            focusWindow: null
            screenState: ScreenState { modelData: Quickshell.screens[0] }
            property real firstHeight: 0
            onVisibleChanged: if (visible) firstHeight = height
        }
    }
    Component {
        id: drawerWindowComponent
        ContentWindow {
            screen: Quickshell.screens[0]
            visible: true
        }
    }
    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 400
        implicitHeight: 760
        color: Colours.palette.m3surface
        contentItem.Config.screen: Quickshell.screens[0]?.name ?? ""
        QuotaPanel.Content {
            id: content
            x: 12
            y: 12
            width: 376
            height: 736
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
    // Saves the window into the fixture's disposable profile (the runner sets
    // CAELESTIA_STATE_DIR there; never the real Quickshell state folder), then
    // carries on. Without it, nothing is saved.
    readonly property string captureDir: (Quickshell.env("CAELESTIA_STATE_DIR") ?? "").replace(/\\/g, "/")
    function capture(name, then): void {
        if (!captureDir) {
            then();
            return;
        }
        CUtils.saveItem(win.contentItem, Qt.resolvedUrl("file:///" + captureDir + "/quota-" + name + ".png"), () => {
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
        Qt.callLater(() => step(run));
    }

    // All usage opens on the provider cards; the details sit behind them.
    function run(): void {
        input = inputComponent.createObject(win.contentItem);
        const sections = CUtils.findChildren(content, "quotaSection");
        check(sections.length > 0 && sections.every(s => !s.expanded), "providers start closed");
        check(CUtils.findChildren(content, "quotaDetail").length === 0, "closed providers do not create details");
        input.wait(50);
        capture("overview", () => step(details));
    }

    function details(): void {
        for (const s of CUtils.findChildren(content, "quotaSection"))
            content.toggleProvider(s.modelData.provider);
        check(CUtils.findChildren(content, "quotaDetail").length === 3
              && CUtils.findChildren(content, "quotaDetail").every(d => d.visible), "a header opens its provider's details");
        const popover = item("quotaPopover");
        check(!!popover && !popover.open, "the popover starts closed");
        // The footer band is the same translucent surface as the drawer, so with
        // appearance.transparency on it cannot read as an opaque patch.
        const footerBacking = item("quotaFooterBacking");
        check(!!footerBacking && Qt.colorEqual(footerBacking.color, Colours.tPalette.m3surface),
              "the footer backing keeps the drawer's transparency");

        // (a) A spend tile: hover reveals the breakdown after OpenUsage's 400 ms.
        // Spend shows once per provider, for all of its accounts.
        check(CUtils.findChildren(section("codex"), "quotaSpendTitle")[0].text === "Spend · all accounts", "several accounts share one spend block");
        const yesterday = CUtils.findChildren(section("claude"), "quotaSpendTile").find(t => t.label === "Yesterday");
        check(!!yesterday && yesterday.hasDetail && yesterday.value === "$6.20", "Claude's Yesterday tile has its cost and a detail");
        // Tiles and rows report hover over their whole area, so park the
        // pointer outside the content first: scrolling must not put a
        // different tile under it and take over the detail.
        input.mouseMove(win.contentItem, 1, 1);
        input.wait(20); // the expanded cards are laid out on the next frame
        const body = item("quotaBody");
        body.contentY = Math.max(0, yesterday.mapToItem(body.contentItem, 0, 0).y - body.height + 160);
        yesterday.detailHover(yesterday.figure, true);
        input.wait(200);
        check(!popover.open, "not before the reveal delay");
        input.wait(300);
        check(popover.open && popover.anchorItem === yesterday.figure, "hover opens the breakdown: open " + popover.open
              + ", anchor " + (popover.anchorItem ? popover.anchorItem.objectName : "none"));
        check(yesterday.lit, "the tile stays lit while its detail is open");
        const breakdown = popover.detailItem;
        check(breakdown.width === 288, "the breakdown is 288 dp");
        check(inDetail("quotaBreakdownTitle").text === "Yesterday", "caption names the range");
        check(inDetail("quotaBreakdownHeadline").text === "$6.20", "headline is Claude's own cost: " + inDetail("quotaBreakdownHeadline").text);
        check(!inDetail("quotaTokenMix").visible && !inDetail("quotaTopModels").visible, "no token mix or models are invented from a cost");
        const arrow = popover.arrowItem;
        const tip = popover.x + arrow.x + arrow.width / 2;
        check(Math.abs(tip - centreX(yesterday.figure)) <= 1, "the arrow points at the figure: " + tip + " vs " + centreX(yesterday.figure));
        check(Qt.colorEqual(popover.arrowStroke, Colours.palette.m3outline)
              && Qt.colorEqual(popover.arrowFill, Colours.palette.m3surfaceContainerHigh),
              "the arrow carries the theme outline on a raised surface");
        yesterday.detailHover(yesterday.figure, false);
        input.wait(250);
        check(!popover.open, "leaving closes it after the hide grace");

        // The full structure, from synthetic fixture data only.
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
        check(inDetail("quotaTokenMix").visible && inDetail("quotaTopModels").visible, "token mix and Top Models show when the data has them");
        check(CUtils.findChildren(item("quotaPopover").detailItem, "quotaTokenPart").length === 3, "one bar segment per token kind");
        input.wait(50);
        capture("breakdown", () => step(resets));
    }

    function resets(): void {
        const popover = item("quotaPopover");
        popover.dismiss();
        // (b) Limit Resets: the row shows only where the data has credits.
        const rows = CUtils.findChildren(content, "quotaLimitResets");
        check(rows.filter(r => r.visible).length === 1, "Limit Resets shows only on the account with credits");
        const row = rows.find(r => r.visible);
        check(row.value === "3 available" && row.severity === "warning", "3 available, warning: the next expires within 7 days");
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
        // Hovering the first row swaps its countdown for "Use".
        detail.hovered = 0;
        const uses = CUtils.findChildren(detail, "quotaResetUse");
        check(uses[0].visible && !uses[1].visible && !uses[2].visible, "Use shows on the hovered row only");
        const before = [Quota.refreshes, Quota.keepalives];
        uses[0].click();
        check(Quota.refreshes === before[0] && Quota.keepalives === before[1] && popover.open, "Use is a stub: nothing happens");
        input.wait(50);
        capture("resets", () => step(menu));
    }

    function menu(): void {
        item("quotaPopover").dismiss();
        item("quotaBody").contentY = Math.max(0, item("quotaBody").contentHeight - item("quotaBody").height);
        item("quotaMore").click();
        check(item("quotaMenu").visible, "the menu opens");
        // The highlight is painted at once; its label must not fade into it.
        const label = CUtils.findChildren(item("quotaMenu"), "quotaMenuLabel")[0];
        check(!!label && Qt.colorEqual(label.color, Colours.palette.m3onSecondaryContainer),
              "the selected label takes the highlight colour in the same frame");
        input.wait(50);
        capture("menu", () => step(() => {
            item("quotaMenu").hide();
            const row = CUtils.findChildren(content, "quotaLimitResets").find(r => r.visible);
            row.detailClicked(row.figure);
            check(item("quotaPopover").open, "the account's popover is open");
            const claude = section("claude");
            content.toggleProvider("claude");
            input.wait(0); // Loader deletes its old item on the event loop.
            check(CUtils.findChildren(claude, "quotaDetail").length === 0, "closing a provider unloads the detail");
            check(!item("quotaPopover").open && !item("quotaPopover").explicit, "closing the provider clears its popover");
            checkDrawer();
            checkDrawerFocus();
            console.log("CAELESTIA_QUOTA_POPOVER_PASS " + assertions);
            Qt.quit();
        }));
    }

    function checkDrawer(): void {
        content.visible = false;
        QuotaConfig.settingPresent = true;
        QuotaConfig.settingEnabled = true;
        Quota.refreshes = 0;
        Quota.lastUpdatedAt = Date.now() - 60000;
        const drawer = drawerComponent.createObject(win.contentItem);
        const loaded = () => CUtils.findChildren(drawer, "quotaContent")[0];
        check(!drawer.visible && !loaded(), "the untouched drawer stays unloaded");

        drawer.screenState.quota = true;
        drawer.screenState.quota = false;
        check(!drawer.visible && Quota.clockHolders === 0 && Quota.refreshes === 0, "a canceled opening stays closed");

        drawer.screenState.quota = true;
        check(Quota.clockHolders === 1 && Quota.refreshes === 0, "opening keeps time but does not refresh yet");
        input.tryVerify(() => drawer.visible && !!loaded());
        check(drawer.firstHeight > 100, "the drawer starts sliding at its content height");
        input.tryVerify(() => drawer.offsetScale === 0);
        check(Math.abs(drawer.firstHeight - drawer.height) < 0.5, "the drawer does not resize during the slide");
        check(Quota.refreshes === 1, "stale quota refreshes once the slide ends");

        drawer.screenState.quota = false;
        input.tryVerify(() => !drawer.visible && !loaded());
        check(Quota.clockHolders === 0, "closing releases the relative-time clock");

        Quota.lastUpdatedAt = Date.now();
        drawer.screenState.quota = true;
        input.tryVerify(() => drawer.visible && drawer.offsetScale === 0);
        check(Quota.refreshes === 1 && !!loaded(), "reopen displays fresh cached quota without refreshing");
        drawer.screenState.quota = false;
        input.tryVerify(() => !drawer.visible && !loaded());
        drawer.destroy();
    }

    function checkDrawerFocus(): void {
        const host = drawerWindowComponent.createObject(root);
        const interactions = host.interactionWrapper;
        const drawer = interactions.panels.quota;
        const companion = host.focusWindow;
        const state = host.screenState;
        input.parent = host.contentItem;
        function awaitState(predicate, label) {
            for (let i = 0; i < 80 && !predicate(); ++i)
                input.wait(25);
            check(predicate(), label);
        }
        awaitState(() => interactions.Window.window?.visible, "offscreen drawer host is shown");
        let focusRequests = 0;
        function recordFocus() {
            if (companion.WlrLayershell.keyboardFocus !== WlrKeyboardFocus.None)
                focusRequests++;
        }
        companion.WlrLayershell.keyboardFocusChanged.connect(recordFocus);

        function checkPassive(label) {
            check(host.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None && !host.focusable,
                label + ": monitor-sized host is not focusable");
            check(companion.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None && !companion.focusable,
                label + ": companion requests no keyboard focus");
            check(!host.focusGrab.active, label + ": no focus grab");
        }

        function hoverOpen() {
            const x = Math.round(drawer.mapToItem(interactions, drawer.width / 2, 0).x);
            input.mouseMove(interactions, x, Math.round(host.height * 0.8));
            input.mouseMove(interactions, x, 1);
            awaitState(() => state.quota && drawer.offsetScale === 0, "quota hover reveals the card");
        }

        checkPassive("initially closed");
        hoverOpen();
        checkPassive("hover open");
        check(companion.surface === "quota" && companion.visible,
            "hover uses the companion without making it focusable");
        check(!state.quotaInteractive, "hover does not arm keyboard input");
        input.mouseMove(interactions, Math.round(host.width * 0.75), Math.round(host.height * 0.8));
        awaitState(() => !drawer.visible, "moving away closes a hover-opened drawer");
        checkPassive("hover closed");
        check(focusRequests === 0, "hover open and close never requested keyboard focus");

        hoverOpen();
        const more = CUtils.findChildren(companion.contentHost, "quotaMore")[0];
        const quotaMenu = CUtils.findChildren(companion.contentHost, "quotaMenu")[0];
        input.mouseClick(more, more.width / 2, more.height / 2);
        awaitState(() => state.quotaInteractive && companion.contentHost.Window.window?.visible,
            "the tap arms quota keyboard focus");
        check(companion.surface === "quota", "the tap selects the quota companion");
        check(focusRequests === 1 && companion.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand,
            "click requests OnDemand keyboard focus on the companion only");
        check(quotaMenu.open, "the first click also opens the footer menu");
        check(more.Window.window === companion.contentHost.Window.window,
            "the same quota controls move to the companion");
        check(host.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None, "click leaves the host unfocusable");
        input.parent = companion.contentHost;
        input.keyClick(Qt.Key_Escape);
        check(!quotaMenu.open && state.quota, "first Escape closes the menu only");
        input.keyClick(Qt.Key_Escape);
        awaitState(() => !drawer.visible, "Escape closes the quota drawer");
        checkPassive("closed with Escape");

        state.openQuotaInteractively(); // The production IPC open path.
        awaitState(() => companion.surface === "quota" && drawer.offsetScale === 0, "IPC opens the quota drawer");
        check(focusRequests === 2 && companion.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand,
            "IPC open requests keyboard focus without a pointer click");
        interactions.closeOnPointerLeave();
        check(state.quota, "IPC open stays up for keyboard navigation");
        state.quota = false;
        awaitState(() => !drawer.visible, "explicit close hides the quota drawer");
        checkPassive("after explicit close");
        check(!state.quotaInteractive, "close clears explicit focus intent");
        host.destroy();
    }
}
