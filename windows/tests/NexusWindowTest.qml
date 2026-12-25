import QtQuick
import QtTest
import Caelestia.Config
import Caelestia.I18n
import Quickshell
import qs.modules.nexus

// Offscreen only. Exercises real dynamic creation and the factory, never native
// foreground, input, or a window on the owner's desktop.
ShellRoot {
    id: root
    property int assertions: 0

    FontLoader { source: "assets/material-symbols-rounded/MaterialSymbolsRounded.ttf" }
    FontLoader { source: "assets/rubik/Rubik.ttf" }

    // The offscreen software renderer cannot draw the gradient shader.
    // Only omit the fade in explicitly requested screenshots.
    function skipMasks(item) {
        if ("topFadeOpacity" in item) {
            item.layer.enabled = false;
            item.clip = true;
        }
        for (const child of item.children)
            skipMasks(child);
    }

    Image {
        id: appIcon
        source: "qrc:/quickshell/caelestia.ico"
        sourceSize.width: 32
        sourceSize.height: 32
    }

    function check(value, message): void {
        assertions++;
        if (!value)
            throw new Error(message);
    }

    Timer {
        interval: 50
        running: true
        onTriggered: {
            try {
                check(Quickshell.env("QT_QPA_PLATFORM") === "offscreen", "offscreen is required");
                check(appIcon.status === Image.Ready, "executable embeds the Caelestia icon for Qt windows");
                const first = WindowFactory.create();
                check(first !== null, "first window exists");
                check(first.backingWindowVisible, "first show completes before create returns");
                check(first.frameless, "Nexus retains its custom frame");
                check(WindowFactory.windowCount === 1, "one live window");
                check(WindowFactory.create() === first, "reopen reuses the live window");
                check(first.backingWindowVisible, "reused backer remains visible");
                first.minimized = true;
                check(WindowFactory.create() === first, "minimized window is reused");
                check(!first.minimized, "reopen restores the minimized window");
                WindowFactory.openPage(3);
                check(WindowFactory.windowCount === 1, "page open does not create a second window");
                WindowFactory.openPage(7);
                probe.start();
            } catch (error) {
                console.error("CAELESTIA_NEXUS_WINDOW_FAIL " + error);
                Qt.exit(1);
            }
        }
    }

    TestCase { id: input; when: false }

    function find(item, name) {
        if (item.objectName === name)
            return item;
        for (const child of item.children) {
            const result = find(child, name);
            if (result)
                return result;
        }
        return null;
    }

    function waitFor(condition, timeoutMs): bool {
        for (let waited = 0; waited < timeoutMs; waited += 50) {
            if (condition())
                return true;
            input.wait(50);
        }
        return condition();
    }

    function first(nav, query) {
        root.find(nav.Window.window.contentItem, "nexusSearch").text = query;
        return nav.results[0] ?? {};
    }

    function capture(win, name): void {
        const dir = Quickshell.env("CAELESTIA_NEXUS_SEARCH_CAPTURE");
        if (!dir)
            return;
        root.skipMasks(win.contentItem);
        input.wait(300);
        input.grabImage(win.contentItem).save(dir + "/" + name + ".png");
    }

    // Settings search: rows inside pages, descriptions, keywords, ranking,
    // grouping, keyboard selection and reveal on the opened page.
    function searchPhase(win, nav): void {
        const field = root.find(win.contentItem, "nexusSearch");
        const nState = nav.nState;

        // Opening Nexus does not prepare the search index; focusing the field
        // does. A language change replaces the entries and the index together.
        field.text = "";
        field.focus = false;
        const replaced = nav.searchIndex;
        Tr.languageChanged();
        check(nav.searchIndex !== replaced && nav.searchIndex.entries === nav.entries, "language change replaces the index");
        check(nav.searchIndex.rows === null, "a new index waits for a search");
        field.Window.window.requestActivate();
        field.forceActiveFocus();
        check(waitFor(() => nav.searchIndex.rows !== null, 1000), "focusing the field prepares the index");
        // Renders read better above the minimum size the layout phase left.
        field.Window.window.width = 1100;
        field.Window.window.height = 720;
        input.wait(150);

        let hit = first(nav, "focus delay");
        check(hit.label === "Focus delay" && hit.page === 7 && hit.kind === "setting" && hit.field === 0,
            "label inside a page: " + JSON.stringify(hit));
        check(hit.breadcrumb === "Window management \u203a Focus", "breadcrumb " + hit.breadcrumb);

        hit = first(nav, "doubled between tiles");
        check(hit.label === "Inner gap" && hit.field === 1, "description match: " + hit.label);

        hit = first(nav, "dark mode");
        check(hit.label === "Theme" && hit.page === 0 && hit.field === 2, "keyword match: " + hit.label);

        hit = first(nav, "arke");
        check(nav.results.some(r => r.label === "Preferred file manager"), "file manager keyword");
        hit = first(nav, "taskbar");
        check(hit.label === "Taskbar" && hit.kind === "page", "taskbar sub-page first: " + hit.label);
        check(nav.results.some(r => r.label === "Start" && r.page === 7), "taskbar keyword on surface rows");
        capture(win, "search-taskbar");

        hit = first(nav, "tilng");
        check(hit.label === "Enable tiling", "typo tolerated: " + hit.label);
        hit = first(nav, "transp");
        check(hit.label === "Transparency", "prefix: " + hit.label);

        // Ranking: within each page group, label hits precede description
        // hits, which precede keyword hits; groups follow their best hit.
        field.text = "notifications";
        const results = nav.results;
        check(results[0].label === "Notifications" && results[0].field === 0, "exact label first");
        let bestOfGroup = -Infinity;
        for (let i = 0; i < results.length; ++i) {
            if (results[i].groupStart) {
                check(results[i].rank >= bestOfGroup, "groups ordered by best rank at " + i);
                bestOfGroup = results[i].rank;
            } else {
                check(results[i].rank >= results[i - 1].rank, "ranked inside group at " + i);
            }
        }
        check(results.some(r => r.field === 1) && results.findIndex(r => r.field === 1)
            > results.findIndex(r => r.field === 0), "description after label");
        check(results.some(r => r.kind === "page" && r.page === 9 && r.path.length === 0), "page title still listed");
        capture(win, "search-notifications");

        // Keyboard: Down/Up move the selection, Enter opens it, the page scrolls
        // to the row and the accent fades over it.
        field.text = "";
        // Key events go to the focus window; the layout popups above may have
        // taken it. Activate the offscreen Nexus window again.
        field.Window.window.requestActivate();
        check(waitFor(() => field.Window.window.active, 1000), "Nexus window active for keys");
        field.forceActiveFocus();
        field.text = "file explorer";
        check(nav.selectedIndex === 0 && nav.keyboardActive, "selection starts at the top");
        input.keyClick(Qt.Key_Down);
        check(nav.selectedIndex === 1, "down moves selection");
        input.keyClick(Qt.Key_Up);
        check(nav.selectedIndex === 0 && nav.results[0].label === "File Explorer", "up moves back");
        capture(win, "search-file-explorer");
        input.keyClick(Qt.Key_Return);
        check(waitFor(() => nState.currentPageIdx === 7 && !nState.pendingReveal, 4000), "Enter opens Window management");
        const highlight = root.find(win.contentItem, "nexusSearchHighlight");
        check(highlight && highlight.target && highlight.target.label === "File Explorer", "highlight on the File Explorer row");
        check(waitFor(() => highlight.opacity > 0.1, 1000), "accent fades in");
        const flick = highlight.parent.parent;
        const inView = () => highlight.y - flick.contentY >= 0 && highlight.y - flick.contentY + highlight.height <= flick.height;
        check(waitFor(inView, 2000), "row scrolled into view " + (highlight.y - flick.contentY));
        capture(win, "reveal-file-explorer");
        check(waitFor(() => highlight.opacity === 0, 4000), "accent fades out");

        // Escape clears a query before it would close Nexus.
        field.forceActiveFocus();
        input.keyClick(Qt.Key_Escape);
        check(field.text === "" && WindowFactory.windowCount === 1, "Escape clears the query");

        // A row on a nested sub-page opens the route, then reveals the row.
        field.text = "show seconds";
        const clock = nav.results.find(r => r.path.join() === "2,10");
        check(clock && clock.breadcrumb === "Panels \u203a Taskbar \u203a Clock", "nested breadcrumb");
        nav.openResult(clock);
        check(waitFor(() => !nState.pendingReveal, 5000), "nested reveal settles");
        check(nState.currentPageIdx === 6 && nState.subPageIdxStack.join() === "2,10", "nested route " + nState.subPageIdxStack);
        const nested = nState.activePage.currentItem;
        const nestedHighlight = root.find(nested, "nexusSearchHighlight");
        check(nestedHighlight.target && nestedHighlight.target.text === "Show seconds", "nested row highlighted");
        capture(win, "reveal-show-seconds");
        field.text = "";
    }

    Timer {
        id: probe
        interval: 1000
        onTriggered: {
            try {
                const win = WindowFactory.activeWindow();
                const row = root.find(win.contentItem, "tilingLayoutSelect");
                root.check(row && row.visible, "layout row visible");
                const box = row.selector;
                root.check(box.enabled && box.count === 3, "layout available before enabling tiling");
                const master = root.find(win.contentItem, "tilingMasterFactorStepper");
                const scrolling = root.find(win.contentItem, "tilingScrollingColumnWidthStepper");
                for (const index of [1, 2, 0]) {
                    if (index === 2) {
                        box.Window.window.width = win.minimumSize.width;
                        box.Window.window.height = win.minimumSize.height;
                        input.wait(150);
                        root.check(win.width === win.minimumSize.width && win.height === win.minimumSize.height,
                            "minimum size " + win.width + "x" + win.height + " vs " + win.minimumSize);
                    }
                    if (index === 0) {
                        box.forceActiveFocus();
                        input.keyClick(Qt.Key_Space);
                    } else {
                        input.mouseClick(box, box.width / 2, box.height / 2);
                    }
                    input.wait(100);
                    root.check(box.popup.opened, "layout popup opens " + index);
                    const option = box.popup.contentItem.itemAtIndex(index);
                    root.check(option && option.visible, "option visible " + index);
                    const corner = option.mapToItem(null, 0, 0);
                    root.check(corner.x >= 0 && corner.y >= 0 && corner.x + option.width <= win.width + 1
                        && corner.y + option.height <= win.height + 1, "option fits window " + corner);
                    const path = Quickshell.env("CAELESTIA_NEXUS_CAPTURE");
                    if (index === 1 && path) {
                        root.skipMasks(win.contentItem);
                        input.wait(100);
                        input.grabImage(win.contentItem).save(path);
                    }
                    if (index === 0) {
                        input.keyClick(Qt.Key_Home);
                        input.keyClick(Qt.Key_Return);
                    } else {
                        input.mouseClick(option, option.width / 2, option.height / 2);
                    }
                    input.wait(100);
                    const config = GlobalConfig.windows.tiling;
                    root.check(config.layout === ["dwindle", "master", "scrolling"][index], "selected layout " + index);
                    root.check(!config.enabled && config.mode !== "interactive", "selection never activates tiling");
                    root.check(master.visible === (index === 1) && scrolling.visible === (index === 2), "dependent rows");
                }
                const nav = root.find(win.contentItem, "nexusSearchResults");
                root.check(!nav.results.some(item => item.page === 5), "placeholder hidden");
                // Type through the field; assigning the query would break its binding.
                const field = root.find(win.contentItem, "nexusSearch");
                field.text = "scrolling";
                root.check(nav.results.some(item => item.page === 7), "search finds Scrolling");
                root.searchPhase(win, nav);
                WindowFactory.openPage(9);
                input.wait(800);
                const player = root.find(win.contentItem, "defaultPlayerSelect");
                root.check(player && player.menuItems.length > 0, "Auto exists without running players");
                GlobalConfig.services.defaultPlayer = "Offline test player";
                root.check(player.selector.displayText === "Offline test player", "saved player remains visible");
                player.selector.forceActiveFocus();
                input.keyClick(Qt.Key_Home);
                root.check(GlobalConfig.services.defaultPlayer === "", "Auto clears player preference");
                WindowFactory.closeAll();
                finish.start();
            } catch (error) {
                console.error("CAELESTIA_NEXUS_WINDOW_FAIL " + error);
                Qt.exit(1);
            }
        }
    }

    Timer {
        id: finish
        interval: 50
        onTriggered: {
            try {
                root.check(WindowFactory.windowCount === 0, "close releases the factory registry");
                console.log("CAELESTIA_NEXUS_WINDOW_PASS " + root.assertions);
                Qt.quit();
            } catch (error) {
                console.error("CAELESTIA_NEXUS_WINDOW_FAIL " + error);
                Qt.exit(1);
            }
        }
    }
}
