import QtQuick
import QtQuick.Controls
import Quickshell
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services
import qs.modules.bar as Bar
import qs.modules.bar.popouts as BarPopouts

CustomMouseArea {
    id: root

    required property ShellScreen screen
    required property BarPopouts.Wrapper popouts
    required property ScreenState screenState
    required property Panels panels
    required property Bar.BarWrapper bar
    required property real borderThickness
    required property bool fullscreen
    property var focusWindow: null
    readonly property bool focusWindowHovered: focusWindow?.pointerHovered ?? false
    // Windows: supplied by the per-screen shared-edge adapter.
    property var windowsHover: null

    property point dragStart
    property bool dashboardShortcutActive
    property bool osdShortcutActive
    property bool utilitiesShortcutActive
    property bool sidebarShortcutActive
    property bool launcherHoverEntered
    // Set while the launcher resizes under a stationary pointer, cleared by the
    // next pointer move. The mask shrinks with the results, which drops
    // containsMouse without the pointer leaving.
    property bool launcherResizeGuard

    function withinPanelHeight(panel: Item, x: real, y: real): bool {
        const panelY = root.borderThickness + panel.y;
        return y >= panelY - Config.border.rounding && y <= panelY + panel.height + Config.border.rounding;
    }

    function withinPanelWidth(panel: Item, x: real, y: real): bool {
        const panelX = bar.implicitWidth + panel.x;
        return x >= panelX - Config.border.rounding && x <= panelX + panel.width + Config.border.rounding;
    }

    function inLeftPanel(panel: Item, x: real, y: real): bool {
        return x < bar.implicitWidth + panel.x + panel.width && withinPanelHeight(panel, x, y);
    }

    function inRightPanel(panel: Item, x: real, y: real): bool {
        // Windows: leave the other right-edge interactions unchanged.
        return (!fullscreen && panel === panels.osdWrapper && (windowsHover?.inOsd(x, y) ?? false))
            || (x > Math.min(width - Config.border.minThickness, bar.implicitWidth + panel.x) && withinPanelHeight(panel, x, y));
    }

    function inTopPanel(panel: Item, x: real, y: real): bool {
        const panelHeight = panel.height * (1 - (panel.offsetScale ?? 0)); // qmllint disable missing-property
        return y < Math.max(Config.border.minThickness, Config.border.thickness + panelHeight) && withinPanelWidth(panel, x, y);
    }

    function inBottomPanel(panel: Item, x: real, y: real, isCorner = false): bool {
        const panelHeight = panel.height * (1 - (panel.offsetScale ?? 0)); // qmllint disable missing-property
        // Windows: only the utilities corner gets a shared-bottom-edge strip.
        return (isCorner && panel === panels.utilities && (windowsHover?.inUtilities(x, y) ?? false))
            || (y > height - Math.max(Config.border.minThickness, Config.border.thickness + panelHeight) - (isCorner ? Config.border.rounding : 0) && withinPanelWidth(panel, x, y));
    }

    // Upstream b6b2adf0 removed launcher hover-close, so a keybind or start
    // button open stays until dismissed. Track a real pointer entry and close
    // the hover drawer again only once the pointer has reached the launcher.
    function updateLauncherHover(inLauncher: bool): void {
        if (inLauncher) {
            if (!screenState.launcher)
                screenState.launcher = true;
            launcherHoverEntered = true;
        } else if (screenState.launcher && launcherHoverEntered && !launcherResizeGuard) {
            // The bottom strip stays inside inBottomPanel while the launcher is
            // open, so closing here cannot immediately reopen it.
            screenState.launcher = false;
        }
    }

    function closeOnPointerLeave(): void {
        if (focusWindowHovered)
            return;

        // Windows: the screenshot picker took the pointer and has no frame yet.
        // Decide again once it does.
        if (CaptureUi.holdPanels(() => {
            if (!root.containsMouse)
                root.closeOnPointerLeave();
        }))
            return;

        // Only hide if not activated by shortcut
        if (!osdShortcutActive) {
            screenState.osd = false;
            root.panels.osd.hovered = false;
        }

        if (!dashboardShortcutActive)
            screenState.dashboard = false;

        // Windows: the quota drawer closes on the same pointer leave.
        if (panels.quotaEnabled)
            screenState.quota = false;

        if (!utilitiesShortcutActive)
            screenState.utilities = false;

        if (!popouts.pinned
                && (!popouts.currentName.startsWith("traymenu") || ((popouts.current as StackView)?.depth ?? 0) <= 1)) {
            popouts.hasCurrent = false;
            bar.closeTray();
        }

        if (Config.bar.showOnHover)
            bar.isHovered = false;

        if (Config.sidebar.showOnHover && !sidebarShortcutActive)
            screenState.sidebar = false;

        // Only close a launcher the pointer actually entered. A keybind or
        // start-button open with the pointer elsewhere stays open.
        if (Config.launcher.enabled && Config.launcher.showOnHover)
            updateLauncherHover(false);
    }

    function closeAfterFocusWindowLeave(): void {
        if (!focusWindowHovered && !containsMouse)
            closeOnPointerLeave();
    }

    function onWheel(event: WheelEvent): void {
        if (fullscreen)
            return;
        if (event.x < bar.implicitWidth) {
            bar.handleWheel(event.y, event.angleDelta);
        }
    }

    anchors.fill: parent
    acceptedButtons: fullscreen ? Qt.NoButton : Qt.AllButtons
    hoverEnabled: true

    onPressed: event => dragStart = Qt.point(event.x, event.y)
    // Re-entry at the same coordinates may carry an enter without a new move.
    onEntered: {
        if (!fullscreen && !popouts.isDetached && !screenState.bar
                && Config.bar.showOnHover && mouseX < bar.clampedWidth)
            bar.isHovered = true;
    }
    onContainsMouseChanged: {
        if (!containsMouse) {
            // Moving into the companion produces a leave in this window first.
            // Recheck after the companion has received the matching enter.
            if (focusWindow?.visible)
                Qt.callLater(root.closeOnPointerLeave);
            else
                root.closeOnPointerLeave();
        }
    }
    onFocusWindowHoveredChanged: {
        if (focusWindowHovered) {
            if (screenState.launcher)
                launcherHoverEntered = true;
        } else {
            Qt.callLater(root.closeAfterFocusWindowLeave);
        }
    }

    onPositionChanged: event => {
        launcherResizeGuard = false;

        // Windows: a last move on the way into the screenshot picker.
        if (popouts.isDetached || CaptureUi.freezing)
            return;

        const x = event.x;
        const y = event.y;
        const dragX = x - dragStart.x;
        const dragY = y - dragStart.y;

        if (fullscreen) {
            root.panels.osd.hovered = inRightPanel(panels.osdWrapper, x, y);
            return;
        }

        // Show bar in non-exclusive mode on hover
        if (!screenState.bar && Config.bar.showOnHover && x < bar.clampedWidth)
            bar.isHovered = true;

        // Show/hide bar on drag
        if (pressed && dragStart.x < bar.clampedWidth) {
            if (dragX > Config.bar.dragThreshold)
                screenState.bar = true;
            else if (dragX < -Config.bar.dragThreshold)
                screenState.bar = false;
        }

        if (panels.sidebar.offsetScale === 1) {
            // Show osd on hover
            const showOsd = inRightPanel(panels.osdWrapper, x, y);

            // Always update visibility based on hover if not in shortcut mode
            if (!osdShortcutActive) {
                screenState.osd = showOsd;
                root.panels.osd.hovered = showOsd;
            } else if (showOsd) {
                // If hovering over OSD area while in shortcut mode, transition to hover control
                osdShortcutActive = false;
                root.panels.osd.hovered = true;
            }

            const showSidebar = pressed && dragStart.x > Math.min(width - Config.border.minThickness, bar.implicitWidth + panels.sidebar.x);

            // Show sidebar on hover (top-right corner, bounded by notification panel height)
            if (Config.sidebar.showOnHover && Config.sidebar.enabled) {
                const sidebarTriggerY = Math.max(Config.sidebar.minHoverThreshold, panels.notifications.y + panels.notifications.height + borderThickness);
                const showSidebarHover = x > Math.min(width - Config.border.minThickness, bar.implicitWidth + panels.sidebar.x) && y <= sidebarTriggerY;
                if (showSidebarHover && !screenState.sidebar)
                    screenState.sidebar = true;
            }

            // Show/hide session on drag
            if (Config.session.enabled && pressed && inRightPanel(panels.sessionWrapper, dragStart.x, dragStart.y) && withinPanelHeight(panels.sessionWrapper, x, y)) {
                if (dragX < -Config.session.dragThreshold)
                    screenState.session = true;
                else if (dragX > Config.session.dragThreshold)
                    screenState.session = false;

                // Show sidebar on drag if in session area and session is nearly fully visible
                if (Config.sidebar.enabled && showSidebar && panels.session.offsetScale <= 0 && dragX < -Config.sidebar.dragThreshold)
                    screenState.sidebar = true;
            } else if (Config.sidebar.enabled && showSidebar && dragX < -Config.sidebar.dragThreshold) {
                // Show sidebar on drag if not in session area
                screenState.sidebar = true;
            }
        } else {
            const outOfSidebar = x < width - panels.sidebar.width * (1 - panels.sidebar.offsetScale);
            // Show osd on hover
            const showOsd = outOfSidebar && inRightPanel(panels.osdWrapper, x, y);

            // Always update visibility based on hover if not in shortcut mode
            if (!osdShortcutActive) {
                screenState.osd = showOsd;
                root.panels.osd.hovered = showOsd;
            } else if (showOsd) {
                // If hovering over OSD area while in shortcut mode, transition to hover control
                osdShortcutActive = false;
                root.panels.osd.hovered = true;
            }

            // Show/hide session on drag
            if (Config.session.enabled && pressed && outOfSidebar && inRightPanel(panels.sessionWrapper, dragStart.x, dragStart.y) && withinPanelHeight(panels.sessionWrapper, x, y)) {
                if (dragX < -Config.session.dragThreshold)
                    screenState.session = true;
                else if (dragX > Config.session.dragThreshold)
                    screenState.session = false;
            }

            // Show/hide sidebar on hover
            if (Config.sidebar.showOnHover && Config.sidebar.enabled && !pressed) {
                const sidebarTriggerY = Math.max(Config.sidebar.minHoverThreshold, panels.notifications.y + panels.notifications.height + borderThickness);
                const showSidebarHover = x > Math.min(width - Config.border.minThickness, bar.implicitWidth + panels.sidebar.x) && y <= sidebarTriggerY;
                if (showSidebarHover && !screenState.sidebar) {
                    screenState.sidebar = true;
                } else if (!sidebarShortcutActive) {
                    const inSidebarArea = inRightPanel(panels.sidebar, x, y) || inRightPanel(panels.sessionWrapper, x, y) || inRightPanel(panels.utilities, x, y);
                    if (!inSidebarArea)
                        screenState.sidebar = false;
                } else if (showSidebarHover) {
                    // If hovering over sidebar area while in shortcut mode, transition to hover control
                    sidebarShortcutActive = false;
                }
            }

            // Hide sidebar on drag
            if (pressed && inRightPanel(panels.sidebar, dragStart.x, 0) && dragX > Config.sidebar.dragThreshold)
                screenState.sidebar = false;
        }

        // Show launcher on hover, or show/hide on drag if hover is disabled
        if (Config.launcher.enabled && Config.launcher.showOnHover)
            updateLauncherHover(inBottomPanel(panels.launcher, x, y));
        else if (Config.launcher.enabled && pressed && inBottomPanel(panels.launcher, dragStart.x, dragStart.y) && withinPanelWidth(panels.launcher, x, y)) {
            if (dragY < -Config.launcher.dragThreshold)
                screenState.launcher = true;
            else if (dragY > Config.launcher.dragThreshold)
                screenState.launcher = false;
        }

        // Show dashboard on hover
        // Windows: the ported quota drawer owns the top-right strip. Keep it
        // mutually exclusive with the centred dashboard so both cannot load.
        // The sidebar and session own the right edge, so a pointer in the quota
        // strip does not open it behind them (panels.quotaHoverBlocked).
        const inQuotaZone = panels.quotaEnabled && inTopPanel(panels.quota, x, y);
        const inQuotaArea = inQuotaZone && !panels.quotaHoverBlocked;
        if (panels.quotaEnabled)
            screenState.quota = inQuotaArea;
        const showDashboard = Config.dashboard.enabled && Config.dashboard.showOnHover && !inQuotaZone && inTopPanel(panels.dashboard, x, y);

        // Always update visibility based on hover if not in shortcut mode
        if (!dashboardShortcutActive) {
            screenState.dashboard = showDashboard;
        } else if (showDashboard) {
            // If hovering over dashboard area while in shortcut mode, transition to hover control
            dashboardShortcutActive = false;
        } else if (inQuotaZone) {
            // Windows: hovering the quota strip leaves dashboard shortcut mode.
            dashboardShortcutActive = false;
            screenState.dashboard = false;
        }

        // Show/hide dashboard on drag (for touchscreen devices)
        if (Config.dashboard.enabled && pressed && inTopPanel(panels.dashboard, dragStart.x, dragStart.y) && withinPanelWidth(panels.dashboard, x, y)) {
            if (dragY > Config.dashboard.dragThreshold)
                screenState.dashboard = true;
            else if (dragY < -Config.dashboard.dragThreshold)
                screenState.dashboard = false;
        }

        // Show utilities on hover
        const showUtilities = Config.utilities.enabled && inBottomPanel(panels.utilities, x, y, true);

        // Always update visibility based on hover if not in shortcut mode
        if (!utilitiesShortcutActive) {
            screenState.utilities = showUtilities;
        } else if (showUtilities) {
            // If hovering over utilities area while in shortcut mode, transition to hover control
            utilitiesShortcutActive = false;
        }

        // Show popouts on hover
        if (x < bar.implicitWidth) {
            bar.checkPopout(y);
        } else if (!popouts.pinned
                && (!popouts.currentName.startsWith("traymenu") || ((popouts.current as StackView)?.depth ?? 0) <= 1)
                && !inLeftPanel(panels.popoutsWrapper, x, y)) {
            popouts.hasCurrent = false;
            bar.closeTray();
        }
    }

    // Typing changes the result count and so the launcher height while the
    // pointer rests on it. Do not treat the resulting mask change as a leave.
    Connections {
        function onHeightChanged(): void {
            if (root.screenState.launcher && root.launcherHoverEntered)
                root.launcherResizeGuard = true;
        }

        target: root.panels.launcher
    }

    // Monitor individual visibility changes
    Connections {
        function onLauncherChanged() {
            // If launcher is hidden, clear shortcut flags for dashboard and OSD
            if (!root.screenState.launcher) {
                root.launcherHoverEntered = false;
                root.launcherResizeGuard = false;
                root.dashboardShortcutActive = false;
                root.osdShortcutActive = false;
                root.utilitiesShortcutActive = false;
                root.sidebarShortcutActive = false;

                // Also hide dashboard and OSD if they're not being hovered
                const inDashboardArea = root.inTopPanel(root.panels.dashboard, root.mouseX, root.mouseY);
                const inOsdArea = root.inRightPanel(root.panels.osdWrapper, root.mouseX, root.mouseY);

                if (!inDashboardArea) {
                    root.screenState.dashboard = false;
                }
                if (!inOsdArea) {
                    root.screenState.osd = false;
                    root.panels.osd.hovered = false;
                }
            }
        }

        function onDashboardChanged() {
            if (root.screenState.dashboard) {
                // Dashboard became visible, immediately check if this should be shortcut mode
                const inDashboardArea = root.inTopPanel(root.panels.dashboard, root.mouseX, root.mouseY);
                if (!inDashboardArea) {
                    root.dashboardShortcutActive = true;
                }
            } else {
                // Dashboard hidden, clear shortcut flag
                root.dashboardShortcutActive = false;
            }
        }

        function onOsdChanged() {
            if (root.screenState.osd) {
                // OSD became visible, immediately check if this should be shortcut mode
                const inOsdArea = root.inRightPanel(root.panels.osdWrapper, root.mouseX, root.mouseY);
                if (!inOsdArea) {
                    root.osdShortcutActive = true;
                }
            } else {
                // OSD hidden, clear shortcut flag
                root.osdShortcutActive = false;
            }
        }

        function onUtilitiesChanged() {
            if (root.screenState.utilities) {
                // Utilities became visible, immediately check if this should be shortcut mode
                // Windows: use the same corner zone as hover activation.
                const inUtilitiesArea = root.inBottomPanel(root.panels.utilities, root.mouseX, root.mouseY)
                    || (root.windowsHover?.inUtilities(root.mouseX, root.mouseY) ?? false);
                if (!inUtilitiesArea) {
                    root.utilitiesShortcutActive = true;
                }
            } else {
                // Utilities hidden, clear shortcut flag
                root.utilitiesShortcutActive = false;
            }
        }

        function onSidebarChanged() {
            if (root.screenState.sidebar) {
                // Sidebar became visible, immediately check if this should be shortcut mode
                const inSidebarArea = root.inRightPanel(root.panels.sidebar, root.mouseX, root.mouseY) || root.inRightPanel(root.panels.sessionWrapper, root.mouseX, root.mouseY) || root.inRightPanel(root.panels.utilities, root.mouseX, root.mouseY);
                if (!inSidebarArea)
                    root.sidebarShortcutActive = true;
            } else {
                // Sidebar hidden, clear shortcut flag
                root.sidebarShortcutActive = false;
            }
        }

        target: root.screenState
    }
}
