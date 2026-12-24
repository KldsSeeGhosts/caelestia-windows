import QtQuick
import Quickshell
import Caelestia.Config
import qs.components
import qs.services
import qs.modules.nexus
import qs.modules.bar.popouts as Popouts

// Offscreen only. Drives the production bar popout Wrapper, its Content and
// the staged Windows network and Bluetooth adapters. Open settings must reach
// Nexus through upstream's detachRequested and WindowFactory, close the
// popout, and never start Windows Settings. The fixture clears the live
// environment, so the network facade is read-only and the Bluetooth facade
// keeps its native observation off: no device, radio or credential is touched.
ShellRoot {
    id: root

    settings.watchFiles: false

    Config.screen: Quickshell.screens[0]?.name ?? ""
    Tokens.screen: Quickshell.screens[0]?.name ?? ""

    property int assertions: 0
    property int step: 0
    property var report: ({})
    readonly property string screenshot: Quickshell.env("CAELESTIA_POPOUT_SETTINGS_SCREENSHOT") ?? ""

    WindowsFonts {}

    FontLoader {
        source: Quickshell.shellPath("assets/google-sans-flex/GoogleSansFlex-VariableFont_GRAD,ROND,opsz,slnt,wdth,wght.ttf")
    }
    FontLoader { source: Quickshell.shellPath("assets/material-symbols-rounded/MaterialSymbolsRounded.ttf") }

    FloatingWindow {
        id: host

        visible: true
        implicitWidth: 420
        implicitHeight: 560
        color: Colours.palette.m3surfaceContainer
        contentItem.Config.screen: Quickshell.screens[0]?.name ?? ""
        contentItem.Tokens.screen: Quickshell.screens[0]?.name ?? ""

        Popouts.Wrapper {
            id: popouts

            screen: Quickshell.screens[0]
            offsetScale: 0
            focusWindow: null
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

    function settingsButton(item): var {
        return root.find(item, c => c?.label?.text === "Open settings" && typeof c.clicked === "function");
    }

    function open(name): void {
        popouts.currentName = name;
        popouts.hasCurrent = true;
    }

    function fail(error): void {
        console.error("CAELESTIA_POPOUT_SETTINGS_FAIL " + error);
        Qt.exit(1);
    }

    function pass(): void {
        report.assertions = root.assertions;
        console.log("CAELESTIA_POPOUT_SETTINGS_PASS " + JSON.stringify(report));
        Qt.quit();
    }

    function run(): void {
        const screen = Quickshell.screens[0];
        switch (step) {
        case 0:
            check(Quickshell.env("QT_QPA_PLATFORM") === "offscreen", "offscreen is required");
            check(Quickshell.env("CAELESTIA_WINDOWS_BLUETOOTH") !== "1", "native Bluetooth observation stays off");
            check(!Nmcli.controlsEnabled, "network facade is read-only");
            check(WindowFactory.windowCount === 0, "no Nexus window before the click");
            open("network");
            break;
        case 1: {
            const net = popouts.current;
            check(net !== null && net.view === "wireless", "network popout opens on the wireless view");
            check(net.settingsEnabled === true, "Windows adapter enables Open settings");
            check(net.controlsEnabled === false, "read-only network controls stay disabled");
            const toggle = root.find(net, c => c?.toString().startsWith("StyledSwitch"));
            check(toggle !== null && toggle.disabled === true, "Wi-Fi toggle stays disabled while read-only");
            const button = settingsButton(net);
            check(button !== null && button.visible, "wireless view shows Open settings");
            check(!button.disabled, "Open settings is navigation, not a gated control");
            check(button.icon === "settings", "uses the audio popout's settings icon");
            // Overflow on a small screen: the button stays inside the fixed
            // popout width without eliding its label, and the whole popout fits
            // the offscreen screen with room for the bar.
            check(Math.abs(net.width - Tokens.sizes.bar.networkWidth) < 0.5, "popout keeps the token width");
            check(button.x >= 0 && button.x + button.width <= net.width + 0.5, "button fits the popout width");
            check(button.label.implicitWidth <= button.width - 2 * button.horizontalPadding + 0.5, "label is not clipped");
            check(popouts.implicitHeight > 0 && popouts.implicitHeight <= screen.height / 2, "popout fits half a small screen");
            report.screen = `${screen.width}x${screen.height}`;
            report.wirelessPopout = `${Math.round(popouts.implicitWidth)}x${Math.round(popouts.implicitHeight)}`;
            report.button = `${Math.round(button.width)}x${Math.round(button.height)}`;
            net.view = "ethernet";
            break;
        }
        case 2: {
            const net = popouts.current;
            const button = settingsButton(net);
            check(net.view === "ethernet" && button !== null && button.visible, "wired view shows Open settings");
            check(button.x + button.width <= net.width + 0.5, "wired button fits the popout width");
            check(popouts.implicitHeight <= screen.height / 2, "wired popout fits half a small screen");
            report.wiredPopout = `${Math.round(popouts.implicitWidth)}x${Math.round(popouts.implicitHeight)}`;
            if (root.screenshot.length > 0) {
                net.view = "wireless";
                step = 50;
                return;
            }
            button.clicked();
            break;
        }
        case 3: {
            check(!popouts.hasCurrent, "Open settings closes the network popout");
            check(!popouts.isDetached, "no in-overlay detached state is left behind");
            check(WindowFactory.windowCount === 1, "Open settings opens one Nexus window");
            const win = WindowFactory.activeWindow();
            check(win.pageIdx === 1 && win.title.endsWith("Network"), "Nexus opens on Network: " + win.title);
            report.networkTitle = win.title;
            WindowFactory.closeAll();
            open("bluetooth");
            break;
        }
        case 4: {
            const bt = popouts.current;
            check(bt !== null, "Bluetooth popout adapter loads");
            check(settingsButton(bt) === null, "disabled observation constructs no Bluetooth content");
            check(WindowFactory.windowCount === 0, "previous Nexus window closed");
            // Same signal the Bluetooth content's Open settings button emits.
            popouts.content.item.popouts.detachRequested("bluetooth");
            break;
        }
        case 5: {
            check(!popouts.hasCurrent, "Bluetooth settings closes the popout");
            check(WindowFactory.windowCount === 1, "Bluetooth settings opens one Nexus window");
            const win = WindowFactory.activeWindow();
            check(win.pageIdx === 2 && win.title.endsWith("Connected devices"), "Nexus opens on Connected devices: " + win.title);
            report.bluetoothTitle = win.title;
            open("audio");
            break;
        }
        case 6: {
            const audio = popouts.current;
            const button = settingsButton(audio);
            check(button !== null && button.visible, "audio popout keeps its Open settings");
            button.clicked();
            break;
        }
        case 7: {
            check(!popouts.hasCurrent, "audio settings closes the popout");
            check(WindowFactory.windowCount === 1, "an open Nexus window is reused");
            check(WindowFactory.activeWindow().title.endsWith("Audio"), "reused window moves to Audio");
            WindowFactory.closeAll();
            break;
        }
        case 8:
            check(WindowFactory.windowCount === 0, "close releases the factory registry");
            driver.stop();
            pass();
            return;
        case 50:
            break;
        case 51: {
            driver.stop();
            const grabbed = popouts.grabToImage(result => {
                if (!result.saveToFile(root.screenshot)) {
                    root.fail("screenshot save failed");
                    return;
                }
                root.report.screenshot = root.screenshot;
                root.pass();
            });
            check(grabbed, "offscreen grab was refused");
            return;
        }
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
