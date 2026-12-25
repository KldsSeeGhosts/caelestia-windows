import QtQuick
import QtTest
import Quickshell
import qs.components
import qs.modules.wallpaperpicker
import qs.services

// The staged picker and its panel are unmodified. QtTest sends key and mouse
// events within this offscreen process. Only the wallpaper I/O services are
// faked. Removing a fake native ID models a display the service can no longer
// target, while leaving Qt's offscreen windows available for further input.
ShellRoot {
    id: root

    settings.watchFiles: false
    property int assertions: 0
    readonly property var local: ({
        path: Quickshell.shellPath("assets/wallpaper.webp"), relativePath: "Aurora primary.webp"
    })
    readonly property var input: TestCase { when: false }

    WindowsFonts {}
    FontLoader { source: Quickshell.shellPath("assets/material-symbols-rounded/MaterialSymbolsRounded.ttf") }

    WallpaperPicker { id: picker }

    Component.onCompleted: Qt.callLater(run)

    function check(condition, message): void {
        if (!condition)
            throw new Error(message);
        root.assertions++;
    }

    function eventually(predicate, message): void {
        const deadline = Date.now() + 2000;
        while (!predicate() && Date.now() < deadline)
            root.input.wait(10);
        root.check(predicate(), message);
    }

    function item(name): var {
        const child = root.input.findChild(picker.searchBar.Window.window.contentItem, name);
        if (!child)
            throw new Error("No picker item named " + name);
        return child;
    }

    function clickText(rowName, text): void {
        const control = root.item(rowName).children.find(child => (child.label ?? child.text) === text);
        if (!control)
            throw new Error("No control named " + text + " in " + rowName);
        root.input.mouseClick(control);
    }

    function lastWrite(): var {
        return Wallpapers.writes[Wallpapers.writes.length - 1];
    }

    function run(): void {
        try {
            exercise();
            console.log("CAELESTIA_WALLPAPER_PICKER_PASS " + root.assertions);
            Qt.quit();
        } catch (error) {
            console.error("CAELESTIA_WALLPAPER_PICKER_FAIL " + error + "\n" + error.stack);
            Qt.exit(1);
        }
    }

    function exercise(): void {
        const [primary, secondary, tertiary] = Quickshell.screens;
        root.check(primary && secondary && tertiary, "fixture has three offscreen displays");
        Wallpapers.onlineNames = [primary.name, secondary.name, tertiary.name];
        Wallpapers.paletteImage = root.local.path;
        Wallpapers.list = [root.local,
            ...Array.from({length: 18}, (_, index) => ({
                path: "C:/fixture/aurora-" + index + ".webp", relativePath: "Aurora " + index, onDisk: false
            })),
            {path: "C:/fixture/scene/project.json", title: "Aurora Scene", engine: true, type: "scene", preview: root.local.path},
            {path: "C:/fixture/video/project.json", title: "Aurora Video", engine: true, type: "video", preview: root.local.path}];

        let handoffs = 0;
        let handedOffWithFocus = false;
        root.check(!picker.pickerBuilt && !picker.opened, "picker starts closed and unbuilt");
        Wallpapers.openPicker(primary, "Aur", () => {
            handoffs++;
            handedOffWithFocus = picker.opened && picker.windowActive && picker.searchText === "Aur";
        });
        root.eventually(() => handoffs === 1 && picker.searchBar?.activeFocus && picker.openAnimProg === 1,
            "first open activates the picker and focuses its search field");
        root.check(handedOffWithFocus, "launcher handoff waits for picker activation and initialized search");
        root.check(picker.entries.length === 21, "initial search is applied");
        root.check(root.item("wallpaperPickerShadow").layer.enabled, "open picker enables its shadow layer");
        root.check(Wallpapers.preview?.screen === primary.name, "All displays previews on the picker host only");

        // Tiles read through the thumbnail cache. Qt scales a provider's
        // sourceSize for the display itself; scaling it here too would decode
        // more pixels than the tile shows.
        const thumbnail = root.input.findChild(picker.grid.itemAtIndex(0), "wallpaperPickerThumbnail");
        root.check(thumbnail.source.toString().startsWith("image://caelestia-thumbnail/")
            && !thumbnail.source.toString().includes("wallpaper"), "a tile uses the thumbnail cache and does not name the file");
        root.check(thumbnail.sourceSize.width === Math.ceil(thumbnail.width)
            && thumbnail.sourceSize.height === Math.ceil(thumbnail.height),
            `a tile asks for logical pixels (source ${thumbnail.sourceSize}, item ${thumbnail.width}x${thumbnail.height})`);
        const cloud = root.input.findChild(picker.grid.itemAtIndex(1), "wallpaperPickerThumbnail");
        root.check(cloud.source.toString() === "", "a cloud placeholder tile has no source");

        const search = picker.searchBar;
        const index = picker.currentIndex;
        search.cursorPosition = 3;
        root.input.keyClick(Qt.Key_Left);
        root.check(search.cursorPosition === 2 && picker.currentIndex === index, "Left edits nonempty search without moving selection");
        root.input.keyClick(Qt.Key_Right);
        root.check(search.cursorPosition === 3 && picker.currentIndex === index, "Right edits nonempty search without moving selection");
        root.input.keyClick(Qt.Key_O);
        root.check(search.text.toLowerCase() === "auro", "search still accepts typed text");
        root.input.keyClick(Qt.Key_Escape);
        root.check(picker.opened && search.text === "", "Escape clears search before closing");
        root.input.keyClick(Qt.Key_Right);
        root.check(picker.currentIndex === index + 1, "empty search hands Right to the grid");
        root.input.keyClick(Qt.Key_Left);
        root.check(picker.currentIndex === index, "empty search hands Left to the grid");

        // An already-active window cannot emit another activation signal for
        // this open. The new callback must still run exactly once.
        Wallpapers.openPicker(primary, "Aur", () => { handoffs++; });
        root.check(handoffs === 2, "an already-active picker finishes handoff synchronously");
        root.clickText("wallpaperPickerSources", "Images");
        root.check(picker.activeSource === "images" && !search.activeFocus && picker.searchText === "Aur",
            "source click changes filter and moves focus out of search");
        root.input.keyClick(Qt.Key_Right);
        root.check(picker.currentIndex === index + 1, "Right moves the grid when nonempty search is unfocused");
        root.input.keyClick(Qt.Key_PageDown);
        root.check(picker.currentIndex > index + 1, "PageDown moves the grid after clicking a source chip");
        const pageIndex = picker.currentIndex;
        root.input.keyClick(Qt.Key_PageUp);
        root.check(picker.currentIndex < pageIndex, "PageUp moves back after clicking a source chip");
        root.input.keyClick(Qt.Key_Tab);
        root.check(picker.applyTarget?.name === primary.name, "Tab cycles target after clicking a source chip");

        root.clickText("wallpaperPickerSources", "Wallpaper Engine");
        root.check(picker.activeSource === "engine", "Wallpaper Engine source chip switches sources");
        const kinds = root.item("wallpaperPickerKinds");
        root.eventually(() => kinds.children.some(child => child.text === "Video" && child.x > 0),
            "engine type row lays out its newly added chips");
        root.clickText("wallpaperPickerKinds", "Video");
        root.check(picker.kind === "video", "Video chip selects its engine type");
        root.eventually(() => picker.highlightedEntry?.title === "Aurora Video", "engine type click narrows the real grid");
        root.input.keyClick(Qt.Key_Tab);
        root.check(picker.applyTarget?.name === secondary.name, "Tab works after an engine type click");

        root.clickText("wallpaperPickerDisplays", "Display 3");
        root.check(picker.applyLabel === "Set on Display 3" && !search.activeFocus, "display click picks the target without taking focus back to search");
        root.check(Wallpapers.preview?.screen === tertiary.name, "a single-display preview routes to the chosen display");
        root.input.keyClick(Qt.Key_Tab, Qt.ShiftModifier);
        root.check(picker.applyTarget?.name === secondary.name, "Shift+Tab cycles backwards after clicking a display card");
        root.input.keyClick(Qt.Key_Return);
        root.check(root.lastWrite()?.target?.name === secondary.name && root.lastWrite().accepted && picker.opened,
            "Enter applies to one of several displays and keeps the picker open");
        root.input.keyClick(Qt.Key_Escape);
        root.check(picker.opened && search.text === "", "Escape still clears an unfocused search");
        root.input.keyClick(Qt.Key_Escape);
        root.check(!picker.opened && !Wallpapers.showPreview, "Escape closes and clears the preview after a display click");
        root.check(root.item("wallpaperPickerShadow").layer.enabled, "shadow stays enabled during the closing animation");
        root.eventually(() => !root.item("wallpaperPickerShadow").layer.enabled,
            "warm picker releases its shadow layer once closed");
        root.check(picker.pickerBuilt, "the idle layer check did not unload the picker");

        picker.source = "all";
        picker.kind = "any";
        Wallpapers.preferredTarget = Wallpapers.captureScreen(tertiary);
        picker.open(primary);
        root.eventually(() => search.activeFocus && picker.highlightedEntry?.path === root.local.path,
            "warm picker restores search focus and the applied selection");
        const still = root.item("wallpaperPickerStillPreview");
        const dpr = still.QsWindow.window.devicePixelRatio;
        root.check(dpr === 1.25 && still.sourceSize.width === Math.max(1, Math.round(still.width * dpr))
            && still.sourceSize.height === Math.max(1, Math.round(still.height * dpr)),
            `still preview uses rounded device pixels (DPR ${dpr}, source ${still.sourceSize}, item ${still.width}x${still.height})`);
        root.check(picker.applyTarget?.name === tertiary.name && Wallpapers.preview?.screen === tertiary.name,
            "opening with a default display previews on that display");
        Wallpapers.onlineNames = [primary.name, secondary.name];
        root.check(!picker.applyDisplay && picker.applyTarget === undefined && picker.applyLabel === "Set on all displays",
            "removing the targeted display keeps the apply label and action in sync");
        root.check(Wallpapers.preview?.screen === primary.name, "preview returns to the host when the target is gone");
        root.input.keyClick(Qt.Key_Return);
        root.check(root.lastWrite()?.target === undefined && root.lastWrite()?.accepted && !picker.opened,
            "Enter after target removal applies to all and closes the picker");

        // A wheel notch scrolls one row with a short ease, quick notches add
        // up, pixel deltas scroll at once, and keyboard selection still
        // brings its tile into view afterwards.
        Wallpapers.list = Array.from({length: 120}, (_, index) => ({
            path: "C:/fixture/wheel-" + index + ".webp", relativePath: "Wheel " + index, onDisk: false
        }));
        picker.open(primary);
        root.eventually(() => picker.openAnimProg === 1 && picker.entries.length === 120 && picker.currentIndex === 0,
            "a long grid opens at its first tile");
        const grid = picker.grid;
        const top = grid.originY;
        const scrolled = rows => Math.abs(grid.contentY - top - rows * grid.cellHeight) < 0.5;
        root.check(grid.contentHeight > grid.height + grid.cellHeight * 4 && scrolled(0),
            "the long grid starts at the top and can scroll several rows");
        root.input.mouseWheel(grid, grid.width / 2, grid.height / 2, 0, -120);
        root.eventually(() => scrolled(1) && !grid.moving, "one wheel notch scrolls exactly one row");
        root.input.mouseWheel(grid, grid.width / 2, grid.height / 2, 0, -120);
        root.input.mouseWheel(grid, grid.width / 2, grid.height / 2, 0, -120);
        root.eventually(() => scrolled(3), "quick wheel notches add up");
        grid.wheelScroll(0, 40);
        root.check(Math.abs(grid.contentY - top - (grid.cellHeight * 3 - 40)) < 0.5,
            "a touchpad pixel delta scrolls that far at once");
        root.input.mouseWheel(grid, grid.width / 2, grid.height / 2, 0, 120 * 10);
        root.eventually(() => scrolled(0), "wheel scrolling stops at the top");
        root.input.keyClick(Qt.Key_End, Qt.ControlModifier);
        root.eventually(() => picker.currentIndex === 119 && Math.abs(grid.contentY - (top + grid.contentHeight - grid.height)) < 0.5,
            "keyboard selection still scrolls its tile into view");
        root.input.keyClick(Qt.Key_Escape);
        root.check(!picker.opened, "Escape closes the wheel grid");

        Wallpapers.preferredTarget = Wallpapers.captureScreen(secondary);
        Wallpapers.list = [root.local];
        picker.open(primary, "nothing matches");
        root.eventually(() => search.activeFocus && picker.entries.length === 0, "filtered picker has no selection");
        const random = root.item("wallpaperPickerRandom");
        root.check(!random.disabled, "Random is enabled with an empty filtered grid and a nonempty library");
        root.input.mouseClick(random);
        root.check(picker.opened && root.lastWrite()?.target?.name === secondary.name && root.lastWrite()?.accepted,
            "Random applies to the selected display and keeps the picker open");
        root.check(picker.highlightedEntry?.path === root.lastWrite().path && search.text === "",
            "a random pick outside the filter becomes the new visible selection");
        root.check(Wallpapers.preview?.path === root.lastWrite().path && Wallpapers.preview?.screen === secondary.name,
            "the preview follows the random selection and target");
        const writes = Wallpapers.writes.length;
        Wallpapers.list = [];
        root.check(random.disabled, "Random is disabled when the library is empty");
        root.input.mouseClick(random);
        root.check(Wallpapers.writes.length === writes, "clicking disabled Random never writes");

        Wallpapers.onlineNames = [primary.name];
        Wallpapers.list = [root.local];
        Wallpapers.acceptWrites = false;
        root.eventually(() => picker.highlightedEntry?.path === root.local.path, "single-display grid is ready");
        root.input.mouseClick(root.item("wallpaperPickerApply"));
        root.check(root.lastWrite()?.accepted === false && picker.opened, "a rejected apply keeps the picker open");
        Wallpapers.acceptWrites = true;
        root.input.mouseClick(root.item("wallpaperPickerApply"));
        root.check(root.lastWrite()?.accepted && root.lastWrite()?.target === undefined && !picker.opened,
            "successful apply closes the picker when only one display remains");
    }
}
