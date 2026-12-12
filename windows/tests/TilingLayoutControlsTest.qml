pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtTest
import Caelestia.Config
import Quickshell.Windows as NativeWindows
import qs.services
import qs.modules.nexus.pages as NexusPages

// Offscreen end-to-end integration test driving the real WindowManagementPage,
// real Tiling.qml facade, real TilingService.qml, and real NativeTilingBackend.qml
// over synthetic recording Quickshell/GlobalConfig fakes. No real desktop window,
// input hook, process, or user profile is touched.
Window {
    id: root

    width: 800
    height: 1200
    visible: true

    property int assertions: 0
    property var steps: []
    property int stepIndex: 0

    NexusPages.WindowManagementPage {
        id: page

        anchors.fill: parent
    }

    TestCase {
        id: input

        when: false
    }

    function check(condition, message): void {
        assertions++;
        if (!condition)
            throw new Error(message);
    }

    function checkEqual(actual, expected, message): void {
        assertions++;
        if (actual !== expected) {
            throw new Error(message + " (got " + JSON.stringify(actual)
                + ", expected " + JSON.stringify(expected) + ")");
        }
    }

    function checkJson(actual, expected, message): void {
        assertions++;
        if (JSON.stringify(actual) !== JSON.stringify(expected)) {
            throw new Error(message + " (got " + JSON.stringify(actual)
                + ", expected " + JSON.stringify(expected) + ")");
        }
    }

    function find(item, name): var {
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

    function sendKey(item, key): void {
        item.forceActiveFocus();
        check(item.activeFocus, item.objectName + " took keyboard focus");
        input.keyClick(key);
    }

    function run(): void {
        const enabledToggle = find(page, "tilingEnabledToggle");
        const modeSelect = find(page, "tilingModeSelect");
        const layoutSelect = find(page, "tilingLayoutSelect");
        const masterOrientationSelect = find(page, "tilingMasterOrientationSelect");
        const masterFactorStepper = find(page, "tilingMasterFactorStepper");
        const scrollingWidthStepper = find(page, "tilingScrollingColumnWidthStepper");
        const scrollingCenterSelect = find(page, "tilingScrollingCenterSelect");

        check(enabledToggle !== null, "tilingEnabledToggle present");
        check(modeSelect !== null, "tilingModeSelect present");
        check(layoutSelect !== null, "tilingLayoutSelect present");
        check(masterOrientationSelect !== null, "tilingMasterOrientationSelect present");
        check(masterFactorStepper !== null, "tilingMasterFactorStepper present");
        check(scrollingWidthStepper !== null, "tilingScrollingColumnWidthStepper present");
        check(scrollingCenterSelect !== null, "tilingScrollingCenterSelect present");

        // 1. Disabled default state: never loads NativeTilingBackend or constructs Tiling singleton.
        checkEqual(Tiling.mode, "off", "starts disabled");
        check(!Tiling.nativeRequested, "off never requests native loader");
        check(!Tiling.backendLoaded, "off never constructs NativeTilingBackend");
        check(!NativeWindows.Hotkeys.tilingSingletonConstructed,
            "off never constructs native Tiling singleton");
        checkEqual(NativeWindows.SuperDrag.writes.length, 0, "off performs zero SuperDrag writes");
        check(!modeSelect.enabled && !layoutSelect.enabled, "selectors disabled while tiling off");
        check(!layoutSelect.activeFocusOnTab, "disabled layout selector stays out of Tab order");
        checkEqual(page.tilingLayout, "dwindle", "default UI layout is dwindle");
        check(!masterOrientationSelect.visible && !masterFactorStepper.visible,
            "master controls hidden in dwindle");
        check(!scrollingWidthStepper.visible && !scrollingCenterSelect.visible,
            "scrolling controls hidden in dwindle");

        // Editing layout in shell.json while disabled still never constructs native Tiling singleton.
        GlobalConfig.windows = {
            tiling: { enabled: false, mode: "observe", layout: "scrolling", scrollingColumnWidth: 0.4 }
        };
        check(!Tiling.backendLoaded && !NativeWindows.Hotkeys.tilingSingletonConstructed,
            "layout config edits while disabled never construct native Tiling singleton");
        checkEqual(page.tilingLayout, "scrolling", "disabled UI still reflects saved layout");
        check(scrollingWidthStepper.visible && !scrollingWidthStepper.enabled,
            "disabled UI shows scrolling controls dimmed/disabled");

        // Pre-seed simulated saved runtime layout on fake native singleton (as restored from tiling-layout.json).
        NativeWindows.Tiling.seedSaved({
            layout: "scrolling",
            masterFactor: 0.62,
            masterOrientation: "top",
            scrollingColumnWidth: 0.67,
            scrollingCenter: "always"
        });
        NativeWindows.Tiling.clearWrites();

        // 2. Existing profile with rules and NO layout keys enables Observe mode without clobbering saved layout.
        GlobalConfig.windows = {
            restartFrozenShell: true,
            focusFollowsMouse: { enabled: true, delay: 150, raise: false },
            tiling: {
                enabled: true,
                mode: "observe",
                gapsIn: 6,
                gapsOut: 12,
                singleWindowGapsOut: 20,
                borderColours: true,
                include: ["exe:notepad.exe", "exe:wt.exe"],
                exclude: ["title:*Private*"],
                float: ["title:*Dialog*"],
                monitors: { "\\\\.\\DISPLAY2": false }
            }
        };
        check(Tiling.backendLoaded, "observe loads NativeTilingBackend");
        checkEqual(Tiling.status, "observing", "observe stays observing");
        checkEqual(NativeWindows.Tiling.enabled, false, "observe never enables native tiler");
        checkEqual(NativeWindows.SuperDrag.enabled, false, "observe keeps SuperDrag disabled");
        checkEqual(NativeWindows.Tiling.layout, "scrolling", "unspecified profile preserves saved scrolling layout");
        checkEqual(NativeWindows.Tiling.scrollingColumnWidth, 0.67, "unspecified profile preserves saved column width");
        checkEqual(NativeWindows.Tiling.scrollingCenter, "always", "unspecified profile preserves saved center mode");
        checkEqual(page.tilingLayout, "scrolling", "UI projects restored scrolling layout");
        check(scrollingWidthStepper.visible && scrollingCenterSelect.visible,
            "scrolling controls appear for restored scrolling layout");
        check(!masterOrientationSelect.visible && !masterFactorStepper.visible,
            "master controls stay hidden in scrolling layout");
        checkEqual(scrollingWidthStepper.value, 67, "column width stepper shows restored percentage");
        checkEqual(scrollingCenterSelect.active.text, "Always", "centering selector shows restored value");
        check(layoutSelect.activeFocusOnTab, "enabled layout selector joins Tab chain");
        checkEqual(layoutSelect.Accessible.role, Accessible.ComboBox, "layout selector exposes ComboBox role");
        checkEqual(layoutSelect.Accessible.name, "Layout", "layout selector exposes accessible name");

        // 3. Switch Mode to Interactive via keyboard and verify live enable + SuperDrag sync.
        NativeWindows.Tiling.clearWrites();
        sendKey(modeSelect, Qt.Key_Right);
        checkEqual(GlobalConfig.windows.tiling.mode, "interactive", "keyboard switched mode to interactive");
        checkEqual(Tiling.status, "tiling", "interactive enabled live with non-empty allowlist");
        checkEqual(NativeWindows.Tiling.enabled, true, "native tiler enabled");
        checkEqual(NativeWindows.SuperDrag.enabled, true, "SuperDrag followed accepted native enable");
        checkEqual(NativeWindows.Tiling.layout, "scrolling", "enabling kept saved scrolling layout");

        // 4. Live layout switch: Scrolling -> Dwindle -> Master -> Scrolling via keyboard + pointer.
        NativeWindows.Tiling.clearWrites();
        sendKey(layoutSelect, Qt.Key_Home);
        checkEqual(GlobalConfig.windows.tiling.layout, "dwindle", "Home key picked dwindle");
        checkEqual(NativeWindows.Tiling.layout, "dwindle", "dwindle applied live to native tiler");
        checkEqual(NativeWindows.Tiling.disableCount, 0, "layout switch never stops running session");
        checkJson(NativeWindows.Tiling.writes.map(w => w.field), ["layout"],
            "switching layout writes only Tiling.layout incrementally");
        check(!masterOrientationSelect.visible && !masterFactorStepper.visible,
            "master controls hide in dwindle");
        check(!scrollingWidthStepper.visible && !scrollingCenterSelect.visible,
            "scrolling controls hide in dwindle");

        // Step to Master with Right arrow, then adjust Master side & Master size.
        NativeWindows.Tiling.clearWrites();
        sendKey(layoutSelect, Qt.Key_Right);
        checkEqual(GlobalConfig.windows.tiling.layout, "master", "Right key stepped to master");
        checkEqual(NativeWindows.Tiling.layout, "master", "master applied live");
        check(masterOrientationSelect.visible && masterFactorStepper.visible,
            "master controls appear in master layout");
        check(!scrollingWidthStepper.visible && !scrollingCenterSelect.visible,
            "scrolling controls stay hidden in master layout");

        // Pointer selection on Master side (also verifies active binding survives Menu.onClicked).
        NativeWindows.Tiling.clearWrites();
        masterOrientationSelect.active = page.masterOrientationItems[4]; // simulate Menu.onClicked direct assign
        masterOrientationSelect.selected(page.masterOrientationItems[4]); // Center
        checkEqual(GlobalConfig.windows.tiling.masterOrientation, "center", "pointer picked center orientation");
        checkEqual(NativeWindows.Tiling.masterOrientation, "center", "center orientation applied live");
        checkEqual(NativeWindows.Tiling.disableCount, 0, "orientation change never stops session");

        NativeWindows.Tiling.clearWrites();
        masterFactorStepper.moved(65);
        checkEqual(GlobalConfig.windows.tiling.masterFactor, 0.65, "master size persisted as 0.65");
        checkEqual(NativeWindows.Tiling.masterFactor, 0.65, "masterFactor applied live");
        checkJson(NativeWindows.Tiling.writes.map(w => w.field), ["masterFactor"],
            "master size writes only masterFactor incrementally");

        // Step to Scrolling with End key, then adjust Column width & Column centering.
        NativeWindows.Tiling.clearWrites();
        sendKey(layoutSelect, Qt.Key_End);
        checkEqual(GlobalConfig.windows.tiling.layout, "scrolling", "End key picked scrolling");
        checkEqual(NativeWindows.Tiling.layout, "scrolling", "scrolling applied live");
        check(scrollingWidthStepper.visible && scrollingCenterSelect.visible,
            "scrolling controls appear in scrolling layout");
        check(!masterOrientationSelect.visible && !masterFactorStepper.visible,
            "master controls hide in scrolling layout");

        NativeWindows.Tiling.clearWrites();
        scrollingWidthStepper.moved(35);
        checkEqual(GlobalConfig.windows.tiling.scrollingColumnWidth, 0.35, "column width persisted as 0.35");
        checkEqual(NativeWindows.Tiling.scrollingColumnWidth, 0.35, "scrollingColumnWidth applied live");
        checkJson(NativeWindows.Tiling.writes.map(w => w.field), ["scrollingColumnWidth"],
            "column width writes only scrollingColumnWidth incrementally");

        NativeWindows.Tiling.clearWrites();
        sendKey(scrollingCenterSelect, Qt.Key_End);
        checkEqual(GlobalConfig.windows.tiling.scrollingCenter, "never", "End key picked never centering");
        checkEqual(NativeWindows.Tiling.scrollingCenter, "never", "scrollingCenter never applied live");
        sendKey(scrollingCenterSelect, Qt.Key_Home);
        checkEqual(GlobalConfig.windows.tiling.scrollingCenter, "overflow", "Home key picked overflow centering");
        checkEqual(NativeWindows.Tiling.scrollingCenter, "overflow", "scrollingCenter overflow applied live");
        checkEqual(NativeWindows.Tiling.disableCount, 0, "scrolling edits never stop session");

        // Sibling profile keys and unrelated settings remain completely intact.
        checkJson(GlobalConfig.windows.tiling.include, ["exe:notepad.exe", "exe:wt.exe"], "include preserved");
        checkJson(GlobalConfig.windows.tiling.exclude, ["title:*Private*"], "exclude preserved");
        checkJson(GlobalConfig.windows.tiling.float, ["title:*Dialog*"], "float preserved");
        checkEqual(GlobalConfig.windows.tiling.monitors["\\\\.\\DISPLAY2"], false, "monitors preserved");
        checkEqual(GlobalConfig.windows.tiling.gapsIn, 6, "gapsIn preserved");
        checkEqual(GlobalConfig.windows.restartFrozenShell, true, "unrelated windows key preserved");
        checkEqual(GlobalConfig.windows.focusFollowsMouse.delay, 150, "focusFollowsMouse preserved");

        // 5. External shell.json reload with invalid values + rebinding verification.
        GlobalConfig.windows = Object.assign({}, GlobalConfig.windows, {
            tiling: Object.assign({}, GlobalConfig.windows.tiling, {
                layout: "invalid-value",
                masterOrientation: "sideways",
                masterFactor: 9.0,
                scrollingColumnWidth: -3.0,
                scrollingCenter: "on-overflow"
            })
        });
        checkEqual(page.tilingLayout, "dwindle", "invalid layout normalizes to dwindle in UI");
        checkEqual(layoutSelect.active.text, "Dwindle", "layout selector active stayed bound after pointer click");
        checkEqual(page.masterOrientation, "left", "invalid masterOrientation normalizes to left in UI");
        checkEqual(masterOrientationSelect.active.text, "Left",
            "masterOrientation selector active stayed bound after pointer click");
        checkEqual(page.masterFactor, 0.95, "out-of-range masterFactor clamps to 0.95");
        checkEqual(page.scrollingColumnWidth, 0.1, "out-of-range scrollingColumnWidth clamps to 0.1");
        checkEqual(page.scrollingCenter, "overflow", "on-overflow alias normalizes to overflow in UI");
        checkEqual(NativeWindows.Tiling.layout, "dwindle", "invalid layout propagated fallback to native tiler");

        // 6. Responsive narrow layout check (380px width) with Scrolling visible.
        GlobalConfig.windows = Object.assign({}, GlobalConfig.windows, {
            tiling: Object.assign({}, GlobalConfig.windows.tiling, {
                layout: "scrolling",
                scrollingColumnWidth: 0.5,
                scrollingCenter: "overflow"
            })
        });
        root.width = 380;
        Qt.callLater(() => {
            try {
                check(page.cappedWidth <= 380, "cappedWidth respects narrow viewport: " + page.cappedWidth);
                for (const row of [enabledToggle, modeSelect, layoutSelect,
                    scrollingWidthStepper, scrollingCenterSelect]) {
                    check(row.visible, row.objectName + " visible at narrow width");
                    check(row.width > 0 && row.width <= page.cappedWidth + 1,
                        row.objectName + " fits narrow viewport: " + row.width + " vs " + page.cappedWidth);
                    check(row.height > 0, row.objectName + " has positive height: " + row.height);
                }

                // 7. Turning Tiling off stops native tiler, clears SuperDrag, and unloads backend.
                enabledToggle.checked = false;
                enabledToggle.toggled();
                checkEqual(GlobalConfig.windows.tiling.enabled, false, "toggle off persisted");
                checkEqual(Tiling.mode, "off", "service switched off");
                check(!Tiling.backendLoaded, "off unloaded NativeTilingBackend");
                checkEqual(NativeWindows.Tiling.enabled, false, "native tiler disabled");
                checkEqual(NativeWindows.SuperDrag.enabled, false, "SuperDrag disabled");

                console.log("CAELESTIA_TILING_LAYOUT_CONTROLS_PASS " + JSON.stringify({
                    assertions: root.assertions
                }));
                Qt.quit();
            } catch (error) {
                console.error("CAELESTIA_TILING_LAYOUT_CONTROLS_FAIL " + error.message);
                Qt.exit(1);
            }
        });
    }

    Component.onCompleted: Qt.callLater(() => {
        try {
            root.run();
        } catch (error) {
            console.error("CAELESTIA_TILING_LAYOUT_CONTROLS_FAIL " + error.message);
            Qt.exit(1);
        }
    })
}
