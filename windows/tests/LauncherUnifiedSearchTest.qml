// Unified launcher search check.
//
// Runs the staged production launcher offscreen with a fake app catalog and a
// fake Arke client. It covers scopes, merged and late file results, Enter
// while a search is running, the action menu and its keys. No Arke, file,
// clipboard or window is touched: the fake client records what it is asked.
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
    property var view: null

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
        property var utilities: Item {}
        property var popouts: QtObject {
            property bool hasCurrent: false
            property real currentCenter: 0
            property real nonAnimHeight: 0
            property real nonAnimWidth: 0
        }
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
            return (applications.values ?? []).find(entry => entry?.id === appId) ?? null;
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

    // Same shape as Caelestia.Windows.LauncherFiles. Replies are sent by hand.
    QtObject {
        id: arke

        property int lastId: 0
        property var queries: []
        property int cancels: 0
        property var copied: []

        signal searchFinished(int id, string status, var hits, double total, bool more)
        signal inspected(string path, var details)

        function search(executable, query, limit, kind): int {
            queries = queries.concat([query]);
            return ++lastId;
        }

        function cancel(): void {
            cancels++;
        }

        function inspect(path): void {
            inspected(path, { exists: true, isDir: false, size: 2048, modified: 1798000000000, created: 0, local: true, text: "first line" });
        }

        function copyFile(path): bool {
            copied = copied.concat([path]);
            return true;
        }

        function reply(names, status): void {
            searchFinished(lastId, status ?? "ok", names.map(name => ({ path: "D:\\Work\\" + name, isDir: false, size: 2048, modified: 1798000000000 })),
                names.length, false);
        }
    }

    FloatingWindow {
        id: win

        visible: true
        implicitWidth: 1000
        implicitHeight: 700
        color: Colours.palette.m3background
        contentItem.Config.screen: screenState.modelData?.name ?? ""

        Content {
            id: content

            screenState: screenState
            panels: dummyPanels
            maxHeight: 640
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

    function row(name, fn): void {
        root.rows++;
        try {
            fn();
            console.log(`CAELESTIA_LAUNCHER_UNIFIED_ROW ${name} PASS`);
        } catch (error) {
            root.failures++;
            console.error(`CAELESTIA_LAUNCHER_UNIFIED_ROW ${name} FAILED ${error.message}`);
        }
    }

    function check(condition, message): void {
        if (!condition)
            throw new Error(message);
    }

    function names(): string {
        return root.view.keys.map(key => root.view.rowMap[key].name).join(",");
    }

    // Reopen in the All scope with nothing typed.
    function reset(): void {
        screenState.launcher = true;
        root.search.text = "";
        root.input.wait(30);
        root.view.setScope("all");
        root.input.wait(30);
        catalog.executed = [];
        arke.queries = [];
        arke.copied = [];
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
            LauncherSearch.backendOverride = null;
            Apps.launchEnabledOverride = null;
            Apps.enabledOverride = null;
            Apps.catalogOverride = null;
            Apps.frequencyStoreOverride = null;
            if (root.failures > 0) {
                console.error(`CAELESTIA_LAUNCHER_UNIFIED_FAIL ${root.failures} of ${root.rows} rows`);
                Qt.exit(1);
                return;
            }
            console.log(`CAELESTIA_LAUNCHER_UNIFIED_PASS ${root.rows}`);
            Qt.quit();
        } catch (error) {
            driver.stop();
            console.error("CAELESTIA_LAUNCHER_UNIFIED_FAIL harness " + error.message);
            Qt.exit(1);
        } finally {
            root.busy = false;
        }
    }

    function run(): void {
        catalog.applications = ({ values: [
            root.entryComponent.createObject(root, { id: "fixture.alpha", name: "Alpha Notes", icon: "text-editor" }),
            root.entryComponent.createObject(root, { id: "fixture.beta", name: "Beta Paint", icon: "graphics" })
        ] });
        catalog.scanCompleted = true;
        Apps.catalogOverride = catalog;
        Apps.frequencyStoreOverride = store;
        Apps.enabledOverride = true;
        Apps.launchEnabledOverride = true;
        LauncherSearch.backendOverride = arke;

        screenState.launcher = true;
        root.input.wait(200);
        root.search = root.byObjectName(win.contentItem, "launcherSearch");
        root.view = root.byObjectName(win.contentItem, "launcherUnifiedSearch");
        root.check(root.search && root.view, "the unified view is missing");

        root.row("opened empty it lists every app at the usual width", () => {
            root.check(root.view.compact, "not compact");
            root.check(root.view.count === 2, `count is ${root.view.count}`);
            root.check(root.view.implicitWidth === Tokens.sizes.launcher.itemWidth, `width is ${root.view.implicitWidth}`);
            root.check(arke.queries.length === 0, "an empty query searched files");
        });

        root.row("typing merges files under the matching app and selects the app", () => {
            root.reset();
            root.search.text = "alpha";
            root.input.wait(30);
            root.check(root.names() === "Alpha Notes", `before the reply: ${root.names()}`);
            arke.reply(["alpha.md", "old-alpha.txt"]);
            root.input.wait(30);
            root.check(root.names() === "Alpha Notes,alpha.md,old-alpha.txt", root.names());
            root.check(root.view.currentIndex === 0, `index is ${root.view.currentIndex}`);
            root.view.availableWidth = 600;
            root.check(!root.view.showPreview && root.view.implicitWidth === Tokens.sizes.launcher.itemWidth, "a small screen widened");
            root.view.availableWidth = 1600;
            root.check(root.view.showPreview && root.view.implicitWidth > Tokens.sizes.launcher.itemWidth, "it did not widen");
        });

        root.row("a late reply keeps the row the user moved to", () => {
            root.reset();
            root.search.text = "al";
            arke.reply(["zz-al.md", "al.md"]);
            root.input.wait(30);
            root.input.keyClick(Qt.Key_Down);
            root.input.keyClick(Qt.Key_Down);
            const kept = root.view.currentRow.key;
            // The same query again, answered with one more file above.
            LauncherSearch.hits = [{ path: "D:\\Work\\al", isDir: true, size: -1, modified: 1798000000000 }, ...LauncherSearch.hits];
            root.input.wait(30);
            root.check(root.view.currentRow.key === kept, `the selection moved to ${root.view.currentRow.key}`);
        });

        root.row("Enter on an app does not wait for files", () => {
            root.reset();
            root.search.text = "beta";
            root.input.keyClick(Qt.Key_Return);
            root.input.wait(30);
            root.check(catalog.executed.join() === "fixture.beta", `launched "${catalog.executed.join()}"`);
        });

        root.row("Enter with nothing to show yet waits for the reply", () => {
            root.reset();
            root.search.text = "zzquarterly";
            root.input.keyClick(Qt.Key_Return);
            const list = root.byObjectName(win.contentItem, "launcherContentList");
            root.check(list.pendingActivation !== null, "Enter was not held");
            arke.reply([]);
            root.input.wait(50);
            root.check(list.pendingActivation === null, "Enter is still held after the reply");
            root.check(screenState.launcher, "an empty result closed the launcher");
        });

        root.row("a reply for an older query is ignored", () => {
            root.reset();
            root.search.text = "one";
            const old = arke.lastId;
            root.search.text = "other";
            arke.searchFinished(old, "ok", [{ path: "D:\\Work\\one.md", isDir: false, size: 1, modified: 0 }], 1, false);
            root.input.wait(30);
            root.check(root.view.count === 0, `stale rows: ${root.names()}`);
            root.check(root.view.filesPending, "the newer search is no longer pending");
        });

        root.row("Tab cycles scopes and keeps the query and focus", () => {
            root.reset();
            root.search.text = "alpha";
            root.input.keyClick(Qt.Key_Tab);
            root.check(root.view.scope === "apps", `scope is ${root.view.scope}`);
            root.input.keyClick(Qt.Key_Tab);
            root.check(root.view.scope === "files", `scope is ${root.view.scope}`);
            root.input.keyClick(Qt.Key_Backtab, Qt.ShiftModifier);
            root.check(root.view.scope === "apps", `scope is ${root.view.scope}`);
            root.check(root.search.text === "alpha" && root.search.activeFocus, "the search field lost its text or focus");
        });

        root.row("the Files scope explains an index that is off", () => {
            root.reset();
            root.view.setScope("files");
            root.search.text = "zz";
            arke.reply([], "unavailable");
            root.input.wait(30);
            const text = root.byObjectName(win.contentItem, "launcherEmptyText");
            root.check(text.visible && text.text.includes("This PC search"), `text is "${text.text}"`);
        });

        root.row("the action menu opens, moves and closes before the launcher", () => {
            root.reset();
            root.view.setScope("files");
            root.search.text = "alpha";
            arke.reply(["alpha.md"]);
            root.input.wait(30);
            root.input.keyClick(Qt.Key_K, Qt.ControlModifier);
            const menu = root.byObjectName(win.contentItem, "launcherActions");
            root.check(menu.visible, "Ctrl+K did not open the menu");
            root.input.keyClick(Qt.Key_Down);
            root.check(menu.index === 1 && root.view.currentIndex === 0, "Down did not move inside the menu");
            root.input.keyClick(Qt.Key_Escape);
            root.check(!menu.visible && screenState.launcher, "Escape did not close only the menu");
        });

        root.row("Ctrl+C copies the file, or selected search text", () => {
            root.search.selectAll();
            root.check(!root.view.handleKey({ key: Qt.Key_C, modifiers: Qt.ControlModifier }), "selected text was not left to the field");
            root.search.deselect();
            root.input.keyClick(Qt.Key_C, Qt.ControlModifier);
            root.check(arke.copied.join() === "D:\\Work\\alpha.md", `copied "${arke.copied.join()}"`);
            root.check(!screenState.launcher, "the launcher stayed open");
        });

        root.row("arithmetic answers inline", () => {
            root.reset();
            root.search.text = "1920*1080/144";
            root.input.wait(30);
            root.check(root.view.currentRow?.kind === "answer" && root.view.currentRow.name === "14400", root.names());
        });

        root.row("result rows expose a role, name and selection", () => {
            root.reset();
            root.view.setScope("files");
            root.search.text = "alpha";
            arke.reply(["alpha.md"]);
            root.input.wait(50);
            const find = item => {
                for (const child of item?.children ?? []) {
                    if (child.Accessible?.role === Accessible.ListItem)
                        return child;
                    const found = find(child);
                    if (found)
                        return found;
                }
                return null;
            };
            const item = find(root.view.itemAtIndex(0));
            root.check(item && item.Accessible.name.startsWith("alpha.md, D:\\Work"), `name is "${item?.Accessible.name}"`);
            root.check(item.Accessible.selected, "the current row is not selected");
        });

        screenState.launcher = false;
    }
}
