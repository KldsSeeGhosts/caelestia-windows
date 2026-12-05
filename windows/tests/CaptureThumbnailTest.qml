import QtQuick
import QtQuick.Window
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Caelestia
import Caelestia.Config
import Caelestia.Windows
import qs.services
import qs.modules.areapicker
import "modules/areapicker/CaptureLogic.js" as Capture

// The post-capture thumbnail of the QML picker, offscreen. The picker saves and
// copies for real into the disposable profile and temp directory. The clipboard
// and the "open with the default application" call are recorders, readiness of
// the frozen frames is reported by hand, and the timeout is shortened or turned
// off through the same config key the shell reads.
ShellRoot {
    id: root

    // The toolbar and the buttons are sized by the controls' fonts, so the test
    // loads the shell's fonts and a screen for Tokens, as the shell does.
    Tokens.screen: Quickshell.screens[0]?.name ?? ""

    FontLoader {
        source: Quickshell.shellPath("assets/google-sans-flex/GoogleSansFlex-VariableFont_GRAD,ROND,opsz,slnt,wdth,wght.ttf")
    }
    FontLoader { source: Quickshell.shellPath("assets/material-symbols-rounded/MaterialSymbolsRounded.ttf") }

    property int assertions: 0
    property bool surfacesHiddenNow: true
    property string saveRoot: (Quickshell.env("CAELESTIA_STATE_DIR") || "").replace(/\\/g, "/") + "/thumbnail-test"
    property string tempFolder: (Quickshell.env("TEMP") || "").split("\\").join("/")
    property string stateFolder: (Quickshell.env("CAELESTIA_STATE_DIR") || "").split("\\").join("/")
    property string savedPath: ""
    property string screenName: ""
    property int tempBefore: 0
    property var held: ({})

    // The fixture spawns real PowerShell children. CAELESTIA_POWERSHELL wins;
    // otherwise the verified PowerShell 7 install locations are probed.
    readonly property string powerShellExe: {
        const configured = Quickshell.env("CAELESTIA_POWERSHELL") || "";
        if (configured.length > 0)
            return configured;
        const programFiles = Quickshell.env("ProgramFiles") || "";
        if (programFiles.length > 0) {
            const bundled = programFiles + "\\PowerShell\\7\\pwsh.exe";
            if (WindowsFiles.isFile(bundled))
                return bundled;
        }
        const localAppData = Quickshell.env("LOCALAPPDATA") || "";
        if (localAppData.length > 0) {
            const perUser = localAppData + "\\Programs\\PowerShell\\7\\pwsh.exe";
            if (WindowsFiles.isFile(perUser))
                return perUser;
            const storeAlias = localAppData
                + "\\Microsoft\\WindowsApps\\Microsoft.PowerShell_8wekyb3d8bbwe\\pwsh.exe";
            if (WindowsFiles.isFile(storeAlias))
                return storeAlias;
        }
        return "";
    }

    property QtObject glazier: QtObject {
        property bool ready: true
        property string executable: "C:/Caelestia/caelestia-capture.exe"
        property int hiddenTimeout: 2000
        function capture(): bool { return true; }
        function dismiss(): void {}
        function surfacesHidden(): bool { return root.surfacesHiddenNow; }
    }

    // Records the Windows clipboard-history entries the shell would see.
    property QtObject clipboardHistoryRecorder: QtObject {
        property var items: []
        property var removed: []
        property int serial
        property int retained
        property int retains
        property int releases
        function retain(): void {
            retained++;
            retains++;
        }
        function release(): void {
            retained = Math.max(0, retained - 1);
            releases++;
        }
        function publishImage(): void {
            serial++;
            items = [{ id: "clip-" + serial, kind: "image" }].concat(items);
        }
        function remove(id: string): void {
            removed = removed.concat([id]);
            items = items.filter(item => item.id !== id);
        }
    }

    // Records the clipboard writes. The real clipboard is never touched.
    property QtObject clipboardRecorder: QtObject {
        property var copied: []
        property bool result: true
        property string error: "set-failed"
        property bool autoFinish: true
        signal writeFinished(int id, bool ok, string error)
        property bool existedAtCall: false
        function copyImageFile(path: string): int {
            copied = copied.concat([path]);
            existedAtCall = WindowsFiles.isFile(path);
            shot.source = "file:///" + path.split("\\").join("/");
            const id = copied.length;
            const ok = result;
            const code = ok ? "" : error;
            if (autoFinish)
                Qt.callLater(() => {
                    writeFinished(id, ok, code);
                    if (ok)
                        clipboardHistoryRecorder.publishImage();
                });
            return id;
        }
    }

    // Records what would be opened with the default application.
    property QtObject opener: QtObject {
        property var urls: []
        property bool result: true
    }

    // Stands in for the system drag, which runs a modal loop of its own. The
    // owner calls it with the entry marked as dragging, as it does for the real
    // one, and `during` runs inside it, where the drag would be waiting for the
    // button to be released.
    property QtObject dragRecorder: QtObject {
        property var calls: []
        property bool result: true
        property var during: null
        function start(path, item): bool {
            calls = calls.concat([{ path: path, item: item, existed: WindowsFiles.isFile(path) }]);
            if (during)
                during(path, item);
            return result;
        }
    }

    AreaPicker {
        id: picker
        history: null

        saveRoot: root.saveRoot
        clipboard: root.clipboardRecorder
        clipboardHistory: root.clipboardHistoryRecorder
    }

    Thumbnails {
        id: thumbs

        saveRoot: root.saveRoot
        clipboard: root.clipboardRecorder
        clipboardHistory: root.clipboardHistoryRecorder
        openUrl: url => {
            root.opener.urls = root.opener.urls.concat([String(url)]);
            return root.opener.result;
        }
        startDrag: (path, item) => root.dragRecorder.start(path, item)
        dragDistance: () => ({ width: 4, height: 4 })
        // The grace period of a drag file is measured on this clock, which the
        // cases move by hand instead of waiting 5 minutes.
        clock: () => root.fakeNow
    }

    // An instance for the reload cases, with the same recorders.
    Component {
        id: extraThumbnails

        Thumbnails {
            startDrag: (path, item) => root.dragRecorder.start(path, item)
            dragDistance: () => ({ width: 4, height: 4 })
            clock: () => root.fakeNow
        }
    }

    property real fakeNow: 1000000

    Process {
        id: shell

        property var done: null
        onExited: code => {
            const callback = done;
            done = null;
            if (callback)
                root.step(() => callback(code));
        }
    }

    // Holds a preview file open for the locked-file cases.
    Process {
        id: holder
    }

    Component {
        id: directoryListing

        FolderListModel {
            required property var report
            showDotAndDotDot: false
            onStatusChanged: {
                if (status !== FolderListModel.Ready)
                    return;
                const names = [];
                for (let index = 0; index < count; index++)
                    names.push(get(index, "fileName"));
                destroy();
                root.step(() => report(names));
            }
        }
    }

    Image {
        id: shot

        asynchronous: false
        cache: false
        visible: false
    }

    Timer {
        id: timer

        property var next: null
        onTriggered: root.step(next)
    }

    function check(value, description): void {
        assertions++;
        if (!value)
            throw new Error(description);
    }

    function step(body): void {
        try {
            body();
        } catch (error) {
            console.error("CAELESTIA_CAPTURE_THUMBNAIL_FAIL " + error);
            Qt.exit(1);
        }
    }

    function later(milliseconds, body): void {
        timer.next = body;
        timer.interval = milliseconds;
        timer.restart();
    }

    function find(item, name): var {
        if (!item)
            return null;
        if (item.objectName === name)
            return item;
        for (const child of item.children) {
            const found = find(child, name);
            if (found)
                return found;
        }
        return null;
    }

    function findAll(item, name, found): var {
        if (!item)
            return found;
        if (item.objectName === name)
            found.push(item);
        for (const child of item.children)
            findAll(child, name, found);
        return found;
    }

    function pickerWindows(): var {
        return Array.from(picker.windows).filter(window => window);
    }

    function panels(): var {
        return Array.from(thumbs.windows).filter(window => window);
    }

    // Cards of the first panel, lowest on screen last.
    function cards(): var {
        const window = panels()[0];
        const list = window ? findAll(window.contentItem, "captureThumbnail", []) : [];
        return list.sort((a, b) => a.y - b.y);
    }

    // The rectangles of a panel's input mask, as the backend reads them: each
    // child region's item, in panel coordinates.
    function maskRects(window): var {
        return Array.from(window.mask.regions).map(region => region.item).map(item => {
            const origin = window.contentItem.mapFromItem(item, 0, 0);
            return { x: origin.x, y: origin.y, width: item.width, height: item.height };
        });
    }

    function inMask(rects, x, y): bool {
        return rects.some(r => x >= r.x && y >= r.y && x < r.x + r.width && y < r.y + r.height);
    }

    function cardFor(entry): var {
        for (const window of panels()) {
            for (const card of findAll(window.contentItem, "captureThumbnail", [])) {
                if (card.entry === entry)
                    return card;
            }
        }
        return null;
    }

    function cardSettled(card): bool {
        return card !== null && card.shown && card.fade === 1 && card.slide === 1
            && card.y === Math.round(card.slot.y * card.dpr) / card.dpr
            && find(card, "captureThumbnailImage")?.status === Image.Ready;
    }

    function waitForCards(count, next): void {
        waitFor(() => {
            const list = cards();
            return list.length === count && list.every(card => cardSettled(card) && thumbs.entries.includes(card.entry));
        }, next, count + " settled thumbnail cards");
    }

    function waitForEmpty(next): void {
        waitFor(() => thumbs.entries.length === 0 && panels().length === 0, next, "thumbnail panel to close");
    }

    function pickerOpened(next): void {
        waitFor(() => picker.opened && !!find(pickerWindows()[0]?.contentItem, "areaPicker"), next, "picker window");
    }

    function pickerReady(next): void {
        readyAll();
        waitFor(() => {
            const view = find(pickerWindows()[0]?.contentItem, "areaPickerView");
            return picker.allReady && view?.Window.window?.visible && view.width > 0 && view.height > 0;
        }, next, "frozen view attached to a visible window");
    }

    function pickerClosed(next): void {
        waitFor(() => !picker.opened, next, "picker to close");
    }

    function readyAll(): void {
        for (const screen of Quickshell.screens)
            picker.noteContent(screen.name, true);
    }

    function powershell(script, callback): void {
        shell.done = callback;
        shell.command = [root.powerShellExe,
            "-NoProfile", "-NonInteractive", "-Command", script];
        shell.running = true;
    }

    function list(folder, directories, callback): void {
        directoryListing.createObject(root, {
            folder: "file:///" + folder,
            showDirs: directories,
            showFiles: !directories,
            report: callback
        });
    }

    function countTemp(callback): void {
        list(tempFolder, false, names => callback(names.filter(name => /^caelestia-clipboard-.*\.png$/i.test(name)).length));
    }

    function countDragDirs(callback): void {
        list(tempFolder, true, names => callback(names.filter(name => /^caelestia-drag-/i.test(name)).length));
    }

    // <temp>/caelestia-drag-<32 hex>/annotate-<stamp>.png, the scheme of a drag file.
    function isDragPath(path): bool {
        const prefix = root.tempFolder + "/caelestia-drag-";
        return root.tempFolder !== "" && path.toLowerCase().indexOf(prefix.toLowerCase()) === 0
            && /^[0-9a-f]{32}\/annotate-\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}\.png$/.test(path.substring(prefix.length));
    }

    function winPath(path): string {
        return path.split("/").join("\\");
    }

    function inTemp(path): bool {
        return root.tempFolder !== "" && path.toLowerCase().indexOf(root.tempFolder.toLowerCase() + "/") === 0
            && path.indexOf("/", root.tempFolder.length + 1) < 0;
    }

    function toastWith(part): string {
        const toasts = Toaster.toasts;
        for (let i = 0; i < toasts.length; i++) {
            if (toasts[i].message.indexOf(part) >= 0)
                return toasts[i].message;
        }
        return "";
    }

    function info(width = 60, height = 40): var {
        return { screen: root.screenName, width: width, height: height, dpr: 1 };
    }

    function config(capture): void {
        GlobalConfig.windows = { capture: Object.assign({ ui: "shell" }, capture) };
    }

    function selectRegion(x1, y1, x2, y2): void {
        const area = find(pickerWindows()[0].contentItem, "areaPicker");
        area.pressAt(Qt.LeftButton, x1, y1);
        area.moveTo(x2, y2);
        area.releaseAt(Qt.LeftButton, x2, y2);
    }

    Component.onCompleted: Qt.callLater(() => step(setup))

    function setup(): void {
        CaptureUi.glazierProvider = glazier;
        check(Quickshell.screens.length > 0, "the fixture has a screen");
        check(CaptureUi.thumbnails === thumbs, "the thumbnails register themselves with the router");
        check(picker.thumbnails === thumbs, "and the picker finds them there");
        // Timeout off, so the first checks are not racing a timer.
        config({ thumbnailSeconds: 0 });
        check(thumbs.enabled && thumbs.seconds === 0, "a timeout of 0 is read from the config");
        check(thumbs.entries.length === 0 && panels().length === 0, "no panel before the first capture");
        check(CaptureUi.screenshot("openFreeze") === true, "the picker is asked to open");
        pickerOpened(() => {
            check(picker.opened, "the picker opened");
            screenName = pickerWindows()[0].screen.name;
            pickerReady(savedCapture);
        });
    }

    function savedCapture(): void {
        selectRegion(20, 30, 80, 70);
        check(picker.saving && !picker.editing, "release stages the capture without an editor");
        waitFor(() => !picker.opened && thumbs.entries[0] && !thumbs.entries[0].outputPending, () => {
            check(!picker.opened && thumbs.entries.length === 1, "release closes the picker and shows one thumbnail");
            const raw = thumbs.entries[0];
            const original = raw.path;
            check(!raw.saved && !raw.copied && raw.temp === original && clipboardRecorder.copied.length === 0,
                "the card owns an unsaved image and the clipboard is untouched");
            shot.source = "file:///" + original;
            check(shot.status === Image.Ready && shot.sourceSize.width === 60 && shot.sourceSize.height === 40,
                "the staged PNG has the selected dimensions");
            openEditor(raw, source => {
                const sessionFile = picker.editPath;
                check(sessionFile !== original && WindowsFiles.isFile(sessionFile), "the editor owns its image independently of the card");
                picker.cancel();
                pickerClosed(() => {
                    check(!picker.opened && thumbs.entries[0] === raw && WindowsFiles.isFile(original),
                        "cancel returns to the original card");
                    check(!WindowsFiles.isFile(sessionFile), "cancel releases the editor's source");
                    openEditor(raw, () => {
                        picker.editor.pressAt(10, 10);
                        picker.editor.moveTo(20, 20);
                        picker.editor.releaseAt();
                        check(picker.editor.strokes.length === 1, "the reopened editor accepts annotations");
                        picker.editPicker.exportEdit("save");
                        pickerClosed(() => {
                            check(!WindowsFiles.isFile(original), "saving replaces the original unsaved preview");
                            afterSave();
                        });
                    });
                });
            });
        }, "first capture to finish writing");
    }

    function openEditor(entry, ready): void {
        waitFor(() => !!cardFor(entry), () => editCard(entry, ready), "thumbnail editor action");
    }

    function editCard(entry, ready): void {
        const card = cardFor(entry);
        const pencil = find(card, "captureThumbnailAction-edit");
        card.manualHover = true;
        check(pencil?.Accessible.name === "Edit" && card.hovered, "the bottom-left pencil is an accessible hover action");
        pencil.clicked();
        card.manualHover = false;
        check(picker.opened && picker.editing && !card.armed, "Edit opens the editor without arming a drag");
        waitFor(() => {
            const source = find(pickerWindows()[0]?.contentItem, "captureEditorSource");
            return source?.status === Image.Ready && source.Window.window?.visible;
        }, () => {
            const window = pickerWindows()[0];
            const source = find(window.contentItem, "captureEditorSource");
            check(source?.status === Image.Ready && source.sourceSize.width === entry.imageWidth
                && source.sourceSize.height === entry.imageHeight, "the editor shows the captured PNG at its original resolution");
            check(!find(window.contentItem, "areaPickerView"), "reopening does not freeze the desktop again");
            ready(source);
        }, "editor source image");
    }

    function afterSave(): void {
        check(thumbs.entries.length === 1, "the thumbnail is the feedback");
        check(toastWith("Saved to") === "" && toastWith("Screenshot taken") === "", "and there is no success toast");
        savedPath = thumbs.entries[0].path;
        check(WindowsFiles.isFile(savedPath), "the file was saved: " + savedPath);
        check(!picker.opened && !thumbs.suspended, "the picker closed");
        check(thumbs.entries.length === 1, "one thumbnail after a save");
        const entry = thumbs.entries[0];
        check(entry.saved && entry.temp === "" && entry.path === savedPath, "it shows the saved file and owns no temp file");
        check(entry.screen === screenName && entry.imageWidth === 60 && entry.imageHeight === 40, "with the capture's screen and size");
        check(panels().length === 1, "one panel");
        const window = panels()[0];
        check(window.screen.name === screenName, "on the screen of the capture");
        check(window.WlrLayershell.layer === WlrLayer.Overlay, "an overlay panel");
        check(window.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None, "that takes no keyboard focus");
        check(window.excludeFromCapture === true, "excluded from capture");
        check(window.nativeInputMask === false, "the default tracker does not clip thumbnail shadows");
        const card = cardFor(entry);
        check(card && window.width === card.width + 32 && window.height === card.height + 32,
            "a single card never puts a native window over the rest of the work area: " + window.width + "x" + window.height);
        check(window.exclusionMode === ExclusionMode.Normal && window.exclusiveZone === 0, "reserving no space in the work area");
        check(!window.anchors.left && window.anchors.right && !window.anchors.top && window.anchors.bottom,
            "anchored to the bottom right of the work area without stretching");
        check(window.visible, "visible once the picker is gone");
        waitForCards(1, cardLook);
    }

    function cardLook(): void {
        const window = panels()[0];
        const list = cards();
        check(list.length === 1, "one card");
        const card = list[0];
        const scale = Math.min(1, (window.area.width - 32) / 240, (window.area.height - 64) / 800);
        check(card.width === Math.round(240 * scale) && card.height === Math.floor(160 * scale), "240 x 160 scaled to fit five cards");
        const origin = card.mapToItem(window.contentItem, 0, 0);
        check(origin.x + card.width === window.width - 16 && origin.y + card.height === window.height - 16,
            "16 px from the bottom right corner");
        check(card.fade === 1 && card.slide === 1 && card.opacity === 1 && card.transform[0].x === 0, "the entrance has finished");
        const image = find(card, "captureThumbnailImage");
        check(image !== null && image.status === Image.Ready, "the image is loaded");
        check(image.width === card.width && image.height === card.height && image.fillMode === Image.PreserveAspectCrop,
            "the preview fills the frame, even for a small crop");
        check(Math.abs(image.x + image.width / 2 - card.width / 2) < 1 && Math.abs(image.y + image.height / 2 - card.height / 2) < 1, "centred");
        const actions = find(card, "captureThumbnailActions");
        check(actions !== null && !actions.visible && !actions.enabled, "actions are hidden and inert out of hover");
        check(find(card, "captureThumbnailAction-copy") && find(card, "captureThumbnailAction-reveal") && find(card, "captureThumbnailAction-close"),
            "Copy, Show in folder and Close are offered");
        check(find(card, "captureThumbnailAction-save") !== null, "the MacShot Save control stays in place even after an export");
        const copy = find(card, "captureThumbnailAction-copy");
        const reveal = find(card, "captureThumbnailAction-reveal");
        const close = find(card, "captureThumbnailAction-close");
        const scrim = find(card, "captureThumbnailScrim");
        check(copy.text === "Copy" && copy.Accessible.name === copy.text, "Copy has a visible, accessible label");
        check(reveal.Accessible.name === "Show in folder" && close.Accessible.name === "Close", "corner icons have accessible names");
        check(reveal.x > close.x && reveal.y > close.y, "Close and Show in folder sit in opposite corners");
        check(scrim.width === card.width && scrim.height === card.height && Math.abs(scrim.color.a - 0.45) < 0.01,
            "the scrim dims the whole card");
        card.manualHover = true;
        waitFor(() => actions.opacity === 1, () => {
            check(actions.visible && actions.enabled && actions.opacity === 1, "actions show while the pointer is over the card");
            check(card.paused, "which pauses the timeout");
            const primary = find(card, "captureThumbnailPrimaryActions");
            check(Math.abs(primary.x + primary.width / 2 - card.width / 2) < 1, "Copy is centered");
            const save = find(card, "captureThumbnailAction-save");
            check(copy.y < save.y && copy.width === save.width && Math.abs(primary.y + primary.height / 2 - card.height / 2) < 1,
                "the equal-width Copy and Save pills stack vertically in the center");
            card.manualHover = false;
            copyCapture();
        }, "thumbnail hover actions");
    }

    // 2. The thumbnail appears after a copy.
    function copyCapture(): void {
        check(CaptureUi.screenshot("openClip") === true, "openClip is asked to open");
        pickerOpened(() => {
            check(picker.opened, "the picker opened for a clipboard capture");
            check(panels()[0].visible === false && thumbs.suspended, "the thumbnails step aside while the picker is open");
            pickerReady(() => {
                selectRegion(10, 10, 70, 60);
                waitFor(() => !picker.opened && thumbs.entries[1] && !thumbs.entries[1].outputPending,
                    () => openEditor(thumbs.entries[1], () => {
                        picker.editPicker.exportEdit("copy");
                        pickerClosed(afterCopy);
                    }), "second capture to finish writing");
            });
        });
    }

    function afterCopy(): void {
        check(clipboardRecorder.copied.length === 2, "the image was handed to the clipboard");
        const handOver = clipboardRecorder.copied[1].split("\\").join("/");
        check(clipboardRecorder.existedAtCall, "from a file that existed at the call");
        check(!WindowsFiles.isFile(handOver), "which the picker deleted right away");
        check(!picker.opened && !thumbs.suspended && panels()[0].visible, "the picker closed and the panel is back");
        check(thumbs.entries.length === 2, "two thumbnails");
        const entry = thumbs.entries[1];
        check(!entry.saved && entry.temp !== "" && entry.path === entry.temp, "the new one shows its own preview file");
        check(entry.temp !== handOver, "not the deleted hand-over file");
        check(inTemp(entry.temp) && /\/caelestia-clipboard-[0-9a-f]{32}\.png$/.test(entry.temp), "named like a hand-over file, in the temp directory: " + entry.temp);
        check(WindowsFiles.isFile(entry.temp), "and it exists");
        shot.source = "file:///" + entry.temp;
        check(shot.status === Image.Ready && shot.sourceSize.width === 60 && shot.sourceSize.height === 50, "holding the selection: " + shot.sourceSize);
        check(entry.imageWidth === 60 && entry.imageHeight === 50, "and the card knows its size");
        waitForCards(2, copyLayout);
    }

    function copyLayout(): void {
        const window = panels()[0];
        const list = cards();
        check(list.length === 2, "two cards");
        check(list[0].entry === thumbs.entries[0] && list[1].entry === thumbs.entries[1], "the newest is at the bottom");
        check(list[1].y + list[1].height === window.area.height - 16, "on the bottom edge gap");
        check(list[0].y + list[0].height + 8 === list[1].y, "with 8 px between them");
        check(find(list[1], "captureThumbnailAction-save") !== null, "a copy-only capture offers Save");
        check(find(list[1], "captureThumbnailAction-save").text === "Save", "Save has a visible label");
        check(find(list[0], "captureThumbnailAction-save") !== null, "the saved card uses the same control layout");
        const image = find(list[1], "captureThumbnailImage");
        check(image.status === Image.Ready && image.paintedWidth >= list[1].width && image.paintedHeight >= list[1].height, "the copy fills its thumbnail");
        config({ thumbnailSeconds: 0, thumbnailCorner: "top-left" });
        waitForCards(2, () => {
            const newest = cards()[0];
            const point = newest.mapToItem(window.contentItem, 0, 0);
            check(window.anchors.left && !window.anchors.right && window.anchors.top && !window.anchors.bottom,
                "the compact panel follows the configured corner");
            check(newest.entry === thumbs.entries[1] && point.x === 16 && point.y === 16,
                "the newest card sits 16 px from the top left");
            config({ thumbnailSeconds: 0 });
            waitForCards(2, actionsStep);
        });
    }

    // 3. The hover buttons and the card body.
    function actionsStep(): void {
        const entry = thumbs.entries[1];
        const card = cardFor(entry);
        thumbs.copyEntry(entry);
        check(clipboardRecorder.copied.length === 3 && clipboardRecorder.copied[2] === entry.path && clipboardRecorder.existedAtCall,
            "Copy puts the preview file on the clipboard");
        check(thumbs.entries.length === 2, "and leaves the thumbnail");

        thumbs.open(entry);
        check(opener.urls.length === 1 && decodeURIComponent(opener.urls[0]).endsWith(entry.path) && opener.urls[0].indexOf("file:///") === 0,
            "Open image can still open the full capture: " + opener.urls[0]);

        // Save writes to Screenshots with the picker's naming.
        const preview = entry.temp;
        check(thumbs.saveEntry(entry), "the save operation succeeds");
        check(entry.saved && entry.path !== preview, "Save saves the capture");
        check(entry.path.indexOf(root.saveRoot + "/Screenshots/annotate-") === 0 && entry.path.endsWith(".png"), "in Screenshots with the default name: " + entry.path);
        check(WindowsFiles.isFile(entry.path), "the file exists");
        check(!WindowsFiles.isFile(preview) && entry.temp === "", "the preview file is gone");
        check(toastWith("Saved to") === "", "and no toast, because the thumbnail is the feedback");
        check(thumbs.saveEntry(entry) === true && entry.path.indexOf("(2)") < 0, "saving again does nothing");
        shot.source = "file:///" + entry.path;
        check(shot.status === Image.Ready && shot.sourceSize.width === 60 && shot.sourceSize.height === 50, "the saved file holds the same image");
        waitFor(() => find(card, "captureThumbnailImage")?.status === Image.Ready, () => {
            check(find(card, "captureThumbnailImage").status === Image.Ready, "and the picture stays");
            revealStep();
        }, "saved thumbnail image");
    }

    function revealStep(): void {
        const saved = thumbs.entries[1];
        const folder = root.saveRoot + "/Screenshots";
        const before = opener.urls.length;
        thumbs.reveal(saved);
        check(opener.urls.length === before + 1 && decodeURIComponent(opener.urls[before]).endsWith(folder), "Show in folder opens the folder of a saved capture");

        // Save a second copy-only capture through Show in folder.
        check(thumbs.addCopy(info(), savedPath), "a copy-only thumbnail can be added from any image file");
        const copy = thumbs.entries[2];
        check(copy.temp !== "" && WindowsFiles.isFile(copy.temp), "with its own preview file");
        thumbs.reveal(copy);
        check(copy.saved && WindowsFiles.isFile(copy.path) && copy.temp === "", "Show in folder saves a copy-only capture first");
        check(opener.urls.length === before + 2 && decodeURIComponent(opener.urls[before + 1]).endsWith(folder), "and then opens the folder");

        // A failing opener is reported.
        opener.result = false;
        thumbs.open(copy);
        check(toastWith("could not be opened") !== "", "an image that cannot be opened is reported");
        opener.result = true;

        // A copy the clipboard refuses is reported.
        clipboardRecorder.result = false;
        thumbs.copyEntry(copy);
        check(copy.copyOperation > 0 && !copy.copied, "an operation id is not success");
        Qt.callLater(() => step(() => {
            check(copy.copyFailed && !copy.copied && toastWith("could not be copied") !== "", "a refused copy is reported asynchronously");
            clipboardRecorder.result = true;
            saveFailureStep();
        }));
    }

    function saveFailureStep(): void {
        check(thumbs.addCopy(info(), savedPath), "another copy-only thumbnail");
        const entry = thumbs.entries[3];
        const preview = entry.temp;
        // Neither Screenshots nor the folder itself can be created below a file.
        thumbs.saveRoot = savedPath;
        check(thumbs.saveEntry(entry) === false, "a save that cannot write fails");
        check(!entry.saved && entry.temp === preview && WindowsFiles.isFile(preview), "and keeps the preview");
        check(toastWith("The image could not be saved") !== "", "with a toast");
        thumbs.saveRoot = root.saveRoot;

        // Screenshots cannot be created, so the folder itself is used.
        const fallback = root.stateFolder + "/thumbnail-fallback";
        powershell("$ErrorActionPreference='Stop'; New-Item -ItemType Directory -Force -Path '" + winPath(fallback)
            + "' | Out-Null; New-Item -ItemType File -Force -Path '" + winPath(fallback) + "\\Screenshots' | Out-Null", code => {
            check(code === 0, "the fallback case was set up");
            thumbs.saveRoot = fallback;
            check(thumbs.saveEntry(entry) === true, "the save falls back to the folder itself");
            check(entry.path.indexOf(fallback + "/annotate-") === 0 && WindowsFiles.isFile(entry.path), "as the picker does: " + entry.path);
            check(!WindowsFiles.isFile(preview), "and drops the preview file");
            thumbs.saveRoot = root.saveRoot;
            stackStep();
        });
    }

    // 4. Stacking and eviction.
    function stackStep(): void {
        thumbs.closeAll();
        waitForEmpty(() => {
            check(thumbs.entries.length === 0 && panels().length === 0, "closing every thumbnail removes the panel");
            check(WindowsFiles.isFile(savedPath), "and leaves the saved files alone");
            thumbs.addCopy(info(), savedPath);
            const copy = thumbs.entries[0];
            check(copy.temp !== "" && WindowsFiles.isFile(copy.temp), "the oldest is copy-only");
            for (let i = 0; i < 4; i++)
                check(thumbs.addSaved(info(), savedPath), "a saved thumbnail is added");
            check(thumbs.entries.length === 5, "five thumbnails");
            held.oldest = copy;
            held.oldestTemp = copy.temp;
            waitForCards(5, fiveStack);
        });
    }

    function fiveStack(): void {
        const window = panels()[0];
        const list = cards();
        check(panels().length === 1 && list.length === 5, "five cards in one panel");
        for (let i = 0; i < 5; i++)
            check(list[i].entry === thumbs.entries[i], "oldest highest, newest lowest: " + i);
        for (let i = 0; i < 4; i++)
            check(list[i].y + list[i].height + 8 === list[i + 1].y, "8 px between cards " + i + " and " + (i + 1));
        check(list[4].y + list[4].height === window.area.height - 16, "the newest on the bottom edge gap");
        check(window.width === list[4].width + 32 && window.height === 5 * list[4].height + 4 * 8 + 32,
            "five cards fill a stack-sized window with room for the shadows");
        // The input mask is one region per card. It covers every card and nothing
        // else: not the gaps between cards, not the margin, not the rest of the panel.
        const rects = maskRects(window);
        check(rects.length === 5, "one mask region per card: " + rects.length);
        for (let i = 0; i < 5; i++) {
            const card = list[i];
            const { x, y } = card.mapToItem(window.contentItem, 0, 0);
            for (const [px, py] of [[x + 1, y + 1], [x + card.width / 2, y + card.height / 2],
                    [x + card.width - 1, y + card.height - 1]])
                check(inMask(rects, px, py), "a point on card " + i + " is inside the mask");
            check(!inMask(rects, x + card.width / 2, y - 1), "the row above card " + i + " is outside");
            check(!inMask(rects, x - 1, y + card.height / 2), "and the column left of it");
            check(!inMask(rects, x + card.width + 1, y + card.height / 2), "and the column right of it");
            if (i + 1 < list.length)
                check(!inMask(rects, x + card.width / 2, y + card.height + 6), "the gap under card " + i + " is outside the mask");
        }
        check(!inMask(rects, 5, 5) && !inMask(rects, window.width - 3, window.height - 3),
            "the corner margins are outside the mask");
        // A sixth pushes out the oldest, a copy-only one, and its file with it.
        const firstSerial = thumbs.entries[1].serial;
        thumbs.addSaved(info(), savedPath);
        check(thumbs.entries.length === 5, "a sixth thumbnail pushes one out");
        check(thumbs.entries[0].serial === firstSerial && thumbs.entries.every(entry => entry !== held.oldest), "the oldest");
        check(!WindowsFiles.isFile(held.oldestTemp), "and deletes its preview file");
        // A seventh pushes out a saved one, whose file belongs to the user.
        thumbs.addSaved(info(), savedPath);
        check(thumbs.entries.length === 5 && WindowsFiles.isFile(savedPath), "a saved capture's file is never deleted");
        waitForCards(5, afterEviction);
    }

    function afterEviction(): void {
        const window = panels()[0];
        const list = cards();
        check(list.length === 5, "five cards after the evictions");
        for (let i = 0; i < 4; i++)
            check(list[i].y + list[i].height + 8 === list[i + 1].y, "the stack closed up: " + i);
        check(list[4].y + list[4].height === window.area.height - 16, "and still sits on the bottom edge gap");
        closeStep();
    }

    // 5. Close.
    function closeStep(): void {
        check(thumbs.addCopy(info(), savedPath), "a copy-only thumbnail on top of a full stack");
        const entry = thumbs.entries[4];
        const temp = entry.temp;
        check(thumbs.entries.length === 5 && WindowsFiles.isFile(temp), "it pushed the oldest out");
        // While it slides in, its mask region is where the card is drawn.
        waitFor(() => cardFor(entry)?.entered, () => {
            const card = cardFor(entry);
            const window = panels()[0];
            const rects = maskRects(window);
            const mask = card.maskItem;
            const drawn = card.mapToItem(window.contentItem, 0, 0);
            const resting = card.parent.mapToItem(window.contentItem, card.x, card.y);
            check(rects.length === 5, "a mask region per card while the oldest one leaves and the new one enters");
            check(Math.abs(mask.x - drawn.x) < 0.01 && mask.y === drawn.y, "the region follows the drawn card during the slide");
            check(card.slide >= 1 || mask.x > resting.x, "a card still sliding in is masked to the right of its resting place");
            check(card.fade > 0 ? mask.width === card.width : mask.width === 0, "and takes no presses until it is visible");
            waitFor(() => cardSettled(card), () => closeCard(entry, temp), "new card entrance");
        }, "new thumbnail card");
    }

    function closeCard(entry, temp): void {
        const card = cardFor(entry);
        check(card.slide === 1 && card.maskItem.x === card.mapToItem(panels()[0].contentItem, 0, 0).x,
            "after the slide the region is the card");
        find(card, "captureThumbnailAction-close").clicked();
        check(entry.closing, "Close starts the exit");
        waitFor(() => !thumbs.entries.includes(entry) && cards().length === 4, () => {
            check(thumbs.entries.length === 4 && !thumbs.entries.includes(entry), "the thumbnail is gone after the exit");
            check(!WindowsFiles.isFile(temp), "and so is its preview file");
            check(cards().length === 4, "with its card");
            check(maskRects(panels()[0]).length === 4, "and its mask region");
            waitForCards(4, () => {
                check(panels()[0].height === 4 * cards()[0].height + 3 * 8 + 32, "the window shrinks when the stack settles");
                clipboardDiscardStep();
            });
        }, "closed thumbnail card to disappear");
    }

    // 5a. Passive close keeps clipboard history; the X button discards it.
    function clipboardDiscardStep(): void {
        thumbs.closeAll();
        waitForEmpty(() => {
            config({ thumbnailSeconds: 0 });
            check(thumbs.addSaved(info(), savedPath), "a card for passive-close clipboard tracking");
            const passive = thumbs.entries[thumbs.entries.length - 1];
            thumbs.copyEntry(passive);
            waitFor(() => !!passive.clipboardHistoryId, () => {
                const passiveId = passive.clipboardHistoryId;
                thumbs.close(passive);
                waitFor(() => !thumbs.entries.includes(passive), () => {
                    check(clipboardHistoryRecorder.items.some(item => item.id === passiveId),
                        "passive close keeps the tracked clipboard-history item");
                    check(!clipboardHistoryRecorder.removed.includes(passiveId), "passive close removes no clipboard-history item");
                    explicitDiscardCopy();
                }, "passive close with tracked clipboard item");
            }, "passive copy to correlate");
        });
    }

    function explicitDiscardCopy(): void {
        check(thumbs.addSaved(info(), savedPath), "a card for explicit clipboard discard");
        const entry = thumbs.entries[thumbs.entries.length - 1];
        thumbs.copyEntry(entry);
        waitFor(() => !!entry.clipboardHistoryId && !!cardFor(entry), () => {
            const id = entry.clipboardHistoryId;
            cardFor(entry).perform("close");
            check(entry.closing && entry.explicitlyDiscarded, "the X button marks the entry as explicitly discarded");
            check(clipboardHistoryRecorder.removed.includes(id), "the X button removes the tracked clipboard-history item");
            waitFor(() => !thumbs.entries.includes(entry), () => {
                check(!clipboardHistoryRecorder.items.some(item => item.id === id), "the discarded item is gone from clipboard history");
                pickerCopySerialDiscard();
            }, "explicitly discarded card");
        }, "explicit copy to correlate");
    }

    // A picker-managed copy starts before its replacement card exists. Once the
    // card is added, its serial must still reach the already completed write so
    // X before correlation removes the clipboard item rather than publishing it.
    function pickerCopySerialDiscard(): void {
        check(thumbs.addSaved(info(), savedPath), "a card for picker-copy serial tracking");
        const entry = thumbs.entries[thumbs.entries.length - 1];
        clipboardRecorder.autoFinish = false;
        const operation = clipboardRecorder.copyImageFile(savedPath);
        thumbs.registerClipboardWrite(operation, null, ({}));
        clipboardRecorder.writeFinished(operation, true, "");
        thumbs.updateClipboardWriteSerial(operation, entry.serial);
        thumbs.discardEntry(entry);
        clipboardHistoryRecorder.publishImage();
        const id = clipboardHistoryRecorder.items[0].id;
        waitFor(() => clipboardHistoryRecorder.removed.includes(id), () => {
            check(!clipboardHistoryRecorder.items.some(item => item.id === id), "the late picker-copy clipboard item is discarded");
            check(clipboardHistoryRecorder.retained === 0, "serial-tracked discard releases clipboard history");
            clipboardRecorder.autoFinish = true;
            unrelatedClipboardCopyIsNotClaimed();
        }, "picker-copy serial discard to correlate");
    }

    // A clipboard item copied after a screenshot write must not satisfy that
    // write's correlation. Otherwise X would delete somebody else's clipboard
    // entry instead of the screenshot's own late history item.
    function unrelatedClipboardCopyIsNotClaimed(): void {
        const previousMs = thumbs.clipboardCorrelationMs;
        thumbs.clipboardCorrelationMs = 80;
        check(thumbs.addSaved(info(), savedPath), "a card for unrelated clipboard correlation");
        const entry = thumbs.entries[thumbs.entries.length - 1];
        clipboardRecorder.autoFinish = false;
        thumbs.copyEntry(entry, true);
        const operation = entry.copyOperation;
        clipboardRecorder.writeFinished(operation, true, "");
        const unrelated = "unrelated-newer-copy";
        clipboardHistoryRecorder.items = [{
            id: unrelated,
            kind: "image",
            timestamp: new Date(Date.now() + 2000).toISOString()
        }].concat(clipboardHistoryRecorder.items);
        later(60, () => {
            check(!entry.clipboardHistoryId, "a newer unrelated clipboard item is not claimed");
            check(!clipboardHistoryRecorder.removed.includes(unrelated), "the unrelated clipboard item is not removed");
            waitFor(() => clipboardHistoryRecorder.retained === 0, () => {
                check(!entry.clipboardHistoryId, "the unrelated item is still unclaimed at correlation expiry");
                thumbs.clipboardCorrelationMs = previousMs;
                clipboardRecorder.autoFinish = true;
                thumbs.close(entry);
                waitFor(() => !thumbs.entries.includes(entry), discardPendingCapture, "unrelated-correlation card to close");
            }, "unrelated clipboard correlation to expire", Date.now() + 1000);
        });
    }

    function discardPendingCapture(): void {
        const path = CUtils.newCaptureTempPath().replace(/\\/g, "/");
        check(CUtils.copyFile("file:///" + savedPath, "file:///" + path, true), "a pending capture file");
        const entry = thumbs.addPendingCapture(info(), path, "image://caelestia-capture-preview/fixture", 0);
        check(!!entry?.outputPending, "a provisional capture is pending");
        let revealed = false;
        entry.afterReveal = () => revealed = true;
        const copies = clipboardRecorder.copied.length;
        const historyItems = clipboardHistoryRecorder.items.length;
        thumbs.discardEntry(entry);
        check(entry.afterReveal === null && entry.explicitlyDiscarded, "the X button cancels the deferred capture action");
        thumbs.finish(entry);
        check(thumbs.completePendingCapture(path, true), "the late PNG completion still reaches its reservation");
        check(!revealed && clipboardRecorder.copied.length === copies, "no deferred copy runs after an explicit discard");
        check(clipboardHistoryRecorder.items.length === historyItems, "and no clipboard-history item appears");
        dragStep();
    }

    // 5b. Dragging the image out.
    //
    // The real drag runs a modal loop and needs a button held down, which an
    // offscreen window cannot have. The card turns a press and movement into a
    // call to the owner (bodyPressed, bodyMoved), which marks the entry as
    // dragging and calls `startDrag`. Here that is a recorder.

    function countFiles(folder, callback): void {
        list(folder, false, names => callback(names.length));
    }

    function dragStep(): void {
        thumbs.closeAll();
        waitForEmpty(() => {
            check(thumbs.entries.length === 0, "the stack is empty before the drag cases");
            config({ thumbnailSeconds: 0 });
            thumbs.addSaved(info(), savedPath);
            waitForCards(1, dragThreshold);
        });
    }

    function dragThreshold(): void {
        const entry = thumbs.entries[0];
        const card = cardFor(entry);
        const body = find(card, "captureThumbnailBody");
        const image = find(card, "captureThumbnailImage");
        check(card && body && image, "a saved capture with a card");
        check(!card.dragging && !card.armed && !entry.dragging, "nothing is dragging yet");

        // A short movement never starts a drag.
        const opened = opener.urls.length;
        card.bodyPressed(30, 40);
        check(card.armed, "a press on the body arms it");
        card.bodyMoved(30, 40);
        card.bodyMoved(32, 42);
        card.bodyMoved(33, 40);
        check(dragRecorder.calls.length === 0 && card.armed && !card.dragging, "movement below the system distance (4 px) starts nothing");
        card.bodyReleased();
        check(!card.armed, "the release disarms it");

        // A move without a press does nothing.
        card.bodyMoved(100, 100);
        check(dragRecorder.calls.length === 0, "a move with no press starts nothing");

        // Past the distance on either axis the press becomes a drag. Inside the
        // drag the card holds still, and nothing can close or move it.
        const before = { x: card.x, y: card.y };
        const seen = {};
        dragRecorder.during = (path, item) => {
            seen.path = path;
            seen.item = item;
            check(entry.dragging && card.dragging, "the card and the entry know it is dragging");
            check(card.paused, "which pauses its timeout");
            check(!card.armed, "the press is spent");
            check(card.fade === 1 && card.slide === 1 && card.shown, "the card is fully shown");
            thumbs.close(entry);
            check(!entry.closing && entry.closeAfterDrag, "a close during the drag waits for its end");
            thumbs.finish(entry);
            check(thumbs.entries.includes(entry), "so does a removal");
            check(thumbs.drag(entry, item) === false, "a second drag of the same preview does not start");
            check(WindowsFiles.isFile(path), "the file is there while it is dragged");
        };
        card.bodyPressed(30, 40);
        card.bodyMoved(32, 40);
        check(dragRecorder.calls.length === 0, "2 px across is not enough");
        card.bodyMoved(34, 40);
        dragRecorder.during = null;
        check(dragRecorder.calls.length === 1, "4 px across starts one drag");
        check(seen.path === entry.path && seen.path === savedPath, "of the saved file: " + seen.path);
        check(seen.item === image && image.objectName === "captureThumbnailImage", "with the image as the drag picture");
        check(dragRecorder.calls[0].existed, "which existed");
        check(!entry.dragging && !card.dragging, "the drag is over");
        check(card.dragged && !card.armed, "the click that its end can leave is not a click");
        check(entry.closing && !entry.closeAfterDrag, "and the close that arrived during it happens now");
        check(WindowsFiles.isFile(savedPath), "a saved file is never deleted by a drag");
        check(entry.dragFile === "" && thumbs.dragFiles.length === 0, "and a saved capture makes no drag file");
        check(before.x === card.x && before.y === card.y, "the card did not move during it: " + card.x + ", " + card.y);
        check(opener.urls.length === opened, "and the drag opened nothing");
        body.clicked(null);
        check(opener.urls.length === opened, "a click that follows a drag does not open the image");
        waitFor(() => !thumbs.entries.includes(entry), () => {
            check(!thumbs.entries.includes(entry), "the closed preview is gone after its exit");
            dragButtons();
        }, "dragged thumbnail to close");
    }

    function dragButtons(): void {
        check(thumbs.addCopy(info(), savedPath), "a copy-only thumbnail");
        waitForCards(1, () => {
            const entry = thumbs.entries[0];
            const card = cardFor(entry);
            const actions = find(card, "captureThumbnailActions");
            const calls = dragRecorder.calls.length;
            // The buttons are above the body. A press on a button never reaches
            // it, so it cannot become a drag. The body is below.
            card.manualHover = true;
            waitFor(() => actions.opacity === 1, () => {
                check(actions.visible, "the buttons are showing");
                for (const name of ["copy", "save", "reveal", "close", "pin", "edit"]) {
                    const button = find(card, "captureThumbnailAction-" + name);
                    const centre = card.mapFromItem(button, button.width / 2, button.height / 2);
                    check(card.childAt(centre.x, centre.y) === actions && button.contains(Qt.point(button.width / 2, button.height / 2)),
                        "a press on " + name + " lands on the buttons, not on the card body");
                    check(button.enabled && button.visible, name + " takes the press");
                }
                check(dragRecorder.calls.length === calls, "no drag started");
                card.manualHover = false;
                dragCopy(entry);
            }, "hover actions to finish fading in");
        });
    }

    function dragCopy(entry): void {
        const card = cardFor(entry);
        const temp = entry.temp;
        check(!entry.saved && temp !== "" && entry.path === temp && WindowsFiles.isFile(temp), "a copy-only capture shows its preview file");
        check(entry.dragFile === "" && thumbs.dragFiles.length === 0, "and has no drag file before it is dragged");
        countTemp(filesBefore => countFiles(saveRoot + "/Screenshots", shotsBefore => countDragDirs(dirsBefore => {
            dragRecorder.during = path => {
                check(path !== temp && WindowsFiles.isFile(path), "a copy-only capture drags a file of its own, not the preview file: " + path);
                check(isDragPath(path), "named like a screenshot, in a drag directory of its own in the temp directory: " + path);
                check(thumbs.entries[0].dragFile === path && thumbs.dragRecord(path) !== null, "which the owner tracks by that exact path");
            };
            check(thumbs.drag(entry, find(card, "captureThumbnailImage")), "the native drag layer offers the file");
            dragRecorder.during = null;
            const call = dragRecorder.calls[dragRecorder.calls.length - 1];
            const file = entry.dragFile;
            check(call.path === file && call.path !== temp && call.existed, "the drag was of the drag file");
            shot.source = "file:///" + file;
            check(shot.status === Image.Ready && shot.sourceSize.width === 60 && shot.sourceSize.height === 40, "which holds the same image: " + shot.sourceSize);
            check(!entry.saved && entry.temp === temp && entry.path === temp && entry.imagePath === temp, "the capture is still copy-only, and not saved by being dragged");
            check(WindowsFiles.isFile(temp), "the preview file survives the drag");
            check(WindowsFiles.isFile(file), "and so does the drag file, because a target may open it after the drop");
            check(thumbs.entries.includes(entry) && !entry.closing && !entry.dragging, "and the card stays");
            countTemp(filesAfter => countFiles(saveRoot + "/Screenshots", shotsAfter => countDragDirs(dirsAfter => {
                check(filesAfter === filesBefore, "no hand-over or preview file was made: " + filesBefore + " then " + filesAfter);
                check(shotsAfter === shotsBefore, "and none in the screenshots folder: " + shotsBefore + " then " + shotsAfter);
                check(dirsAfter === dirsBefore + 1, "one drag directory was made: " + dirsBefore + " then " + dirsAfter);
                check(toastWith("could not be dragged") === "", "with no error");
                // Esc or a drop nowhere is a drag that ran. A drag that could not
                // start is reported.
                card.bodyPressed(10, 10);
                dragRecorder.result = false;
                card.bodyMoved(10, 30);
                dragRecorder.result = true;
                check(toastWith("could not be dragged") !== "", "a drag that cannot start is reported");
                check(!entry.dragging && thumbs.entries.includes(entry) && WindowsFiles.isFile(temp), "and changes nothing");
                // The second drag of the same card offers the same file.
                check(dragRecorder.calls[dragRecorder.calls.length - 1].path === file && entry.dragFile === file, "a repeated drag reuses the drag file");
                check(thumbs.dragFiles.length === 1, "and makes no second one");
                countDragDirs(dirsReused => {
                    check(dirsReused === dirsBefore + 1, "nor a second directory");
                    dragMissing(entry);
                });
            })));
        })));
    }

    function dragMissing(entry): void {
        // The file of a saved capture may have been deleted by the user.
        const calls = dragRecorder.calls.length;
        const path = entry.path;
        const gone = CUtils.newCaptureTempPath().split("\\").join("/");
        check(gone !== "" && CUtils.removeCaptureTemp(gone), "a path to a missing file");
        entry.path = gone;
        check(thumbs.drag(entry, null) === false && dragRecorder.calls.length === calls, "a missing file starts no drag");
        entry.path = path;
        check(!entry.dragging, "and leaves the preview as it was");
        dragLifetime(entry);
    }

    // The lifetime of a drag file: it is removed once its card has closed and 5
    // minutes have passed since its last drag ended, whichever comes last. The
    // grace period is measured on the owner's clock, which these cases move.

    // A. The card closes first, a minute after the drag. The file waits.
    function dragLifetime(entry): void {
        const file = entry.dragFile;
        const temp = entry.temp;
        const record = thumbs.dragRecord(file);
        check(record !== null && !record.closed && record.path === file && thumbs.dragFiles.length === 1, "the drag file is tracked by its exact path, and its card is open");
        const ended = record.endedAt;
        check(ended === root.fakeNow, "with the time its last drag ended: " + ended);
        thumbs.dragSweepInterval = 50;
        root.fakeNow = ended + 60000;
        thumbs.close(entry);
        waitFor(() => !thumbs.entries.includes(entry), () => {
            check(!thumbs.entries.includes(entry), "the card closed");
            check(!WindowsFiles.isFile(temp), "and took its preview file");
            check(WindowsFiles.isFile(file), "but its drag file is still there, 1 minute after the last drag");
            const waiting = thumbs.dragRecord(file);
            check(waiting !== null && waiting.closed && waiting.endedAt === ended, "which now waits for the end of the grace period");
            check(thumbs.sweeping, "with a timer that looks for due files");
            root.fakeNow = ended + 299999;
            thumbs.sweepDragFiles();
            check(WindowsFiles.isFile(file), "1 ms short of 5 minutes it is kept");
            root.fakeNow = ended + 300000;
            waitFor(() => thumbs.dragFiles.length === 0, () => {
                check(!WindowsFiles.isFile(file) && thumbs.dragFiles.length === 0, "5 minutes after the last drag the timer removes it");
                check(!thumbs.sweeping, "and the timer stops");
                countDragDirs(count => {
                    check(count === 0, "with its directory: " + count);
                    dragGraceFirst();
                });
            }, "drag grace sweep");
        }, "dragged card to close before grace expires");
    }

    // B. The 5 minutes pass first, with the card still open. The file stays
    // until the card closes, and then goes at once.
    function dragGraceFirst(): void {
        check(thumbs.entries.length === 0, "the stack is empty");
        check(thumbs.addCopy(info(), savedPath), "a copy-only thumbnail");
        waitForCards(1, () => {
            const entry = thumbs.entries[0];
            const card = cardFor(entry);
            check(thumbs.drag(entry, find(card, "captureThumbnailImage")), "the native drag layer offers the file");
            const file = entry.dragFile;
            check(isDragPath(file) && WindowsFiles.isFile(file), "it was dragged");
            root.fakeNow += 400000;
            thumbs.sweepDragFiles();
            check(WindowsFiles.isFile(file) && !thumbs.dragRecord(file).closed, "10 minutes on, an open card still keeps its drag file");
            thumbs.close(entry);
            waitFor(() => !thumbs.entries.includes(entry), () => {
                check(!thumbs.entries.includes(entry), "the card closed");
                check(!WindowsFiles.isFile(file) && thumbs.dragFiles.length === 0, "and the file went with it, because the grace period was over");
                countDragDirs(count => {
                    check(count === 0, "and its directory: " + count);
                    dragEvict();
                });
            }, "dragged card to close after grace expires");
        });
    }

    // C. A sixth capture pushes the card out. The file outlives it by the grace
    // period and is removed by the first capture after that.
    function dragEvict(): void {
        check(thumbs.addCopy(info(), savedPath), "a copy-only thumbnail, the oldest");
        waitForCards(1, () => {
            const first = thumbs.entries[0];
            cardFor(first).bodyPressed(10, 10);
            cardFor(first).bodyMoved(10, 30);
            const file = first.dragFile;
            const ended = thumbs.dragRecord(file).endedAt;
            check(isDragPath(file) && WindowsFiles.isFile(file), "that was dragged");
            for (let i = 0; i < 4; i++)
                check(thumbs.addSaved(info(), savedPath), "a saved thumbnail is added");
            check(thumbs.entries.length === 5, "five thumbnails");
            root.fakeNow = ended + 1000;
            check(thumbs.addSaved(info(), savedPath), "a sixth arrives");
            check(!thumbs.entries.includes(first), "and pushes the oldest out");
            check(WindowsFiles.isFile(file) && thumbs.dragRecord(file).closed, "its drag file outlives it, 1 s after its last drag");
            root.fakeNow = ended + 299999;
            check(thumbs.addSaved(info(), savedPath), "another capture, 1 ms short of 5 minutes");
            check(WindowsFiles.isFile(file), "keeps it");
            root.fakeNow = ended + 300000;
            check(thumbs.addSaved(info(), savedPath), "and one at 5 minutes");
            check(!WindowsFiles.isFile(file) && thumbs.dragFiles.length === 0, "removes it");
            check(WindowsFiles.isFile(savedPath), "while the saved files are never touched");
            thumbs.closeAll();
            waitForEmpty(() => countDragDirs(count => {
                check(count === 0 && thumbs.entries.length === 0, "no drag directory is left: " + count);
                dragLocked();
            }));
        });
    }

    // D. A target still holds the file when it is due. The file stays and is
    // tried again until the target lets go.
    function dragLocked(): void {
        check(thumbs.addCopy(info(), savedPath), "a copy-only thumbnail");
        waitForCards(1, () => {
            const entry = thumbs.entries[0];
            cardFor(entry).bodyPressed(10, 10);
            cardFor(entry).bodyMoved(10, 30);
            const file = entry.dragFile;
            holdFile(file, () => step(() => {
                root.fakeNow += 400000;
                thumbs.close(entry);
                waitFor(() => !thumbs.entries.includes(entry), () => {
                    check(!thumbs.entries.includes(entry), "the card closed");
                    check(WindowsFiles.isFile(file), "a file that a target holds open is not removed");
                    check(thumbs.dragRecord(file) !== null && thumbs.sweeping, "it is remembered and tried again");
                    letGo(() => step(() => {
                        waitFor(() => thumbs.dragFiles.length === 0, () => {
                            check(!WindowsFiles.isFile(file) && thumbs.dragFiles.length === 0, "once the target lets go the timer removes it");
                            countDragDirs(count => {
                                check(count === 0, "with its directory: " + count);
                                thumbs.dragSweepInterval = 30000;
                                dragShutdown();
                            });
                        }, "released drag file to be swept");
                    }));
                }, "card with a locked drag file to close");
            }));
        });
    }

    // E. A shell reload (or quit) removes the drag files at once: one whose card
    // is still open, and one that is closed and not yet due.
    function dragShutdown(): void {
        const extra = extraThumbnails.createObject(root);
        check(CaptureUi.thumbnails === extra, "a new instance registers itself");
        check(extra.addCopy(info(), savedPath) && extra.addCopy(info(), savedPath), "it holds two copy-only thumbnails");
        const open = extra.entries[0];
        const closed = extra.entries[1];
        check(extra.drag(open, null) && extra.drag(closed, null), "both were dragged");
        const files = [open.dragFile, closed.dragFile];
        check(files.every(isDragPath) && files[0] !== files[1] && files.every(path => WindowsFiles.isFile(path)), "each has a drag file of its own");
        extra.finish(closed);
        check(extra.dragFiles.length === 2 && extra.dragRecord(files[1]).closed && !extra.dragRecord(files[0]).closed, "one card has closed, one is open, and both files are kept");
        check(files.every(path => WindowsFiles.isFile(path)), "within the grace period");
        extra.destroy();
        waitFor(() => CaptureUi.thumbnails === null, () => {
            check(files.every(path => !WindowsFiles.isFile(path)), "destroying the instance removes both");
            countDragDirs(count => {
                check(count === 0, "with their directories: " + count);
                check(CaptureUi.thumbnails === null, "and unregisters it");
                CaptureUi.thumbnails = thumbs;
                dragShutdownApi();
            });
        }, "destroyed thumbnails instance to unregister");
    }

    // The same through the explicit call that the quit signal also makes.
    function dragShutdownApi(): void {
        check(thumbs.addCopy(info(), savedPath), "a copy-only thumbnail");
        waitForCards(1, () => {
            const entry = thumbs.entries[0];
            cardFor(entry).bodyPressed(10, 10);
            cardFor(entry).bodyMoved(10, 30);
            const file = entry.dragFile;
            check(isDragPath(file) && WindowsFiles.isFile(file), "that was dragged");
            thumbs.removeAllDragFiles();
            check(!WindowsFiles.isFile(file) && thumbs.dragFiles.length === 0, "removeAllDragFiles removes it whatever its age");
            thumbs.closeAll();
            waitForEmpty(dragPaused);
        });
    }

    // The timeout stands still for as long as the drag runs, and then goes on
    // from where it was, as after hover.
    function dragPaused(): void {
        check(thumbs.entries.length === 0, "the stack is empty");
        config({ thumbnailSeconds: 1 });
        thumbs.addSaved(info(), savedPath);
        waitFor(() => cardFor(thumbs.entries[0])?.shown, () => {
            const entry = thumbs.entries[0];
            const card = cardFor(entry);
            // What the owner does for the length of the real drag.
            entry.dragging = true;
            check(card.dragging && card.paused, "a dragging card is paused");
            const elapsed = card.elapsed;
            later(2200, () => {
                check(thumbs.entries.includes(entry) && !entry.closing, "2 s into a 1 s timeout, the dragged preview is still there");
                check(card.elapsed === elapsed, "it used no time: " + elapsed + " then " + card.elapsed);
                entry.dragging = false;
                check(card.afterDrag && !card.hovered && !card.paused, "when the drag ends the pointer is not taken to still be over the card");
                waitForEmpty(() => {
                    check(!thumbs.entries.includes(entry), "and the timeout runs out as it does after hover");
                    dragEviction();
                });
            });
        }, "thumbnail timeout to start");
    }

    // A sixth preview does not push out one that is being dragged.
    function dragEviction(): void {
        config({ thumbnailSeconds: 0 });
        for (let i = 0; i < 5; i++)
            check(thumbs.addSaved(info(), savedPath), "a saved thumbnail is added");
        check(thumbs.entries.length === 5, "five thumbnails");
        const oldest = thumbs.entries[0];
        const second = thumbs.entries[1];
        oldest.dragging = true;
        check(thumbs.addSaved(info(), savedPath), "a sixth arrives during a drag");
        check(thumbs.entries.length === 5 && thumbs.entries.includes(oldest), "the dragged preview stays: five in all");
        check(!thumbs.entries.includes(second), "and the next oldest is pushed out");
        thumbs.closeAll();
        check(oldest.closeAfterDrag && !oldest.closing, "closing everything waits for the drag too");
        oldest.dragging = false;
        waitFor(() => thumbs.entries.length === 1, () => {
            check(thumbs.entries.length === 1 && thumbs.entries[0] === oldest, "the others went");
            thumbs.close(oldest);
            waitForEmpty(() => {
                check(thumbs.entries.length === 0, "and the dragged one closes once it is let go");
                timeoutStep();
            });
        }, "cards not being dragged to close");
    }

    // 6. The timeout, and the pause.
    function timeoutStep(): void {
        thumbs.closeAll();
        waitForEmpty(() => {
            check(thumbs.entries.length === 0, "the stack is empty");
            config({ thumbnailSeconds: 1 });
            check(thumbs.seconds === 1, "the timeout follows the config");
            thumbs.addSaved(info(), savedPath);
            thumbs.addCopy(info(), savedPath);
            held.kept = thumbs.entries[0];
            held.timed = thumbs.entries[1];
            held.timedTemp = held.timed.temp;
            waitFor(() => !!cardFor(held.kept), () => {
                cardFor(held.kept).manualHover = true;
                waitFor(() => !thumbs.entries.includes(held.timed), afterTimeout, "unhovered thumbnail to time out");
            }, "thumbnail to hover");
        });
    }

    function afterTimeout(): void {
        check(thumbs.entries.length === 1 && thumbs.entries[0] === held.kept, "after 1 s the thumbnail the pointer is not over is gone");
        check(!WindowsFiles.isFile(held.timedTemp), "with its preview file");
        const card = cardFor(held.kept);
        check(card.elapsed === 0 || card.elapsed < 1000, "the one under the pointer has not used its time: " + card.elapsed);
        card.manualHover = false;
        waitForEmpty(() => {
            check(thumbs.entries.length === 0, "it goes once the pointer leaves");
            noTimeoutStep();
        });
    }

    function noTimeoutStep(): void {
        config({ thumbnailSeconds: 0 });
        thumbs.addSaved(info(), savedPath);
        later(2000, () => {
            check(thumbs.entries.length === 1, "a timeout of 0 never closes the thumbnail");
            config({ thumbnailSeconds: -3 });
            check(thumbs.seconds === 5, "a negative timeout falls back to 5 s");
            config({});
            check(thumbs.seconds === 5 && thumbs.enabled, "and so does a missing one");
            suspendStep();
        });
    }

    // 7. The picker and the thumbnails take turns.
    function suspendStep(): void {
        config({ thumbnailSeconds: 0 });
        check(panels()[0].visible, "the panel is visible");
        const card = cards()[0];
        check(CaptureUi.screenshot("open") === true, "a new picker is asked to open");
        pickerOpened(() => {
            check(picker.opened && thumbs.suspended && !panels()[0].visible, "the panel is hidden while the picker is open");
            check(thumbs.entries.length === 1, "and keeps its thumbnails");
            check(!card.visible && card.fade === 1 && card.slide === 1 && card.maskItem.width === 0,
                "suspension hides the card and turns off input without rewinding the entrance");
            readyAll();
            find(pickerWindows()[0].contentItem, "areaPicker").dismissByKey();
            pickerClosed(() => {
                check(!picker.opened && !thumbs.suspended && panels()[0].visible, "Esc brings it back");
                check(thumbs.entries.length === 1, "with nothing added");
                clipboardFailureStep();
            });
        });
    }

    // 8. A copy the clipboard refuses shows no thumbnail.
    function clipboardFailureStep(): void {
        clipboardRecorder.result = false;
        check(CaptureUi.screenshot("openClip") === true, "openClip is asked to open");
        pickerOpened(() => pickerReady(() => {
            const area = find(pickerWindows()[0].contentItem, "areaPicker");
            picker.startEditing(area, Capture.exportPlan({ x: 10, y: 10, width: 30, height: 30 }, area.geometry, area.dpr));
            area.exportEdit("copy");
            waitFor(() => !picker.saving, () => {
                check(toastWith("could not be copied") !== "", "the refused copy is reported");
                check(thumbs.entries.length === 1, "and adds no thumbnail");
                clipboardRecorder.result = true;
                disabledStep();
            }, "clipboard failure");
        }));
    }

    // 9. Turning it off.
    function disabledStep(): void {
        config({ thumbnail: false });
        check(!thumbs.enabled, "windows.capture.thumbnail = false turns it off");
        waitForEmpty(() => {
            check(thumbs.entries.length === 0 && panels().length === 0, "and closes the ones on screen");
            countTemp(before => {
                tempBefore = before;
                check(thumbs.addSaved(info(), savedPath) === false, "nothing is added for a saved capture");
                check(thumbs.addCopy(info(), savedPath) === false, "or for a copy");
                countTemp(after => {
                    check(after === tempBefore, "and no preview file is made: " + tempBefore + " then " + after);
                    // The picker itself still works.
                    check(CaptureUi.screenshot("openClip") === true, "the picker still opens");
                    pickerOpened(() => pickerReady(() => {
                        selectRegion(10, 10, 40, 40);
                        check(picker.editing && !picker.saving, "disabling thumbnails keeps the direct editor");
                        picker.editPicker.exportEdit("copy");
                        pickerClosed(offResult);
                    }));
                });
            });
        });
    }

    function offResult(): void {
        check(clipboardRecorder.copied.length > 0 && thumbs.entries.length === 0 && panels().length === 0, "a copy still works and shows no thumbnail");
        config({ thumbnail: true, thumbnailSeconds: 0 });
        check(thumbs.enabled, "turning it back on works without a restart");
        reloadStep();
    }

    // 10. A shell reload leaves no preview file.
    function reloadStep(): void {
        const extra = extraThumbnails.createObject(root);
        check(CaptureUi.thumbnails === extra, "a new instance registers itself");
        check(extra.addCopy(info(), savedPath), "it holds a copy-only thumbnail");
        const temp = extra.entries[0].temp;
        check(WindowsFiles.isFile(temp), "with a preview file");
        extra.destroy();
        waitFor(() => CaptureUi.thumbnails === null, () => {
            check(CaptureUi.thumbnails === null, "destroying the instance unregisters it");
            // The async image loader can still be closing its file handle.
            waitFor(() => !WindowsFiles.isFile(temp), () => {
                check(!WindowsFiles.isFile(temp), "destroying the instance deletes the preview file");
                CaptureUi.thumbnails = thumbs;
                lockStep();
            }, "destroyed thumbnails instance to release its preview file");
        }, "destroyed thumbnails instance to unregister");
    }

    // 11. A preview file that a viewer holds open is deleted later.
    //
    // The helper opens the file for reading without delete sharing, which is what
    // a viewer does, so Windows refuses to delete it until the helper lets go.
    // It creates a flag file once it holds the file and lets go when a second flag
    // file appears.
    // `path` is one path or a list of paths, all held by the same helper.
    function holdFile(path, callback): void {
        const base = root.stateFolder + "/thumbnail-lock-" + (++lockCount);
        held.flag = base + ".held";
        held.release = base + ".release";
        const list = (Array.isArray(path) ? path : [path]).map(item => "'" + winPath(item) + "'").join(",");
        holder.command = [root.powerShellExe,
            "-NoProfile", "-NonInteractive", "-Command",
            "$ErrorActionPreference='Stop'; $held = @(foreach ($p in @(" + list + ")) { [IO.File]::Open($p, 'Open', 'Read', 'Read') }); "
            + "New-Item -ItemType File -Force -Path '" + winPath(held.flag) + "' | Out-Null; "
            + "while (-not (Test-Path -LiteralPath '" + winPath(held.release) + "')) { Start-Sleep -Milliseconds 50 }; "
            + "foreach ($f in $held) { $f.Close() }"];
        holder.running = true;
        waitFor(() => WindowsFiles.isFile(held.flag), callback, "file lock");
    }

    function letGo(callback): void {
        check(CUtils.copyFile("file:///" + held.flag, "file:///" + held.release, false), "the lock is released");
        waitFor(() => !holder.running, callback, "file lock to release");
    }

    function waitFor(condition, callback, description, deadline = Date.now() + 10000): void {
        if (condition())
            callback();
        else if (Date.now() >= deadline)
            throw new Error("Timed out waiting for " + description);
        else
            later(25, () => waitFor(condition, callback, description, deadline));
    }

    property int lockCount: 0

    function lockStep(): void {
        check(thumbs.entries.length === 0 && thumbs.pendingTemps.length === 0 && !thumbs.retrying, "nothing is waiting to be deleted yet");
        thumbs.retryInterval = 100;
        check(thumbs.addCopy(info(), savedPath), "a copy-only thumbnail");
        const entry = thumbs.entries[0];
        const temp = entry.temp;
        holdFile(temp, () => step(() => {
            thumbs.close(entry);
            waitFor(() => !thumbs.entries.includes(entry), () => {
                check(!thumbs.entries.includes(entry), "the thumbnail closed");
                check(WindowsFiles.isFile(temp), "but Windows kept its locked preview file");
                check(thumbs.pendingTemps.length === 1 && thumbs.pendingTemps[0] === temp, "which the scope remembers");
                check(thumbs.retrying, "and retries on a timer");
                letGo(() => step(() => {
                    waitFor(() => thumbs.pendingTemps.length === 0, () => {
                        check(!WindowsFiles.isFile(temp), "once the viewer lets go, a retry deletes it");
                        check(thumbs.pendingTemps.length === 0 && !thumbs.retrying, "and the retry timer stops");
                        nextCaptureRetry();
                    }, "released preview to be retried");
                }));
            }, "thumbnail with locked preview to close");
        }));
    }

    function nextCaptureRetry(): void {
        // A very long interval, so only the next capture can retry.
        thumbs.retryInterval = 600000;
        check(thumbs.addCopy(info(), savedPath), "another copy-only thumbnail");
        const entry = thumbs.entries[0];
        const temp = entry.temp;
        holdFile(temp, () => step(() => {
            thumbs.close(entry);
            waitFor(() => !thumbs.entries.includes(entry), () => {
                check(WindowsFiles.isFile(temp) && thumbs.pendingTemps.includes(temp), "the locked file is remembered again");
                letGo(() => later(500, () => {
                    check(WindowsFiles.isFile(temp), "with a long interval nothing retries by itself");
                    check(thumbs.addSaved(info(), savedPath), "the next capture arrives");
                    check(!WindowsFiles.isFile(temp) && thumbs.pendingTemps.length === 0, "and retries the deletion at once");
                    check(!thumbs.retrying, "so the timer stops");
                    saveWhileLocked();
                }));
            }, "second thumbnail with locked preview to close");
        }));
    }

    // Save while a viewer holds the preview file, then a retry, then a reload of
    // the card's image. The card must already show the saved file by then.
    function saveWhileLocked(): void {
        thumbs.retryInterval = 100;
        check(thumbs.addCopy(info(), savedPath), "a copy-only thumbnail");
        const entry = thumbs.entries[thumbs.entries.length - 1];
        const temp = entry.temp;
        check(entry.imagePath === temp, "the card shows the preview file");
        waitFor(() => find(cardFor(entry), "captureThumbnailImage")?.status === Image.Ready, () => {
            const image = find(cardFor(entry), "captureThumbnailImage");
            check(image.status === Image.Ready && decodeURIComponent(String(image.source)).endsWith(temp), "and has loaded it");
            holdFile(temp, () => step(() => {
                check(thumbs.saveEntry(entry) === true && entry.saved, "Save works while the preview file is locked");
                check(entry.imagePath === entry.path && entry.path !== temp, "the card now shows the saved file");
                check(decodeURIComponent(String(image.source)).endsWith(entry.path), "its image source changed first");
                check(entry.temp === "" && WindowsFiles.isFile(temp) && thumbs.pendingTemps.includes(temp), "then the locked preview file went on the retry list");
                check(!thumbs.isShown(temp), "no live card shows a file on the list");
                waitFor(() => image.status === Image.Ready, () => {
                    check(image.status === Image.Ready, "the saved file is loaded");
                    letGo(() => step(() => {
                        waitFor(() => thumbs.pendingTemps.length === 0, () => {
                            check(!WindowsFiles.isFile(temp) && thumbs.pendingTemps.length === 0, "the retry deleted the preview file");
                            // A new size makes the image load again. It reads the saved file.
                            const before = image.sourceSize.width;
                            config({ thumbnailSeconds: 0, thumbnailScale: 0.7 });
                            check(image.sourceSize.width > 0 && image.sourceSize.width !== before, "a new size asks for a new decode: " + before + " then " + image.sourceSize.width);
                            waitFor(() => image.status === Image.Ready, () => {
                                check(image.status === Image.Ready, "and the image stays valid after the preview file is gone");
                                config({ thumbnailSeconds: 0 });
                                capStep();
                            }, "reloaded saved preview");
                        }, "locked preview retry");
                    }));
                }, "saved preview image");
            }));
        }, "preview image before locking");
    }

    // The retry list holds at most pendingLimit paths.
    function capStep(): void {
        thumbs.pendingLimit = 3;
        const paths = [];
        for (let i = 0; i < 4; i++)
            paths.push(CUtils.newCaptureTempPath().split("\\").join("/"));
        check(paths.every(path => path !== "" && WindowsFiles.isFile(path)), "four temp files");
        holdFile(paths, () => step(() => {
            const dropped = thumbs.droppedCount;
            for (const path of paths)
                thumbs.deleteTemp(path);
            check(thumbs.pendingTemps.length === 3 && thumbs.droppedCount === dropped + 1, "the list stops at its limit and drops one");
            check(thumbs.pendingTemps[0] === paths[1] && thumbs.pendingTemps[2] === paths[3], "the oldest path");
            check(WindowsFiles.isFile(paths[0]), "whose file stays in the temp directory");
            thumbs.deleteTemp(paths[3]);
            check(thumbs.pendingTemps.length === 3 && thumbs.droppedCount === dropped + 1, "a path already on the list is not added twice");
            letGo(() => step(() => {
                waitFor(() => thumbs.pendingTemps.length === 0, () => {
                    check(thumbs.pendingTemps.length === 0 && paths.slice(1).every(path => !WindowsFiles.isFile(path)), "the three that were kept are deleted once released");
                    check(CUtils.removeCaptureTemp(paths[0]) === true, "the dropped one can still be removed by hand");
                    thumbs.pendingLimit = 20;
                    reloadWithLock();
                }, "all remembered previews to be deleted");
            }));
        }));
    }

    // Hold the preview without delete sharing through teardown so the
    // retired file must be retried after the thumbnail scope goes away.
    function reloadWithLock(): void {
        const extra = extraThumbnails.createObject(root);
        check(extra.addCopy(info(), savedPath), "a new instance holds a copy-only thumbnail");
        const temp = extra.entries[0].temp;
        holdFile(temp, () => step(() => {
            extra.destroy();
            waitFor(() => CaptureUi.thumbnails === null, () => {
                check(WindowsFiles.isFile(temp), "a file that is still locked when the shell reloads stays");
                letGo(() => step(() => {
                    waitFor(() => !WindowsFiles.isFile(temp), () => {
                        check(!WindowsFiles.isFile(temp), "teardown cleanup deletes the preview after the handle closes");
                        CaptureUi.thumbnails = thumbs;
                        thumbs.retryInterval = 30000;
                        finalStep();
                    }, "teardown cleanup to delete the released preview file");
                }));
            }, "destroyed thumbnails instance to unregister");
        }));
    }

    function finalStep(): void {
        asyncCopyCases(0);
    }

    readonly property var writeErrors: ["read-failed", "decode-failed", "allocation-failed", "clipboard-busy", "set-failed"]

    function asyncCopyCases(index: int): void {
        check(thumbs.addSaved(info(), savedPath), "entry for async copy");
        const entry = thumbs.entries[thumbs.entries.length - 1];
        clipboardRecorder.result = false;
        clipboardRecorder.error = writeErrors[index];
        thumbs.copyEntry(entry);
        check(entry.copyOperation > 0 && !entry.copied, "no synchronous success");
        Qt.callLater(() => step(() => {
            check(entry.copyFailed && !entry.copied && !entry.copyOperation && thumbs.entries.includes(entry), writeErrors[index] + " keeps the entry");
            check(cardFor(entry).paused, "failure pauses dismissal for retry/save");
            clipboardRecorder.result = true;
            thumbs.copyEntry(entry);
            Qt.callLater(() => step(() => {
                check(entry.copied && !entry.copyFailed && !entry.copyOperation, "retry confirms success asynchronously");
                thumbs.finish(entry);
                if (index + 1 < writeErrors.length)
                    asyncCopyCases(index + 1);
                else
                    asyncCopyTimeout();
            }));
        }));
    }

    function asyncCopyTimeout(): void {
        clipboardRecorder.autoFinish = false;
        thumbs.copyTimeout = 30;
        check(thumbs.addSaved(info(), savedPath), "entry for missing result");
        const entry = thumbs.entries[thumbs.entries.length - 1];
        thumbs.copyEntry(entry);
        const stale = entry.copyOperation;
        thumbs.close(entry);
        Qt.callLater(() => step(() => {
            clipboardRecorder.writeFinished(stale, true, "");
            check(!thumbs.entries.includes(entry) || !entry.copied, "a closed entry ignores late success");
            thumbs.finish(entry);
            check(thumbs.addSaved(info(), savedPath), "new entry");
            const next = thumbs.entries[thumbs.entries.length - 1];
            thumbs.copyEntry(next);
            const current = next.copyOperation;
            clipboardRecorder.writeFinished(stale, true, "");
            check(next.copyOperation === current && !next.copied, "old result cannot finish a new entry");
            waitFor(() => !next.copyOperation, () => {
                check(!next.copyOperation && next.copyFailed && !next.copied && thumbs.entries.includes(next), "missing result keeps entry for retry/save");
                clipboardRecorder.writeFinished(current, true, "");
                check(!next.copied, "success after timeout is ignored");
                thumbs.finish(next);
                clipboardRecorder.autoFinish = true;
                macshotActions();
            }, "missing clipboard result to time out");
        }));
    }

    function macshotActions(): void {
        check(thumbs.addCopy(info(), savedPath), "an unsaved card can be pinned");
        const entry = thumbs.entries[thumbs.entries.length - 1];
        waitFor(() => !!cardFor(entry), () => {
            cardFor(entry).perform("pin");
            check(entry.closing && thumbs.pins.length === 1, "Pin closes the thumbnail and opens a pinned image");
            const pin = thumbs.pins[0];
            check(pin.path !== entry.path && WindowsFiles.isFile(pin.path), "the pin holds its own scratch image");
            thumbs.finish(entry);
            check(WindowsFiles.isFile(pin.path), "closing the original card leaves the pinned image intact");
            thumbs.unpin(pin);
            check(thumbs.pins.length === 0, "unpin closes the pinned image");
            waitFor(() => {
                thumbs.retryTemps();
                return !WindowsFiles.isFile(pin.path);
            }, () => {
                check(!WindowsFiles.isFile(pin.path), "unpin removes the scratch image");

                check(thumbs.addSaved(info(), savedPath), "a card to dismiss by clicking its image");
                const clicked = thumbs.entries[thumbs.entries.length - 1];
                waitFor(() => !!find(cardFor(clicked), "captureThumbnailBody"), () => {
                    find(cardFor(clicked), "captureThumbnailBody").clicked(null);
                    check(clicked.closing && WindowsFiles.isFile(savedPath), "a body click dismisses without changing the saved file");
                    thumbs.finish(clicked);
                    check(thumbs.addSaved(info(), savedPath), "a card to Copy");
                    const copied = thumbs.entries[thumbs.entries.length - 1];
                    waitFor(() => !!cardFor(copied), () => {
                        cardFor(copied).perform("copy");
                        check(copied.copyOperation > 0 && !copied.closing, "the Copy action waits for confirmation");
                        Qt.callLater(() => step(() => {
                            check(copied.copied && copied.closing, "Copy dismisses after success");
                            cleanupFinal();
                        }));
                    }, "card to copy");
                }, "card to dismiss");
            }, "unpin to remove the scratch image");
        }, "card to pin");
    }

    function cleanupFinal(): void {
        thumbs.closeAll();
        waitForEmpty(() => {
            check(thumbs.entries.length === 0 && panels().length === 0, "everything is closed");
            // A retiring card can still hold its preview file for one more
            // event-loop turn. The retry list is the owner's cleanup path, so
            // drain it before asserting that the temp directory is empty.
            waitFor(() => {
                thumbs.retryTemps();
                return thumbs.pendingTemps.length === 0;
            }, () => countTemp(left => countDragDirs(dirs => {
                check(left === 0, "no hand-over or preview file is left in the temp directory: " + left);
                check(dirs === 0 && thumbs.dragFiles.length === 0, "and no drag file or directory: " + dirs);
                GlobalConfig.windows = {};
                CaptureUi.glazierProvider = Glazier;
                console.log("CAELESTIA_CAPTURE_THUMBNAIL_PASS " + assertions);
                Qt.quit();
            })), "remaining preview files to be deleted");
        });
    }
}
