pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Windows as Native
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services
import qs.utils
import qs.modules.launcher.services
import "items"
import "services/Arithmetic.js" as Arithmetic
import "../../utils/FileUrls.js" as FileUrls
import "../clipboard/ClipboardHistory.js" as ClipboardRows
import "SearchLogic.js" as Logic

// One result list for apps, files, windows, clipboard history and commands,
// with a preview and an action menu. Opened empty it is the plain app list at
// its usual width; a query or another scope widens it.
//
// The search field keeps keyboard focus throughout. Content.qml forwards keys
// here through ContentList. `>` commands and `@` filters stay in AppList.
Item {
    id: root

    required property SearchBar search
    required property ScreenState screenState
    required property real maxHeight

    property string scope: "all"
    // The query the rows belong to. It keeps its value while another launcher
    // mode takes over, so the rows do not change as they fade out.
    property string query: ""
    readonly property bool handles: Logic.modeForText(search.text, GlobalConfig.launcher.actionPrefix,
        GlobalConfig.launcher.specialPrefix) === "search"
    readonly property bool compact: scope === "all" && query.trim() === ""

    // Writable so a fixture can stand in for a wider screen.
    property real availableWidth: {
        const screenWidth = screenState.modelData?.width ?? 1920;
        return screenWidth - Config.border.rounding * 4 - Config.border.thickness * 2 - Tokens.padding.large * 2;
    }
    readonly property bool showPreview: !compact && availableWidth >= Tokens.sizes.launcher.itemWidth * 1.3
    readonly property real rowStep: Tokens.sizes.launcher.itemHeight + results.spacing
    readonly property real chromeHeight: (scopes.visible ? scopes.implicitHeight + Tokens.spacing.medium : 0)
        + footer.implicitHeight + Tokens.spacing.small

    implicitWidth: showPreview ? Math.min(Tokens.sizes.launcher.itemWidth * 1.5, availableWidth) : Tokens.sizes.launcher.itemWidth
    implicitHeight: {
        const shown = Config.launcher.maxShown;
        // The expanded view keeps one height, so results arriving while you
        // type do not move the search field's surroundings.
        const rows = compact ? Math.max(1, Math.min(shown, results.count)) : shown;
        return Math.min(maxHeight, rows * rowStep - results.spacing + chromeHeight);
    }

    // --- The launcher list contract used by ContentList and Content --------
    readonly property alias count: results.count
    readonly property alias currentIndex: results.currentIndex
    readonly property alias currentItem: results.currentItem
    readonly property var currentRow: rowMap[keys[results.currentIndex] ?? ""] ?? null

    // Enter waits for the search that is still running when it would otherwise
    // open a row of the previous reply, or nothing.
    readonly property bool presentationCurrent: screenState.launcher && handles && query === search.text
        && !(filesPending && (currentRow === null || currentRow.kind === "file"))

    function itemAtIndex(index: int): var {
        return results.itemAtIndex(index);
    }

    function incrementCurrentIndex(): void {
        if (menu.visible)
            menu.index = (menu.index + 1) % actions.length;
        else
            select(results.currentIndex + 1);
    }

    function decrementCurrentIndex(): void {
        if (menu.visible)
            menu.index = (menu.index - 1 + actions.length) % actions.length;
        else
            select(results.currentIndex - 1);
    }

    function select(index: int): void {
        if (index < 0 || index >= results.count)
            return;
        selectionMoved = true;
        animateSelection = true;
        results.currentIndex = index;
        selectedKey = keys[index];
    }

    function activateIndex(index: int, kind: string): bool {
        if (!presentationCurrent)
            return false;
        const row = rowMap[keys[index] ?? ""];
        if (!row)
            return false;
        if (index !== results.currentIndex)
            select(index);
        if (kind === "elevated")
            return row.kind === "app" && run("admin", row);
        return run(primaryAction(row), row);
    }

    function activateCurrent(kind: string): bool {
        if (menu.visible && kind === "normal")
            return trigger(actions[menu.index]?.id ?? "");
        return activateIndex(results.currentIndex, kind);
    }

    // --- Selection ----------------------------------------------------------
    property bool selectionMoved: false
    property bool animateSelection: false
    property string selectedKey: ""

    // A new query starts at the best match. Later results of the same query
    // keep the row the user moved to.
    function resetSelection(): void {
        selectionMoved = false;
        animateSelection = false;
        menuOpen = false;
        syncSelection();
        results.positionViewAtBeginning();
    }

    function syncSelection(): void {
        const kept = selectionMoved ? keys.indexOf(selectedKey) : -1;
        const index = kept >= 0 ? kept : 0;
        animateSelection = false;
        results.currentIndex = keys.length > 0 ? index : -1;
        selectedKey = keys[results.currentIndex] ?? "";
    }

    function setScope(value: string): void {
        scope = value;
        search.forceActiveFocus();
    }

    function syncQuery(): void {
        if (handles && screenState.launcher)
            query = search.text;
    }

    function requestFiles(): void {
        if (Logic.wantsFiles(query, scope))
            LauncherSearch.find(query.trim());
        else
            LauncherSearch.reset();
    }

    onHandlesChanged: syncQuery()
    onQueryChanged: {
        requestFiles();
        resetSelection();
    }
    onScopeChanged: {
        requestFiles();
        holdClipboard(scope === "clipboard");
        resetSelection();
    }

    Component.onCompleted: {
        syncQuery();
        syncSelection();
    }
    Component.onDestruction: {
        holdClipboard(false);
        LauncherSearch.reset();
    }

    Connections {
        function onTextChanged(): void {
            root.syncQuery();
        }

        target: root.search
    }

    Connections {
        function onLauncherChanged(): void {
            if (root.screenState.launcher) {
                root.syncQuery();
            } else {
                root.menuOpen = false;
                root.holdClipboard(false);
            }
        }

        target: root.screenState
    }

    // --- Results ------------------------------------------------------------
    readonly property bool searching: query.trim() !== ""
    readonly property bool wantsFiles: LauncherSearch.filesReady && Logic.wantsFiles(query, scope)
    readonly property bool filesPending: wantsFiles && LauncherSearch.pending

    function shows(kind: string): bool {
        return scope === kind || (scope === "all" && searching);
    }

    readonly property var answerRows: {
        if (scope !== "all" || !Logic.looksLikeMath(query))
            return [];
        try {
            const value = Arithmetic.calculate(query.trim().toLowerCase());
            return [{ key: "answer:", name: value, detail: query.trim(), icon: "calculate", tier: 5 }];
        } catch (error) {
            return [];
        }
    }

    readonly property var appRows: {
        if (scope !== "all" && scope !== "apps")
            return [];
        const found = Apps.search(query).map(entry => ({
            id: entry.id,
            entry: entry,
            name: entry.name,
            frequency: Apps.frequencyFor(entry.id)
        }));
        return Logic.rankApps(found, query, scope).map(item => ({
            key: "app:" + item.id,
            entry: item.entry,
            name: item.name,
            tier: item.tier
        }));
    }

    readonly property var fileRows: {
        if (!wantsFiles)
            return [];
        const hits = Logic.staleFiles(LauncherSearch.hits, LauncherSearch.hitsQuery, query.trim());
        return Logic.rankFiles(hits, query, Date.now()).map(file => ({
            key: "file:" + file.path.toLowerCase(),
            path: file.path,
            name: file.name,
            folder: file.folder,
            detail: file.folder,
            isDir: file.isDir,
            size: file.size,
            modified: file.modified,
            icon: Logic.fileIcon(file.name, file.isDir),
            trailing: file.modified > 0 ? new Date(file.modified).toLocaleDateString(Qt.locale(), Locale.ShortFormat) : "",
            tier: file.tier
        }));
    }

    readonly property var windowRows: {
        if (!shows("windows"))
            return [];
        const open = RunningApps.windowIds.map(id => RunningApps.windows[id]).filter(Boolean);
        return Logic.rankWindows(open, query).map(item => ({
            key: "window:" + item.window.id,
            id: item.window.id,
            name: item.window.title,
            detail: item.window.desktop > 0 ? Tr.tr("Desktop %1").arg(item.window.desktop) : "",
            icon: "select_window",
            tier: item.tier
        }));
    }

    readonly property var commandRows: {
        if (!shows("commands"))
            return [];
        return Logic.rankCommands(Actions.list, query).map(item => ({
            key: `command:${item.command.name}:${item.order}`,
            command: item.command,
            name: item.command.name,
            detail: item.command.desc,
            icon: item.command.icon,
            tier: item.tier
        }));
    }

    // History is read only while the Clipboard scope is open. It never appears
    // beside other results.
    property bool clipboardHeld: false

    function holdClipboard(hold: bool): void {
        if (hold === clipboardHeld)
            return;
        if (hold && !(FileManager.permitted && ClipboardHistory.enabled && screenState.launcher))
            return;
        clipboardHeld = hold;
        if (hold)
            ClipboardHistory.retainFor(Native.Foreground.address);
        else
            ClipboardHistory.release();
    }

    readonly property var clipRows: {
        if (scope !== "clipboard" || !clipboardHeld)
            return [];
        const icons = ({ image: "image", file: "draft", url: "link", color: "palette", code: "code" });
        return ClipboardRows.displayRows(ClipboardHistory.items, query, 60).map(clip => ({
            key: "clip:" + clip.itemId,
            id: clip.itemId,
            clip: clip,
            name: clip.title,
            detail: clip.subtitle,
            icon: icons[clip.entryType] ?? "content_paste",
            trailing: clip.timestampLabel === clip.subtitle ? "" : clip.timestampLabel
        }));
    }

    readonly property var composed: Logic.compose([
        { kind: "answer", title: Tr.tr("Calculator"), rows: answerRows },
        { kind: "app", title: Tr.tr("Apps"), rows: appRows },
        { kind: "file", title: Tr.tr("Files"), rows: fileRows },
        { kind: "window", title: Tr.tr("Windows"), rows: windowRows },
        { kind: "command", title: Tr.tr("Commands"), rows: commandRows },
        { kind: "clip", title: Tr.tr("Clipboard"), rows: clipRows }
    ], scope, query)
    readonly property var keys: composed.keys
    readonly property var rowMap: composed.rows

    readonly property string emptyText: {
        if (scope === "files") {
            if (!LauncherSearch.filesEnabled)
                return Tr.tr("File search is turned off in Launcher settings");
            if (!LauncherSearch.filesReady)
                return Tr.tr("Install Arke to search files");
            if (!searching)
                return Tr.tr("Type a name, or a filter such as ext:pdf or dm:today");
            if (LauncherSearch.pending)
                return "";
            if (LauncherSearch.status === "unavailable")
                return Tr.tr("Arke's search is not ready. Check that Arke is running and that This PC search is on in its settings.");
            if (LauncherSearch.status === "bad_request")
                return Tr.tr("Arke does not understand this search");
            if (LauncherSearch.status !== "ok" && LauncherSearch.status !== "")
                return Tr.tr("Arke did not answer");
        }
        if (scope === "clipboard") {
            if (ClipboardHistory.status === "disabled")
                return Tr.tr("Clipboard history is off in Windows");
            if (ClipboardHistory.status === "loading" || ClipboardHistory.status === "initializing")
                return "";
        }
        return filesPending ? "" : Tr.tr("No results");
    }

    // --- Actions ------------------------------------------------------------
    property bool menuOpen: false

    function primaryAction(row: var): string {
        switch (row.kind) {
        case "answer":
        case "clip":
            return row.kind === "clip" ? "paste" : "copyAnswer";
        case "window":
            return "switch";
        case "command":
            return "runCommand";
        default:
            return "open";
        }
    }

    readonly property var appItem: currentItem?.appItem ?? null
    readonly property var actions: {
        const row = currentRow;
        const action = (id, icon, label, keys) => ({ id: id, icon: icon, label: label, keys: keys ?? "" });
        const enter = Tr.tr("Enter");
        switch (row?.kind) {
        case "app": {
            const info = appItem?.actionInfo;
            const list = [action("open", "open_in_new", Tr.tr("Open"), enter)];
            if (appItem?.adminState?.enabled)
                list.push(action("admin", "shield_person", Tr.tr("Run as administrator"), "Ctrl+Shift+Enter"));
            if (info?.canOpenLocation === true)
                list.push(action("reveal", "folder_open", Tr.tr("Open file location"), "Ctrl+Enter"));
            list.push(action("favourite", "favorite", Apps.isFavourite(row.entry.id) ? Tr.tr("Remove from favourites") : Tr.tr("Add to favourites")));
            if (info?.canOpenProperties)
                list.push(action("properties", "info", Tr.tr("Properties")));
            if (info?.canUninstall === true)
                list.push(action("uninstall", "delete", Tr.tr("Uninstall")));
            return list;
        }
        case "file": {
            const list = [
                action("open", row.isDir ? "folder_open" : "open_in_new", Tr.tr("Open"), enter),
                action("reveal", "folder_open", FileManager.arkeReady ? Tr.tr("Show in Arke") : Tr.tr("Show in folder"), "Ctrl+Enter"),
                action("copyPath", "content_copy", Tr.tr("Copy path"), "Ctrl+Shift+C"),
                action("copyFile", "file_copy", row.isDir ? Tr.tr("Copy folder") : Tr.tr("Copy file"), "Ctrl+C")
            ];
            if (!row.isDir)
                list.push(action("openWith", "apps", Tr.tr("Open with…")));
            return list;
        }
        case "window":
            return [
                action("switch", "select_window", Tr.tr("Switch to window"), enter),
                action("minimize", "minimize", Tr.tr("Minimise")),
                action("close", "close", Tr.tr("Close window"))
            ];
        case "clip": {
            const list = [
                action("paste", "content_paste", Tr.tr("Paste"), enter),
                action("copy", "content_copy", Tr.tr("Copy"), "Ctrl+C")
            ];
            if (row.clip.isUrl || row.clip.entryType === "file" || row.clip.entryType === "image")
                list.push(action("openClip", "open_in_new", Tr.tr("Open")));
            list.push(action("remove", "delete", Tr.tr("Delete from history")));
            return list;
        }
        case "command":
            return [action("runCommand", "play_arrow", Tr.tr("Run"), enter)];
        case "answer":
            return [action("copyAnswer", "content_copy", Tr.tr("Copy answer"), enter)];
        default:
            return [];
        }
    }
    readonly property string primaryLabel: actions[0]?.label ?? ""

    function trigger(id: string): bool {
        menuOpen = false;
        return currentRow !== null && presentationCurrent && actions.some(action => action.id === id) && run(id, currentRow);
    }

    function dismiss(): void {
        screenState.launcher = false;
    }

    function openFile(row: var): bool {
        if (row.isDir)
            return Paths.openFolder(row.path);
        const url = FileUrls.fromLocalPath(row.path.replace(/\\/g, "/"));
        if (url && Qt.openUrlExternally(url))
            return true;
        Toaster.toast(Tr.tr("Could not open file"), Tr.tr("Windows could not open the file."), "error", Toast.Warning);
        return false;
    }

    // The one place that acts on a row. Returns whether a handler ran.
    function run(id: string, row: var): bool {
        const item = appItem?.modelData === row.entry ? appItem : null;
        switch (id) {
        case "open":
            if (row.kind === "app") {
                Apps.launchWithFeedback(row.entry, screenState);
                return true;
            }
            if (!openFile(row))
                return false;
            dismiss();
            return true;
        case "admin":
            return item !== null && item.launchElevated() !== false;
        case "reveal":
            if (row.kind === "app") {
                item?.openFileLocation();
                return item !== null;
            }
            if (!Paths.revealFile(row.path))
                return false;
            dismiss();
            return true;
        case "favourite":
            toggleFavourite(row.entry.id);
            return true;
        case "properties":
            item?.openProperties();
            return item !== null;
        case "uninstall":
            item?.runSimpleAction("uninstall", Tr.tr("Windows could not open uninstall for the application."));
            return item !== null;
        case "copyPath":
            Quickshell.clipboardText = row.path;
            dismiss();
            return true;
        case "copyFile":
            if (!LauncherSearch.copyFile(row.path))
                return false;
            dismiss();
            return true;
        case "openWith":
            Quickshell.execDetached([`${Quickshell.env("SystemRoot") || "C:\\Windows"}\\System32\\rundll32.exe`,
                "shell32.dll,OpenAs_RunDLL", row.path]);
            dismiss();
            return true;
        case "switch":
            if (!RunningApps.activateNow(row.id))
                return false;
            dismiss();
            return true;
        case "close":
            // Closing needs the window in front first.
            if (!RunningApps.activateNow(row.id))
                return false;
            RunningApps.request(row.id, "close");
            dismiss();
            return true;
        case "minimize":
            RunningApps.request(row.id, "minimize");
            dismiss();
            return true;
        case "paste":
            ClipboardHistory.paste(row.id);
            dismiss();
            return true;
        case "copy":
            ClipboardHistory.copy(row.id);
            dismiss();
            return true;
        case "openClip":
            ClipboardHistory.openItem(row.id);
            dismiss();
            return true;
        case "remove":
            ClipboardHistory.remove(row.id);
            return true;
        case "runCommand":
            row.command.onClicked(root);
            return true;
        case "copyAnswer":
            if (FileManager.permitted)
                Quickshell.clipboardText = row.name;
            dismiss();
            return true;
        default:
            return false;
        }
    }

    function toggleFavourite(id: string): void {
        const favourites = [...GlobalConfig.launcher.favouriteApps];
        const at = favourites.indexOf(id);
        // A pattern can also make an app a favourite; only its own entry is
        // removed here.
        if (at >= 0)
            favourites.splice(at, 1);
        else if (!Apps.isFavourite(id))
            favourites.push(id);
        GlobalConfig.launcher.favouriteApps = favourites;
    }

    // --- Keys ---------------------------------------------------------------
    function toggleMenu(): bool {
        if (!presentationCurrent || actions.length === 0)
            return false;
        menu.index = 0;
        menuOpen = !menuOpen;
        return true;
    }

    // Returns true when an inner layer closed instead of the launcher.
    function handleEscape(): bool {
        if (!menuOpen)
            return false;
        menuOpen = false;
        return true;
    }

    function hasAction(id: string): bool {
        return actions.some(action => action.id === id);
    }

    function handleKey(event: var): bool {
        const control = (event.modifiers & Qt.ControlModifier) !== 0;
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0;
        const vim = GlobalConfig.launcher.vimKeybinds;
        const isTab = event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab;

        // Vim navigation already owns Tab and Ctrl+K.
        if (isTab && (control || !vim)) {
            setScope(Logic.nextScope(scope, shift || event.key === Qt.Key_Backtab ? -1 : 1));
            return true;
        }
        if (!control)
            return false;
        switch (event.key) {
        case Qt.Key_K:
            if (vim)
                return false;
            toggleMenu();
            return true;
        case Qt.Key_Period:
            toggleMenu();
            return true;
        case Qt.Key_Return:
        case Qt.Key_Enter:
            if (hasAction("reveal"))
                trigger("reveal");
            return true;
        case Qt.Key_C:
            if (shift && hasAction("copyPath"))
                return trigger("copyPath");
            // Selected search text is copied as usual.
            if (shift || search.selectedText.length > 0)
                return false;
            return hasAction("copyFile") ? trigger("copyFile") : hasAction("copy") ? trigger("copy") : false;
        default:
            return false;
        }
    }

    // --- View ---------------------------------------------------------------
    Row {
        id: scopes

        objectName: "launcherScopes"
        anchors.left: parent.left
        anchors.top: parent.top
        spacing: Tokens.spacing.small
        visible: !root.compact

        Repeater {
            model: [
                { id: "all", label: Tr.tr("All") },
                { id: "apps", label: Tr.tr("Apps") },
                { id: "files", label: Tr.tr("Files") },
                { id: "windows", label: Tr.tr("Windows") },
                { id: "clipboard", label: Tr.tr("Clipboard") },
                { id: "commands", label: Tr.tr("Commands") }
            ]

            StyledRect {
                id: chip

                required property var modelData
                readonly property bool current: modelData.id === root.scope

                implicitWidth: chipLabel.implicitWidth + Tokens.padding.large * 2
                implicitHeight: chipLabel.implicitHeight + Tokens.padding.small * 2
                radius: Tokens.rounding.full
                color: current ? Colours.paletteFor(Config.screen).m3primaryContainer : Colours.tPaletteFor(Config.screen).m3surfaceContainer

                Accessible.role: Accessible.PageTab
                Accessible.name: modelData.label
                Accessible.selected: current

                StateLayer {
                    radius: chip.radius
                    onClicked: root.setScope(chip.modelData.id)
                }

                StyledText {
                    id: chipLabel

                    anchors.centerIn: parent
                    text: chip.modelData.label
                    font: Tokens.font.body.small
                    color: chip.current ? Colours.paletteFor(Config.screen).m3onPrimaryContainer : Colours.paletteFor(Config.screen).m3onSurfaceVariant
                }
            }
        }
    }

    StyledListView {
        id: results

        objectName: "launcherResults"
        anchors.left: parent.left
        anchors.right: preview.visible ? preview.left : parent.right
        anchors.rightMargin: preview.visible ? Tokens.spacing.medium : 0
        anchors.top: scopes.visible ? scopes.bottom : parent.top
        anchors.topMargin: scopes.visible ? Tokens.spacing.medium : 0
        anchors.bottom: footer.top
        anchors.bottomMargin: Tokens.spacing.small
        clip: true
        spacing: Tokens.spacing.extraSmall

        // Plain string keys keep each delegate through a changed result.
        model: ScriptModel {
            values: root.keys
            onValuesChanged: root.syncSelection()
        }

        preferredHighlightBegin: 0
        preferredHighlightEnd: height
        highlightRangeMode: ListView.ApplyRange
        highlightFollowsCurrentItem: false
        highlightMoveDuration: root.animateSelection ? Tokens.anim.durations.small : 0
        highlight: StyledRect {
            radius: Tokens.rounding.large
            color: Colours.paletteFor(Config.screen).m3onSurface
            opacity: 0.08
            y: (results.currentItem?.y ?? 0) + (results.currentItem?.bodyY ?? 0)
            implicitWidth: results.width
            implicitHeight: results.currentItem ? Tokens.sizes.launcher.itemHeight : 0

            Behavior on y {
                enabled: root.animateSelection

                Anim {}
            }
        }

        StyledScrollBar.vertical: StyledScrollBar {
            flickable: results
        }

        delegate: Item {
            id: entry

            required property string modelData
            required property int index
            readonly property var row: root.rowMap[modelData] ?? null
            readonly property bool current: ListView.isCurrentItem
            readonly property real bodyY: header.visible ? header.implicitHeight + Tokens.spacing.small : 0
            readonly property var appItem: row?.kind === "app" ? body.item : null

            width: results.width
            implicitHeight: bodyY + Tokens.sizes.launcher.itemHeight

            StyledText {
                id: header

                anchors.left: parent.left
                anchors.leftMargin: Tokens.padding.medium
                topPadding: entry.index > 0 ? Tokens.padding.small : 0
                visible: text.length > 0
                text: entry.row?.header ?? ""
                font: Tokens.font.body.small
                color: Colours.paletteFor(Config.screen).m3outline
            }

            Loader {
                id: body

                y: entry.bodyY
                width: parent.width
                height: Tokens.sizes.launcher.itemHeight
                sourceComponent: entry.row === null ? null : entry.row.kind === "app" ? appRow : resultRow
            }

            Component {
                id: appRow

                AppItem {
                    modelData: entry.row?.entry ?? null
                    index: entry.index
                    screenState: root.screenState
                    view: root
                    current: entry.current
                    showKeyHint: false
                }
            }

            Component {
                id: resultRow

                ResultItem {
                    row: entry.row
                    query: root.query
                    current: entry.current
                    onActivated: root.activateIndex(entry.index, "normal")
                    onMenuRequested: {
                        root.select(entry.index);
                        root.toggleMenu();
                    }
                }
            }
        }
    }

    StyledText {
        objectName: "launcherEmptyText"
        anchors.centerIn: results
        width: results.width - Tokens.padding.extraLarge * 2
        visible: results.count === 0 && text.length > 0
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: root.emptyText
        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
        font: Tokens.font.body.medium
    }

    SearchPreview {
        id: preview

        objectName: "launcherPreview"
        anchors.right: parent.right
        anchors.top: results.top
        anchors.bottom: results.bottom
        width: Math.round(Tokens.sizes.launcher.itemWidth * 0.52)
        visible: root.showPreview && root.currentRow !== null
        row: root.showPreview ? root.currentRow : null
    }

    Item {
        id: footer

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        implicitHeight: hints.implicitHeight

        Row {
            id: hints

            anchors.left: parent.left
            anchors.leftMargin: Tokens.padding.small
            spacing: Tokens.spacing.large

            KeyHint {
                visible: root.primaryLabel !== ""
                keys: Tr.tr("Enter")
                label: root.primaryLabel
            }

            KeyHint {
                keys: GlobalConfig.launcher.vimKeybinds ? "Ctrl+Tab" : "Tab"
                label: Tr.tr("Change scope")
                onClicked: root.setScope(Logic.nextScope(root.scope, 1))
            }
        }

        KeyHint {
            objectName: "launcherActionsHint"
            anchors.right: parent.right
            anchors.rightMargin: Tokens.padding.small
            visible: root.actions.length > 0
            keys: GlobalConfig.launcher.vimKeybinds ? "Ctrl+." : "Ctrl+K"
            label: Tr.tr("Actions")
            onClicked: root.toggleMenu()
        }
    }

    component KeyHint: Item {
        id: hint

        property string keys
        property string label

        signal clicked

        implicitWidth: cap.implicitWidth + hintLabel.implicitWidth + Tokens.spacing.small
        implicitHeight: cap.implicitHeight

        StyledRect {
            id: cap

            implicitWidth: capText.implicitWidth + Tokens.padding.small * 2
            implicitHeight: capText.implicitHeight + Tokens.padding.extraSmall
            radius: Tokens.rounding.small
            color: Colours.tPaletteFor(Config.screen).m3surfaceContainerHighest

            StyledText {
                id: capText

                anchors.centerIn: parent
                text: hint.keys
                font: Tokens.font.label.small
            }
        }

        StyledText {
            id: hintLabel

            anchors.left: cap.right
            anchors.leftMargin: Tokens.spacing.small
            anchors.verticalCenter: parent.verticalCenter
            text: hint.label
            font: Tokens.font.label.small
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: hint.clicked()
        }
    }

    // A press outside the menu closes it.
    MouseArea {
        anchors.fill: parent
        enabled: menu.visible
        visible: enabled
        onClicked: root.menuOpen = false
    }

    SearchActions {
        id: menu

        objectName: "launcherActions"
        anchors.right: parent.right
        anchors.bottom: footer.top
        anchors.bottomMargin: Tokens.spacing.small
        width: Math.min(implicitWidth, root.width)
        visible: root.menuOpen && root.actions.length > 0
        actions: root.actions
        onTriggered: id => root.trigger(id)
    }
}
