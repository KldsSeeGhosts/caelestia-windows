import QtQuick
import QtTest
import Caelestia.Config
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
                root.check(!nav.results.some(item => item.pageIndex === 5), "placeholder hidden");
                nav.query = "scrolling";
                root.check(nav.results.some(item => item.pageIndex === 7), "search finds Scrolling");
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
