import QtQuick
import QtTest
import Quickshell
import Caelestia.Config
import Caelestia.Services
import qs.components
import qs.modules.lock as Lock
import qs.services
import qs.utils

// Real staged lock surface over a fake CaelestiaLock, offscreen only. No case
// touches WindowsSessionLock, the keyboard hook, password verification or the
// Windows lock. Players, Notifs, SysInfo and the resource facades are fixture
// doubles with fixed data, so the info cards render real-looking content
// without the native services. It checks the visual contract and, when a
// screenshot directory is set, saves idle, typing, checking and wrong-password
// frames.
ShellRoot {
    id: root

    settings.watchFiles: false
    Config.screen: screenState.modelData?.name ?? ""
    Tokens.screen: screenState.modelData?.name ?? ""

    WindowsFonts {}
    FontLoader {
        source: Quickshell.shellPath("assets/google-sans-flex/GoogleSansFlex-VariableFont_GRAD,ROND,opsz,slnt,wdth,wght.ttf")
    }
    FontLoader {
        source: Quickshell.shellPath("assets/material-symbols-rounded/MaterialSymbolsRounded.ttf")
    }

    ScreenState {
        id: screenState

        modelData: Quickshell.screens[0] ?? null
        session: false
    }

    readonly property int surfaceWidth: Number(Quickshell.env("CAELESTIA_LOCK_SURFACE_WIDTH") || 1920)
    readonly property int surfaceHeight: Number(Quickshell.env("CAELESTIA_LOCK_SURFACE_HEIGHT") || 1080)
    readonly property string wallpaper: Quickshell.env("CAELESTIA_LOCK_SURFACE_WALLPAPER") || ""
    readonly property string shotDir: Quickshell.env("CAELESTIA_LOCK_SURFACE_SCREENSHOTS")
    property int assertions: 0
    property var input
    property var shots: []
    property Component inputComponent: Component {
        TestCase {
            when: false
        }
    }

    FloatingWindow {
        id: win

        visible: true
        implicitWidth: root.surfaceWidth
        implicitHeight: root.surfaceHeight
        color: "black"

        Item {
            id: frame

            width: root.surfaceWidth
            height: root.surfaceHeight

            Lock.LockSurfaceContent {
                id: owner

                anchors.fill: parent
                inputOwner: true
                screen: screenState.modelData
                wallpaperSource: root.wallpaper.replace(/\\/g, "/")
            }
        }
    }

    FloatingWindow {
        id: secondaryWin

        visible: true
        implicitWidth: 640
        implicitHeight: 360
        color: "black"

        Lock.LockSurfaceContent {
            id: secondary

            anchors.fill: parent
            inputOwner: false
            screen: screenState.modelData
            wallpaperSource: ""
        }
    }

    function check(value, message): void {
        if (!value)
            throw new Error(message);
        assertions++;
    }

    function waitFor(predicate, message): void {
        for (let i = 0; i < 150 && !predicate(); i++)
            input.wait(20);
        check(predicate(), message);
    }

    function find(item, name) {
        if (!item)
            return null;
        if (item.objectName === name)
            return item;
        for (const child of item.children ?? []) {
            const found = find(child, name);
            if (found)
                return found;
        }
        return null;
    }

    function texts(item, out) {
        if (!item || !item.visible)
            return out;
        if (typeof item.text === "string" && item.text.length > 0 && item.font !== undefined)
            out.push(item.text);
        for (const child of item.children ?? [])
            texts(child, out);
        if (item.contentItem && item instanceof Flickable)
            texts(item.contentItem, out);
        return out;
    }

    function shot(name): void {
        input.wait(1200); // Let the intro, shape morphs and flashes settle.
        if (!shotDir)
            return;
        shots.push(name);
        const path = `${shotDir}/${name}.png`;
        // TestCase.grabImage reads the rendered window, so layered effects
        // (blur, shadow, Material shapes) appear as they do on screen.
        const image = input.grabImage(frame);
        check(image && image.width === frame.width, "window grab failed: " + name);
        image.save(path); // Throws when the file cannot be written.
        console.log("CAELESTIA_LOCK_SURFACE_SHOT " + path);
    }

    function run(): void {
        try {
            input = inputComponent.createObject(win.contentItem);
            const editor = owner.password;
            // Cached weather only; nothing here starts a request.
            Weather.city = "London";
            Weather.cc = { weatherCode: "2", tempC: 7, feelsLikeC: 5, humidity: 80, windSpeed: 12 };
            Weather.forecast = [{ maxTempC: 9, minTempC: 3 }];
            const now = new Date();
            const hourly = [];
            for (let i = 0; i < 8; i++) {
                const at = new Date(now.getTime() + i * 3600000);
                at.setMinutes(0, 0, 0);
                hourly.push({
                    tempC: 7 + [0, 1, 1, 2, 1, 0, -1, -1][i],
                    icon: ["partly_cloudy_day", "cloud", "cloud", "rainy", "rainy", "cloud", "partly_cloudy_night", "clear_night"][i],
                    precipChance: [5, 10, 20, 60, 70, 30, 10, 5][i],
                    timestamp: Qt.formatDateTime(at, "yyyy-MM-ddThh:mm")
                });
            }
            Weather.hourlyForecast = hourly;

            // The native foreground check walks to this object name.
            check(owner.objectName === "caelestia-lock-surface", "lock surface object name changed");
            check(secondary.objectName === "caelestia-lock-surface", "secondary surface object name changed");

            // The intro fades the backdrop in; an opaque base layer under it
            // keeps the desktop hidden from its first frame on every monitor.
            for (const surface of [owner, secondary]) {
                surface.playIntro();
                check(surface.backdrop.opacity < 1, "intro did not restart the backdrop fade");
                check(surface.baseLayer.parent === surface && surface.baseLayer.visible
                    && surface.baseLayer.opacity === 1 && surface.baseLayer.color.a === 1,
                    "lock base layer is not opaque at the start of the intro");
                check(surface.baseLayer.width === surface.width && surface.baseLayer.height === surface.height,
                    "lock base layer does not cover the surface");
            }
            waitFor(() => owner.backdrop.opacity === 1 && secondary.backdrop.opacity === 1, "backdrop fade did not finish");
            check(editor.echoMode === TextInput.Password, "password editor does not mask input");
            check(editor.enabled, "owner password editor is disabled while idle");
            check(!secondary.password.enabled, "secondary monitor accepts password input");
            check(!secondary.password.activeFocusOnTab, "secondary monitor takes tab focus");

            // An offscreen window is never active, so this checks the focus
            // request rather than activeFocus.
            owner.focusPassword();
            check(editor.focus, "owner password editor did not take focus");
            secondary.focusPassword();
            check(!secondary.password.focus, "secondary monitor took password focus");
            checkInfoCards();
            shot("idle");

            // Typing: the editor holds the text, the surface never shows it.
            editor.text = "hunter22";
            check(editor.displayText !== "hunter22", "typed password is displayed in clear text");
            shot("typing");

            // Enter goes through the same CaelestiaLock.submitPassword path.
            editor.accepted();
            check(CaelestiaLock.submissions.length === 1 && CaelestiaLock.submissions[0] === "hunter22", "Enter did not submit the typed password once");
            check(editor.text === "", "password was not cleared on submit");
            check(!editor.enabled, "password editor accepts input while verifying");
            shot("checking");

            editor.accepted();
            check(CaelestiaLock.submissions.length === 1, "an empty or busy editor submitted again");

            // Wrong password: the error appears and input stays blocked while
            // the service backoff runs.
            CaelestiaLock.failVerification();
            shot("wrong-password");
            check(!editor.enabled, "password editor accepts input during backoff");

            CaelestiaLock.inputBusy = false;
            waitFor(() => editor.enabled, "password editor stayed disabled after backoff");

            checkMissingSources();
            check(editor.focus, "an info card took focus from the password field");

            console.log("CAELESTIA_LOCK_SURFACE_PASS " + JSON.stringify({
                assertions: assertions,
                screenshots: shots,
                size: `${surfaceWidth}x${surfaceHeight}`
            }));
            Qt.quit();
        } catch (error) {
            console.log("CAELESTIA_LOCK_SURFACE_FAIL " + error);
            Qt.exit(1);
        }
    }

    // Every card shows live data from its service; none shows placeholder text.
    function checkInfoCards(): void {
        const fetch = find(owner, "lock-fetch");
        check(fetch && fetch.visible, "fetch card missing");
        const lines = fetch.lines.join("\n");
        for (const expected of ["OS  : Windows 11 Pro", "BLD : 26300.7309", "HOST: caelestia-pc", "USER: caelestia", "UP  : 3h 12m", "SH  : caelestia 0.7.62"])
            check(lines.includes(expected), "fetch card lacks " + expected + " in " + lines);

        const media = find(owner, "lock-media");
        check(media && media.visible, "media card hidden with an active player");
        check(find(media, "lock-media-title").text === "Midnight City", "media title not shown");
        check(find(media, "lock-media-artist").text === "M83", "media artist not shown");
        check(find(media, "lock-media-progress").visible && Math.abs(media.progress - 83 / 244) < 0.001, "media progress not shown");

        const weather = find(owner, "lock-weather");
        check(weather && weather.visible && find(weather, "lock-weather-temp").text.length > 0, "weather card missing");

        const resources = find(owner, "lock-resources");
        check(resources && resources.visible, "resources card missing");
        for (const name of ["cpu", "memory", "gpu", "storage"])
            check(find(resources, "lock-resource-" + name)?.visible, name + " gauge hidden");
        check(find(resources, "lock-resource-cpu").value === "23%", "cpu gauge value wrong");
        check(find(resources, "lock-resource-memory").value === Strings.percentOne(Memory.percentage), "memory gauge value wrong");

        const dock = find(owner, "lock-notifications");
        check(dock && dock.visible, "notification dock missing");
        check(find(dock, "lock-notif-header").text === "4 notifications", "notification count wrong");
        const list = find(dock, "lock-notif-list");
        check(list.count === 3, "notifications not grouped by app: " + list.count);
        const dockText = texts(dock, []).join("\n");
        for (const expected of ["Discord", "Alex", "Outlook", "Weekly sync moved", "Caelestia"])
            check(dockText.includes(expected), "notification dock lacks " + expected);
        check(Notifs.list.every(n => n.locks > 0), "shown notifications were not locked against removal");
        check(Notifs.closeCalls.length === 0, "the lock dismissed a notification");

        const all = texts(owner, []).join("\n");
        for (const placeholder of ["Unknown track", "Unknown artist", "Unlock for notifications", "No notifications"])
            check(!all.includes(placeholder), "placeholder text shown: " + placeholder);

        check(Players.presses.length === 0, "a media control fired without a press");
    }

    // A source Windows does not report hides its row instead of a placeholder.
    function checkMissingSources(): void {
        const resources = find(owner, "lock-resources");
        Gpu.gpu = null;
        check(!find(resources, "lock-resource-gpu").visible, "gpu gauge shown without GPU data");
        Gpu.gpu = { name: "Fixture GPU" };

        const media = find(owner, "lock-media");
        const fetch = find(owner, "lock-fetch");
        const player = Players.active;
        Players.active = null;
        check(!media.visible, "media card shown without a player");
        Players.active = player;

        SysInfo.hostname = "";
        check(!fetch.lines.some(line => line.startsWith("HOST")), "empty host name left a placeholder row");
        SysInfo.hostname = "caelestia-pc";
    }

    Timer {
        interval: 500
        running: true
        onTriggered: root.run()
    }
}
