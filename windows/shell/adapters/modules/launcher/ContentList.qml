pragma ComponentBehavior: Bound

import QtQuick
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.components.wallpaper
import qs.services
import qs.modules.launcher.services
import "LauncherActivation.js" as LauncherActivation
import "SearchLogic.js" as SearchLogic

Item {
    id: root

    required property var content
    required property ScreenState screenState
    required property var panels
    required property real maxHeight
    required property SearchBar search
    required property int padding
    required property int rounding

    readonly property bool showWallpapers: search.text.startsWith(`${GlobalConfig.launcher.actionPrefix}wallpaper `)
    // "search" is the unified view, "apps" the original list with its command
    // modes and field filters.
    readonly property string requestedMode: {
        if (showWallpapers)
            return "wallpapers";
        return LauncherSearch.unified ? SearchLogic.modeForText(search.text, GlobalConfig.launcher.actionPrefix,
            GlobalConfig.launcher.specialPrefix) : "apps";
    }
    // Can be a ListView, a PathView or the unified view, so can't type properly
    readonly property var currentList: requestedMode === "wallpapers" ? wallpaperList.item
        : requestedMode === "search" ? unifiedSearch.item : appList.item
    property string animState: requestedMode

    // Activation contract (#198). The search requests a query generation at
    // once; the visible view catches up only after its fade. Keyboard
    // activation during that gap waits as one pending request for the
    // requested generation and is dropped if the query changes or the
    // launcher closes. Activation never infers a handler from the text.
    property int queryGeneration: 0
    property var pendingActivation: null
    readonly property bool presentationCurrent: {
        if (animState !== requestedMode)
            return false;
        if (requestedMode === "wallpapers")
            return wallpaperList.status === Loader.Ready && wallpaperList.visible;
        if (requestedMode === "search")
            return unifiedSearch.item?.presentationCurrent === true;
        return appList.item?.presentationCurrent === true;
    }

    function dispatchActivation(kind: string): bool {
        if (requestedMode === "wallpapers") {
            if (kind !== "normal" || !wallpaperList.item)
                return false;
            wallpaperList.item.applyCurrent();
            return true;
        }
        return currentList?.activateCurrent(kind) === true;
    }

    // Keys the unified view handles before the search field. Returns true when
    // the key was used.
    function handleKey(event: var): bool {
        return screenState.launcher && requestedMode === "search" && unifiedSearch.item?.handleKey(event) === true;
    }

    function handleEscape(): bool {
        return requestedMode === "search" && unifiedSearch.item?.handleEscape() === true;
    }

    // kind is "normal" or "elevated". Returns true when a handler ran now.
    function activateCurrent(kind: string): bool {
        pendingActivation = null;
        if (!screenState.launcher)
            return false;
        if (presentationCurrent)
            return dispatchActivation(kind);
        pendingActivation = LauncherActivation.makePending(queryGeneration, kind);
        return false;
    }

    function flushPendingActivation(): void {
        const action = LauncherActivation.pendingAction(pendingActivation, queryGeneration,
            screenState.launcher, presentationCurrent);
        if (action === "cancel") {
            pendingActivation = null;
        } else if (action === "run") {
            const kind = pendingActivation.kind;
            pendingActivation = null;
            dispatchActivation(kind);
        }
    }

    // Menu key / Shift+F10. Opens the selected app row's menu only when the
    // presented rows are current; it is never held for a later generation.
    function openCurrentMenu(): bool {
        if (requestedMode === "search")
            return unifiedSearch.item?.toggleMenu() === true;
        if (!screenState.launcher || requestedMode !== "apps" || !presentationCurrent)
            return false;
        const view = appList.item;
        const index = view?.currentIndex ?? -1;
        const plan = LauncherActivation.resolveMenu(view?.state ?? "", view?.model?.values ?? [], index,
            index >= 0 ? view.itemAtIndex(index) : null);
        if (plan.handler !== "appMenu")
            return false;
        plan.item.openContextMenuFromKeyboard();
        return true;
    }

    function requestQuery(): void {
        queryGeneration++;
        pendingActivation = null;
    }

    onPresentationCurrentChanged: {
        if (presentationCurrent && pendingActivation)
            Qt.callLater(root.flushPendingActivation);
    }

    Connections {
        function onTextChanged(): void {
            root.requestQuery();
        }

        target: root.search
    }

    Connections {
        function onLauncherChanged(): void {
            root.requestQuery();
        }

        target: root.screenState
    }

    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom

    clip: true
    state: animState

    states: [
        State {
            name: "apps"

            PropertyChanges {
                root.implicitWidth: root.Tokens.sizes.launcher.itemWidth
                root.implicitHeight: Math.min(root.maxHeight, appList.implicitHeight > 0 ? appList.implicitHeight : empty.implicitHeight)
            }

            AnchorChanges {
                anchors.left: root.parent.left
                anchors.right: root.parent.right
            }
        },
        State {
            name: "search"

            PropertyChanges {
                root.implicitWidth: unifiedSearch.item?.implicitWidth ?? root.Tokens.sizes.launcher.itemWidth
                root.implicitHeight: unifiedSearch.item?.implicitHeight ?? 0
            }
        },
        State {
            name: "wallpapers"

            PropertyChanges {
                root.implicitWidth: Math.max(root.Tokens.sizes.launcher.itemWidth * 1.2, wallpaperList.implicitWidth)
                // The Windows picker puts the folder path and its two actions
                // above the carousel, so keep the carousel's own height and add
                // the header instead of squeezing the tiles.
                root.implicitHeight: root.Tokens.sizes.launcher.wallpaperHeight + (wallpaperList.item?.headerHeight ?? 0)
            }
        }
    ]

    Behavior on animState {
        SequentialAnimation {
            Anim {
                target: root
                property: "opacity"
                from: 1
                to: 0
                type: Anim.DefaultEffects
            }
            PropertyAction {}
            Anim {
                target: root
                property: "opacity"
                from: 0
                to: 1
                type: Anim.DefaultEffects
            }
        }
    }

    Loader {
        id: appList

        // Bind lifetime directly instead of State PropertyChanges. Restoring
        // a state's active value during parent destruction can otherwise
        // incubate app delegates in an already-destroyed launcher context.
        active: root.animState === "apps"

        anchors.fill: parent

        sourceComponent: AppList {
            objectName: "combinedLauncherAppList"

            search: root.search
            screenState: root.screenState
            // Freeze the app delegate state while the wallpaper view takes
            // over. Otherwise "> wallpaper" starts the actions transition
            // just as its Loader destroys that transition's QML context.
            state: root.screenState.launcher && root.requestedMode === "apps" ? requestedState : displayState
        }
    }

    Loader {
        id: unifiedSearch

        active: root.animState === "search"
        anchors.fill: parent

        sourceComponent: UnifiedSearch {
            objectName: "launcherUnifiedSearch"

            search: root.search
            screenState: root.screenState
            maxHeight: root.maxHeight
        }
    }

    Loader {
        id: wallpaperList

        asynchronous: true
        // Incubate while the previous view fades out, but don't preview
        // until the picker is the visible launcher view.
        active: root.showWallpapers || root.animState === "wallpapers"
        visible: root.animState === "wallpapers"
        enabled: root.showWallpapers && visible

        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter

        sourceComponent: WallpaperList {
            objectName: "launcherWallpaperList"

            search: root.search
            screenState: root.screenState
            panels: root.panels
            content: root.content
        }
    }

    Row {
        id: empty

        // The unified view explains its own empty results.
        readonly property bool shown: root.state !== "search" && root.currentList?.count === 0

        opacity: shown ? 1 : 0
        scale: shown ? 1 : 0.5

        spacing: Tokens.spacing.medium
        padding: Tokens.padding.large

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter

        MaterialIcon {
            text: root.state === "wallpapers" ? "wallpaper_slideshow" : "manage_search"
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            fontStyle: Tokens.font.icon.extraLarge

            anchors.verticalCenter: parent.verticalCenter
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter

            StyledText {
                visible: root.state !== "wallpapers" || !emptyState.folderEmpty
                text: root.state === "wallpapers" ? Tr.tr("No wallpapers match") : Tr.tr("No results")
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.body.builders.large.weight(Font.Medium).build()
            }

            // Windows port: the wallpaper picker names the scanned folder and
            // explains the Add wallpaper… action it now offers above the
            // carousel. The app state keeps upstream's generic search hint.
            WallpaperEmptyState {
                id: emptyState

                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.state === "wallpapers" && emptyState.folderEmpty
            }

            StyledText {
                visible: root.state !== "wallpapers" || !emptyState.folderEmpty
                text: Tr.tr("Try searching for something else")
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.body.medium
            }
        }

        Behavior on opacity {
            Anim {
                type: Anim.DefaultEffects
            }
        }

        Behavior on scale {
            Anim {}
        }
    }

    Behavior on implicitWidth {
        enabled: root.screenState.launcher

        Anim {}
    }

    Behavior on implicitHeight {
        enabled: root.screenState.launcher

        Anim {}
    }
}
