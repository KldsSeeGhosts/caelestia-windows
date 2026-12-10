// Full-screen wallpaper picker: a grid of every wallpaper the shell lists
// (local images and Wallpaper Engine projects), a row of displays to choose
// which one the next pick goes to, and a preview pane with the colours the
// highlighted wallpaper would give the shell.
//
// It replaces stepping through the launcher strip one tile at a time. The
// launcher's Wallpaper action opens it, as do the `caelestia:wallpaperPicker`
// shortcut (no default key) and `qs ipc call wallpaperPicker toggle`.
//
// Every pick goes through Wallpapers.setWallpaper, the same path the launcher
// and Nexus use, so control gates, per-display records and Wallpaper Engine
// hand-off behave exactly as before. Hover and keyboard highlight use the
// existing preview path: the desktop and the shell colours preview the
// wallpaper, and nothing is saved until it is applied.
//
// The window is modelled on ClipboardOverlay: one full-screen panel on the
// active screen, built on first open and hidden while closed.

pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Windows as Native
import Caelestia.Config
import Caelestia.Windows
import qs.components
import qs.components.containers
import qs.components.misc
import qs.services
import qs.utils
import "WallpaperPickerLogic.js" as Logic

Scope {
    id: root

    // The production host disables interaction during smoke.
    property bool interactionEnabled: true
    property bool opened
    property bool pickerBuilt: false
    property var targetScreen: null
    property string requestedTargetId: ""
    property var openCallback: null
    property string source: "all"
    property string kind: "any"
    property int currentIndex: -1
    property int hoveredIndex: -1
    property string keyboardPath: ""
    property real openAnimProg: opened ? 1 : 0

    readonly property Item searchBar: pickerLoader.item ? pickerLoader.item.searchBar : null
    readonly property GridView grid: pickerLoader.item ? pickerLoader.item.grid : null
    readonly property string searchText: searchBar ? searchBar.text : ""

    readonly property var counts: Logic.sourceCounts(Wallpapers.list)
    readonly property string activeSource: Logic.effectiveSource(source, counts)
    readonly property var kinds: activeSource === "engine" ? Logic.engineKinds(Wallpapers.list) : []
    readonly property var entries: opened || openAnimProg > 0
        ? Logic.filterEntries(Wallpapers.list, searchText, activeSource, kinds.indexOf(kind) >= 0 ? kind : "any")
        : []

    readonly property int highlightedIndex: hoveredIndex >= 0 && hoveredIndex < entries.length ? hoveredIndex : currentIndex
    readonly property var highlightedEntry: highlightedIndex >= 0 ? entries[highlightedIndex] ?? null : null

    // One row per display the wallpaper service can target, in screen order.
    readonly property var displays: {
        const rows = [];
        const screens = Quickshell.screens;
        for (let i = 0; i < screens.length; i++) {
            const target = Wallpapers.captureScreen(screens[i]);
            if (!target)
                continue;
            const applied = root.appliedFor(target);
            rows.push({
                screen: screens[i],
                target: target,
                label: Logic.displayLabel(i),
                detail: `${Math.round(screens[i].width * (screens[i].devicePixelRatio || 1))} × ${Math.round(screens[i].height * (screens[i].devicePixelRatio || 1))}`,
                aspect: screens[i].height > 0 ? screens[i].width / screens[i].height : 16 / 9,
                path: applied.path,
                image: applied.image
            });
        }
        return rows;
    }
    readonly property bool singleDisplay: displays.length <= 1
    readonly property var applyDisplay: !singleDisplay && requestedTargetId
        ? displays.find(row => row.target.targetId === requestedTargetId) ?? null : null
    // Resolve against the current displays. A stale selection means All
    // displays for both the label and the service call.
    readonly property var applyTarget: applyDisplay?.target
    readonly property string applyLabel: Logic.applyText(applyDisplay?.label ?? "", singleDisplay)
    // The service needs a screen for a hover preview. When applying to all
    // displays, only preview on the host screen, like the launcher strip.
    readonly property var previewScreen: applyDisplay?.screen ?? window.screenTarget
    readonly property bool windowActive: pickerLoader.item?.windowActive ?? false

    Behavior on openAnimProg {
        NumberAnimation {
            duration: root.opened ? 160 : 100
            easing.type: root.opened ? Easing.OutCubic : Easing.InCubic
        }
    }

    // What a display shows now, without the hover preview: its Wallpaper
    // Engine project while the engine owns the desktop, otherwise its own
    // pick or the shared image.
    function appliedFor(target): var {
        if (Wallpapers.externalWallpaperActive && !WallpaperEngine.desktopHandedBack) {
            const project = WallpaperEngine.displays[target.targetId];
            return {path: String(project?.path ?? ""), image: String(project?.preview ?? "")};
        }
        const own = Wallpapers.screenFiles[target.targetId];
        const path = own && Wallpapers.usableFile(own) ? own : Wallpapers.visibleOwnSource();
        return {path: path, image: path};
    }

    function markerFor(entry): string {
        if (root.singleDisplay)
            return Logic.displaysShowing(entry, root.displays, Paths.samePath).length > 0 ? "Current" : "";
        return Logic.markerText(Logic.displaysShowing(entry, root.displays, Paths.samePath));
    }

    function chooseActiveScreen(): var {
        for (const candidate of Quickshell.screens) {
            if (Hypr.monitorFor(candidate) === Hypr.focusedMonitor)
                return candidate;
        }
        return Quickshell.screens[0] ?? null;
    }

    function open(screen, search, afterActivation): void {
        if (!root.interactionEnabled)
            return;
        const hostScreen = screen ?? chooseActiveScreen();
        if (!hostScreen)
            return;
        root.openCallback = null;
        root.targetScreen = hostScreen;
        root.requestedTargetId = Wallpapers.defaultPickerTarget(hostScreen)?.targetId ?? "";
        root.hoveredIndex = -1;
        root.keyboardPath = "";
        pendingSearch.text = String(search ?? "");
        root.pickerBuilt = true;
        if (root.searchBar) {
            root.searchBar.text = pendingSearch.text;
            root.searchBar.forceActiveFocus();
        }
        root.openCallback = afterActivation ?? null;
        root.opened = true;
        Qt.callLater(root.restoreSelection);
        root.finishHandoff();
    }

    function finishHandoff(): void {
        // Showing a panel may activate it now or on its expose event. Do not
        // close the launcher while its backend can still restore foreground.
        if (!root.opened || !root.windowActive || !root.openCallback)
            return;
        const callback = root.openCallback;
        root.openCallback = null;
        callback();
    }

    function close(): void {
        root.opened = false;
    }

    function toggle(): void {
        if (root.opened)
            root.close();
        else
            root.open();
    }

    function setTarget(target): void {
        root.requestedTargetId = target?.targetId ?? "";
    }

    // Tab and Shift+Tab step through All displays, Display 1, Display 2 ...
    function cycleTarget(delta: int): void {
        if (root.singleDisplay)
            return;
        const ids = ["", ...root.displays.map(row => row.target.targetId)];
        const current = Math.max(0, ids.indexOf(root.applyTarget?.targetId ?? ""));
        const next = ids[(current + delta + ids.length) % ids.length];
        root.setTarget(next ? root.displays.find(row => row.target.targetId === next).target : undefined);
    }

    function selectIndex(index: int): void {
        root.hoveredIndex = -1;
        root.currentIndex = index;
        root.keyboardPath = root.entries[index]?.path ?? "";
        if (index >= 0 && root.grid)
            root.grid.positionViewAtIndex(index, GridView.Contain);
    }

    function move(key: string): void {
        const columns = root.grid ? Math.max(1, Math.floor(root.grid.width / root.grid.cellWidth)) : 1;
        const rows = root.grid ? Math.max(1, Math.floor(root.grid.height / root.grid.cellHeight)) : 1;
        root.selectIndex(Logic.moveIndex(root.highlightedIndex, root.entries.length, columns, key, rows));
    }

    // Keep the highlighted wallpaper across a filter change when it is still
    // listed; otherwise start from the one the target display shows.
    function restoreSelection(): void {
        if (!root.opened)
            return;
        const entries = root.entries;
        let path = root.keyboardPath;
        if (!path || !entries.some(entry => Paths.samePath(entry.path, path)))
            path = root.applyDisplay?.path ?? root.displays.find(row => row.screen === root.targetScreen)?.path ?? "";
        const index = path ? entries.findIndex(entry => Paths.samePath(entry.path, path)) : -1;
        root.hoveredIndex = -1;
        root.currentIndex = entries.length ? Math.max(0, index) : -1;
        if (root.currentIndex >= 0 && root.grid)
            root.grid.positionViewAtIndex(root.currentIndex, GridView.Contain);
    }

    function updatePreview(): void {
        if (root.opened && root.highlightedEntry && root.previewScreen)
            Wallpapers.requestPreview(root.highlightedEntry, root.previewScreen, root);
        else
            Wallpapers.stopPreview(root);
    }

    function apply(entry): void {
        if (!root.opened || !entry)
            return;
        const target = root.applyTarget;
        if (!Wallpapers.setWallpaper(entry.path, target))
            return;
        root.keyboardPath = entry.path;
        if (Logic.closeAfterApply(target === undefined, root.displays.length)) {
            root.close();
            return;
        }
        // Random draws from the whole library. If the applied wallpaper was
        // filtered out, clear the filters so it can be selected and shown.
        if (!root.entries.some(candidate => Paths.samePath(candidate.path, entry.path))) {
            root.source = "all";
            root.kind = "any";
            root.searchBar?.clear();
        }
        root.restoreSelection();
    }

    function applyRandom(): void {
        const list = Wallpapers.list;
        if (root.opened && list.length)
            root.apply(list[Math.floor(Math.random() * list.length)]);
    }

    onHighlightedEntryChanged: updatePreview()
    onPreviewScreenChanged: updatePreview()
    onWindowActiveChanged: finishHandoff()
    onEntriesChanged: if (opened) Qt.callLater(root.restoreSelection)
    onOpenedChanged: {
        if (opened)
            root.updatePreview();
        else {
            root.openCallback = null;
            root.hoveredIndex = -1;
            Wallpapers.stopPreview(root);
        }
    }

    // A launcher action or Nexus asks through the wallpaper service, which
    // every surface already imports.
    Connections {
        target: Wallpapers

        function onPickerRequested(screen, search, afterActivation): void {
            root.open(screen, search, afterActivation);
        }
    }

    QtObject {
        id: pendingSearch

        property string text: ""
    }

    StyledWindow {
        id: window

        readonly property ShellScreen screenTarget: root.targetScreen ?? Quickshell.screens[0] ?? null

        screen: window.screenTarget
        name: "wallpaper-picker"
        visible: window.screenTarget !== null && (root.opened || root.openAnimProg > 0.001)
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        // Returns focus to the previous application after close, and closes
        // the picker when another window takes the foreground.
        WindowsFocusGuard {
            target: window.contentItem
            foregroundSource: Native.Foreground
            active: root.opened
            onDismissRequested: root.close()
        }

        Loader {
            id: pickerLoader

            anchors.fill: parent
            active: root.pickerBuilt
            onLoaded: item.searchBar.forceActiveFocus()

            sourceComponent: WallpaperPickerContent {
                picker: root
                initialSearch: pendingSearch.text
            }
        }
    }

    IpcHandler {
        function open(): void {
            root.open();
        }

        function close(): void {
            root.close();
        }

        function toggle(): void {
            root.toggle();
        }

        function state(): string {
            return JSON.stringify({
                opened: root.opened,
                target: root.applyTarget?.name ?? "",
                source: root.activeSource,
                entries: root.entries.length,
                displays: root.displays.length
            });
        }

        target: "wallpaperPicker"
    }

    CustomShortcut {
        name: "wallpaperPicker"
        description: "Open or close the wallpaper picker"
        onPressed: {
            if (root.interactionEnabled)
                root.toggle();
        }
    }
}
