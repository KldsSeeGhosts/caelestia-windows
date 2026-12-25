import QtQuick
import QtTest
import Quickshell
import Quickshell.Services.Mpris
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.modules.drawers
import qs.services

// The dashboard is built once, shortly after startup, and then kept. This runs
// the production drawer window offscreen with a synthetic playing session and
// checks that a closed dashboard does nothing, that reopening shows the same
// state a fresh build would, and that new days and settings still apply.
ShellRoot {
    id: root

    settings.watchFiles: false

    property int assertions: 0
    property var input
    property int frames: 0
    property int positionPolls: 0
    property int gifFrames: 0
    property var idle: ({})
    property var widths: []
    property bool openOnLoad: false
    property bool openedWhileLoading: false
    // Longer closed windows for measurements; the suite uses the default.
    readonly property int closedMs: Number(Quickshell.env("CAELESTIA_DASHBOARD_WARM_CLOSED_MS") || 2500)
    readonly property var panel: content.interactionWrapper.panels.dashboard

    WindowsFonts {}

    ContentWindow {
        id: content

        screen: Quickshell.screens[0]
        visible: true
        interactionEnabled: true
    }

    Connections {
        target: content.contentItem.Window.window

        function onFrameSwapped(): void {
            root.frames++;
            if (root.panel.visible)
                root.widths.push([root.panel.width, root.panel.height]);
        }
    }

    Connections {
        id: contentLoader

        target: Array.from(root.panel.children).find(child => child.asynchronous === true)

        function onStatusChanged(): void {
            if (root.openOnLoad && target.status === Loader.Loading)
                Qt.callLater(root.openNow);
        }
    }

    QtObject {
        id: player

        property string identity: "Player"
        property string trackTitle: "Track"
        property string trackArtist: "Artist"
        property string trackAlbum: "Album"
        property string trackArtUrl: ""
        property var metadata: ({})
        property real position: 42
        property real length: 215
        property bool isPlaying: true
        property int playbackState: MprisPlaybackState.Playing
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

        onPositionChanged: root.positionPolls++
    }

    property Component inputComponent: Component {
        TestCase {
            when: false
        }
    }

    Connections {
        id: gifWatch

        target: null
        ignoreUnknownSignals: true

        function onCurrentFrameChanged(): void {
            root.gifFrames++;
        }
    }

    function check(value, message): void {
        if (!value)
            throw new Error(message);
        assertions++;
    }

    function waitFor(predicate, message, limit): void {
        for (let i = 0; i < (limit ?? 250) && !predicate(); i++)
            input.wait(20);
        check(predicate(), message);
    }

    // Every object below the item, including timers and references.
    function all(item, match): var {
        const found = [];
        const seen = new Set();
        const visit = object => {
            if (!object || typeof object !== "object" || seen.has(object))
                return;
            seen.add(object);
            if (match(object))
                found.push(object);
            for (const list of [object.children, object.resources])
                for (let i = 0; i < (list?.length ?? 0); i++)
                    visit(list[i]);
        };
        visit(item);
        return found;
    }

    function dashboard(): var {
        return all(panel, o => o.objectName === "combinedDashboardContent")[0] ?? null;
    }

    // The loader hands out its item before an asynchronous load is complete.
    function built(old): bool {
        return contentLoader.target.status === Loader.Ready && dashboard() !== null && dashboard() !== old;
    }

    function typed(item, name): var {
        return all(item, o => String(o).startsWith(name));
    }

    // What an asynchronous build got wrong while Qt reported it as ready.
    function checkBuilt(label): void {
        const live = dashboard();
        const bar = all(live, o => o.contentModel !== undefined && o.currentItem !== undefined)[0];
        const names = [];
        for (let i = 0; i < bar.count; i++)
            names.push(bar.itemAt(i).iconName);
        check(names.join() === "dashboard,queue_music,speed,cloud", `${label}: tabs are ordered ${names}`);
        check(bar.currentIndex === content.screenState.dashboardTab && bar.currentItem === bar.itemAt(bar.currentIndex),
            label + ": the wrong tab is marked");
        if (content.screenState.dashboardTab === 0) {
            const marker = all(live, o => o.todayItem !== undefined)[0];
            check(marker?.todayItem?.isToday === true && marker.today === marker.todayItem && marker.x > 0 && marker.y > 0, label + ": today is not marked");
        }
    }

    function view(): var {
        return all(dashboard(), o => o.flickableDirection !== undefined && o.realign !== undefined)[0];
    }

    function aligned(): bool {
        const flick = view();
        return Math.abs(flick.contentX - flick.currentItem.x) < 0.5;
    }

    function loadedTabs(): int {
        return all(view(), o => o.modelData?.component !== undefined && o.active === true).length;
    }

    function open(): void {
        widths = [];
        finishOpening();
    }

    function finishOpening(): void {
        content.screenState.dashboard = true;
        waitFor(() => panel.offsetScale <= 0.001, "the dashboard did not open");
        input.wait(300);
    }

    function openNow(): void {
        openOnLoad = false;
        openedWhileLoading = contentLoader.target.status === Loader.Loading;
        content.screenState.dashboard = true;
    }

    function close(): void {
        content.screenState.dashboard = false;
        waitFor(() => !panel.visible, "the dashboard did not close");
    }

    function checkClosed(label): void {
        const live = dashboard();
        check(live !== null, label + ": the closed dashboard was unloaded");
        gifWatch.target = typed(live, "QQuickAnimatedImage")[0] ?? null;
        // Startup and the slide's shared borders settle first.
        for (let i = 0; i < 20; i++) {
            frames = 0;
            input.wait(500);
            if (frames === 0)
                break;
        }
        frames = 0;
        positionPolls = 0;
        gifFrames = 0;
        const minute = Time.date.getTime();
        input.wait(closedMs);
        const minutes = Time.date.getTime() === minute ? 0 : 1 + Math.ceil(closedMs / 60000);
        idle[label] = {
            ms: closedMs,
            frames: frames,
            positionPolls: positionPolls,
            gifFrames: gifFrames
        };
        check(positionPolls === 0, `${label}: polled the player ${positionPolls} times while closed`);
        check(gifFrames === 0, `${label}: advanced the GIF ${gifFrames} times while closed`);
        // Only a clock minute may repaint the window.
        check(frames <= minutes * 3, `${label}: painted ${frames} frames while closed`);
        const running = typed(live, "QQmlTimer").filter(t => t.running);
        check(running.length === 0, `${label}: ${running.length} timers run while closed`);
        const refs = all(live, o => o._nativeRef !== undefined && [Audio.cava, Audio.beatTracker].includes(o.service));
        check(refs.length === 0, `${label}: ${refs.length} audio references held while closed`);
        check(Time.secondsConsumers === 0, label + ": the clock keeps second precision while closed");
        gifWatch.target = null;
    }

    function run(): void {
        try {
            input = inputComponent.createObject(content.contentItem);
            GlobalConfig.dashboard.enabled = true;
            GlobalConfig.dashboard.showOnHover = false;
            GlobalConfig.dashboard.showClockSeconds = true;
            Players.backend.players = {
                values: [player]
            };
            check(Players.active === player, "the synthetic session is not active");

            // Warm-up: built without being opened, asking for nothing.
            const closedWidth = panel.width;
            check(dashboard() === null, "the dashboard was built during startup");
            waitFor(() => built(null), "the dashboard was not built after startup", 600);
            const first = dashboard();
            check(!panel.visible && panel.height === 0 && panel.width === closedWidth, "loading changed the closed panel");
            check(Weather.reloads === 0, "the warm-up refreshed the weather");
            checkClosed("warm");
            checkBuilt("warm");
            const size = [first.implicitWidth, first.implicitHeight];

            // The same instance slides out at its final size.
            open();
            check(dashboard() === first, "opening rebuilt the dashboard");
            check(Weather.reloads >= 1, "opening did not refresh the weather");
            check(positionPolls > 0, "the open dashboard does not follow the player");
            check(Time.secondsConsumers === 1, "the open dashboard does not show seconds");
            check(widths.length > 0 && widths.every(s => Math.abs(s[0] - widths[0][0]) < 1 && Math.abs(s[1] - widths[0][1]) < 1),
                "the panel changed size while opening: " + JSON.stringify([widths[0], widths[widths.length - 1]]));
            const reloads = Weather.reloads;
            close();
            check(dashboard() === first, "closing unloaded the dashboard");
            check(!panel.visible && panel.height === 0 && panel.width === closedWidth, "the closed panel kept its open size");

            for (const [index, label] of [[0, "dashboard"], [1, "media"], [2, "performance"], [3, "weather"]]) {
                content.screenState.dashboardTab = index;
                open();
                check(content.screenState.dashboardTab === index, label + ": opening changed the tab");
                check(aligned(), label + ": the view is not on its tab");
                check(loadedTabs() === 1, `${label}: ${loadedTabs()} tabs are loaded at rest`);
                input.wait(600);
                close();
                checkClosed(label);
                check(content.screenState.dashboardTab === index, label + ": closing changed the tab");
            }
            check(Weather.reloads > reloads, "reopening did not refresh the weather");
            // Tab changes still slide past the tab they leave, and swipes past the next.
            open();
            content.screenState.dashboardTab = 2;
            input.wait(60);
            check(loadedTabs() === 2 && !aligned(), "a tab change does not slide");
            waitFor(() => aligned() && loadedTabs() === 1, "a tab change did not settle");
            const flick = view();
            // The slide overshoots, so being on the tab once does not mean it ended.
            for (let same = 0, last = NaN; same < 10; last = flick.contentX) {
                input.wait(20);
                same = flick.contentX === last ? same + 1 : 0;
            }
            input.mousePress(flick, flick.width - 40, 30);
            for (let x = 60; x <= 260; x += 20)
                input.mouseMove(flick, flick.width - x, 30, 10, Qt.LeftButton);
            check(loadedTabs() === 2 && !aligned(), "a swipe does not show the next tab");
            check(flick.contentX - flick.currentItem.x > 150, `a 200 px swipe moved the view ${flick.contentX - flick.currentItem.x} px`);
            input.mouseRelease(flick, flick.width - 260, 30);
            waitFor(() => aligned() && loadedTabs() === 1, "a swipe did not settle");
            check(content.screenState.dashboardTab === 3, "a swipe did not change the tab");
            // Closing halfway through a slide must not leave the view between tabs.
            content.screenState.dashboardTab = 1;
            close();
            input.wait(1000);
            check(aligned() && loadedTabs() === 1, "closing during a slide left the view between tabs");

            // Switching back built this tab synchronously, as every open used to.
            content.screenState.dashboardTab = 0;
            input.wait(300);
            check(size[0] > 800 && size[1] > 400 && size[0] === dashboard().implicitWidth && size[1] === dashboard().implicitHeight,
                `the warm-up built ${size}, a direct build ${[dashboard().implicitWidth, dashboard().implicitHeight]}`);

            // State a rebuild used to clear: menus and keyboard focus.
            content.screenState.dashboardTab = 2;
            open();
            input.wait(300);
            const split = all(dashboard(), o => o.expandBtn !== undefined && o.menu !== undefined)[0];
            check(!!split, "the storage menu is missing");
            split.expanded = true;
            const focusable = all(dashboard(), o => o.activeFocusOnTab !== undefined && o.visible)[1];
            focusable.forceActiveFocus();
            close();
            check(!split.expanded, "a menu stayed open after the dashboard closed");
            check(!focusable.focus, "keyboard focus stayed in the closed dashboard");
            content.screenState.dashboardTab = 0;

            // Closed: a player that moved on is current from the first frame.
            open();
            const media = all(dashboard(), o => o.playerProgress !== undefined)[0];
            check(Math.abs(media.playerProgress - 42 / 215) < 0.001, "progress is wrong while open");
            close();
            player.position = 150;
            check(Math.abs(media.playerProgress - 42 / 215) < 0.001, "progress followed the player while closed");
            content.screenState.dashboard = true;
            waitFor(() => panel.visible, "the dashboard did not reopen");
            check(Math.abs(media.playerProgress - 150 / 215) < 0.001, "progress was stale on reopening");
            close();

            // The picture dialog can be accepted after the dashboard closed.
            const user = all(dashboard(), o => o.customPictureRequest !== undefined)[0];
            const request = user.customPictureRequest;
            panel.facePicker.selected("synthetic");
            check(user.customPictureRequest !== request, "a picture picked while closed was not reloaded");

            // Settings changed while closed: same result as a rebuild with them.
            const kept = dashboard();
            GlobalConfig.appearance.font.scale = 1.2;
            GlobalConfig.dashboard.showMedia = false;
            input.wait(500);
            check(dashboard() === kept && kept.dashboardTabs.length === 3, "a hidden tab was not removed while closed");
            const live = [kept.implicitWidth, kept.implicitHeight];
            open();
            check(aligned() && widths.every(s => Math.abs(s[1] - widths[0][1]) < 1), "a change made while closed played out on opening");
            close();
            GlobalConfig.dashboard.enabled = false;
            waitFor(() => dashboard() === null, "disabling kept the closed dashboard");
            GlobalConfig.dashboard.enabled = true;
            open();
            check(Math.abs(live[0] - dashboard().implicitWidth) < 1 && Math.abs(live[1] - dashboard().implicitHeight) < 1,
                `a font change while closed gave ${live}, a rebuild ${[dashboard().implicitWidth, dashboard().implicitHeight]}`);
            close();
            GlobalConfig.appearance.font.scale = 1;
            GlobalConfig.dashboard.showMedia = true;
            input.wait(500);

            // A new day while closed rebuilds the dates.
            content.screenState.dashboardTab = 2;
            const before = dashboard();
            Time.date = new Date(Time.date.getTime() + 86400000);
            waitFor(() => built(before), "a new day did not rebuild the dashboard", 600);
            input.wait(100);
            check(content.screenState.dashboardTab === 2, "rebuilding changed the tab");
            checkBuilt("new day");
            // The same day of the month in another year is a new day too. The clock is
            // stopped so that a real minute cannot undo these dates.
            Time.enabled = false;
            const real = new Date();
            const stale = dashboard();
            Time.date = new Date(Time.date.getFullYear() + 4, Time.date.getMonth(), Time.date.getDate());
            waitFor(() => built(stale), "the same day of another year did not rebuild the dashboard", 600);
            Time.date = real;
            content.screenState.dashboardTab = 0;

            // A new day while the dates are on screen.
            const next = new Date(real.getFullYear(), real.getMonth(), real.getDate() + (real.getDate() > 1 ? -1 : 1));
            open();
            const onScreen = dashboard();
            const marker = all(onScreen, o => o.todayItem !== undefined)[0];
            check(marker.todayItem?.model.day === real.getDate(), "the calendar does not mark today");
            Time.date = next;
            input.wait(50);
            check(marker.todayItem?.model.day === next.getDate() && marker.today === marker.todayItem, "the open calendar kept yesterday marked");
            const shows = (date, format) => all(dashboard(), o => o.text === Tr.formatDateTime(date, format)).length > 0;
            const forecastFrom = date => [0, 1, 2].map(i => ({
                        date: Qt.formatDate(new Date(date.getFullYear(), date.getMonth(), date.getDate() + i), "yyyy/MM/dd"),
                        icon: "cloud",
                        minTempC: 1,
                        maxTempC: 2
                    }));
            Time.date = real;
            Weather.forecast = forecastFrom(real);
            content.screenState.dashboardTab = 3;
            waitFor(() => aligned() && loadedTabs() === 1, "the weather tab did not settle");
            const last = new Date(real.getFullYear(), real.getMonth(), real.getDate() + 2);
            check(shows(real, "dddd, MMMM d") && shows(real, "MMM d") && shows(last, "MMM d"), "the weather dates are wrong");
            const refreshes = Weather.reloads;
            Time.date = next;
            input.wait(50);
            check(shows(next, "dddd, MMMM d") && !shows(real, "dddd, MMMM d"), "the open weather tab kept yesterday's date");
            check(Weather.reloads === refreshes + 1, "a new day did not refresh the open forecast");
            Weather.forecast = forecastFrom(next);
            input.wait(50);
            check(shows(next, "MMM d") && !shows(last, "MMM d") === (next < real), "the open forecast kept its old dates");
            check(dashboard() === onScreen, "a new day rebuilt the open dashboard");
            close();
            waitFor(() => built(onScreen), "a day that changed while open did not rebuild the dashboard", 600);
            Weather.forecast = [];
            Time.date = real;
            Time.enabled = true;
            content.screenState.dashboardTab = 0;

            // Switched off while closed: released, and back after switching on.
            GlobalConfig.dashboard.enabled = false;
            waitFor(() => dashboard() === null, "disabling kept the closed dashboard");
            input.wait(100);
            GlobalConfig.dashboard.enabled = true;
            // Opened before the warm-up: complete and at its final size.
            check(dashboard() === null, "enabling built the dashboard at once");
            open();
            checkBuilt("early open");
            check(dashboard() !== null && widths.length > 0 && widths.every(s => s[1] > 300 && Math.abs(s[1] - widths[0][1]) < 1),
                "an early open changed size while sliding: " + JSON.stringify([widths[0], widths[widths.length - 1]]));
            close();

            // Opened halfway through the warm-up.
            GlobalConfig.dashboard.enabled = false;
            waitFor(() => dashboard() === null, "disabling kept the closed dashboard");
            widths = [];
            openOnLoad = true;
            GlobalConfig.dashboard.enabled = true;
            waitFor(() => !openOnLoad, "the warm-up did not start", 600);
            check(openedWhileLoading, "the dashboard was opened after the warm-up, not during it");
            // The sizes from the first frame on count here.
            finishOpening();
            checkBuilt("open during warm-up");
            check(widths.length > 0 && widths.every(s => s[1] > 300 && Math.abs(s[1] - widths[0][1]) < 1),
                "opening during the warm-up changed size: " + JSON.stringify([widths[0], widths[widths.length - 1]]));
            close();

            console.log("CAELESTIA_DASHBOARD_WARM_PASS " + JSON.stringify({
                assertions: assertions,
                idle: idle
            }));
            Qt.quit();
        } catch (error) {
            console.log("CAELESTIA_DASHBOARD_WARM_FAIL " + error);
            Qt.exit(1);
        }
    }

    Timer {
        interval: 500
        running: true
        onTriggered: root.run()
    }
}
