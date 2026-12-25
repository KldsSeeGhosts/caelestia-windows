pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Caelestia.Blobs
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.services
import qs.modules.bar

StyledWindow {
    id: root

    readonly property alias bar: bar
    readonly property alias interactionWrapper: interactions
    readonly property alias focusWindow: drawerFocusWindow
    readonly property alias focusGrab: focusGrab
    // Automated rendering can exercise the original graph without taking input.
    property bool interactionEnabled: true

    // Windows: on hot-unplug a screen's state leaves the ShellState lookup
    // before this window is deleted, so keep a fallback for teardown.
    readonly property ScreenState teardownState: ScreenState {
        modelData: root.screen
    }
    readonly property ScreenState screenState: ShellState.forScreen(screen) ?? teardownState

    // The monitor-sized window stays permanently non-activating. Interactive
    // drawers move their loader into this companion so typing, IME and focus
    // return target a window that cannot trigger Wallpaper Engine's fullscreen
    // pause rule. Each surface uses a fixed band with at least 64 logical px
    // less width than the monitor, so animated card geometry never resizes it.
    StyledWindow {
        id: drawerFocusWindow

        // The open launcher takes keyboard and pointer input. After a close
        // request it keeps its pixels here until the exit animation ends, so
        // close and a rapid reopen never move the card between D3D11 windows
        // mid-animation. Input stops at the close request.
        readonly property bool launcherFocus: root.interactionEnabled
            && root.screenState.launcher && root.contentItem.Config.launcher.enabled
        readonly property bool launcherRetained: root.interactionEnabled
            && (panels.launcher.retainsFocusWindow ?? false)
        readonly property bool sessionActive: root.interactionEnabled
            && root.screenState.session && root.contentItem.Config.session.enabled
        readonly property bool sessionFocus: root.interactionEnabled
            && panels.session.usesFocusWindow
        readonly property bool sessionKeyboardFocus: root.fullscreenHidesDrawers
            ? sessionActive : sessionFocus
        readonly property bool popoutFocus: root.interactionEnabled
            && panels.popouts.usesFocusWindow
        readonly property string surface: launcherFocus ? "launcher"
            : sessionFocus ? "session" : popoutFocus ? "popouts"
            : launcherRetained ? "launcher" : ""
        readonly property Item target: surface === "launcher" ? panels.launcher
            : surface === "session" ? panels.sessionWrapper
            : surface === "popouts" ? panels.popoutsWrapper : null
        readonly property bool active: surface !== "" && target !== null
        readonly property bool acceptsInput: active
            && (surface !== "launcher" || launcherFocus)
            && (!root.fullscreenHidesDrawers
                || (surface === "session" ? sessionActive
                    : surface === "popouts" ? panels.popouts.pinned : true))
        readonly property int fullscreenWidthClearance: 64
        readonly property int minimumFullscreenWidthClearance: 32
        readonly property int nonFullscreenWidth: Math.max(1, Math.round(screen.width - fullscreenWidthClearance))
        readonly property int maximumNonFullscreenWidth: Math.max(1, Math.round(screen.width - minimumFullscreenWidthClearance))
        readonly property real settledPanelLeft: Math.max(panels.x, bar.contentWidth)
        readonly property real settledPanelRight: screen.width - root.borderLayoutThickness
        readonly property real settledPanelWidth: Math.max(0, settledPanelRight - settledPanelLeft)
        readonly property real launcherCenterX: settledPanelLeft + settledPanelWidth / 2
        readonly property real launcherSettledWidth: Math.max(settledPanelWidth, panels.launcher.maximumFocusWidth ?? 0)
        readonly property int launcherBandWidth: Math.max(1, Math.min(maximumNonFullscreenWidth, Math.ceil(launcherSettledWidth)))
        readonly property int launcherBandX: {
            const maximumX = Math.max(0, Math.round(screen.width - launcherBandWidth));
            return Math.max(0, Math.min(maximumX, Math.round(launcherCenterX - launcherBandWidth / 2)));
        }
        readonly property int sessionBandWidth: Math.min(nonFullscreenWidth, 640)
        readonly property int popoutBandMargin: 33
        property real popoutBandContentWidth: 0
        readonly property real popoutBandWidthSource: Math.round(popoutBandContentWidth > 0 ? popoutBandContentWidth : panels.popouts.nonAnimWidth)
        readonly property real popoutSettledWidth: Math.round(settledPanelLeft) + popoutBandWidthSource + popoutBandMargin
        readonly property int popoutBandWidth: Math.max(1, Math.min(maximumNonFullscreenWidth, Math.ceil(popoutSettledWidth)))
        readonly property int bandWidth: surface === "session" ? sessionBandWidth
            : surface === "popouts" ? popoutBandWidth : launcherBandWidth
        readonly property int bandX: surface === "session" ? Math.max(0, Math.round(screen.width - bandWidth))
            : surface === "launcher" ? launcherBandX : 0
        readonly property Item card: surface === "launcher" ? panels.launcher
            : surface === "session" ? panels.session
            : surface === "popouts" ? panels.popouts : null
        readonly property Item viewportSource: {
            if (!active)
                return null;
            if (surface === "popouts")
                return panels.popoutsWrapper;
            if (surface === "session")
                return panels.sessionWrapper.clip ? panels.sessionWrapper : panels.session;
            return panels.launcher;
        }
        readonly property bool viewportClips: surface === "session" ? panels.sessionWrapper.clip
            : surface === "popouts" ? panels.popoutsWrapper.clip : false
        readonly property real cardSceneX: {
            if (!card)
                return 0;
            if (surface === "session")
                return panels.x + panels.sessionWrapper.x + panels.session.x;
            if (surface === "popouts")
                return panels.x + panels.popoutsWrapper.x + panels.popouts.x;
            return panels.x + card.x;
        }
        readonly property real cardSceneY: {
            if (!card)
                return 0;
            if (surface === "session")
                return panels.y + panels.sessionWrapper.y + panels.session.y;
            if (surface === "popouts")
                return panels.y + panels.popoutsWrapper.y + panels.popouts.y;
            return panels.y + card.y;
        }
        readonly property real viewportSceneX: {
            if (!viewportSource)
                return 0;
            if (surface === "session")
                return viewportSource === panels.session ? cardSceneX : panels.x + panels.sessionWrapper.x;
            if (surface === "popouts")
                return panels.x + panels.popoutsWrapper.x;
            return cardSceneX;
        }
        readonly property real viewportSceneY: {
            if (!viewportSource)
                return 0;
            if (surface === "session")
                return viewportSource === panels.session ? cardSceneY : panels.y + panels.sessionWrapper.y;
            if (surface === "popouts")
                return panels.y + panels.popoutsWrapper.y;
            return cardSceneY;
        }
        readonly property real contentX: cardSceneX - margins.left
        readonly property real contentY: cardSceneY - margins.top
        readonly property real viewportX: viewportSceneX - margins.left
        readonly property real viewportY: viewportSceneY - margins.top
        readonly property real viewportWidth: viewportSource?.width ?? 0
        readonly property real viewportHeight: viewportSource?.height ?? 0
        readonly property var inputItem: {
            if (!active)
                return null;
            for (const child of focusContent.children) {
                if (child.objectName === "drawerFocusCard" && child.focusSurface === surface)
                    return child;
            }
            return null;
        }
        // An exiting launcher keeps drawing but gets an empty mask, so clicks
        // reach the window underneath and hover cannot hold or reopen it.
        readonly property var maskItem: acceptsInput ? inputItem : null
        readonly property rect inputBounds: maskItem?.inputBounds ?? Qt.rect(0, 0, 0, 0)
        readonly property rect inputRegionBounds: maskItem?.inputRegionBounds ?? Qt.rect(0, 0, 0, 0)
        readonly property bool pointerHovered: {
            if (!maskItem || !cardHover.hovered)
                return false;
            const pos = cardHover.point.scenePosition;
            return maskItem.containsPoint(pos.x, pos.y);
        }

        readonly property alias contentHost: focusContent
        readonly property alias inputRegion: focusInputRegion

        onSurfaceChanged: {
            if (surface === "popouts")
                popoutBandContentWidth = panels.popouts.nonAnimWidth;
            else if (surface === "")
                popoutBandContentWidth = 0;
        }

        screen: root.screen
        name: "drawers-focus"
        visible: active
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: (launcherFocus || sessionKeyboardFocus)
            ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        mask: focusInputRegion
        anchors.top: true
        anchors.left: true
        margins.left: bandX
        margins.top: 0
        implicitWidth: bandWidth
        implicitHeight: Math.max(1, Math.round(screen.height))

        Region {
            id: focusInputRegion

            x: drawerFocusWindow.inputRegionBounds.x
            y: drawerFocusWindow.inputRegionBounds.y
            width: drawerFocusWindow.inputRegionBounds.width
            height: drawerFocusWindow.inputRegionBounds.height
            regions: focusInputSlices.instances
        }

        Variants {
            id: focusInputSlices

            model: {
                const count = drawerFocusWindow.maskItem?.inputMaskSlices.length ?? 0;
                const indices = [];
                for (let i = 0; i < count; i++)
                    indices.push(i);
                return indices;
            }

            Region {
                required property int modelData
                readonly property rect slice: drawerFocusWindow.maskItem?.inputMaskSlices[modelData] ?? Qt.rect(0, 0, 0, 0)

                x: slice.x
                y: slice.y
                width: slice.width
                height: slice.height
            }
        }

        FocusScope {
            id: focusContent

            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: {
                if (drawerFocusWindow.surface === "launcher")
                    root.screenState.launcher = false;
                else if (drawerFocusWindow.surface === "session")
                    root.screenState.session = false;
                else if (drawerFocusWindow.surface === "popouts")
                    panels.popouts.close();
            }

            HoverHandler {
                id: cardHover
            }
        }
    }

    // Windows: the facade also accepts an injected monitor-shaped backend.
    readonly property var monitor: Hypr.monitorFor(screen)
    readonly property bool hasSpecialWorkspace: (monitor?.lastIpcObject.specialWorkspace?.name.length ?? 0) > 0
    // Windows workspaces span monitors; Hyprland workspaces already belong to one.
    // Windows: the backend's fullscreen-occluder verdict (the one AppBar uses) also counts, because a fullscreen window hidden from the task list is not a toplevel.
    readonly property bool hasFullscreenOnNormalWs: (monitor?.lastIpcObject.fullscreenOccluder ?? false) || (monitor?.activeWorkspace?.toplevels.values.some(t => t.monitor === root.monitor && t.lastIpcObject.fullscreen > 1) ?? false)
    readonly property bool hasFullscreen: {
        if (hasSpecialWorkspace) {
            const specialName = monitor?.lastIpcObject.specialWorkspace?.name;
            if (!specialName)
                return false;
            const specialWs = Hypr.workspaces.values.find(ws => ws.name === specialName);
            return specialWs?.toplevels.values.some(t => t.monitor === root.monitor && t.lastIpcObject.fullscreen > 1) ?? false;
        }
        return hasFullscreenOnNormalWs;
    }
    // The native AppBar verdict lowers Top windows without hiding them.
    // Overlay windows still need a real frame before desktop takeover.
    readonly property bool takeoverOccluded: (monitor?.lastIpcObject.fullscreenOccluder ?? false)
        && WlrLayershell.layer === WlrLayer.Top
    // Windows: Top-layer ordinary drawers are lowered behind a fullscreen
    // window and masked out. Opt-in showOverFullscreen or an explicit Overlay
    // layer keeps them visible over fullscreen; Linux keeps upstream behavior.
    readonly property bool fullscreenHidesDrawers: Qt.platform.os === "windows"
        && hasFullscreen
        && !contentItem.Config.general.showOverFullscreen
        && WlrLayershell.layer !== WlrLayer.Overlay

    function dismissHiddenDrawers(): void {
        screenState.dashboard = false;
        screenState.quota = false;
        screenState.sidebar = false;
        screenState.utilities = false;
        panels.popouts.close();
        bar.closeTray();
    }

    property real fsTransitionProg: hasFullscreen ? 1 : 0
    readonly property real sdfBorderOffset: 2 * fsTransitionProg // SDFs joins are not exact, so offset by 2px to ensure nothing shows
    readonly property real borderThickness: contentItem.Config.border.thickness * (1 - fsTransitionProg)
    readonly property real borderRounding: contentItem.Config.border.rounding * (1 - fsTransitionProg)
    // The analytic shadow is at full strength on the panel edge, unlike the
    // blur it replaced, so 0.7 drew a black outline over dark applications.
    readonly property real shadowOpacity: 0.2 * (1 - fsTransitionProg)
    readonly property real borderLayoutThickness: hasFullscreen ? 0 : contentItem.Config.border.thickness

    property color surfaceColour: Colours.tPaletteFor(contentItem.Config.screen).m3surface

    readonly property int dragMaskPadding: {
        // Without compositor data, keep input confined to the visible border.
        if (!monitor || focusGrab.active || panels.popouts.isDetached)
            return 0;

        if (monitor?.lastIpcObject.specialWorkspace?.name || monitor?.activeWorkspace?.toplevels.values.length > 0)
            return 0;

        const thresholds = [];
        for (const panel of ["dashboard", "launcher", "session", "sidebar"])
            if (contentItem.Config[panel].enabled)
                thresholds.push(contentItem.Config[panel].dragThreshold);
        return Math.max(0, ...thresholds);
    }

    onHasFullscreenChanged: {
        screenState.launcher = false;
        screenState.session = false;
        screenState.dashboard = false;
        // Windows: the quota drawer follows the dashboard's close paths.
        screenState.quota = false;
        panels.popouts.close();
        if (fullscreenHidesDrawers)
            dismissHiddenDrawers();
    }

    onFullscreenHidesDrawersChanged: {
        if (fullscreenHidesDrawers)
            dismissHiddenDrawers();
    }

    Component.onCompleted: {
        if (fullscreenHidesDrawers)
            dismissHiddenDrawers();
    }

    name: "drawers"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: (fsTransitionProg > 0 && contentItem.Config.general.showOverFullscreen) || (hasSpecialWorkspace && hasFullscreenOnNormalWs) ? WlrLayer.Overlay : WlrLayer.Top
    // The monitor-sized visual host must never become the foreground window.
    // Keyboard focus belongs to the card-sized drawerFocusWindow above.
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    mask: !interactionEnabled ? noInputRegion : hasFullscreen ? emptyRegion : regions

    anchors.top: true
    anchors.bottom: true
    anchors.left: true
    anchors.right: true

    Behavior on fsTransitionProg {
        Anim {}
    }

    Behavior on surfaceColour {
        CAnim {}
    }

    Region {
        id: noInputRegion
    }

    Region {
        id: emptyRegion

        x: panels.notifications.x + bar.implicitWidth
        y: panels.notifications.y + root.borderThickness
        width: panels.notifications.width
        height: panels.notifications.height

        Region {
            x: root.width - width
            y: panels.osdWrapper.y + root.borderThickness
            width: panels.osdWrapper.width * (1 - panels.osd.offsetScale) + root.borderThickness
            height: panels.osd.height
        }
    }

    Regions {
        id: regions

        bar: bar
        panels: panels
        win: root

        // Windows: shared-edge rectangles also supply the hover predicates.
        WindowsHoverRegions {
            id: windowsHover
            screen: root.screen
            screens: Quickshell.screens
            win: root
            panels: panels
            bar: bar
        }
    }

    readonly property bool focusGrabWanted: {
        if (!root.interactionEnabled)
            return false;
        const s = root.screenState;
        const conf = root.contentItem.Config;
        if ((s.launcher && conf.launcher.enabled) || (s.session && conf.session.enabled))
            return true;
        if (root.fullscreenHidesDrawers)
            return false;
        if (s.sidebar && conf.sidebar.enabled)
            return true;
        if (!conf.dashboard.showOnHover && s.dashboard && conf.dashboard.enabled)
            return true;
        if (panels.popouts.hasCurrent && panels.popouts.currentName.startsWith("traymenu") && (panels.popouts.current as StackView)?.depth > 1)
            return true;
        return false;
    }

    HyprlandFocusGrab {
        id: focusGrab

        active: root.focusGrabWanted
        // The companion is hidden for the sidebar, dashboard and nested tray
        // menus, and takes no input while the launcher exits. Target the
        // monitor-sized host in those cases so the native grab still starts; it
        // remains WindowDoesNotAcceptFocus and WS_EX_NOACTIVATE.
        windows: drawerFocusWindow.acceptsInput ? [drawerFocusWindow] : [root]
        onCleared: {
            // Windows: the screenshot picker takes the focus before its frame is in.
            if (!CaptureUi.holdPanels(() => root.closeGrabbedDrawers()))
                root.closeGrabbedDrawers();
        }
    }

    function closeGrabbedDrawers(): void {
        screenState.launcher = false;
        screenState.session = false;
        screenState.sidebar = false;
        screenState.dashboard = false;
        // Windows: close the ported quota drawer with the other drawers.
        screenState.quota = false;
        panels.popouts.hasCurrent = false;
        bar.closeTray();
    }

    // Windows: keep hidden ordinary drawers closed while this monitor is
    // occluded by fullscreen so shortcuts, IPC or stray writes cannot rearm
    // invisible drawers or make them pop open after fullscreen exits.
    Connections {
        enabled: root.fullscreenHidesDrawers
        target: root.screenState

        function onDashboardChanged(): void {
            if (root.screenState.dashboard)
                root.screenState.dashboard = false;
        }
        function onQuotaChanged(): void {
            if (root.screenState.quota)
                root.screenState.quota = false;
        }
        function onSidebarChanged(): void {
            if (root.screenState.sidebar)
                root.screenState.sidebar = false;
        }
        function onUtilitiesChanged(): void {
            if (root.screenState.utilities)
                root.screenState.utilities = false;
        }
    }

    Connections {
        enabled: root.fullscreenHidesDrawers
        ignoreUnknownSignals: true
        target: panels.popouts

        function onHasCurrentChanged(): void {
            if (panels.popouts.hasCurrent) {
                panels.popouts.close();
                bar.closeTray();
            }
        }
        function onPinnedChanged(): void {
            if (panels.popouts.pinned) {
                panels.popouts.pinned = false;
                panels.popouts.close();
            }
        }
    }

    StyledRect {
        anchors.fill: parent
        opacity: (root.screenState.session && Config.session.enabled) || panels.popouts.detachedMode !== "" ? 0.5 : 0
        color: Colours.paletteFor(Config.screen).m3scrim

        Behavior on opacity {
            Anim {
                type: Anim.SlowEffects
            }
        }
    }

    Item {
        anchors.fill: parent
        opacity: root.surfaceColour.a

        BlobGroup {
            id: blobGroup

            color: root.surfaceColour
            smoothing: root.contentItem.Config.border.smoothing
            // The blob shader casts this shadow analytically from the same merged
            // SDF, so the monitor-sized layer and blur ping-pong textures are gone.
            shadowEnabled: root.shadowOpacity > 0
            shadowColor: Colours.paletteFor(root.contentItem.Config.screen).m3shadow
            shadowOpacity: Math.max(0, Math.min(1, root.shadowOpacity))
            shadowRadius: 15
        }

        BlobInvertedRect {
            anchors.fill: parent
            anchors.margins: -50 // Make border thicker to smooth out bulge from closed drawers
            group: blobGroup
            radius: root.borderRounding
            borderLeft: bar.implicitWidth - anchors.margins - root.sdfBorderOffset
            borderRight: root.borderThickness - anchors.margins - root.sdfBorderOffset
            borderTop: root.borderThickness - anchors.margins - root.sdfBorderOffset
            borderBottom: root.borderThickness - anchors.margins - root.sdfBorderOffset
        }

        PanelBg {
            id: dashBg

            panel: panels.dashboard
            deformAmount: 0.1
        }

        // Windows: the ported quota drawer gets its own blob surface.
        PanelBg {
            id: quotaBg

            panel: panels.quota
            deformAmount: 0.1
        }

        PanelBg {
            id: launcherBg

            panel: panels.launcher
            deformAmount: 0.1
        }

        PanelBg {
            id: sessionBg

            panel: panels.sessionWrapper
            deformAmount: 0.2
            x: panels.sessionWrapper.x + panels.session.x + bar.implicitWidth
            implicitWidth: panels.session.width
        }

        PanelBg {
            id: sidebarBg

            panel: panels.sidebar
            deformAmount: 0.03
            implicitHeight: panel.height * (1 / rawDeformMatrix.m22) + 2
            exclude: panels.sidebar.offsetScale > 0.08 ? [] : [utilsBg]
            bottomLeftRadius: Math.max(0, Math.min(1, panels.sidebar.offsetScale / 0.3)) * radius
        }

        PanelBg {
            id: osdBg

            panel: panels.osdWrapper
            deformAmount: 0.25
            x: panels.osdWrapper.x + panels.osd.x + bar.implicitWidth
            implicitWidth: panels.osd.width
        }

        PanelBg {
            id: notifsBg

            panel: panels.notifications
        }

        PanelBg {
            id: utilsBg

            panel: panels.utilities
            deformAmount: panels.sidebar.visible ? 0.1 : 0.15
            exclude: panels.sidebar.offsetScale > 0.08 ? [] : [sidebarBg]
            topLeftRadius: Math.max(0, Math.min(1, panels.sidebar.offsetScale / 0.3)) * radius
        }

        PanelBg {
            id: popoutBg

            // Extra width to prevent vertical movement deformation partially detaching panel from bar
            property real extraWidth: panels.popouts.isDetached ? 0 : 0.2

            panel: panels.popoutsWrapper
            deformAmount: panels.popouts.isDetached ? 0.05 : panels.popouts.hasCurrent ? 0.15 : 0.1
            x: panels.popoutsWrapper.x + panels.popouts.x + bar.implicitWidth - panels.popouts.width * extraWidth
            implicitWidth: panels.popouts.width * (1 + extraWidth)

            Behavior on extraWidth {
                Anim {}
            }
        }
    }

    Interactions {
        id: interactions

        enabled: root.interactionEnabled
        focusWindow: root.focusWindow
        screen: root.screen
        popouts: panels.popouts
        screenState: root.screenState
        panels: panels
        bar: bar
        borderThickness: root.borderLayoutThickness
        fullscreen: root.hasFullscreen
        // Windows: widen only the two hover triggers on shared edges.
        windowsHover: windowsHover

        Panels {
            id: panels

            focusWindow: root.focusWindow
            screen: root.screen
            screenState: root.screenState
            bar: bar
            borderThickness: root.borderThickness

            utilities.horizontalStretch: (sidebarBg.rawDeformMatrix.m11 - 1) / 2 + 1
            utilities.deformMatrix: utilsBg.rawDeformMatrix

            dashboard.transform: Matrix4x4 {
                matrix: dashBg.deformMatrix
            }
            // Windows: match the ported quota panel's blob deformation.
            quota.transform: Matrix4x4 {
                matrix: quotaBg.deformMatrix
            }
            launcher.focusTransformMatrix: launcherBg.deformMatrix
            launcher.transform: Matrix4x4 {
                matrix: launcherBg.deformMatrix
            }
            session.focusTransformMatrix: sessionBg.deformMatrix
            session.transform: Matrix4x4 {
                matrix: sessionBg.deformMatrix
            }
            sidebar.transform: Matrix4x4 {
                matrix: sidebarBg.deformMatrix
            }
            osd.transform: Matrix4x4 {
                matrix: osdBg.deformMatrix
            }
            notifications.transform: Matrix4x4 {
                matrix: notifsBg.deformMatrix
            }
            utilities.transform: Matrix4x4 {
                matrix: utilsBg.deformMatrix
            }
            popouts.focusTransformMatrix: popoutBg.deformMatrix
            popouts.transform: Matrix4x4 {
                matrix: popoutBg.deformMatrix
            }
        }

        BarWrapper {
            id: bar

            anchors.top: parent.top
            anchors.bottom: parent.bottom

            screen: root.screen
            screenState: root.screenState
            popouts: panels.popouts

            fullscreen: root.hasFullscreen
        }
    }

    ShellState.ComponentRef {
        screen: root.screen
        slot: "rootWindow"
        component: root
    }

    ShellState.ComponentRef {
        screen: root.screen
        slot: "interactionWrapper"
        component: interactions
    }

    ShellState.ComponentRef {
        screen: root.screen
        slot: "bar"
        component: bar
    }

    ShellState.ComponentRef {
        screen: root.screen
        slot: "panels"
        component: panels
    }

    component PanelBg: BlobRect {
        required property Item panel
        property real deformAmount: 0.15

        group: blobGroup
        x: panel.x + bar.implicitWidth
        y: panel.y + root.borderThickness
        implicitWidth: panel.width
        implicitHeight: panel.height
        radius: Tokens.rounding.extraLarge
        deformScale: (deformAmount * Config.appearance.deformScale) / 10000
    }
}
