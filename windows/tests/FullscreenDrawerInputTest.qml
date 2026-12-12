import QtQuick
import Quickshell
import Quickshell.Wayland
import Caelestia.Config
import qs.daemons
import qs.services
import qs.modules.drawers

// Behavioral regression for Windows per-monitor fullscreen drawer input release.
// Runs two real production ContentWindows and the real Windows Shortcuts daemon
// against injected per-monitor fullscreen state in an isolated offscreen host.
ShellRoot {
    id: root

    settings.watchFiles: false

    readonly property ShellScreen screenA: Quickshell.screens[0]
    readonly property ShellScreen screenB: Quickshell.screens[1]

    ContentWindow {
        id: contentA
        screen: root.screenA
        visible: true
        interactionEnabled: true
    }

    ContentWindow {
        id: contentB
        screen: root.screenB
        visible: true
        interactionEnabled: true
    }

    Shortcuts {
        id: shortcuts
    }

    property QtObject monitorA: QtObject {
        property var activeWorkspace: normalWs
        property var lastIpcObject: ({ specialWorkspace: { name: "" }, fullscreenOccluder: false })
    }
    property QtObject monitorB: QtObject {
        property var activeWorkspace: normalWs
        property var lastIpcObject: ({ specialWorkspace: { name: "" }, fullscreenOccluder: false })
    }
    property QtObject normalWs: QtObject {
        property var toplevels: ({ values: [windowA] })
    }
    property QtObject windowA: QtObject {
        property var monitor: monitorA
        property var lastIpcObject: ({ fullscreen: 0 })
    }
    property QtObject hypr: QtObject {
        property bool initialized: true
        property bool capsLock: false
        property bool numLock: false
        property string kbLayout: "us"
        property string kbLayoutFull: "English (US)"
        property var monitors: ({ values: [monitorA, monitorB] })
        property var toplevels: ({ values: [windowA] })
        property var focusedWorkspace: normalWs
        property var focusedMonitor: monitorA
        property var workspaces: ({ values: [] })
        function monitorFor(screen): var {
            if (screen === root.screenA)
                return root.monitorA;
            if (screen === root.screenB)
                return root.monitorB;
            return null;
        }
    }

    property var captureOpens: []
    property QtObject fakePicker: QtObject {
        property bool interactionEnabled: true
        property bool opened: false
        function open(recording, sound): void {
            root.captureOpens.push({ recording: recording, sound: sound });
        }
    }
    property QtObject fakeGlazier: QtObject {
        property int hiddenTimeout: 100
        function dismiss(): void {}
        function surfacesHidden(): bool { return true; }
    }

    property int assertions: 0

    function check(value, description): void {
        assertions++;
        if (!value)
            throw new Error(description);
    }

    function setMonitorAFullscreen(toplevelFullscreen, occluder): void {
        windowA.lastIpcObject = { fullscreen: toplevelFullscreen };
        monitorA.lastIpcObject = {
            specialWorkspace: { name: "" },
            fullscreenOccluder: occluder
        };
    }

    function pressLauncher(): void {
        shortcuts.launcherShortcut.pressed();
        shortcuts.launcherShortcut.released();
    }

    Component.onCompleted: Qt.callLater(run)

    function run(): void {
        const savedPicker = CaptureUi.picker;
        const savedGlazier = CaptureUi.glazierProvider;
        try {
            check(Quickshell.screens.length >= 2 && screenA !== screenB,
                "two distinct offscreen monitors exist");

            Hypr._nativeLoader.active = false;
            Hypr.backend = hypr;
            Hypr.enabled = true;

            CaptureUi.picker = fakePicker;
            CaptureUi.glazierProvider = fakeGlazier;

            GlobalConfig.launcher.enabled = true;
            GlobalConfig.session.enabled = true;
            GlobalConfig.sidebar.enabled = true;
            GlobalConfig.dashboard.enabled = true;
            GlobalConfig.dashboard.showOnHover = false;
            GlobalConfig.utilities.enabled = true;
            GlobalConfig.osd.enabled = true;
            GlobalConfig.general.showOverFullscreen = false;

            const stateA = contentA.screenState;
            const stateB = contentB.screenState;
            const popoutsA = contentA.interactionWrapper.panels.popouts;
            const osdA = contentA.interactionWrapper.panels.osd;

            check(ShellState.componentsFor(screenA)?.rootWindow === contentA,
                "monitor A registers its ContentWindow in ShellState");
            check(ShellState.componentsFor(screenB)?.rootWindow === contentB,
                "monitor B registers its ContentWindow in ShellState");
            check(!contentA.hasFullscreen && !contentA.fullscreenHidesDrawers,
                "monitor A starts non-fullscreen");
            check(!contentB.hasFullscreen && !contentB.fullscreenHidesDrawers,
                "monitor B starts non-fullscreen");

            // 1. Open-then-fullscreen: ordinary drawers close and release focusGrab.
            hypr.focusedMonitor = monitorA;
            shortcuts.sidebarShortcut.pressed();
            shortcuts.utilitiesShortcut.pressed();
            shortcuts.dashboardShortcut.pressed();
            stateA.quota = true;
            popoutsA.currentName = "activewindow";
            popoutsA.hasCurrent = true;
            popoutsA.pinned = true;

            check(stateA.sidebar && stateA.utilities && stateA.dashboard && stateA.quota,
                "ordinary drawers open on monitor A before fullscreen");
            check(popoutsA.hasCurrent && popoutsA.pinned,
                "pinned popout opens on monitor A before fullscreen");
            // Offscreen QPA creates no Win32 HWND, so FocusGrab::isActive()
            // stays false; focusGrab.active binds directly to focusGrabWanted.
            check(contentA.focusGrabWanted && !contentA.focusGrab.active,
                "focusGrab is requested while ordinary drawers are open");
            check(ShellState.anySidebarOpen(),
                "sidebar reports open before fullscreen");

            setMonitorAFullscreen(2, false);
            check(contentA.hasFullscreen && contentA.fullscreenHidesDrawers,
                "toplevel fullscreen occludes Top-layer drawers on monitor A");
            check(!stateA.sidebar && !stateA.utilities && !stateA.dashboard && !stateA.quota,
                "entering fullscreen closes sidebar, utilities, dashboard and quota");
            check(!ShellState.anySidebarOpen(),
                "entering fullscreen clears ShellState.anySidebarOpen()");
            check(!popoutsA.hasCurrent && !popoutsA.pinned,
                "entering fullscreen closes popouts and clears pin");
            check(!contentA.focusGrabWanted && !contentA.focusGrab.active,
                "entering fullscreen releases focusGrab");
            check(!contentA.focusWindow.acceptsInput
                && contentA.focusWindow.maskItem === null
                && contentA.focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
                "entering fullscreen stops companion input, mask and keyboard focus immediately");
            check(!contentA.interactionWrapper.sidebarShortcutActive
                && !contentA.interactionWrapper.dashboardShortcutActive
                && !contentA.interactionWrapper.utilitiesShortcutActive,
                "entering fullscreen clears drawer shortcut flags");

            // Also verify session and launcher open-then-fullscreen release immediately.
            setMonitorAFullscreen(0, false);
            stateA.session = true;
            check(contentA.focusGrabWanted && contentA.focusWindow.acceptsInput
                && contentA.focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand,
                "session drawer holds companion focus before fullscreen");
            setMonitorAFullscreen(0, true);
            check(!stateA.session && !contentA.focusGrabWanted && !contentA.focusGrab.active,
                "occluder fullscreen closes session and releases focusGrab");
            check(!contentA.focusWindow.acceptsInput
                && contentA.focusWindow.maskItem === null
                && contentA.focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
                "session releases companion input, mask and keyboard focus immediately on fullscreen");

            setMonitorAFullscreen(0, false);
            stateA.launcher = true;
            check(contentA.focusGrabWanted && contentA.focusWindow.acceptsInput,
                "launcher holds companion focus before fullscreen");
            setMonitorAFullscreen(0, true);
            check(!stateA.launcher && !contentA.focusGrabWanted && !contentA.focusGrab.active
                && !contentA.focusWindow.acceptsInput && contentA.focusWindow.maskItem === null,
                "occluder fullscreen closes launcher and releases companion input");

            // 2. Shortcuts and stray state writes during fullscreen on occluded monitor A.
            shortcuts.sidebarShortcut.pressed();
            check(!stateA.sidebar && !contentA.focusGrabWanted && !contentA.focusGrab.active
                && !contentA.interactionWrapper.sidebarShortcutActive,
                "sidebar shortcut cannot rearm invisible drawer during fullscreen");

            shortcuts.dashboardShortcut.pressed();
            check(!stateA.dashboard && !contentA.focusGrabWanted && !contentA.focusGrab.active
                && !contentA.interactionWrapper.dashboardShortcutActive,
                "dashboard shortcut cannot rearm invisible drawer during fullscreen");

            shortcuts.utilitiesShortcut.pressed();
            check(!stateA.utilities && !contentA.focusGrabWanted && !contentA.focusGrab.active
                && !contentA.interactionWrapper.utilitiesShortcutActive,
                "utilities shortcut cannot rearm invisible drawer during fullscreen");

            // Stray/IPC state mutations while occluded must not rearm hidden drawers.
            stateA.sidebar = true;
            stateA.dashboard = true;
            stateA.utilities = true;
            stateA.quota = true;
            popoutsA.hasCurrent = true;
            check(!stateA.sidebar && !stateA.dashboard && !stateA.utilities && !stateA.quota
                && !popoutsA.hasCurrent && !contentA.focusGrabWanted && !contentA.focusGrab.active,
                "direct writes cannot rearm ordinary drawers or focusGrab while occluded");

            // showall during fullscreen keeps hidden ordinary drawers off while preserving launcher/OSD.
            shortcuts.showallShortcut.pressed();
            check(!stateA.dashboard && !stateA.utilities,
                "showall during fullscreen leaves hidden dashboard and utilities closed");
            check(stateA.launcher && stateA.osd,
                "showall during fullscreen still opens launcher overlay and OSD");
            check(contentA.focusGrabWanted && contentA.focusGrab.windows.length === 1
                && contentA.focusGrab.windows[0] === contentA.focusWindow,
                "showall during fullscreen targets only the Overlay focus companion");
            shortcuts.showallShortcut.pressed();
            check(!stateA.launcher && !stateA.osd && !stateA.dashboard && !stateA.utilities
                && !contentA.focusGrabWanted && !contentA.focusGrab.active,
                "second showall during fullscreen closes launcher and OSD cleanly");

            // Preserve launcher recovery shortcut during fullscreen.
            pressLauncher();
            check(stateA.launcher && contentA.focusWindow.visible
                && contentA.focusWindow.WlrLayershell.layer === WlrLayer.Overlay
                && contentA.focusWindow.acceptsInput
                && contentA.focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand,
                "launcher recovery shortcut opens visible Overlay companion during fullscreen");
            check(contentA.focusGrabWanted && contentA.focusGrab.windows.length === 1
                && contentA.focusGrab.windows[0] === contentA.focusWindow,
                "launcher recovery focusGrab targets Overlay companion");
            pressLauncher();
            check(!stateA.launcher && !contentA.focusGrabWanted && !contentA.focusGrab.active
                && !contentA.focusWindow.acceptsInput
                && contentA.focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
                "closing recovery launcher releases input and focusGrab immediately");

            // Preserve session recovery shortcut during fullscreen.
            shortcuts.sessionShortcut.pressed();
            check(stateA.session && contentA.focusWindow.visible
                && contentA.focusWindow.WlrLayershell.layer === WlrLayer.Overlay
                && contentA.focusWindow.acceptsInput
                && contentA.focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.OnDemand,
                "session recovery shortcut opens visible Overlay companion during fullscreen");
            check(contentA.focusGrabWanted && contentA.focusGrab.windows.length === 1
                && contentA.focusGrab.windows[0] === contentA.focusWindow,
                "session recovery focusGrab targets Overlay companion");
            shortcuts.sessionShortcut.pressed();
            check(!stateA.session && !contentA.focusGrabWanted && !contentA.focusGrab.active
                && !contentA.focusWindow.acceptsInput
                && contentA.focusWindow.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
                "closing recovery session releases input and focusGrab immediately");

            // Preserve screenshot, recording, OSD and notification fullscreen policy.
            shortcuts.screenshotShortcut.pressed();
            shortcuts.recordShortcut.pressed();
            check(captureOpens.length === 2
                && captureOpens[0].recording === false
                && captureOpens[1].recording === true,
                "screenshot and record shortcuts remain active during fullscreen");
            stateA.osd = true;
            check(osdA.shouldBeActive && !contentA.focusGrabWanted && !contentA.focusGrab.active,
                "OSD remains active and unblocked by utilities during fullscreen");
            stateA.osd = false;
            check(Notifs.hasFullscreen(), "focused fullscreen monitor still reports fullscreen to Notifs");

            // 3. Other monitor: monitor B behaves normally while monitor A is fullscreen.
            hypr.focusedMonitor = monitorB;
            check(!contentB.hasFullscreen && !contentB.fullscreenHidesDrawers && !Notifs.hasFullscreen(),
                "monitor A fullscreen does not occlude monitor B");
            shortcuts.sidebarShortcut.pressed();
            shortcuts.dashboardShortcut.pressed();
            shortcuts.utilitiesShortcut.pressed();
            check(stateB.sidebar && stateB.dashboard && stateB.utilities && contentB.focusGrabWanted,
                "ordinary drawer shortcuts and focusGrab work normally on non-fullscreen monitor B");
            check(!stateA.sidebar && !stateA.dashboard && !stateA.utilities
                && !contentA.focusGrabWanted && !contentA.focusGrab.active,
                "monitor B drawer activity does not affect occluded monitor A");
            shortcuts.sidebarShortcut.pressed();
            shortcuts.dashboardShortcut.pressed();
            shortcuts.utilitiesShortcut.pressed();
            check(!stateB.sidebar && !stateB.dashboard && !stateB.utilities
                && !contentB.focusGrabWanted && !contentB.focusGrab.active,
                "closing drawers on monitor B releases monitor B focusGrab");

            // 4. Fullscreen exit: drawers must not unexpectedly reopen, and normal shortcuts return.
            hypr.focusedMonitor = monitorA;
            shortcuts.sidebarShortcut.pressed();
            shortcuts.utilitiesShortcut.pressed();
            setMonitorAFullscreen(0, false);
            check(!contentA.hasFullscreen && !contentA.fullscreenHidesDrawers,
                "monitor A exited fullscreen");
            check(!stateA.sidebar && !stateA.utilities && !stateA.dashboard && !stateA.quota
                && !stateA.launcher && !stateA.session && !popoutsA.hasCurrent
                && !contentA.focusGrabWanted && !contentA.focusGrab.active,
                "no drawer unexpectedly reopens after fullscreen exit");
            shortcuts.sidebarShortcut.pressed();
            check(stateA.sidebar && contentA.focusGrabWanted,
                "ordinary drawer shortcuts resume normally after fullscreen exit");
            shortcuts.sidebarShortcut.pressed();
            check(!stateA.sidebar && !contentA.focusGrabWanted && !contentA.focusGrab.active,
                "sidebar closes cleanly after fullscreen exit");

            // 5a. Opt-in showOverFullscreen honors ordinary drawers during fullscreen.
            setMonitorAFullscreen(0, true);
            GlobalConfig.general.showOverFullscreen = true;
            check(contentA.hasFullscreen && !contentA.fullscreenHidesDrawers,
                "showOverFullscreen keeps ordinary drawers enabled during fullscreen");
            shortcuts.sidebarShortcut.pressed();
            shortcuts.dashboardShortcut.pressed();
            shortcuts.utilitiesShortcut.pressed();
            check(stateA.sidebar && stateA.dashboard && stateA.utilities && contentA.focusGrabWanted,
                "ordinary drawers and focusGrab work during fullscreen when showOverFullscreen is true");

            // Turning showOverFullscreen back off while fullscreen immediately dismisses them.
            GlobalConfig.general.showOverFullscreen = false;
            check(contentA.fullscreenHidesDrawers,
                "disabling showOverFullscreen during fullscreen re-engages occlusion guard");
            check(!stateA.sidebar && !stateA.dashboard && !stateA.utilities
                && !contentA.focusGrabWanted && !contentA.focusGrab.active,
                "disabling showOverFullscreen during fullscreen closes hidden drawers and releases focusGrab");

            // 5b. Deliberate Overlay layer on ContentWindow honors ordinary drawers during fullscreen.
            contentA.WlrLayershell.layer = WlrLayer.Overlay;
            check(contentA.hasFullscreen && !contentA.fullscreenHidesDrawers,
                "explicit WlrLayer.Overlay keeps ordinary drawers enabled during fullscreen");
            shortcuts.sidebarShortcut.pressed();
            check(stateA.sidebar && contentA.focusGrabWanted,
                "ordinary drawer shortcut works on explicit WlrLayer.Overlay during fullscreen");
            contentA.WlrLayershell.layer = WlrLayer.Top;
            check(contentA.fullscreenHidesDrawers && !stateA.sidebar
                && !contentA.focusGrabWanted && !contentA.focusGrab.active,
                "returning to WlrLayer.Top during fullscreen closes drawer and releases focusGrab");

            CaptureUi.picker = savedPicker;
            CaptureUi.glazierProvider = savedGlazier;
            Hypr.enabled = false;
            Hypr.backend = null;
            console.log("CAELESTIA_FULLSCREEN_DRAWER_INPUT_PASS " + assertions);
            Qt.quit();
        } catch (error) {
            CaptureUi.picker = savedPicker;
            CaptureUi.glazierProvider = savedGlazier;
            Hypr.enabled = false;
            Hypr.backend = null;
            console.error("CAELESTIA_FULLSCREEN_DRAWER_INPUT_FAIL " + error);
            Qt.exit(1);
        }
    }
}
