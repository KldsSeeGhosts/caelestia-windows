import QtQuick
import Quickshell
import Quickshell.Windows as Native
import Caelestia.Config
import qs.components.misc
import qs.services
import qs.utils
import qs.modules.nexus

// Windows adaptation of daemons/Shortcuts.qml.
//
// Resolve a shortcut's screen at dispatch time, like the Windows tiler.
//
// `caelestia:nexus` is registered exactly as upstream registers it: a detached
// Nexus FloatingWindow through modules/nexus/WindowFactory.qml. The Windows
// build stages that module, so the handler is the upstream one. No default key
// is shipped for it (windows/docs/KEYBINDS.md), so it stays unbound until the
// user adds a bind.
Scope {
    id: root

    // Windows: instantiate the picker IPC adapter even before the launcher opens.
    readonly property bool glazierAvailable: Glazier.available

    function screenState(): var {
        const screens = Quickshell.screens;
        const cursor = Native.Input.cursorScreenForFocus();
        const focused = Hypr.focusedMonitor;
        const screen = (cursor ? screens.find(s => s.name === cursor) : null)
            ?? (focused ? screens.find(s => Hypr.monitorFor(s) === focused) : null)
            ?? screens[0];
        return screen ? ShellState.forScreen(screen) : null;
    }

    function monitorHasFullscreen(monitor): bool {
        if (!monitor)
            return false;
        const specialName = monitor.lastIpcObject?.specialWorkspace?.name;
        if (specialName) {
            const specialWs = Hypr.workspaces?.values?.find(ws => ws.name === specialName);
            return specialWs?.toplevels?.values?.some(t => t.monitor === monitor && t.lastIpcObject.fullscreen > 1) ?? false;
        }
        return (monitor.lastIpcObject?.fullscreenOccluder ?? false)
            || (monitor.activeWorkspace?.toplevels?.values?.some(t => t.monitor === monitor && t.lastIpcObject.fullscreen > 1) ?? false);
    }

    // Windows: ordinary ContentWindow drawers are lowered and masked out behind
    // a fullscreen window unless showOverFullscreen or an explicit Overlay layer
    // keeps them visible. Launcher and session use drawerFocusWindow (Overlay).
    function ordinaryDrawersHidden(state): bool {
        const screen = state?.modelData ?? null;
        if (!screen)
            return false;
        const rootWindow = ShellState.componentsFor?.(screen)?.rootWindow ?? null;
        if (rootWindow && rootWindow.fullscreenHidesDrawers !== undefined)
            return rootWindow.fullscreenHidesDrawers === true;
        if (GlobalConfig.forScreen?.(screen.name)?.general?.showOverFullscreen === true)
            return false;
        return root.monitorHasFullscreen(Hypr.monitorFor(screen));
    }

    property bool launcherInterrupted
    readonly property alias screenshotShortcut: screenshotShortcut
    readonly property alias recordShortcut: recordShortcut
    readonly property alias showallShortcut: showallShortcut
    readonly property alias dashboardShortcut: dashboardShortcut
    readonly property alias sessionShortcut: sessionShortcut
    readonly property alias launcherShortcut: launcherShortcut
    readonly property alias sidebarShortcut: sidebarShortcut
    readonly property alias utilitiesShortcut: utilitiesShortcut

    CustomShortcut {
        id: screenshotShortcut
        name: "screenshot"
        description: "Open screenshot picker"
        onPressed: CaptureUi.screenshot("open")
    }
    // Windows: the upstream picker variants all open the shell's frozen picker.
    CustomShortcut {
        name: "screenshotFreeze"
        description: "Open screenshot picker"
        onPressed: CaptureUi.screenshot("openFreeze")
    }
    CustomShortcut {
        name: "screenshotClip"
        description: "Open screenshot picker"
        onPressed: CaptureUi.screenshot("openClip")
    }
    CustomShortcut {
        name: "screenshotFreezeClip"
        description: "Open screenshot picker"
        onPressed: CaptureUi.screenshot("openFreezeClip")
    }
    // Toggle between the region picker and stopping an active recording.
    CustomShortcut {
        id: recordShortcut
        name: "record"
        description: "Record the screen"
        onPressed: {
            if (Recorder.running || Recorder.state === "selecting" || Recorder.state === "ready")
                Recorder.stop();
            else
                CaptureUi.record();
        }
    }

    function logState(name: string, state): void {
        console.log(`CAELESTIA_SHORTCUT name=${name} launcher=${state?.launcher ?? false}`
            + ` dashboard=${state?.dashboard ?? false} session=${state?.session ?? false}`
            + ` sidebar=${state?.sidebar ?? false} utilities=${state?.utilities ?? false}`
            + ` osd=${state?.osd ?? false}`);
    }

    CustomShortcut {
        name: "fileManager"
        description: "Open the preferred file manager"
        onPressed: Paths.openFolder(Paths.home)
    }

    CustomShortcut {
        name: "lock"
        description: "Lock the session"
        onPressed: CaelestiaLock.lock()
    }

    CustomShortcut {
        name: "nexus"
        description: "Open the Nexus settings window"
        onPressed: {
            WindowFactory.create();
            console.log("CAELESTIA_SHORTCUT name=nexus");
        }
    }

    CustomShortcut {
        id: showallShortcut
        name: "showall"
        description: "Toggle launcher, dashboard and osd"
        onPressed: {
            const state = root.screenState();
            if (!state)
                return;
            if (root.ordinaryDrawersHidden(state)) {
                const value = !(state.launcher || state.osd);
                state.launcher = value;
                state.osd = value;
                state.dashboard = false;
                state.utilities = false;
                root.logState("showall", state);
                return;
            }
            const value = !(state.launcher || state.dashboard || state.osd || state.utilities);
            state.launcher = state.dashboard = state.osd = state.utilities = value;
            root.logState("showall", state);
        }
    }

    CustomShortcut {
        id: dashboardShortcut
        name: "dashboard"
        description: "Toggle dashboard"
        onPressed: {
            const state = root.screenState();
            if (!state)
                return;
            if (root.ordinaryDrawersHidden(state)) {
                state.dashboard = false;
                root.logState("dashboard", state);
                return;
            }
            state.dashboard = !state.dashboard;
            root.logState("dashboard", state);
        }
    }

    CustomShortcut {
        id: sessionShortcut
        name: "session"
        description: "Toggle session menu"
        onPressed: {
            const state = root.screenState();
            if (!state)
                return;
            state.session = !state.session;
            root.logState("session", state);
        }
    }

    CustomShortcut {
        id: launcherShortcut
        name: "launcher"
        description: "Toggle launcher"
        onPressed: root.launcherInterrupted = false
        onReleased: {
            let state = null;
            if (!root.launcherInterrupted) {
                // Close open launchers before resolving where to open one.
                for (const screen of Quickshell.screens) {
                    const open = ShellState.forScreen(screen);
                    if (open?.launcher) {
                        open.launcher = false;
                        state = open;
                    }
                }
                if (!state) {
                    state = root.screenState();
                    if (state)
                        state.launcher = true;
                }
            } else {
                state = root.screenState();
            }
            root.launcherInterrupted = false;
            root.logState("launcher", state);
        }
    }

    CustomShortcut {
        name: "launcherInterrupt"
        description: "Interrupt launcher keybind"
        onPressed: root.launcherInterrupted = true
    }

    CustomShortcut {
        id: sidebarShortcut
        name: "sidebar"
        description: "Toggle sidebar"
        onPressed: {
            const state = root.screenState();
            const sidebarEnabled = GlobalConfig.forScreen?.(state?.modelData?.name)?.sidebar?.enabled
                ?? GlobalConfig.sidebar.enabled;
            if (!state || !sidebarEnabled)
                return;
            if (root.ordinaryDrawersHidden(state)) {
                state.sidebar = false;
                root.logState("sidebar", state);
                return;
            }
            state.sidebar = !state.sidebar;
            root.logState("sidebar", state);
        }
    }

    CustomShortcut {
        id: utilitiesShortcut
        name: "utilities"
        description: "Toggle utilities"
        onPressed: {
            const state = root.screenState();
            if (!state)
                return;
            if (root.ordinaryDrawersHidden(state)) {
                state.utilities = false;
                root.logState("utilities", state);
                return;
            }
            state.utilities = !state.utilities;
            root.logState("utilities", state);
        }
    }
}
