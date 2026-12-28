import QtQuick
import QtTest
import Quickshell
import Quickshell.Wayland
import Caelestia
import Caelestia.Config
import qs.components
import qs.modules.drawers
import qs.modules.launcher.services
import qs.services as Services

// The launcher and session use the production ContentWindow and its card-sized
// focus companion. Drawers without a companion must still provide a visible,
// non-activating target for outside-click dismissal. The monitor-sized window
// must stay non-activating throughout.
ShellRoot {
    id: root

    settings.watchFiles: false

    property int assertions: 0
    property int step: 0
    property int attempts: 0
    property var input
    property real sessionOpenLeft: 0
    property var nativeGeometry: null
    property real launcherHeightBeforeFilter: 0
    property int initialLauncherCount: 0
    property int launcherOpenSamples: 0
    property int sessionOpenSamples: 0
    property int filterSamples: 0
    property int intermediateFilterSamples: 0
    property int settledFilterFrames: 0
    property real lastFilterHeight: -1
    property int hoverInsideAttempts: 0
    property int hoverOutsideAttempts: 0
    property int wallpaperSettledFrames: 0
    property real lastWallpaperWidth: -1
    property string selectedAppId: ""
    property var wallpaperFixture: []
    // Launcher exit, rapid reopen and typing stress (#196).
    property int launcherExitSamples: 0
    property int reopenSamples: 0
    property int stressIndex: 0
    property int stressSettledFrames: 0
    property int longNameIndex: -1
    property bool reopenRequested: false
    // Render mode keeps Quickshell's production scene-graph context and
    // animation driver, saves companion frames, and reports the graphics API
    // Qt actually used. It skips the sidebar and dashboard, whose media
    // animations warn under that driver; the fast suite still covers them.
    readonly property bool renderMode: Quickshell.env("CAELESTIA_DRAWER_FOCUS_RENDER") === "1"
    readonly property string captureDir: Quickshell.env("CAELESTIA_DRAWER_FOCUS_CAPTURE_DIR") ?? ""
    property int pendingCaptures: 0
    property var captures: []
    readonly property var stressKeys: [Qt.Key_W, Qt.Key_I, Qt.Key_N, Qt.Key_D,
        Qt.Key_Backspace, Qt.Key_Backspace, Qt.Key_Backspace, Qt.Key_Backspace]
    readonly property var stressLengths: [1, 2, 3, 4, 3, 2, 1, 0]

    readonly property var win: content
    readonly property var focusWindow: content.focusWindow
    readonly property var grab: content.focusGrab

    ContentWindow {
        id: content
        screen: Quickshell.screens[0]
        visible: true
        interactionEnabled: true
    }

    Item {
        id: shearHost
        width: 300
        height: 300

        Item {
            id: shearSource
            width: 300
            height: 300
        }

        QtObject {
            id: shearFocusWindow
            property string surface: "shear"
            property Item contentHost: shearHost
            property real contentX: 0
            property real contentY: 0
            property real viewportX: 0
            property real viewportY: 0
            property real viewportWidth: 300
            property real viewportHeight: 300
            property bool viewportClips: true
        }

        FocusCardProxy {
            id: shearProxy
            focusWindow: shearFocusWindow
            sourceItem: shearSource
            focusSurface: "shear"
            inputTransformMatrix: Qt.matrix4x4(1, 0.5, 0, -25,
                0, 1, 0, 0,
                0, 0, 1, 0,
                0, 0, 0, 1)
            contentItem: shearContent
            active: true

            Item {
                id: shearContent
                x: 0
                y: 0
                width: 100
                height: 100
            }
        }
    }

    QtObject {
        id: appCatalog

        property var applications: ({ values: [] })
        property bool scanCompleted: false
        property string scanError: ""
        property var executed: []

        function lookup(appId): var {
            return (applications.values ?? []).find(entry => entry.id === appId) ?? null;
        }
        function execute(entry): bool {
            executed.push(entry?.id ?? "");
            return true;
        }
    }

    QtObject {
        id: appStore

        property var frequencies: ({})

        function frequencyFor(id): int {
            return 0;
        }
        function increment(id): int {
            return 1;
        }
    }

    readonly property Component entryComponent: Component {
        QtObject {
            property string id
            property string name
            property string comment: ""
            property string execString: ""
            property var command: []
            property string icon: ""
        }
    }

    Component {
        id: keyComponent
        TestCase { when: false }
    }

    function check(value, description): void {
        assertions++;
        if (!value)
            throw new Error(description);
    }

    function findObject(object, name, seen): var {
        seen = seen ?? [];
        if (!object || seen.indexOf(object) >= 0)
            return null;
        seen.push(object);
        if (object.objectName === name)
            return object;
        for (const child of object.children ?? []) {
            const found = findObject(child, name, seen);
            if (found)
                return found;
        }
        for (const child of object.data ?? []) {
            const found = findObject(child, name, seen);
            if (found)
                return found;
        }
        for (const child of [object.item, object.contentItem]) {
            const found = child && child !== object ? findObject(child, name, seen) : null;
            if (found)
                return found;
        }
        return null;
    }

    function findLauncherAppList(object): var {
        return findObject(object, "combinedLauncherAppList") ?? findObject(object, "launcherAppList");
    }

    function checkGrabTarget(target, label): void {
        check(grab.windows.length === 1 && grab.windows[0] === target,
            label + ": focus grab targets " + (target === focusWindow ? "the companion" : "the drawer host"));
        check(grab.windows.every(window => window.visible),
            label + ": every focus grab target is visible");
    }

    function checkClosed(label): void {
        check(win.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
            label + ": monitor-sized window keyboardFocus is None");
        check(!win.focusable, label + ": monitor-sized window is not focusable");
        check(focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
            label + ": companion keyboardFocus is None");
        check(!focusWindow.focusable, label + ": companion is not focusable");
        checkGrabTarget(win, label);
    }

    function checkOpen(surface, label): void {
        check(win.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
            label + ": monitor-sized window keyboardFocus stays None");
        check(!win.focusable, label + ": monitor-sized window stays unfocusable");
        check(focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand,
            label + ": companion keyboardFocus is OnDemand");
        check(focusWindow.focusable, label + ": companion is focusable");
        check(focusWindow.visible, label + ": companion is visible");
        check(focusWindow.WlrLayershell.layer === WlrLayer.Overlay,
            label + ": companion uses the overlay layer");
        check(focusWindow.color.a === 0, label + ": companion background is transparent");
        check(focusWindow.surface === surface,
            label + ": companion targets " + surface);
        check(focusWindow.width > 0 && focusWindow.width <= win.width - focusWindow.minimumFullscreenWidthClearance,
            label + ": companion keeps the guaranteed fullscreen width clearance");
        check(focusWindow.height > 0 && focusWindow.height <= win.height,
            label + ": companion height stays within the monitor");
        checkGrabTarget(focusWindow, label);
    }

    function checkDrawerHostGrab(label): void {
        check(win.visible, label + ": drawer host is visible");
        check(!focusWindow.visible, label + ": companion is hidden");
        check(win.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
            label + ": drawer host keyboardFocus stays None");
        check(!win.focusable, label + ": drawer host stays unfocusable");
        checkGrabTarget(win, label);
    }

    function captureNativeGeometry(): var {
        return {
            left: focusWindow.margins.left,
            top: focusWindow.margins.top,
            width: focusWindow.implicitWidth,
            height: focusWindow.implicitHeight
        };
    }

    function checkNativeGeometry(label): void {
        check(focusWindow.margins.left === focusWindow.bandX,
            label + ": companion native x matches the stable surface band");
        check(focusWindow.margins.top === 0,
            label + ": companion native y stays at the monitor top");
        check(focusWindow.implicitWidth === focusWindow.bandWidth,
            label + ": companion native width matches the stable surface band");
        check(focusWindow.implicitWidth <= focusWindow.screen.width - focusWindow.minimumFullscreenWidthClearance,
            label + ": companion native width keeps the guaranteed fullscreen clearance");
        check(focusWindow.implicitHeight === Math.max(1, Math.round(focusWindow.screen.height)),
            label + ": companion native height matches the fixed band height");
    }

    function checkNativeGeometryStable(label): void {
        check(nativeGeometry !== null, label + ": native geometry baseline exists");
        check(focusWindow.margins.left === nativeGeometry.left
            && focusWindow.margins.top === nativeGeometry.top
            && focusWindow.implicitWidth === nativeGeometry.width
            && focusWindow.implicitHeight === nativeGeometry.height,
            label + ": native margins and implicit size remain stable");
    }

    function layoutPosition(item): point {
        const panels = content.interactionWrapper.panels;
        let x = item.x;
        let y = item.y;
        let parent = item.parent;
        while (parent && parent !== panels) {
            x += parent.x;
            y += parent.y;
            parent = parent.parent;
        }
        return Qt.point(panels.x + x, panels.y + y);
    }

    function itemBoundsInHost(item, host): rect {
        if (!item || !host)
            return Qt.rect(0, 0, 0, 0);
        const points = [
            item.mapToItem(host, 0, 0),
            item.mapToItem(host, item.width, 0),
            item.mapToItem(host, 0, item.height),
            item.mapToItem(host, item.width, item.height)
        ];
        let left = Infinity;
        let top = Infinity;
        let right = -Infinity;
        let bottom = -Infinity;
        for (const point of points) {
            left = Math.min(left, point.x);
            top = Math.min(top, point.y);
            right = Math.max(right, point.x);
            bottom = Math.max(bottom, point.y);
        }
        if (!isFinite(left) || right <= left || bottom <= top)
            return Qt.rect(0, 0, 0, 0);
        return Qt.rect(left, top, right - left, bottom - top);
    }

    function intersectBounds(first, second): rect {
        const left = Math.max(first.x, second.x);
        const top = Math.max(first.y, second.y);
        const right = Math.min(first.x + first.width, second.x + second.width);
        const bottom = Math.min(first.y + first.height, second.y + second.height);
        if (right <= left || bottom <= top)
            return Qt.rect(0, 0, 0, 0);
        return Qt.rect(left, top, right - left, bottom - top);
    }

    function integerBounds(bounds): rect {
        if (!bounds || bounds.width <= 0 || bounds.height <= 0)
            return Qt.rect(0, 0, 0, 0);
        const left = Math.floor(bounds.x);
        const top = Math.floor(bounds.y);
        const right = Math.ceil(bounds.x + bounds.width);
        const bottom = Math.ceil(bounds.y + bounds.height);
        return Qt.rect(left, top, right - left, bottom - top);
    }

    function rectText(bounds): string {
        return "(" + bounds.x + "," + bounds.y + " " + bounds.width + "x" + bounds.height + ")";
    }

    function wallpaperFixtureMatches(): bool {
        const files = Services.Wallpapers.files ?? [];
        if (files.length !== wallpaperFixture.length)
            return false;
        for (let i = 0; i < wallpaperFixture.length; i++)
            if (files[i]?.path !== wallpaperFixture[i]?.path)
                return false;
        return true;
    }

    function restoreWallpaperFixture(): void {
        if (wallpaperFixture.length === 0 || wallpaperFixtureMatches())
            return;
        Services.Wallpapers.listRequest = -1;
        Services.Wallpapers.files = wallpaperFixture;
    }

    function expectedWallpaperCardWidth(wallpaperList): real {
        const listWidth = Math.max(Tokens.sizes.launcher.itemWidth * 1.2, wallpaperList.implicitWidth);
        return listWidth + Tokens.padding.large * 2;
    }

    function launcherMaximumFocusWidthFor(screenWidth: real): real {
        const wallpaperItemWidth = Tokens.sizes.launcher.wallpaperWidth * 0.8 + Tokens.padding.medium * 2;
        const availableWidth = screenWidth - win.borderRounding * 4 - win.borderLayoutThickness * 2;
        const wallpaperCount = wallpaperItemWidth > 0
            ? Math.min(GlobalConfig.launcher.maxWallpapers, Math.max(0, Math.floor(availableWidth / wallpaperItemWidth)))
            : 0;
        const wallpaperListWidth = Math.max(Tokens.sizes.launcher.itemWidth * 1.2, wallpaperCount * wallpaperItemWidth);
        const searchWidth = Math.min(Tokens.sizes.launcher.itemWidth * 1.5, availableWidth);
        return Math.max(Tokens.sizes.launcher.itemWidth, searchWidth, wallpaperListWidth) + Tokens.padding.large * 2;
    }

    function launcherBandGeometryFor(screenWidth: real, panelX: real, borderThickness: real,
            barContentWidth: real, maximumFocusWidth: real): rect {
        const maximumWidth = Math.max(1, Math.round(screenWidth - focusWindow.minimumFullscreenWidthClearance));
        const settledPanelLeft = Math.max(panelX, barContentWidth);
        const settledPanelWidth = Math.max(0, screenWidth - borderThickness - settledPanelLeft);
        const centerX = settledPanelLeft + settledPanelWidth / 2;
        const settledWidth = Math.max(settledPanelWidth, maximumFocusWidth);
        const bandWidth = Math.max(1, Math.min(maximumWidth, Math.ceil(settledWidth)));
        const maximumX = Math.max(0, Math.round(screenWidth - bandWidth));
        const bandX = Math.max(0, Math.min(maximumX, Math.round(centerX - bandWidth / 2)));
        return Qt.rect(bandX, 0, bandWidth, 0);
    }

    function checkRectClose(actual, expected, label): void {
        check(Math.abs(actual.x - expected.x) <= 0.76
            && Math.abs(actual.y - expected.y) <= 0.76
            && Math.abs(actual.width - expected.width) <= 0.76
            && Math.abs(actual.height - expected.height) <= 0.76,
            label + ": bounds " + rectText(actual) + " match transformed card " + rectText(expected));
    }

    function checkInputTracking(label): void {
        const proxy = focusWindow.inputItem;
        check(proxy !== null, label + ": input region uses the reparented card");
        if (!proxy || !proxy.contentItem)
            return;
        const transformed = itemBoundsInHost(proxy.contentItem, focusWindow.contentHost);
        const expected = proxy.clip
            ? intersectBounds(transformed, Qt.rect(proxy.x, proxy.y, proxy.width, proxy.height))
            : transformed;
        checkRectClose(focusWindow.inputBounds, expected, label);
        const expectedRegion = integerBounds(expected);
        if (proxy.inputHasShear) {
            check(focusWindow.inputRegion.width === 0 && focusWindow.inputRegion.height === 0
                && proxy.inputMaskSlices.length > 0,
                label + ": sheared input uses banded slices instead of one rectangular mask");
            return;
        }
        check(Math.abs(focusWindow.inputRegion.x - expectedRegion.x) <= 1
            && Math.abs(focusWindow.inputRegion.y - expectedRegion.y) <= 1
            && Math.abs(focusWindow.inputRegion.width - expectedRegion.width) <= 1
            && Math.abs(focusWindow.inputRegion.height - expectedRegion.height) <= 1,
            label + ": native mask " + rectText(Qt.rect(focusWindow.inputRegion.x, focusWindow.inputRegion.y,
                focusWindow.inputRegion.width, focusWindow.inputRegion.height))
            + " follows the transformed clipped card " + rectText(expectedRegion));
    }

    function checkSearchInside(search, label): void {
        const bounds = itemBoundsInHost(search, focusWindow.contentHost);
        check(bounds.width > 0 && bounds.height > 0,
            label + ": search has measurable companion geometry");
        check(bounds.x >= -1 && bounds.y >= -1
            && bounds.x + bounds.width <= focusWindow.width + 1
            && bounds.y + bounds.height <= focusWindow.height + 1,
            label + ": search stays inside the companion instead of clipping off the bottom");
        check(bounds.y + bounds.height <= focusWindow.inputBounds.y + focusWindow.inputBounds.height + 1,
            label + ": search bottom stays inside the animated launcher card");
    }

    function checkLauncherBandContains(bounds, expectedWidth, label): void {
        const panels = content.interactionWrapper.panels;
        const bandLeft = focusWindow.margins.left;
        const bandRight = bandLeft + focusWindow.width;
        const expectedMaximumFocusWidth = launcherMaximumFocusWidthFor(focusWindow.screen.width);
        check(Math.abs(panels.launcher.maximumFocusWidth - expectedMaximumFocusWidth) <= 0.01,
            label + ": launcher maximum focus width " + panels.launcher.maximumFocusWidth
            + " matches active-screen expectation " + expectedMaximumFocusWidth);
        const expectedBand = launcherBandGeometryFor(focusWindow.screen.width, panels.x,
            win.borderLayoutThickness, panels.bar.contentWidth, expectedMaximumFocusWidth);
        check(focusWindow.margins.left === expectedBand.x && focusWindow.width === expectedBand.width,
            label + ": companion band matches the settled launcher geometry; expected "
            + expectedBand.x + "/" + expectedBand.width + " got " + bandLeft + "/" + focusWindow.width);
        check(panels.x >= bandLeft - 1 && panels.x + panels.width <= bandRight + 1,
            label + ": companion band contains the settled panels span");
        check(Math.abs(panels.launcher.width - expectedWidth) <= 1,
            label + ": launcher width " + panels.launcher.width + " matches expected wallpaper content width " + expectedWidth);
        check(Math.abs(bounds.width - panels.launcher.width) <= 1,
            label + ": transformed wallpaper card width " + bounds.width + " follows the launcher width " + panels.launcher.width);
        const sceneLeft = bounds.x + bandLeft;
        const sceneRight = sceneLeft + bounds.width;
        const visibleLeft = Math.max(0, sceneLeft);
        const visibleRight = Math.min(focusWindow.screen.width, sceneRight);
        check(visibleRight - visibleLeft > 0,
            label + ": wallpaper card has visible geometry on the active screen");
        check(visibleLeft >= bandLeft - 1 && visibleRight <= bandRight + 1,
            label + ": visible wide card geometry stays inside the companion band");

        const narrowScreenWidth = 880;
        const narrowPanelWidth = narrowScreenWidth - win.borderLayoutThickness - panels.bar.contentWidth;
        const narrowMaximumFocusWidth = launcherMaximumFocusWidthFor(narrowScreenWidth);
        const narrowBand = launcherBandGeometryFor(narrowScreenWidth, panels.bar.contentWidth,
            win.borderLayoutThickness, panels.bar.contentWidth, narrowMaximumFocusWidth);
        check(narrowPanelWidth === 810 && narrowMaximumFocusWidth < narrowPanelWidth
            && narrowBand.x === panels.bar.contentWidth && narrowBand.width === narrowPanelWidth,
            label + ": narrow-display calculation keeps the 810 px settled-panel band");
    }

    function highlightIsAligned(appList): bool {
        return !!appList && !!appList.currentItem && !!appList.highlightItem
            && Math.abs(appList.highlightItem.y - appList.currentItem.y) <= 1
            && Math.abs(appList.highlightItem.implicitHeight - appList.currentItem.implicitHeight) <= 1;
    }

    function checkHighlightAligned(appList, label): void {
        if (!appList || !appList.currentItem)
            return;
        check(appList.highlightItem !== null && appList.highlightItem !== undefined,
            label + ": app list has a live highlight item");
        if (!appList.highlightItem)
            return;
        check(Math.abs(appList.highlightItem.y - appList.currentItem.y) <= 1,
            label + ": highlight y " + appList.highlightItem.y + " follows current row y " + appList.currentItem.y);
        check(Math.abs(appList.highlightItem.implicitHeight - appList.currentItem.implicitHeight) <= 1,
            label + ": highlight height follows the current row");
    }

    function checkGeometry(panel, label): void {
        const expected = layoutPosition(panel);
        check(Math.abs(focusWindow.contentX - (expected.x - focusWindow.margins.left)) <= 1,
            label + ": content x " + focusWindow.contentX + " tracks panel x " + expected.x);
        check(Math.abs(focusWindow.contentY - (expected.y - focusWindow.margins.top)) <= 1,
            label + ": content y " + focusWindow.contentY + " tracks panel y " + expected.y);
        checkInputTracking(label);
    }

    function capture(name): void {
        if (!renderMode || captureDir.length === 0)
            return;
        const target = captureDir + "/" + name + ".png";
        pendingCaptures++;
        const grabbed = focusWindow.contentHost.grabToImage(result => {
            if (!result.saveToFile(target))
                console.error("CAELESTIA_DRAWER_FOCUS_FAIL capture save failed for " + name);
            pendingCaptures--;
        });
        if (!grabbed) {
            pendingCaptures--;
            check(false, "render capture " + name + " was refused");
        }
        captures.push(name);
    }

    function launcherSearch(): var {
        return findObject(focusWindow.contentHost, "launcherSearch");
    }

    function launcherOpenSettled(): bool {
        const search = launcherSearch();
        const appList = findLauncherAppList(focusWindow.contentHost);
        return focusWindow.surface === "launcher" && focusWindow.acceptsInput
            && content.interactionWrapper.panels.launcher.offsetScale <= 0.001
            && !!search && search.activeFocus && !!appList;
    }

    // The exiting launcher keeps drawing in the companion but takes no input.
    function checkLauncherExiting(label): void {
        const launcher = content.interactionWrapper.panels.launcher;
        launcherExitSamples++;
        check(!content.screenState.launcher, label + ": close was requested");
        check(launcher.retainsFocusWindow, label + ": launcher keeps requesting the companion");
        check(focusWindow.surface === "launcher", label + ": companion keeps the launcher surface during exit");
        check(focusWindow.visible, label + ": companion stays visible during exit");
        check(!focusWindow.acceptsInput, label + ": companion stops accepting input at the close request");
        check(focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None && !focusWindow.focusable,
            label + ": companion gives up keyboard focus during exit");
        check(win.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None && !win.focusable,
            label + ": monitor-sized window stays unfocusable");
        check(focusWindow.inputRegion.width === 0 && focusWindow.inputRegion.height === 0
            && focusWindow.inputBounds.width === 0 && focusInputSliceCount() === 0,
            label + ": companion input mask is empty during exit");
        check(!focusWindow.pointerHovered, label + ": exiting card does not report hover");
        checkGrabTarget(win, label);
        const proxy = focusWindow.inputItem;
        check(proxy !== null && proxy.parent === focusWindow.contentHost,
            label + ": launcher card stays parented to the companion");
        const search = launcherSearch();
        check(search !== null && search.Window.window === focusWindow.contentHost.Window.window,
            label + ": launcher content stays in the companion scene");
        checkNativeGeometryStable(label);
    }

    function focusInputSliceCount(): int {
        return focusWindow.inputRegion.regions?.length ?? 0;
    }

    function checkLauncherReleased(label): void {
        const launcher = content.interactionWrapper.panels.launcher;
        check(!launcher.visible && !launcher.retainsFocusWindow,
            label + ": launcher releases the companion after its exit animation");
        check(!focusWindow.visible, label + ": companion hides once the exit finishes");
        check(launcherSearch() === null, label + ": launcher content leaves the companion");
        checkClosed(label);
    }

    function graphicsApiName(api): string {
        switch (api) {
        case GraphicsInfo.Software:
            return "software";
        case GraphicsInfo.Direct3D11:
            return "d3d11";
        case GraphicsInfo.Direct3D12:
            return "d3d12";
        case GraphicsInfo.OpenGL:
            return "opengl";
        case GraphicsInfo.Vulkan:
            return "vulkan";
        default:
            return "other:" + api;
        }
    }

    function finish(): void {
        if (pendingCaptures > 0)
            return;
        Apps.launchEnabledOverride = null;
        Apps.enabledOverride = null;
        Apps.catalogOverride = null;
        Apps.frequencyStoreOverride = null;
        console.log("CAELESTIA_DRAWER_FOCUS_PASS " + JSON.stringify({
            assertions: assertions,
            render: renderMode,
            graphicsApi: graphicsApiName(focusWindow.contentHost.GraphicsInfo.api),
            captures: captures
        }));
        Qt.quit();
        step = 999;
    }

    function resetNativeGeometryBaseline(): void {
        nativeGeometry = null;
    }

    function ensureNativeGeometryBaseline(label): void {
        if (nativeGeometry === null)
            nativeGeometry = captureNativeGeometry();
        else
            checkNativeGeometryStable(label);
    }

    Component.onCompleted: {
        const entries = [];
        for (let i = 0; i < 5; i++)
            entries.push(entryComponent.createObject(root, { id: "alpha-" + i, name: "Alpha " + i }));
        entries.push(entryComponent.createObject(root, { id: "window-0", name: "Window zero" }));
        entries.push(entryComponent.createObject(root, { id: "window-1", name: "Window one" }));
        // No "w": the filtered Window results stay at two.
        entries.push(entryComponent.createObject(root, {
            id: "long-name",
            name: "Long Application Name For Elision Testing Purposes Extended Edition Beta",
            comment: "A long comment that must elide inside the fixed launcher row instead of clipping"
        }));
        appCatalog.applications = ({ values: entries });
        appCatalog.scanCompleted = true;
        Apps.catalogOverride = appCatalog;
        Apps.frequencyStoreOverride = appStore;
        Apps.enabledOverride = true;
        Apps.launchEnabledOverride = true;

        check(shearProxy.inputHasShear, "shear fixture: proxy detects off-diagonal transform terms");
        check(shearProxy.inputBounds.width > 100,
            "shear fixture: axis-aligned bounding box is wider than the card");
        check(shearProxy.containsPoint(10, 50),
            "shear fixture: inverse hit-test accepts an interior point near the left edge");
        check(shearProxy.containsPoint(90, 50),
            "shear fixture: inverse hit-test accepts an interior point near the right edge");
        check(!shearProxy.containsPoint(-10, 50),
            "shear fixture: inverse hit-test rejects a point inside the bounds but left of the quad");
        check(!shearProxy.containsPoint(110, 50),
            "shear fixture: inverse hit-test rejects a point inside the bounds but right of the quad");
        check(shearProxy.maskContainsPoint(10, 50),
            "shear fixture: banded input mask accepts an interior point near the left edge");
        check(shearProxy.maskContainsPoint(90, 50),
            "shear fixture: banded input mask accepts an interior point near the right edge");
        check(!shearProxy.maskContainsPoint(-10, 50),
            "shear fixture: banded input mask rejects a point inside the bounds but left of the quad");
        check(!shearProxy.maskContainsPoint(110, 50),
            "shear fixture: banded input mask rejects a point inside the bounds but right of the quad");
        check(shearProxy.inputRegionBounds.width === 0 && shearProxy.inputMaskSlices.length > 0,
            "shear fixture: sheared cards use banded input slices instead of one rectangular mask");

        GlobalConfig.launcher.enabled = true;
        // The list stages below cover the original app list. The combined
        // search has its own stages at the end.
        GlobalConfig.windows = { launcher: { unifiedSearch: false } };
        GlobalConfig.session.enabled = true;
        GlobalConfig.sidebar.enabled = true;
        GlobalConfig.dashboard.enabled = true;
        GlobalConfig.dashboard.showOnHover = false;
        content.screenState.bar = true;
        input = keyComponent.createObject(content.contentItem);
    }

    Timer {
        property bool advancing: false

        interval: 16
        repeat: true
        running: true

        onTriggered: {
            // QtTest input pumps events and can trigger this timer again mid-step.
            if (advancing)
                return;
            advancing = true;
            try {
                root.advance();
            } catch (error) {
                console.error("CAELESTIA_DRAWER_FOCUS_FAIL " + error);
                Qt.exit(1);
            } finally {
                advancing = false;
            }
        }
    }

    function advance(): void {
        if (++attempts > 2400)
            throw new Error("timed out at step " + step);

        if (step === 0) {
            checkClosed("closed");
            resetNativeGeometryBaseline();
            launcherOpenSamples = 0;
            content.screenState.launcher = true;
            step = 1;
        } else if (step === 1) {
            const search = findObject(focusWindow.contentHost, "launcherSearch");
            const appList = findLauncherAppList(focusWindow.contentHost);
            const launcher = content.interactionWrapper.panels.launcher;
            if (focusWindow.surface === "launcher")
                ensureNativeGeometryBaseline("launcher opening");
            if (launcher.offsetScale > 0.001) {
                if (launcher.offsetScale < 1) {
                    launcherOpenSamples++;
                    checkNativeGeometryStable("launcher opening");
                    if (focusWindow.inputItem?.contentItem)
                        checkInputTracking("launcher opening");
                }
                return;
            }
            if (!search || !search.activeFocus || !appList)
                return;
            check(launcherOpenSamples >= 2, "launcher: opening animation was sampled across frames");
            checkOpen("launcher", "launcher");
            checkNativeGeometry("launcher");
            checkGeometry(launcher, "launcher");
            check(search.Window.window === focusWindow.contentHost.Window.window,
                "launcher: search lives in the companion");
            check(appList.count === 8, "launcher: unfiltered result count is eight");
            capture("launcher-open");
            input.parent = focusWindow.contentHost;
            hoverInsideAttempts = 0;
            step = 2;
        } else if (step === 2) {
            const bounds = focusWindow.inputBounds;
            if (!focusWindow.pointerHovered) {
                check(hoverInsideAttempts < 8, "launcher: hover inside the transformed card reaches the companion");
                hoverInsideAttempts++;
                input.mouseMove(focusWindow.contentHost, bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
                return;
            }
            check(true, "launcher: hover inside the transformed card is accepted");
            input.mouseMove(focusWindow.contentHost, 1, 1);
            hoverOutsideAttempts = 0;
            step = 3;
        } else if (step === 3) {
            if (focusWindow.pointerHovered) {
                check(hoverOutsideAttempts < 8, "launcher: hover outside the transformed card leaves the companion predicate");
                hoverOutsideAttempts++;
                input.mouseMove(focusWindow.contentHost, 1, 1);
                return;
            }
            check(true, "launcher: hover outside the transformed card is rejected");
            const appList = findLauncherAppList(focusWindow.contentHost);
            const launcher = content.interactionWrapper.panels.launcher;
            check(appList !== null, "launcher: Windows combined app list is present");
            launcherHeightBeforeFilter = launcher.height;
            initialLauncherCount = appList.count;
            const wallpapers = [];
            for (let i = 0; i < 5; i++) {
                wallpapers.push({
                    path: "C:/fixture/wallpaper-" + i + ".webp",
                    relativePath: "wallpaper-" + i + ".webp",
                    name: "wallpaper-" + i + ".webp",
                    parentDir: "C:/fixture",
                    onDisk: false
                });
            }
            wallpaperFixture = wallpapers;
            Services.WallpaperFolderService.reloadWallpapers = () => {};
            Services.Wallpapers.listRequest = -1;
            Services.Wallpapers.files = wallpaperFixture;
            const search = findObject(focusWindow.contentHost, "launcherSearch");
            check(search !== null, "launcher wallpaper: search field is present");
            search.text = ">wallpaper ";
            wallpaperSettledFrames = 0;
            lastWallpaperWidth = -1;
            step = 30;
        } else if (step === 30) {
            restoreWallpaperFixture();
            const search = findObject(focusWindow.contentHost, "launcherSearch");
            const wallpaperList = findObject(focusWindow.contentHost, "launcherWallpaperList");
            if (!search || !wallpaperList || search.text !== ">wallpaper " || wallpaperList.count !== wallpaperFixture.length)
                return;
            const bounds = focusWindow.inputBounds;
            const expectedWidth = expectedWallpaperCardWidth(wallpaperList);
            const widthDelta = lastWallpaperWidth < 0 ? Infinity : Math.abs(bounds.width - lastWallpaperWidth);
            if (Math.abs(bounds.width - expectedWidth) <= 1 && widthDelta <= 0.01)
                wallpaperSettledFrames++;
            else
                wallpaperSettledFrames = 0;
            lastWallpaperWidth = bounds.width;
            checkNativeGeometryStable("launcher wallpaper");
            checkInputTracking("launcher wallpaper");
            if (wallpaperSettledFrames < 3)
                return;
            check(wallpaperFixtureMatches(),
                "launcher wallpaper: fixture entries remain installed");
            check(wallpaperList.count === wallpaperFixture.length,
                "launcher wallpaper: fixture entries fill the picker");
            checkLauncherBandContains(bounds, expectedWidth, "launcher wallpaper");
            capture("wallpaper-mode");
            search.text = "";
            step = 31;
        } else if (step === 31) {
            const search = findObject(focusWindow.contentHost, "launcherSearch");
            const appList = findLauncherAppList(focusWindow.contentHost);
            const launcher = content.interactionWrapper.panels.launcher;
            if (!search || !appList)
                return;
            if (search.text !== "" || appList.count !== initialLauncherCount
                || Math.abs(launcher.height - launcherHeightBeforeFilter) > 1)
                return;
            filterSamples = 0;
            intermediateFilterSamples = 0;
            settledFilterFrames = 0;
            lastFilterHeight = -1;
            input.keyClick(Qt.Key_W);
            check(search.text.length === 1, "launcher: typing reaches the companion search field");
            checkNativeGeometryStable("launcher typing");
            step = 4;
        } else if (step === 4) {
            const search = findObject(focusWindow.contentHost, "launcherSearch");
            const appList = findLauncherAppList(focusWindow.contentHost);
            const launcher = content.interactionWrapper.panels.launcher;
            if (!search || !appList)
                return;
            filterSamples++;
            checkNativeGeometryStable("launcher filtering");
            checkInputTracking("launcher filtering");
            checkSearchInside(search, "launcher filtering");
            checkHighlightAligned(appList, "launcher filtering");

            const height = launcher.height;
            const delta = lastFilterHeight < 0 ? Infinity : Math.abs(height - lastFilterHeight);
            if (height < launcherHeightBeforeFilter - 1 && delta > 0.01) {
                intermediateFilterSamples++;
                if (intermediateFilterSamples === 2)
                    capture("filter-row-displacement");
            }
            if (appList.count === 2 && height < launcherHeightBeforeFilter - 1) {
                if (delta <= 0.01)
                    settledFilterFrames++;
                else
                    settledFilterFrames = 0;
            } else {
                settledFilterFrames = 0;
            }
            lastFilterHeight = height;
            if (settledFilterFrames < 3)
                return;

            check(appList.count === 2, "launcher: filtering reaches the two real Window results");
            check(launcher.height < launcherHeightBeforeFilter,
                "launcher: filtering shrinks the card height");
            check(intermediateFilterSamples >= 2,
                "launcher: filtering height animation was sampled across intermediate frames");
            check(filterSamples >= intermediateFilterSamples + 3,
                "launcher: filtering was observed beyond the final settle frames");
            check(appList.currentIndex === 0, "launcher: filtering resets the current row");
            input.keyClick(Qt.Key_Down);
            check(appList.currentIndex === 1, "launcher: Down moves keyboard selection");
            step = 5;
        } else if (step === 5) {
            const appList = findLauncherAppList(focusWindow.contentHost);
            check(appList !== null, "launcher keyboard down: app list remains live");
            if (!highlightIsAligned(appList))
                return;
            checkHighlightAligned(appList, "launcher keyboard down");
            input.keyClick(Qt.Key_Up);
            check(appList.currentIndex === 0, "launcher: Up moves keyboard selection back");
            step = 6;
        } else if (step === 6) {
            const appList = findLauncherAppList(focusWindow.contentHost);
            input.keyClick(Qt.Key_Down);
            check(appList.currentIndex === 1, "launcher: Down selects the second filtered row");
            step = 7;
        } else if (step === 7) {
            const appList = findLauncherAppList(focusWindow.contentHost);
            check(appList !== null, "launcher keyboard selection: app list remains live");
            if (!highlightIsAligned(appList))
                return;
            checkHighlightAligned(appList, "launcher keyboard selection");
            capture("keyboard-selection");
            const filtered = Apps.search("W");
            check(filtered.length === 2, "launcher: keyboard selection uses the filtered result model");
            selectedAppId = filtered[appList.currentIndex]?.id ?? "";
            check(selectedAppId.length > 0, "launcher: keyboard selection has an application");
            input.keyClick(Qt.Key_Return);
            check(appCatalog.executed.indexOf(selectedAppId) >= 0,
                "launcher: Enter launches the keyboard-selected application; requests "
                + Apps.launchRequests + " state " + Apps.lastLaunchState + " error " + Apps.lastLaunchError);
            check(!content.screenState.launcher, "launcher: confirmed selection closes the drawer");
            launcherExitSamples = 0;
            step = 8;
        } else if (step === 8) {
            if (focusWindow.surface === "launcher") {
                checkLauncherExiting("launcher launch exit");
                if (launcherExitSamples === 3)
                    capture("launch-exit-mid");
                return;
            }
            check(launcherExitSamples >= 2, "launcher launch exit: the exit animation was sampled in the companion");
            checkLauncherReleased("launcher closed");
            content.screenState.launcher = true;
            step = 40;
        } else if (step === 40) {
            if (focusWindow.surface === "launcher")
                checkNativeGeometryStable("launcher reopen");
            if (!launcherOpenSettled())
                return;
            checkOpen("launcher", "launcher reopen");
            checkInputTracking("launcher reopen");
            check(launcherSearch().text === "", "launcher reopen: a fully closed launcher starts with an empty search");
            stressIndex = 0;
            step = 41;
        } else if (step === 41) {
            // One key per frame, faster than the filter and height animations.
            const search = launcherSearch();
            const appList = findLauncherAppList(focusWindow.contentHost);
            input.keyClick(stressKeys[stressIndex]);
            check(search.text.length === stressLengths[stressIndex],
                "launcher rapid typing: key " + stressIndex + " reaches the search field");
            checkNativeGeometryStable("launcher rapid typing");
            checkInputTracking("launcher rapid typing");
            checkSearchInside(search, "launcher rapid typing");
            checkHighlightAligned(appList, "launcher rapid typing");
            if (++stressIndex === 3)
                capture("rapid-typing");
            if (stressIndex >= stressKeys.length) {
                stressSettledFrames = 0;
                lastFilterHeight = -1;
                step = 42;
            }
        } else if (step === 42) {
            const search = launcherSearch();
            const appList = findLauncherAppList(focusWindow.contentHost);
            const launcher = content.interactionWrapper.panels.launcher;
            checkNativeGeometryStable("launcher rapid deletion");
            checkInputTracking("launcher rapid deletion");
            checkSearchInside(search, "launcher rapid deletion");
            const height = launcher.height;
            const settled = appList && appList.count === initialLauncherCount
                && Math.abs(height - lastFilterHeight) <= 0.01 && highlightIsAligned(appList);
            lastFilterHeight = height;
            stressSettledFrames = settled ? stressSettledFrames + 1 : 0;
            if (stressSettledFrames < 3)
                return;
            check(Math.abs(height - launcherHeightBeforeFilter) <= 1,
                "launcher rapid deletion: the card returns to its unfiltered height");
            check(appList.currentIndex === 0, "launcher rapid deletion: selection resets to the first row");
            for (const key of [Qt.Key_Z, Qt.Key_Z, Qt.Key_Q])
                input.keyClick(key);
            check(search.text.length === 3, "launcher zero results: query reaches the search field");
            stressSettledFrames = 0;
            lastFilterHeight = -1;
            step = 43;
        } else if (step === 43) {
            const search = launcherSearch();
            const appList = findLauncherAppList(focusWindow.contentHost);
            const launcher = content.interactionWrapper.panels.launcher;
            checkNativeGeometryStable("launcher zero results");
            checkInputTracking("launcher zero results");
            checkSearchInside(search, "launcher zero results");
            const height = launcher.height;
            const settled = appList && appList.count === 0 && Math.abs(height - lastFilterHeight) <= 0.01;
            lastFilterHeight = height;
            stressSettledFrames = settled ? stressSettledFrames + 1 : 0;
            if (stressSettledFrames < 3)
                return;
            check(appList.count === 0, "launcher zero results: the list is empty");
            check(height < launcherHeightBeforeFilter - 1 && height > search.height,
                "launcher zero results: the card shrinks to the empty state, not below the search");
            check(!appList.currentItem && (appList.highlightItem?.implicitHeight ?? 0) === 0,
                "launcher zero results: no stale highlight remains");
            check(focusWindow.inputBounds.height > 0 && focusWindow.inputRegion.height > 0,
                "launcher zero results: the empty card keeps an input region");
            check(search.activeFocus, "launcher zero results: the search keeps focus");
            capture("zero-results");
            for (let i = 0; i < 3; i++)
                input.keyClick(Qt.Key_Backspace);
            check(search.text === "", "launcher zero results: deletion clears the query");
            stressSettledFrames = 0;
            lastFilterHeight = -1;
            step = 44;
        } else if (step === 44) {
            const appList = findLauncherAppList(focusWindow.contentHost);
            const launcher = content.interactionWrapper.panels.launcher;
            checkNativeGeometryStable("launcher results return");
            checkInputTracking("launcher results return");
            const height = launcher.height;
            const settled = appList && appList.count === initialLauncherCount
                && Math.abs(height - lastFilterHeight) <= 0.01 && highlightIsAligned(appList);
            lastFilterHeight = height;
            stressSettledFrames = settled ? stressSettledFrames + 1 : 0;
            if (stressSettledFrames < 3)
                return;
            checkHighlightAligned(appList, "launcher results return");
            check(appList.currentIndex === 0, "launcher results return: selection starts at the first row");
            const values = appList.model.values ?? [];
            longNameIndex = values.findIndex(entry => entry?.id === "long-name");
            check(longNameIndex >= 0, "launcher long name: the long entry is listed");
            for (let i = 0; i < longNameIndex; i++)
                input.keyClick(Qt.Key_Down);
            check(appList.currentIndex === longNameIndex, "launcher long name: rapid Down presses select the long row");
            step = 45;
        } else if (step === 45) {
            const appList = findLauncherAppList(focusWindow.contentHost);
            checkNativeGeometryStable("launcher long name");
            if (!highlightIsAligned(appList))
                return;
            checkHighlightAligned(appList, "launcher long name");
            const row = appList.currentItem;
            check(row.width <= appList.width + 1,
                "launcher long name: the row stays within the list width");
            const rowBounds = itemBoundsInHost(row, focusWindow.contentHost);
            const card = focusWindow.inputBounds;
            check(rowBounds.x >= card.x - 1 && rowBounds.x + rowBounds.width <= card.x + card.width + 1,
                "launcher long name: the row stays inside the card");
            capture("long-name-selection");
            input.keyClick(Qt.Key_Escape);
            check(!content.screenState.launcher, "launcher: Escape requests close");
            launcherExitSamples = 0;
            reopenRequested = false;
            step = 46;
        } else if (step === 46) {
            const launcher = content.interactionWrapper.panels.launcher;
            check(focusWindow.surface === "launcher", "launcher Escape exit: the exit is still running");
            checkLauncherExiting("launcher Escape exit");
            if (launcherExitSamples < 2 || launcher.offsetScale < 0.25)
                return;
            check(launcher.offsetScale < 1, "launcher Escape exit: reopen lands mid-animation");
            capture("escape-exit-mid");
            content.screenState.launcher = true;
            reopenSamples = 0;
            step = 47;
        } else if (step === 47) {
            reopenSamples++;
            check(focusWindow.surface === "launcher", "launcher rapid reopen: the companion never released the launcher");
            const proxy = focusWindow.inputItem;
            check(proxy !== null && proxy.parent === focusWindow.contentHost,
                "launcher rapid reopen: the card never reparents to the monitor-sized window");
            const search = launcherSearch();
            check(search !== null && search.Window.window === focusWindow.contentHost.Window.window,
                "launcher rapid reopen: content stays in the companion scene");
            checkNativeGeometryStable("launcher rapid reopen");
            if (!launcherOpenSettled())
                return;
            check(reopenSamples >= 2, "launcher rapid reopen: the reverse animation was sampled");
            checkOpen("launcher", "launcher rapid reopen");
            checkInputTracking("launcher rapid reopen");
            check(search.text === "", "launcher rapid reopen: the retained content keeps its query");
            capture("rapid-reopen");
            hoverInsideAttempts = 0;
            step = 48;
        } else if (step === 48) {
            const bounds = focusWindow.inputBounds;
            if (!focusWindow.pointerHovered) {
                check(hoverInsideAttempts < 8, "launcher rapid reopen: hover inside the card reaches the companion");
                hoverInsideAttempts++;
                input.mouseMove(focusWindow.contentHost, bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
                return;
            }
            check(focusWindow.maskItem !== null, "launcher rapid reopen: hit-testing uses the card again");
            input.keyClick(Qt.Key_W);
            check(launcherSearch().text.length === 1, "launcher rapid reopen: typing reaches the search field");
            step = 49;
        } else if (step === 49) {
            // Close one frame after typing, while the filter animations run.
            content.screenState.launcher = false;
            launcherExitSamples = 0;
            step = 50;
        } else if (step === 50) {
            if (focusWindow.surface === "launcher") {
                checkLauncherExiting("launcher filter close exit");
                if (launcherExitSamples === 3)
                    capture("filter-close-mid");
                return;
            }
            check(launcherExitSamples >= 2, "launcher filter close: the exit was sampled in the companion");
            checkLauncherReleased("launcher filter close");
            content.screenState.launcher = true;
            step = 51;
        } else if (step === 51) {
            if (!launcherOpenSettled())
                return;
            checkOpen("launcher", "launcher mode switch");
            checkNativeGeometryStable("launcher mode switch");
            launcherSearch().text = GlobalConfig.launcher.actionPrefix;
            step = 52;
        } else if (step === 52) {
            const appList = findLauncherAppList(focusWindow.contentHost);
            checkNativeGeometryStable("launcher actions mode");
            checkInputTracking("launcher actions mode");
            if (!appList || appList.state !== "actions" || appList.opacity < 1 || appList.count === 0)
                return;
            checkSearchInside(launcherSearch(), "launcher actions mode");
            capture("actions-mode");
            launcherSearch().text = GlobalConfig.launcher.actionPrefix + "wallpaper ";
            wallpaperSettledFrames = 0;
            lastWallpaperWidth = -1;
            step = 53;
        } else if (step === 53) {
            restoreWallpaperFixture();
            const wallpaperList = findObject(focusWindow.contentHost, "launcherWallpaperList");
            checkNativeGeometryStable("launcher wallpaper switch");
            checkInputTracking("launcher wallpaper switch");
            if (!wallpaperList || wallpaperList.count !== wallpaperFixture.length)
                return;
            const bounds = focusWindow.inputBounds;
            const expectedWidth = expectedWallpaperCardWidth(wallpaperList);
            const widthDelta = lastWallpaperWidth < 0 ? Infinity : Math.abs(bounds.width - lastWallpaperWidth);
            wallpaperSettledFrames = Math.abs(bounds.width - expectedWidth) <= 1 && widthDelta <= 0.01
                ? wallpaperSettledFrames + 1 : 0;
            lastWallpaperWidth = bounds.width;
            if (wallpaperSettledFrames < 3)
                return;
            checkLauncherBandContains(bounds, expectedWidth, "launcher wallpaper switch");
            launcherSearch().text = "";
            stressSettledFrames = 0;
            lastFilterHeight = -1;
            step = 54;
        } else if (step === 54) {
            const search = launcherSearch();
            const appList = findLauncherAppList(focusWindow.contentHost);
            const launcher = content.interactionWrapper.panels.launcher;
            checkNativeGeometryStable("launcher apps return");
            checkInputTracking("launcher apps return");
            const height = launcher.height;
            const settled = appList && appList.state === "apps" && appList.opacity >= 1
                && appList.count === initialLauncherCount
                && Math.abs(height - lastFilterHeight) <= 0.01 && highlightIsAligned(appList);
            lastFilterHeight = height;
            stressSettledFrames = settled ? stressSettledFrames + 1 : 0;
            if (stressSettledFrames < 3)
                return;
            check(search.activeFocus, "launcher apps return: the search keeps focus across mode switches");
            checkHighlightAligned(appList, "launcher apps return");
            capture("apps-mode-return");
            input.keyClick(Qt.Key_Escape);
            launcherExitSamples = 0;
            step = 55;
        } else if (step === 55) {
            if (focusWindow.surface === "launcher") {
                checkLauncherExiting("launcher final exit");
                return;
            }
            check(launcherExitSamples >= 2, "launcher final exit: the exit was sampled in the companion");
            checkLauncherReleased("launcher final close");
            resetNativeGeometryBaseline();
            sessionOpenSamples = 0;
            content.screenState.session = true;
            step = 9;
        } else if (step === 9) {
            const logout = findObject(focusWindow.contentHost, "logoutButton");
            const session = content.interactionWrapper.panels.session;
            if (focusWindow.surface === "session")
                ensureNativeGeometryBaseline("session opening");
            if (session.offsetScale > 0.001) {
                if (session.offsetScale < 1) {
                    sessionOpenSamples++;
                    checkNativeGeometryStable("session opening");
                    if (focusWindow.inputItem?.contentItem)
                        checkInputTracking("session opening");
                }
                return;
            }
            if (!logout || !logout.activeFocus)
                return;
            check(sessionOpenSamples >= 2, "session: opening animation was sampled across frames");
            checkOpen("session", "session");
            checkNativeGeometry("session");
            checkGeometry(session, "session");
            check(logout.Window.window === focusWindow.contentHost.Window.window,
                "session: controls live in the companion");
            sessionOpenLeft = focusWindow.contentX;
            input.keyClick(Qt.Key_Escape);
            check(!content.screenState.session, "session: Escape requests close");
            check(session.usesFocusWindow, "session: companion stays requested during exit");
            check(focusWindow.surface === "session", "session: companion surface survives close request");
            check(focusWindow.visible, "session: companion stays visible during exit");
            check(focusWindow.acceptsInput, "session: companion acceptsInput stays true during exit");
            check(focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand,
                "session: companion keyboardFocus stays OnDemand during exit");
            check(logout.Window.window === focusWindow.contentHost.Window.window,
                "session: controls stay parented to the companion during exit");
            step = 10;
        } else if (step === 10) {
            const session = content.interactionWrapper.panels.session;
            if (session.offsetScale < 1) {
                check(session.offsetScale > 0, "session exiting: slide animation is progressing");
                check(session.usesFocusWindow, "session exiting: companion remains requested");
                check(focusWindow.surface === "session", "session exiting: companion surface is retained");
                check(focusWindow.visible, "session exiting: companion remains visible");
                check(focusWindow.acceptsInput, "session exiting: companion acceptsInput remains true");
                check(focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand,
                    "session exiting: companion keyboardFocus remains OnDemand");
                checkNativeGeometryStable("session exiting");
                check(focusWindow.contentX > sessionOpenLeft,
                    "session exiting: content follows the slide offset");
                checkGeometry(session, "session exiting");
                const logout = findObject(focusWindow.contentHost, "logoutButton");
                check(logout && logout.Window.window === focusWindow.contentHost.Window.window,
                    "session exiting: controls remain parented to the companion");
            }
            if (content.screenState.session || focusWindow.surface !== "")
                return;
            check(!session.usesFocusWindow, "session closed: companion request released");
            checkClosed("session closed");
            if (renderMode) {
                step = 15;
                return;
            }
            content.screenState.sidebar = true;
            step = 11;
        } else if (step === 11) {
            const sidebar = content.interactionWrapper.panels.sidebar;
            if (sidebar.offsetScale > 0.001)
                return;
            checkDrawerHostGrab("sidebar");
            content.screenState.sidebar = false;
            step = 12;
        } else if (step === 12) {
            const sidebar = content.interactionWrapper.panels.sidebar;
            if (sidebar.offsetScale < 1)
                return;
            content.screenState.dashboard = true;
            step = 13;
        } else if (step === 13) {
            const dashboard = content.interactionWrapper.panels.dashboard;
            if (dashboard.offsetScale > 0.001)
                return;
            checkDrawerHostGrab("dashboard");
            content.screenState.dashboard = false;
            step = 14;
        } else if (step === 14) {
            const dashboard = content.interactionWrapper.panels.dashboard;
            if (dashboard.offsetScale < 1)
                return;
            checkDrawerHostGrab("drawers closed");
            GlobalConfig.windows = { launcher: { unifiedSearch: true, fileSearch: false } };
            resetNativeGeometryBaseline();
            stressSettledFrames = 0;
            lastFilterHeight = -1;
            content.screenState.launcher = true;
            step = 60;
        } else if (step === 60 || step === 61) {
            // Combined search: the preview widens the card inside the same band.
            const label = step === 60 ? "unified open" : "unified typing";
            const launcher = content.interactionWrapper.panels.launcher;
            const unified = findObject(focusWindow.contentHost, "launcherUnifiedSearch");
            if (focusWindow.surface === "launcher") {
                ensureNativeGeometryBaseline(label);
                checkNativeGeometryStable(label);
                if (focusWindow.inputItem?.contentItem)
                    checkInputTracking(label);
            }
            const target = (unified?.implicitWidth ?? 0) + Tokens.padding.large * 2;
            const settled = unified && launcher.offsetScale <= 0.001 && launcherSearch()?.activeFocus
                && Math.abs(launcher.width - target) <= 1 && Math.abs(launcher.height - lastFilterHeight) <= 0.01;
            lastFilterHeight = launcher.height;
            stressSettledFrames = settled ? stressSettledFrames + 1 : 0;
            if (stressSettledFrames < 3)
                return;
            checkOpen("launcher", label);
            checkSearchInside(launcherSearch(), label);
            check(launcher.width <= launcher.maximumFocusWidth + 0.01, label + ": the card fits the companion band");
            check(unified.compact === (step === 60), label + ": scopes and preview appear only while searching");
            stressSettledFrames = 0;
            lastFilterHeight = -1;
            input.keyClick(step === 60 ? Qt.Key_F : Qt.Key_Escape);
            step++;
        } else if (step === 62) {
            if (content.screenState.launcher || focusWindow.surface !== "")
                return;
            checkLauncherReleased("unified closed");
            step = 15;
        } else if (step === 15) {
            finish();
        }
    }
}
