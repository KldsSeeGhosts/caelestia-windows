import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia
import Caelestia.Config
import qs.components
import qs.services
import qs.modules.nexus
import qs.modules.nexus.pages as Pages
import qs.modules.utilities.cards as Cards
import qs.modules.bar.popouts as Popouts

// Offscreen only. Drives the staged bar network popout, Nexus Network page and
// utilities Wi-Fi toggle against the fake backend in
// windows/tests/fakes/wifi-radio, which replaces services/NativeNetworkBackend.qml.
// Nothing reaches a WLAN handle, a radio, Windows Settings or a credential:
// every write is counted by the fake. The runner sets the network observation
// and controls opt-ins for this process only.
ShellRoot {
    id: root

    settings.watchFiles: false

    Config.screen: Quickshell.screens[0]?.name ?? ""
    Tokens.screen: Quickshell.screens[0]?.name ?? ""

    property int assertions: 0
    property int step: 0
    property var report: ({})
    readonly property string shotDir: Quickshell.env("CAELESTIA_WIFI_RADIO_SCREENSHOTS") ?? ""
    readonly property var fake: Nmcli.backend

    WindowsFonts {}

    FontLoader {
        source: Quickshell.shellPath("assets/google-sans-flex/GoogleSansFlex-VariableFont_GRAD,ROND,opsz,slnt,wdth,wght.ttf")
    }
    FontLoader { source: Quickshell.shellPath("assets/material-symbols-rounded/MaterialSymbolsRounded.ttf") }

    ScreenState {
        id: screenState

        modelData: Quickshell.screens[0] ?? null
        session: false
    }

    NexusState {
        id: nexusState
    }

    FloatingWindow {
        id: host

        visible: true
        implicitWidth: 1000
        implicitHeight: 760
        color: Colours.palette.m3surfaceContainer
        contentItem.Config.screen: Quickshell.screens[0]?.name ?? ""
        contentItem.Tokens.screen: Quickshell.screens[0]?.name ?? ""

        Rectangle {
            id: popoutHost

            x: 0
            y: 0
            width: 400
            height: 520
            color: Colours.palette.m3surfaceContainer

            Popouts.Wrapper {
                id: popouts

                screen: Quickshell.screens[0]
                offsetScale: 0
                focusWindow: null
            }
        }

        Rectangle {
            id: utilitiesHost

            x: 0
            y: 540
            width: 400
            height: 200
            color: Colours.palette.m3surface

            Cards.Toggles {
                id: toggles

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Tokens.padding.large
                screenState: screenState
                popouts: popouts
            }
        }

        Rectangle {
            id: nexusHost

            x: 420
            y: 0
            width: 560
            height: 740
            color: Colours.palette.m3surface

            Pages.NetworkPage {
                id: page

                anchors.fill: parent
                nState: nexusState
            }
        }
    }

    function check(value, message): void {
        assertions++;
        if (!value)
            throw new Error(message);
    }

    function find(item, predicate): var {
        for (const child of item?.children ?? []) {
            if (predicate(child))
                return child;
            const found = root.find(child, predicate);
            if (found)
                return found;
        }
        return null;
    }

    function popoutSwitch(): var {
        return root.find(popouts.current, c => c?.toString().startsWith("StyledSwitch"));
    }
    function popoutStatus(): var {
        return root.find(popouts.current, c => c?.text === popouts.current.statusText
            && c.visible && typeof c.wrapMode === "number");
    }
    function nexusToggle(): var {
        return root.find(page, c => c?.text === "Wi-Fi" && typeof c.toggle === "function");
    }
    function nexusNote(): var {
        return root.find(page, c => c?.text === page.actionNote && typeof c.wrapMode === "number");
    }
    function recovery(): var {
        return root.find(page, c => c?.text === "Open Windows Wi-Fi settings" && typeof c.activate === "function");
    }
    function wifiQuickToggle(): var {
        return root.find(toggles, c => c?.icon === "wifi" && typeof c.clicked === "function");
    }
    function toastCount(): int {
        return Toaster.toasts.filter(t => t.title === "Wi-Fi unchanged").length;
    }
    function isError(item): bool {
        return Qt.colorEqual(item.color, Colours.palette.m3error);
    }
    // StyledText animates its colour, so colours are checked on the next tick.
    property var colourChecks: []
    function expectColour(item, error, message): void {
        root.colourChecks = [...root.colourChecks, { item, error, message }];
    }
    function runColourChecks(): void {
        const pending = root.colourChecks;
        root.colourChecks = [];
        for (const entry of pending)
            check(root.isError(entry.item) === entry.error, entry.message);
    }

    // The same path StyledSwitch's Enter key and a click take.
    function flip(control): void {
        control.toggle();
        control.toggled();
    }
    function clickQuick(button): void {
        button.internalChecked = !button.internalChecked;
        button.clicked();
    }
    function expectOneDispatch(requests, message): void {
        check(fake.radioRequests === requests, message + ": native requests " + fake.radioRequests);
        check(fake.radioSetterCalls === 0, message + ": older setter used");
        check(fake.wifiSettingsCalls === 0, message + ": Windows Settings opened");
    }

    function fail(error): void {
        console.error("CAELESTIA_WIFI_RADIO_FAIL " + error);
        Qt.exit(1);
    }

    function pass(): void {
        report.assertions = root.assertions;
        console.log("CAELESTIA_WIFI_RADIO_PASS " + JSON.stringify(report));
        Qt.quit();
    }

    // Screenshots are optional evidence; the assertions never depend on them.
    // Colours animate, so a shot is taken on the next idle tick, where nothing
    // else changes before the frame renders.
    property int pendingShots: 0
    property var queuedShots: []
    function shoot(item, name): void {
        if (root.shotDir.length > 0)
            root.queuedShots = [...root.queuedShots, { item, name }];
    }
    function grabQueued(): bool {
        const queued = root.queuedShots;
        root.queuedShots = [];
        for (const shot of queued)
            root.grab(shot.item, shot.name);
        return queued.length > 0;
    }
    function grab(item, name): void {
        const path = root.shotDir + "/" + name + ".png";
        root.pendingShots++;
        const grabbed = item.grabToImage(result => {
            if (!result.saveToFile(path)) {
                root.fail("screenshot save failed: " + path);
                return;
            }
            root.report[name] = path;
            root.pendingShots--;
        });
        if (!grabbed)
            root.fail("offscreen grab was refused: " + name);
    }

    function run(): void {
        runColourChecks();
        if (root.grabQueued())
            return;
        switch (step) {
        case 0:
            check(Quickshell.env("QT_QPA_PLATFORM") === "offscreen", "offscreen is required");
            check(fake?.isWifiRadioFake === true, "the fake backend replaced the native facade");
            check(Nmcli.enabled && Nmcli.controlsEnabled, "fixture opts into observation and controls");
            check(Nmcli.status === "radio-off" && !Nmcli.wifiEnabled, "starts with the radio observed off: " + Nmcli.status);
            check(WindowFactory.windowCount === 0, "no Nexus window at start");
            popouts.currentName = "network";
            popouts.hasCurrent = true;
            break;
        case 1: {
            // --- Bar popout: denied while the radio and list are off -----------
            const toggle = popoutSwitch();
            check(toggle !== null && !toggle.disabled && toggle.checked === false, "popout switch is live and off");
            fake.radioAnswer = { status: "denied", reason: "access-denied" };
            flip(toggle);
            expectOneDispatch(1, "popout denial");
            check(toggle.checked === false, "denied popout switch returns to the observed state");
            check(Nmcli.status === "radio-off" && Nmcli.listHidden, "radio-off list stays hidden");
            const status = popoutStatus();
            check(status !== null && status.text.indexOf("denied access") >= 0, "popout shows the refusal: " + status?.text);
            check(popouts.current.statusIsError, "popout refusal is marked as an error");
            expectColour(status, true, "popout refusal uses the error colour");
            check(toastCount() === 0, "popout refusal adds no toast");
            check(WindowFactory.windowCount === 0, "a refusal opens nothing");
            fake.wifiRadioOn = true;
            check(toggle.checked === true, "popout switch follows a later observed change");
            fake.wifiRadioOn = false;
            check(toggle.checked === false, "popout switch binding survives the refusal");
            shoot(popoutHost, "popout-denied");
            break;
        }
        case 2: {
            // Accepted: neutral and no claim; the switch keeps the observation.
            const toggle = popoutSwitch();
            fake.radioAnswer = { status: "accepted", reason: "" };
            flip(toggle);
            expectOneDispatch(2, "popout accepted");
            check(toggle.checked === false, "accepted popout switch waits for Windows");
            check(!popouts.current.statusIsError, "accepted text is neutral");
            check(Nmcli.lastResult.success === null && !Nmcli.resultFailed, "accepted is unknown, not failed");
            fake.appliesOnAccept = true;
            flip(toggle);
            expectOneDispatch(3, "popout applied");
            check(toggle.checked === true && Nmcli.status === "disconnected", "observed change moves the switch");
            fake.appliesOnAccept = false;
            fake.wifiRadioOn = false;

            // Older runtime: one setter call, unknown result, no toast.
            fake.nativeRequestPresent = false;
            flip(toggle);
            check(fake.radioRequests === 3 && fake.radioSetterCalls === 1 && fake.wifiSettingsCalls === 0,
                "older runtime uses its setter once");
            check(toggle.checked === false && !popouts.current.statusIsError, "older runtime result is neutral");
            expectColour(popoutStatus(), false, "unknown popout result uses the neutral colour");
            fake.nativeRequestPresent = true;
            fake.radioSetterCalls = 0;
            break;
        }
        case 3: {
            // --- Nexus Network: denial, then the explicit recovery -------------
            const toggle = nexusToggle();
            check(toggle !== null && toggle.enabled && !toggle.checked, "Nexus Wi-Fi switch is live and off");
            fake.radioAnswer = { status: "denied", reason: "no-adapter" };
            flip(toggle);
            expectOneDispatch(4, "Nexus denial");
            check(toggle.checked === false, "denied Nexus switch returns to the observed state");
            const note = nexusNote();
            check(note !== null && note.visible && note.text.indexOf("no Wi-Fi adapter") >= 0,
                "radio-off Nexus page still shows the refusal: " + page.actionNote);
            expectColour(note, true, "Nexus refusal uses the error colour");
            const button = recovery();
            check(button !== null && button.visible && !button.disabled, "Nexus offers Windows Wi-Fi settings");
            check(button.activeFocusOnTab && button.Accessible.name === "Open Windows Wi-Fi settings",
                "recovery is keyboard reachable and named");
            check(fake.wifiSettingsCalls === 0 && toastCount() === 0, "recovery is offered, not launched, and no toast");
            shoot(nexusHost, "nexus-denied");
            break;
        }
        case 4: {
            const button = recovery();
            button.activate();
            check(fake.wifiSettingsCalls === 1, "recovery opened Windows Wi-Fi settings once");
            check(!button.visible && !Nmcli.radioRecoveryAvailable, "recovery hides after use");
            check(fake.radioRequests === 4 && fake.radioSetterCalls === 0, "recovery did not resend the radio request");
            fake.wifiSettingsCalls = 0;
            check(!Nmcli.resultFailed, "the Settings result is neutral");

            // Unknown is not an error in Nexus either.
            fake.radioAnswer = { status: "accepted", reason: "" };
            flip(nexusToggle());
            expectOneDispatch(5, "Nexus accepted");
            check(!Nmcli.resultFailed && !recovery().visible, "accepted Nexus note is neutral without recovery");
            expectColour(nexusNote(), false, "accepted Nexus note uses the neutral colour");
            shoot(nexusHost, "nexus-accepted");
            break;
        }
        case 5: {
            // --- Utilities Wi-Fi toggle: one toast per failed click ------------
            const button = wifiQuickToggle();
            check(button !== null && button.enabled && !button.internalChecked, "utilities Wi-Fi toggle is live and off");
            fake.radioAnswer = { status: "denied", reason: "request-failed" };
            clickQuick(button);
            expectOneDispatch(6, "utilities denial");
            check(!button.internalChecked, "denied utilities toggle returns to the observed state");
            check(toastCount() === 1, "a failed utilities click toasts once: " + toastCount());
            fake.radioAnswer = { status: "accepted", reason: "" };
            clickQuick(button);
            expectOneDispatch(7, "utilities accepted");
            check(toastCount() === 1 && !button.internalChecked, "accepted utilities click adds no toast");
            fake.radioAnswer = { status: "weird" };
            clickQuick(button);
            expectOneDispatch(8, "utilities malformed");
            check(toastCount() === 2, "a malformed answer is a failure toast, sent once");
            fake.wifiRadioOn = true;
            check(button.internalChecked, "utilities toggle follows a later observed change");
            fake.wifiRadioOn = false;
            shoot(utilitiesHost, "utilities-toggle");
            break;
        }
        case 6: {
            // --- Controls off: every surface disabled, nothing dispatched -----
            Nmcli.controlsEnabled = false;
            check(popoutSwitch().disabled && !nexusToggle().enabled && !wifiQuickToggle().enabled,
                "controls off disables all three Wi-Fi controls");
            Nmcli.enableWifi(true);
            check(fake.radioRequests === 8 && fake.radioSetterCalls === 0, "controls off dispatches nothing");
            Nmcli.controlsEnabled = true;

            // --- Existing route: Open settings goes to Nexus, not Windows ------
            fake.radioAnswer = { status: "denied", reason: "access-denied" };
            flip(popoutSwitch());
            const open = root.find(popouts.current, c => c?.label?.text === "Open settings" && typeof c.clicked === "function");
            check(open !== null && open.visible, "popout keeps Open settings");
            open.clicked();
            break;
        }
        case 7: {
            check(!popouts.hasCurrent && WindowFactory.windowCount === 1, "Open settings opens one Nexus window");
            const win = WindowFactory.activeWindow();
            check(win.pageIdx === 1 && win.title.endsWith("Network"), "Nexus opens on Network: " + win.title);
            check(fake.wifiSettingsCalls === 0, "Open settings did not open Windows Settings");
            report.dispatches = fake.radioRequests;
            WindowFactory.closeAll();
            break;
        }
        case 8:
            check(WindowFactory.windowCount === 0, "close releases the factory registry");
            check(root.pendingShots === 0, "every screenshot was saved");
            driver.stop();
            pass();
            return;
        }
        step++;
    }

    Timer {
        id: driver

        interval: 400
        repeat: true
        running: true
        onTriggered: {
            try {
                root.run();
            } catch (error) {
                stop();
                root.fail(error);
            }
        }
    }
}
