// Launcher model generation check (#198).
//
// Runs the staged production launcher offscreen with a fake app catalog and
// the real Actions service. It types a mode change and activates before the
// delegate transition finishes, and records one row per scenario. Each row
// checks that the activation reaches only the handler for the rows the
// requested query presents: no TypeError, no stale app launch, no action
// record passed to the app launcher, and exactly one intended activation.
//
// Nothing here starts an elevated process, applies a wallpaper or writes the
// clipboard: the catalog is a recording fake, elevation runs only where the
// list must refuse it, and the fixture has no live wallpaper or calculator
// controls.
import QtQuick
import QtTest
import Quickshell
import Caelestia.Config
import qs.components
import qs.services
import qs.modules.launcher
import qs.modules.launcher.services

ShellRoot {
    id: root

    settings.watchFiles: false

    Config.screen: screenState.modelData?.name ?? ""
    Tokens.screen: screenState.modelData?.name ?? ""

    property var input: null
    property int ticks: 0
    property int rows: 0
    property int failures: 0
    property bool busy: false
    property var search: null
    property var contentList: null
    property int calcAutocompletes: 0

    WindowsFonts {}

    FontLoader {
        source: Quickshell.shellPath("assets/google-sans-flex/GoogleSansFlex-VariableFont_GRAD,ROND,opsz,slnt,wdth,wght.ttf")
    }
    FontLoader { source: Quickshell.shellPath("assets/material-symbols-rounded/MaterialSymbolsRounded.ttf") }
    FontLoader { source: Quickshell.shellPath("assets/rubik/Rubik.ttf") }

    ScreenState {
        id: screenState

        modelData: Quickshell.screens[0] ?? null
        session: false
    }

    Item {
        id: dummyPanels

        implicitHeight: 800

        property var dashboard: Item {}
        property var bar: Item {}
        property var popouts: QtObject {
            property bool hasCurrent: false
            property real currentCenter: 0
            property real nonAnimHeight: 0
            property real nonAnimWidth: 0
        }
        property var utilities: Item {}
    }

    readonly property Component entryComponent: Component {
        QtObject {
            property string id
            property string name
            property string comment
            property string genericName
            property string execString
            property var command: []
            property string icon
        }
    }

    QtObject {
        id: catalog

        property var applications: ({ values: [] })
        property bool scanCompleted: false
        property string scanError: ""
        property var executed: []

        function lookup(appId): var {
            for (const entry of applications.values ?? []) {
                if (entry?.id === appId)
                    return entry;
            }
            return null;
        }

        function execute(entry): var {
            executed = executed.concat([entry?.id ?? "<none>"]);
            return true;
        }
    }

    QtObject {
        id: store

        function frequencyFor(id): int {
            return 0;
        }

        function increment(id): int {
            return 1;
        }
    }

    FloatingWindow {
        id: win

        visible: true
        implicitWidth: 630
        implicitHeight: 620
        color: Colours.palette.m3background
        contentItem.Config.screen: screenState.modelData?.name ?? ""

        Content {
            id: content

            screenState: screenState
            panels: dummyPanels
            maxHeight: 600
        }
    }

    readonly property Component inputComponent: Component {
        TestCase { when: false }
    }

    Timer {
        id: driver

        interval: 100
        repeat: true
        running: true
        onTriggered: root.advance()
    }

    function byObjectName(item, name): var {
        for (const child of item?.children ?? []) {
            if (child?.objectName === name)
                return child;
            const found = root.byObjectName(child, name);
            if (found)
                return found;
        }
        return null;
    }

    // The unified view keeps the original list's activation contract. With
    // unifiedSearch off the original list serves every query.
    function appList(): var {
        return root.byObjectName(win.contentItem, "combinedLauncherAppList")
            ?? root.byObjectName(win.contentItem, "launcherUnifiedSearch");
    }

    function row(name, fn): void {
        root.rows++;
        try {
            fn();
            console.log(`CAELESTIA_LAUNCHER_GENERATION_ROW ${name} PASS`);
        } catch (error) {
            root.failures++;
            console.error(`CAELESTIA_LAUNCHER_GENERATION_ROW ${name} FAILED ${error.message}`);
        }
    }

    function check(condition, message): void {
        if (!condition)
            throw new Error(message);
    }

    function settled(): bool {
        if (root.contentList.pendingActivation !== null)
            return false;
        if (!screenState.launcher)
            return true;
        const list = root.appList();
        return root.contentList.presentationCurrent && (!list || list.presentationCurrent)
            && root.contentList.opacity === 1 && (!list || list.opacity === 1);
    }

    // Wait for the presented view to match the request. A closed launcher is
    // settled once no activation is pending.
    function settle(): void {
        for (let waited = 0; !root.settled(); waited += 25) {
            if (waited > 3000) {
                const list = root.appList();
                throw new Error(`the launcher did not settle: open=${screenState.launcher} `
                    + `view=${root.contentList.animState} current=${root.contentList.presentationCurrent} `
                    + `pending=${JSON.stringify(root.contentList.pendingActivation)} state=${list?.state} `
                    + `generation=${list?.presentedGeneration}/${list?.requestedGeneration} `
                    + `presented=${list?.presentedState} presenting=${list?.presenting}`);
            }
            root.input.wait(25);
        }
        root.input.wait(50);
    }

    function click(item): void {
        root.check(item && item.visible && item.width > 0 && item.Window.window,
            `row is not clickable: visible=${item?.visible} width=${item?.width} window=${item?.Window.window}`);
        root.input.mouseClick(item);
    }

    // Open the launcher on a presented query and forget earlier launches.
    function present(text): void {
        screenState.launcher = true;
        root.search.text = text;
        root.settle();
        root.check(root.search.text === text, `search text is "${root.search.text}"`);
        catalog.executed = [];
        root.calcAutocompletes = 0;
        Apps.lastLaunchError = "";
    }

    function launches(): string {
        return catalog.executed.join(",");
    }

    function advance(): void {
        if (root.busy)
            return;
        root.busy = true;
        try {
            if (root.ticks++ < 5)
                return;
            root.input = root.inputComponent.createObject(win.contentItem);
            root.run();
            driver.stop();
            Apps.launchEnabledOverride = null;
            Apps.enabledOverride = null;
            Apps.catalogOverride = null;
            Apps.frequencyStoreOverride = null;
            if (root.failures > 0) {
                console.error(`CAELESTIA_LAUNCHER_GENERATION_FAIL ${root.failures} of ${root.rows} rows`);
                Qt.exit(1);
                return;
            }
            console.log(`CAELESTIA_LAUNCHER_GENERATION_PASS ${root.rows}`);
            Qt.quit();
        } catch (error) {
            driver.stop();
            console.error("CAELESTIA_LAUNCHER_GENERATION_FAIL harness " + error.message);
            Qt.exit(1);
        } finally {
            root.busy = false;
        }
    }

    Connections {
        function onTextChanged(): void {
            if (root.search.text === `${GlobalConfig.launcher.actionPrefix}calc `)
                root.calcAutocompletes++;
        }

        target: root.search
    }

    function run(): void {
        const prefix = GlobalConfig.launcher.actionPrefix;
        catalog.applications = ({ values: [
            root.entryComponent.createObject(root, { id: "fixture.alpha", name: "Alpha Notes", icon: "text-editor" }),
            root.entryComponent.createObject(root, { id: "fixture.beta", name: "Beta Paint", icon: "graphics" })
        ] });
        catalog.scanCompleted = true;
        Apps.catalogOverride = catalog;
        Apps.frequencyStoreOverride = store;
        Apps.enabledOverride = true;
        Apps.launchEnabledOverride = true;

        screenState.launcher = true;
        root.input.wait(200);
        root.search = root.byObjectName(win.contentItem, "launcherSearch");
        root.contentList = root.byObjectName(win.contentItem, "launcherContentList");
        root.check(root.search, "launcher search field is missing");
        root.check(root.contentList, "launcher content list is missing");
        root.check(Apps.ready === true, "the fake catalog did not make Apps ready");

        root.row("normal Enter launches the presented app once", () => {
            root.present("alpha");
            root.check(root.appList().count > 0, "no app rows for alpha");
            root.input.keyClick(Qt.Key_Return);
            root.input.wait(50);
            root.check(root.launches() === "fixture.alpha", `launches were "${root.launches()}"`);
        });

        root.row("keypad Enter launches the presented app once", () => {
            root.present("beta");
            root.input.keyClick(Qt.Key_Enter, Qt.KeypadModifier);
            root.input.wait(50);
            root.check(root.launches() === "fixture.beta", `launches were "${root.launches()}"`);
        });

        root.row("pointer click launches the presented app once", () => {
            root.present("alpha");
            const item = root.appList().itemAtIndex(0);
            root.check(item, "no presented app row");
            root.click(item);
            root.input.wait(50);
            root.check(root.launches() === "fixture.alpha", `launches were "${root.launches()}"`);
        });

        root.row("apps to action prefix and Enter runs one action, no app", () => {
            root.present("alpha");
            root.search.text = prefix;
            root.check(!root.contentList.presentationCurrent, "the action rows were presented without a transition");
            root.input.keyClick(Qt.Key_Return);
            root.settle();
            root.check(root.launches() === "", `a stale app launched: "${root.launches()}"`);
            root.check(Apps.lastLaunchError === "", `the app launcher saw "${Apps.lastLaunchError}"`);
            root.check(root.calcAutocompletes === 1, `the first action ran ${root.calcAutocompletes} times`);
        });

        // Qt replaces the delegate when the state changes, so during the fade
        // the visible row can be a new-mode delegate holding an app entry.
        root.row("row click during the action transition is ignored", () => {
            root.present("alpha");
            root.search.text = prefix;
            root.input.wait(16);
            const stale = root.appList().itemAtIndex(0);
            root.check(!root.contentList.presentationCurrent, "the transition already finished");
            root.click(stale);
            root.settle();
            root.check(root.launches() === "", `a stale app launched: "${root.launches()}"`);
            root.check(root.calcAutocompletes === 0, "the stale click ran an action");
        });

        root.row("Ctrl+Shift+Enter during the action transition elevates nothing", () => {
            root.present("alpha");
            root.search.text = prefix;
            root.input.keyClick(Qt.Key_Return, Qt.ControlModifier | Qt.ShiftModifier);
            root.settle();
            root.check(root.launches() === "", `an app launched: "${root.launches()}"`);
            root.check(root.calcAutocompletes === 0, "elevation ran an action");
            root.check(screenState.launcher, "the launcher closed");
        });

        root.row("actions to app query and Enter launches the requested app only", () => {
            root.present(prefix);
            root.check(root.appList().state === "actions", `state is ${root.appList().state}`);
            root.search.text = "beta";
            root.input.keyClick(Qt.Key_Return);
            root.settle();
            root.check(root.launches() === "fixture.beta", `launches were "${root.launches()}"`);
            root.check(Apps.lastLaunchError === "", `the app launcher saw "${Apps.lastLaunchError}"`);
            root.check(root.calcAutocompletes === 0, "a stale action ran");
        });

        root.row("a second query before the transition completes wins", () => {
            root.present("alpha");
            root.search.text = prefix;
            root.input.wait(20);
            root.search.text = "beta";
            root.input.keyClick(Qt.Key_Return);
            root.settle();
            root.check(root.launches() === "fixture.beta", `launches were "${root.launches()}"`);
            root.check(root.calcAutocompletes === 0, "a stale action ran");
        });

        root.row("typing after a deferred Enter cancels it", () => {
            root.present("alpha");
            root.search.text = prefix;
            root.input.keyClick(Qt.Key_Return);
            root.check(root.contentList.pendingActivation !== null, "Enter during the transition was not held");
            root.search.text = `${prefix}c`;
            root.settle();
            root.check(root.launches() === "", `an app launched: "${root.launches()}"`);
            root.check(root.calcAutocompletes === 0, "the cancelled Enter ran an action");
        });

        root.row("calculator entry and exit transitions keep their handlers", () => {
            root.present("alpha");
            root.search.text = `${prefix}calc 1+1`;
            root.input.keyClick(Qt.Key_Return);
            root.settle();
            root.check(root.appList().state === "calc", `state is ${root.appList().state}`);
            root.check(root.launches() === "", `an app launched in calc: "${root.launches()}"`);
            root.search.text = "alpha";
            root.input.keyClick(Qt.Key_Return);
            root.settle();
            root.check(root.launches() === "fixture.alpha", `launches were "${root.launches()}"`);
        });

        root.row("scheme and variant transitions never reach the app launcher", () => {
            for (const mode of ["scheme", "variant"]) {
                root.present("alpha");
                root.search.text = `${prefix}${mode} `;
                root.input.keyClick(Qt.Key_Return);
                root.check(root.contentList.pendingActivation !== null, `${mode}: Enter was not held`);
                root.input.keyClick(Qt.Key_Escape);
                root.settle();
                root.check(root.contentList.pendingActivation === null, `${mode}: close kept the pending Enter`);
                root.check(root.launches() === "", `${mode}: an app launched: "${root.launches()}"`);
                screenState.launcher = true;
                root.search.text = `${prefix}${mode} `;
                root.settle();
                root.check(root.appList().state === mode, `state is ${root.appList().state}`);
                root.search.text = "beta";
                root.input.keyClick(Qt.Key_Return);
                root.settle();
                root.check(root.launches() === "fixture.beta", `${mode}: launches were "${root.launches()}"`);
            }
        });

        root.row("wallpaper entry and exit transitions keep their handlers", () => {
            root.present("alpha");
            root.search.text = `${prefix}wallpaper `;
            root.input.keyClick(Qt.Key_Return);
            root.settle();
            root.check(root.contentList.animState === "wallpapers", `view is ${root.contentList.animState}`);
            root.check(root.launches() === "", `an app launched for the wallpaper Enter: "${root.launches()}"`);
            screenState.launcher = true;
            root.search.text = `${prefix}wallpaper `;
            root.settle();
            root.search.text = "alpha";
            root.input.keyClick(Qt.Key_Return);
            root.settle();
            root.check(root.contentList.animState === (LauncherSearch.unified ? "search" : "apps"), `view is ${root.contentList.animState}`);
            root.check(root.launches() === "fixture.alpha", `launches were "${root.launches()}"`);
        });

        root.row("zero results activate nothing", () => {
            root.present("zzzz-no-such-app");
            root.check(root.appList().count === 0, `count is ${root.appList().count}`);
            const requests = Apps.launchRequests;
            root.input.keyClick(Qt.Key_Return);
            root.input.keyClick(Qt.Key_Return, Qt.ControlModifier | Qt.ShiftModifier);
            root.input.wait(50);
            root.check(Apps.launchRequests === requests, "an empty list reached the app launcher");
            root.check(screenState.launcher, "the launcher closed");
        });

        root.row("rapid close and reopen drops a deferred Enter", () => {
            root.present("alpha");
            root.search.text = prefix;
            root.input.keyClick(Qt.Key_Return);
            root.input.keyClick(Qt.Key_Escape);
            screenState.launcher = true;
            root.settle();
            root.check(root.launches() === "", `an app launched: "${root.launches()}"`);
            root.check(root.calcAutocompletes === 0, "the dropped Enter ran an action");
        });

        screenState.launcher = false;
    }
}
