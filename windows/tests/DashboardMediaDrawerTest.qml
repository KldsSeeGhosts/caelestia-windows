import QtQuick
import QtTest
import Quickshell
import Quickshell.Services.Mpris
import Quickshell.Wayland
import Caelestia.Config
import qs.components
import qs.modules.drawers
import qs.services

// The media session selector inside the production drawer ContentWindow,
// offscreen only. Players is the staged singleton over the dashboard-media
// fake backend; every player is a synthetic QtObject, so nothing reaches
// GSMTC, artwork or transport commands. The selector menu keeps its normal
// parent (the drawer interaction wrapper). Every interaction under test is a
// QtTest pointer event delivered to the drawer window: no forced focus, no
// window activation request and no direct handler or signal calls.
ShellRoot {
    id: root

    settings.watchFiles: false

    property int assertions: 0
    property var input
    property var players: []
    readonly property string shotDir: Quickshell.env("CAELESTIA_DASHBOARD_MEDIA_SCREENSHOTS")
    property var shots: []
    property var hostActiveSamples: []
    // The offscreen platform marks every shown window active, including
    // WindowDoesNotAcceptFocus ones, so the host's initial state is a platform
    // artefact. The checks are its non-activating flags and that no pointer
    // interaction changes its activation afterwards.
    property var hostWindow: null
    property bool hostActiveBaseline
    property int hostActivationChanges: 0

    readonly property var win: content
    readonly property var focusWindow: content.focusWindow
    readonly property var wrapper: content.interactionWrapper
    readonly property var panels: content.interactionWrapper.panels

    // The production entry loads these; without the symbols font every icon
    // ligature renders as wide literal text and distorts the selector layout.
    WindowsFonts {}
    FontLoader {
        source: Quickshell.shellPath("assets/google-sans-flex/GoogleSansFlex-VariableFont_GRAD,ROND,opsz,slnt,wdth,wght.ttf")
    }
    FontLoader {
        source: Quickshell.shellPath("assets/material-symbols-rounded/MaterialSymbolsRounded.ttf")
    }

    ContentWindow {
        id: content

        screen: Quickshell.screens[0]
        visible: true
        interactionEnabled: true
    }

    property Component inputComponent: Component {
        TestCase {
            when: false
        }
    }

    property Component playerComponent: Component {
        QtObject {
            property string identity: "Player"
            property string trackTitle: "Track"
            property string trackArtist: "Artist"
            property string trackAlbum: "Album"
            property string trackArtUrl: ""
            property var metadata: ({})
            property real position: 42
            property real length: 215
            property bool isPlaying: false
            property int playbackState: MprisPlaybackState.Paused
            property bool canControl: false
            property bool canSeek: false
            property bool positionSupported: true
            property bool canPlay: false
            property bool canPause: false
            property bool canTogglePlaying: false
            property bool canGoNext: false
            property bool canGoPrevious: false
            property bool shuffle: false
            property bool shuffleSupported: false
            property int loopState: MprisLoopState.None
            property bool loopSupported: false
        }
    }

    function check(value, message): void {
        if (!value)
            throw new Error(message);
        assertions++;
    }

    function findObject(object, name, seen): var {
        seen = seen ?? [];
        if (!object || seen.indexOf(object) >= 0)
            return null;
        seen.push(object);
        if (object.objectName === name)
            return object;
        for (const child of object.children ?? []) {
            const found = findObject(child, name, seen);
            if (found)
                return found;
        }
        for (const child of [object.item, object.contentItem]) {
            const found = child && child !== object ? findObject(child, name, seen) : null;
            if (found)
                return found;
        }
        return null;
    }

    function waitFor(predicate, message, limit): void {
        const tries = limit ?? 150;
        for (let i = 0; i < tries && !predicate(); i++)
            input.wait(20);
        check(predicate(), message);
    }

    function setPlayers(list): void {
        players = list;
        Players.backend.players = {
            values: list
        };
    }

    // LyricsAndSelector root inside the drawer's dashboard, or null.
    function selectorColumn(): var {
        const focus = findObject(panels.dashboard, "mediaPlayerSelector");
        return focus ? focus.parent.parent : null;
    }

    function menuPanel(menu): var {
        for (const child of menu.children)
            if (child.level !== undefined && child.radius !== undefined)
                return child;
        return null;
    }

    // Rendered menu rows (Menu's Repeater delegates), in Menu order.
    function menuRows(menu): var {
        const rows = [];
        const visit = item => {
            for (const child of item.children ?? []) {
                if (child.modelData !== undefined && child.index !== undefined && menu.items.indexOf(child.modelData) >= 0)
                    rows.push(child);
                else
                    visit(child);
            }
        };
        visit(menuPanel(menu));
        return rows.sort((a, b) => a.index - b.index);
    }

    function rowFor(menu, player): var {
        return menuRows(menu).find(row => row.modelData.modelData === player) ?? null;
    }

    function bounds(item): rect {
        const a = item.mapToItem(wrapper, 0, 0);
        const b = item.mapToItem(wrapper, item.width, item.height);
        return Qt.rect(Math.min(a.x, b.x), Math.min(a.y, b.y), Math.abs(b.x - a.x), Math.abs(b.y - a.y));
    }

    // The drawer window's input rectangle for the open dashboard (Regions.qml).
    function dashboardRegion(): rect {
        const panel = panels.dashboard;
        const border = content.contentItem.Config.border.thickness;
        return Qt.rect(panel.x + content.bar.implicitWidth, panel.y + border, panel.width, panel.height);
    }

    function contains(outer, inner): bool {
        return inner.x >= outer.x - 0.5 && inner.y >= outer.y - 0.5
            && inner.x + inner.width <= outer.x + outer.width + 0.5
            && inner.y + inner.height <= outer.y + outer.height + 0.5;
    }

    function rectText(r): string {
        return `(${Math.round(r.x)},${Math.round(r.y)} ${Math.round(r.width)}x${Math.round(r.height)})`;
    }

    // The monitor-sized host must stay non-activating through pointer use.
    function checkHost(label): void {
        check(content.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None, label + ": host keyboardFocus stays None");
        check(!content.focusable, label + ": host stays unfocusable");
        check((hostWindow.flags & Qt.WindowDoesNotAcceptFocus) !== 0, label + ": host keeps WindowDoesNotAcceptFocus");
        check(hostActivationChanges === 0 && hostWindow.active === hostActiveBaseline,
            label + ": host activation changed " + hostActivationChanges + " time(s)");
        check(!focusWindow.visible && !focusWindow.contentHost.Window.active, label + ": the dashboard does not use or activate the focus companion");
        hostActiveSamples.push(hostWindow.active);
    }

    function menuSettled(selector): bool {
        const panel = menuPanel(selector.menu);
        return selector.expanded && selector.menu.opacity >= 1 && panel && panel.transform[0].yScale >= 1;
    }

    function menuGone(selector): bool {
        return !selector.expanded && selector.menu.opacity <= 0;
    }

    function openMenuByPointer(sel, label, shotName): void {
        check(!sel.selector.expanded, label + ": menu starts closed");
        input.mouseClick(sel.selector.expandBtn);
        waitFor(() => menuSettled(sel.selector), label + ": pointer click on the expand button did not open the menu");
        // Capture before the geometry checks so a misplaced menu is on record.
        if (shotName)
            shot(shotName);
        check(sel.selector.menu.parent === wrapper, label + ": menu is parented to the drawer interaction wrapper");
        const panel = menuPanel(sel.selector.menu);
        const menuRect = bounds(panel);
        const region = dashboardRegion();
        check(contains(region, menuRect), `${label}: menu ${rectText(menuRect)} leaves the dashboard input region ${rectText(region)}; expand button ${rectText(bounds(sel.selector.expandBtn))}, dashboard scale ${panels.dashboard.contentScale}`);
        check(contains(Qt.rect(0, 0, content.width, content.height), menuRect), label + ": menu stays on screen");
        for (const row of menuRows(sel.selector.menu))
            check(contains(menuRect, bounds(row)), label + ": menu row stays inside the menu");
        // Attached above its button: no overlap, close above it, right edges
        // aligned, and drawn at the dashboard's content scale.
        const button = bounds(sel.selector.expandBtn);
        check(menuRect.y + menuRect.height <= button.y + 0.5, `${label}: menu ${rectText(menuRect)} covers its expand button ${rectText(button)}`);
        check(button.y - (menuRect.y + menuRect.height) <= 16, `${label}: menu ${rectText(menuRect)} detached from its expand button ${rectText(button)}`);
        check(Math.abs(menuRect.x + menuRect.width - (button.x + button.width)) <= 1, `${label}: menu ${rectText(menuRect)} not aligned to its expand button ${rectText(button)}`);
        const drawnScale = menuRect.width / panel.width;
        check(Math.abs(drawnScale - panels.dashboard.contentScale) < 0.01, `${label}: menu scale ${drawnScale} differs from dashboard scale ${panels.dashboard.contentScale}`);
        checkHost(label);
    }

    function shot(name): void {
        if (!shotDir)
            return;
        input.wait(400);
        let done = false;
        const path = `${shotDir}/${name}.png`;
        check(wrapper.grabToImage(result => {
            if (!result.saveToFile(path))
                console.log("CAELESTIA_DASHBOARD_MEDIA_DRAWER_FAIL screenshot save failed " + path);
            done = true;
        }), "offscreen grab was refused");
        waitFor(() => done, "screenshot did not complete: " + name);
        shots.push(name);
        console.log("CAELESTIA_DASHBOARD_MEDIA_DRAWER_SHOT " + path);
    }

    function openDashboard(label): var {
        content.screenState.dashboard = true;
        waitFor(() => panels.dashboard.offsetScale <= 0.001, label + ": dashboard did not open");
        waitFor(() => selectorColumn() !== null, label + ": media tab selector did not load in the drawer");
        const sel = selectorColumn();
        waitFor(() => !sel.selector.disabled && sel.selector.label.text.length > 0, label + ": selector not ready");
        input.wait(600); // Media content fade-in and dashboard size animation.
        return sel;
    }

    function closeDashboard(label): void {
        content.screenState.dashboard = false;
        waitFor(() => !panels.dashboard.visible, label + ": dashboard did not close");
    }

    function strayMenus(): var {
        return (wrapper.children ?? []).filter(child => child.attachTo !== undefined && child.expanded === true);
    }

    function run(): void {
        try {
            input = inputComponent.createObject(content.contentItem);
            hostWindow = content.contentItem.Window.window;
            hostActiveBaseline = hostWindow.active;
            GlobalConfig.dashboard.enabled = true;
            GlobalConfig.dashboard.showOnHover = false;
            GlobalConfig.dashboard.showMedia = true;
            content.screenState.bar = true;

            check(Players.enabled && Players.backend && Players.backend.ready === true, "fixture backend not installed");
            const list = [];
            for (let i = 1; i <= 7; i++)
                list.push(playerComponent.createObject(root, {
                    identity: i === 1 ? "Spotify" : `Session ${i}`,
                    trackTitle: `Track ${i}`,
                    isPlaying: i === 1,
                    playbackState: i === 1 ? MprisPlaybackState.Playing : MprisPlaybackState.Paused
                }));
            setPlayers(list);
            check(Players.active === list[0], "first session is not active");

            // Scaled-down drawer: the default offscreen screen is 800 px wide.
            // The wide control runs on a 1920 px screen where the scale is 1.
            const expectedWidth = Number(Quickshell.env("CAELESTIA_DASHBOARD_MEDIA_SCREEN_WIDTH") || 800);
            check(content.screen.width === expectedWidth, `offscreen screen is not ${expectedWidth} px wide: ${content.screen.width}`);
            checkHost("closed");

            // Shortcut open with the pointer elsewhere, as a keybind does.
            const dashboardContent = () => findObject(panels.dashboard, "combinedDashboardContent");
            content.screenState.dashboard = true;
            waitFor(() => dashboardContent() !== null, "dashboard content did not load");
            const mediaTab = dashboardContent().dashboardTabs.findIndex(tab => tab.iconName === "queue_music");
            check(mediaTab >= 0, "media tab missing from the dashboard");
            content.screenState.dashboardTab = mediaTab;
            let sel = openDashboard("shortcut open");
            if (expectedWidth <= 800)
                check(panels.dashboard.contentScale < 1, "dashboard is not scaled down at 800 px: " + panels.dashboard.contentScale);
            else
                check(panels.dashboard.contentScale === 1, `dashboard is scaled at ${expectedWidth} px: ${panels.dashboard.contentScale}`);
            check(contains(Qt.rect(0, 0, content.width, content.height), bounds(panels.dashboard)), "dashboard leaves the screen");
            check(contains(dashboardRegion(), bounds(sel.selectorFocus)), `selector ${rectText(bounds(sel.selectorFocus))} outside the dashboard input region ${rectText(dashboardRegion())}; panel ${rectText(bounds(panels.dashboard))}`);
            check(sel.selector.menu.parent === wrapper, "menu is not parented to the drawer interaction wrapper");
            check(content.focusGrab.windows.length === 1 && content.focusGrab.windows[0] === content, "grab does not target the drawer host");
            check(sel.selector.label.text === "Spotify", "selector does not show the active session");
            checkHost("dashboard open");
            shot("drawer-menu-closed");

            // Pointer hover over the selector and the open menu.
            input.mouseMove(sel.selector.expandBtn);
            input.wait(50);
            checkHost("hover selector");
            openMenuByPointer(sel, "pointer open", "drawer-menu-open");
            const rows = menuRows(sel.selector.menu);
            check(rows.length === sel.maxMenuItems && rows.length === sel.selector.menuItems.length, "menu rows not bounded");
            check(rows[0].modelData.modelData === list[0] && rows[0].active, "active row not first and marked");
            for (const row of rows) {
                input.mouseMove(row);
                input.wait(30);
            }
            checkHost("hover menu rows");
            check(sel.selector.expanded && content.screenState.dashboard, "hovering rows closed the menu or dashboard");
            check(Players.active === list[0], "hover changed the selection");
            check(!sel.selectorFocus.activeFocus, "pointer use moved keyboard focus into the non-activating host");

            // Selection by clicking a menu row.
            const pick = list[2];
            input.mouseClick(rowFor(sel.selector.menu, pick));
            waitFor(() => menuGone(sel.selector), "row click did not close the menu");
            check(Players.manualActive === pick && Players.active === pick, "row click did not select the session");
            check(sel.selector.active?.modelData === pick && sel.selector.active === sel.activeMenuItem(), "button not bound to the selection");
            waitFor(() => sel.selector.label.text === "Session 3", "button label did not follow the row click");
            check(content.screenState.dashboard, "selection closed the dashboard");
            checkHost("row selection");

            // Dismissal: a click inside the drawer away from the menu.
            openMenuByPointer(sel, "reopen");
            const tabBefore = content.screenState.dashboardTab;
            const region = dashboardRegion();
            const menuRect = bounds(menuPanel(sel.selector.menu));
            const away = Qt.point(region.x + 12, region.y + region.height - 12);
            check(!contains(menuRect, Qt.rect(away.x, away.y, 1, 1)), "dismiss point overlaps the menu");
            input.mouseClick(wrapper, away.x, away.y);
            waitFor(() => menuGone(sel.selector), "outside click did not dismiss the menu");
            check(Players.active === pick && content.screenState.dashboardTab === tabBefore, "outside click changed state");
            check(content.screenState.dashboard, "outside click inside the drawer closed the dashboard");
            checkHost("outside dismissal");

            // Dismissal: a second click on the selector button.
            openMenuByPointer(sel, "toggle open");
            input.mouseClick(sel.selector.expandBtn);
            waitFor(() => menuGone(sel.selector), "selector click did not dismiss the menu");
            check(Players.active === pick, "selector dismissal changed the selection");
            checkHost("toggle dismissal");

            // The selected session disappears while the menu is open.
            openMenuByPointer(sel, "disappearance open");
            check(rowFor(sel.selector.menu, pick) !== null, "selected session row missing before removal");
            setPlayers(list.filter(p => p !== pick));
            waitFor(() => Players.active === list[0], "closed session did not fall back to the first session");
            waitFor(() => rowFor(sel.selector.menu, pick) === null, "menu kept the closed session row");
            check(sel.selector.active?.modelData === list[0], "button kept the closed session");
            waitFor(() => sel.selector.label.text === "Spotify", "button label kept the closed session");
            check(findObject(sel, "mediaSessionCount").text === "1 / 6", "counter kept the closed session");
            check(sel.selector.expanded, "session removal closed the menu");
            const next = list[3];
            input.mouseClick(rowFor(sel.selector.menu, next));
            waitFor(() => menuGone(sel.selector), "row click after removal did not close the menu");
            check(Players.active === next, "row click after removal did not select");
            waitFor(() => sel.selector.label.text === "Session 4", "label did not follow selection after removal");
            checkHost("after removal");

            // Closing the drawer with the menu open leaves no stray menu that
            // would cover the drawer window.
            openMenuByPointer(sel, "close with menu");
            closeDashboard("close with menu");
            waitFor(() => strayMenus().length === 0, "an expanded menu survived the dashboard closing");
            checkHost("dashboard closed");

            // Hover opening: the pointer opens the dashboard, opens the menu
            // and selects, and the host stays non-activating throughout.
            GlobalConfig.dashboard.showOnHover = true;
            input.mouseMove(wrapper, content.width / 2, content.height - 200);
            input.wait(50);
            check(!content.screenState.dashboard, "dashboard reopened without hover");
            const topX = content.bar.implicitWidth + panels.dashboard.x + panels.dashboard.width / 2;
            input.mouseMove(wrapper, topX, 1);
            waitFor(() => content.screenState.dashboard, "hover on the top edge did not open the dashboard");
            check(!wrapper.dashboardShortcutActive, "hover open used shortcut mode");
            check(!content.focusGrab.active, "hover open started a focus grab");
            sel = openDashboard("hover open");
            checkHost("hover open");
            input.mouseMove(sel.selector.expandBtn);
            input.wait(50);
            check(content.screenState.dashboard, "moving to the selector closed the hover dashboard");
            openMenuByPointer(sel, "hover menu");
            for (const row of menuRows(sel.selector.menu)) {
                input.mouseMove(row);
                input.wait(30);
            }
            check(content.screenState.dashboard && sel.selector.expanded, "hovering the menu closed the hover dashboard");
            input.mouseClick(rowFor(sel.selector.menu, list[1]));
            waitFor(() => menuGone(sel.selector), "hover-mode row click did not close the menu");
            check(Players.active === list[1], "hover-mode row click did not select");
            check(content.screenState.dashboard, "hover-mode selection closed the dashboard");
            checkHost("hover selection");
            input.mouseMove(wrapper, content.width / 2, content.height - 40);
            waitFor(() => !content.screenState.dashboard, "leaving the dashboard did not close it");
            checkHost("hover close");
            check(hostActiveSamples.every(active => active === hostActiveBaseline), "host activation differed in a sample");

            // Keep a capable synthetic session selected through Qt.quit().
            // The fixture also checks diagnostics emitted after the pass marker.
            Players.active.canControl = true;
            Players.active.canTogglePlaying = true;
            check(Players.activeCanTogglePlaying === false, "read-only player claimed the play key");
            Players.controlsEnabled = true;
            check(Players.activeCanTogglePlaying === true, "play capability not observed before teardown");

            console.log("CAELESTIA_DASHBOARD_MEDIA_DRAWER_PASS " + JSON.stringify({
                assertions: assertions,
                screenWidth: content.screen.width,
                contentScale: panels.dashboard.contentScale,
                hostSamples: hostActiveSamples.length,
                hostActiveBaseline: hostActiveBaseline,
                hostActivationChanges: hostActivationChanges,
                screenshots: shots
            }));
            Qt.quit();
        } catch (error) {
            console.log("CAELESTIA_DASHBOARD_MEDIA_DRAWER_FAIL " + error);
            Qt.exit(1);
        }
    }

    Connections {
        target: root.hostWindow

        function onActiveChanged(): void {
            root.hostActivationChanges++;
        }
    }

    Timer {
        interval: 500
        running: true
        onTriggered: root.run()
    }
}
