import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Widgets
import Quickshell.Windows as Native
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls as Controls
import qs.services
import qs.utils
import qs.modules.launcher.services
import "../../../windows/services/apps/ElevationLogic.js" as ElevationLogic
import "../../../windows/services/apps/ShellActionSchema.js" as ShellActionSchema

// Windows launcher application row. Upstream keeps its Linux item; this adapter
// adds the native shell verbs that Windows exposes for an installed app.
Item {
    id: root

    required property var modelData
    required property int index
    required property ScreenState screenState
    // The unified search nests this row in its own delegate, where the attached
    // ListView properties are not set, and shows the key hints once below.
    property var view: ListView.view
    property bool current: ListView.isCurrentItem
    property bool showKeyHint: true

    implicitHeight: Tokens.sizes.launcher.itemHeight

    anchors.left: parent?.left
    anchors.right: parent?.right

    // Windows port: the painted name/comment are not exposed to a
    // screen reader, so give every result one named list row.
    Accessible.role: Accessible.ListItem
    Accessible.selectable: true
    Accessible.selected: root.current
    Accessible.name: {
        const name = root.modelData?.name ?? "";
        const detail = root.modelData?.comment || root.modelData?.genericName || "";
        return detail ? name + ", " + detail : name;
    }

    // null until AppActions.info() has been read for this row. The backend
    // answers at once; on a shortcut-cache miss it reports propertiesPending
    // and later emits appInfoUpdated (#79). Older runtimes have neither.
    property var actionInfo: null
    // "", "pending", "cancelled" or "refused": the last elevation outcome
    // for this row, shown in the selected-row hint.
    property string elevationState: ""
    readonly property bool asyncInfo: Native.AppActions !== null && Native.AppActions !== undefined
        && Native.AppActions.catalogGeneration !== undefined
    readonly property var adminState: ElevationLogic.adminAvailability(root.actionInfo, {
        launchEnabled: Apps.launchEnabled === true,
        backendAvailable: typeof Native.AppActions?.runAsAdminDetailed === "function",
        pending: root.elevationState === "pending"
    })
    readonly property var hint: ElevationLogic.selectedHint(root.elevationState, root.adminState.enabled)
    readonly property string identityLabel: ElevationLogic.adminWindowLabel(root.modelData)

    function elevationOwner(): var {
        return root.view ?? root;
    }

    function readActionInfo(): var {
        if (!root.modelData?.id || typeof Native.AppActions?.info !== "function")
            return ({});
        try {
            return Native.AppActions.info(root.modelData.id) ?? ({});
        } catch (error) {
            return ({});
        }
    }

    function refreshActionInfo(): void {
        root.actionInfo = root.readActionInfo();
    }

    // Selecting a row reads capability only from a runtime whose info() never
    // blocks. Older runtimes are read when the menu opens, after it shows.
    function ensureActionInfo(): void {
        if (root.actionInfo === null
            || ElevationLogic.isInfoStale(root.actionInfo, Native.AppActions?.catalogGeneration))
            root.refreshActionInfo();
    }

    // Opens at once with whatever info the row holds; the capability lookup
    // runs after, so the menu never waits on it.
    function openContextMenu(position): void {
        menuLoader.menuX = position?.x ?? 0;
        menuLoader.menuY = position?.y ?? 0;
        menuLoader.active = true;
        Qt.callLater(root.ensureActionInfo);
    }

    // Menu key and Shift+F10 open the menu at the overflow button.
    function openContextMenuFromKeyboard(): void {
        const point = overflow.mapToItem(root, 0, overflow.height);
        root.openContextMenu({ x: point.x, y: point.y });
    }

    function adminReasonText(reason): string {
        switch (reason) {
        case "launching is off":
            return Tr.tr("launching is off");
        case "unavailable here":
            return Tr.tr("unavailable here");
        case "waiting for Windows":
            return Tr.tr("waiting for Windows");
        case "checking":
            return Tr.tr("checking");
        case "this app does not allow it":
            return Tr.tr("this app does not allow it");
        default:
            return Tr.tr("not supported for this app");
        }
    }

    function hintText(): string {
        switch (root.hint.state) {
        case "pending":
            return Tr.tr("Waiting for administrator approval");
        case "cancelled":
            return Tr.tr("Elevation cancelled");
        case "refused":
            return Tr.tr("Elevation refused");
        }
        const parts = [];
        for (const chord of root.hint.chords) {
            if (chord === "open")
                parts.push(Tr.tr("Enter open"));
            else if (chord === "admin")
                parts.push(Tr.tr("Ctrl+Shift+Enter admin"));
        }
        return parts.join("  ·  ");
    }

    function clearElevationState(): void {
        if (root.elevationState !== "pending")
            root.elevationState = "";
    }

    // ShellExecuteExW must receive this item's HWND while the launcher is still
    // open and owns the foreground. Closing is strictly a started-result effect
    // and closes only the launcher session that made the request.
    function launchElevated(): bool {
        const session = ShellActionSchema.captureLauncherSession(root.screenState);
        const outcome = ElevationLogic.elevate(ElevationLogic.sharedGate, {
            appActions: Native.AppActions,
            entryId: root.modelData?.id ?? "",
            owner: root.elevationOwner(),
            launchEnabled: Apps.launchEnabled === true
        }, {
            pending: function() {
                root.elevationState = "pending";
            },
            started: function() {
                root.elevationState = "";
                Toaster.toast(Tr.tr("Started as administrator"),
                    Tr.tr("%1 opened in a separate elevated window.").arg(root.modelData?.name ?? Tr.tr("The application")),
                    "admin_panel_settings", Toast.Info);
                ShellActionSchema.dismissLauncherSession(session);
            },
            cancelled: function() {
                root.elevationState = "cancelled";
                hintReset.restart();
                Toaster.toast(Tr.tr("Elevation cancelled"), Tr.tr("The application was not started as administrator."), "info", Toast.Info);
            },
            refused: function(message) {
                root.elevationState = "refused";
                hintReset.restart();
                Toaster.toast(Tr.tr("Elevation unavailable"), message, "admin_panel_settings", Toast.Warning);
            }
        });
        return outcome.status === "started";
    }

    onCurrentChanged: {
        if (root.current && root.asyncInfo)
            root.ensureActionInfo();
    }
    Component.onCompleted: {
        if (root.current && root.asyncInfo)
            Qt.callLater(root.ensureActionInfo);
    }

    Timer {
        id: hintReset

        interval: 4000
        onTriggered: root.clearElevationState()
    }

    Connections {
        target: Native.AppActions
        ignoreUnknownSignals: true

        function onAppInfoUpdated(entryId, requestId, catalogGeneration, info): void {
            const merged = ElevationLogic.mergeAppInfo(root.actionInfo, root.modelData?.id ?? "",
                entryId, requestId, catalogGeneration, info);
            if (merged)
                root.actionInfo = merged;
        }

        function onCatalogGenerationChanged(): void {
            // Re-read lazily: only rows a user is looking at need it.
            if (root.actionInfo !== null && (root.current || menuLoader.active))
                Qt.callLater(root.ensureActionInfo);
        }
    }

    function launchNormal(): void {
        if (Apps.launchEnabled !== true)
            return;
        if (typeof Apps.launchWithFeedback === "function")
            Apps.launchWithFeedback(root.modelData, root.screenState);
        else {
            Apps.launch(root.modelData);
            root.screenState.launcher = false;
        }
    }

    function openProperties(): void {
        if (!root.modelData?.id || typeof Native.AppActions?.openProperties !== "function")
            return;
        let accepted = false;
        try {
            accepted = Native.AppActions.openProperties(root.modelData.id, root.elevationOwner()) === true;
        } catch (error) {
            accepted = false;
        }
        if (accepted)
            root.screenState.launcher = false;
        else
            Toaster.toast(Tr.tr("App action unavailable"), Tr.tr("Windows could not open the application properties."), "error", Toast.Warning);
    }

    // The Windows catalog stores a non-packaged entry's shortcut path in its
    // comment. Arke can select that exact shortcut; any unavailable or failed
    // Arke request falls back to the same native action as before.
    function openFileLocation(): void {
        const entryId = root.modelData?.id ?? "";
        if (!entryId || root.actionInfo?.canOpenLocation !== true)
            return;
        const fallback = Paths.nativeAppLocationFallback(Native.AppActions, entryId,
            Tr.tr("App action unavailable"), Tr.tr("Windows could not open the application location."));
        const shortcut = typeof root.modelData.comment === "string" ? root.modelData.comment : "";
        if (shortcut ? Paths.revealFileWithFallback(shortcut, fallback) : fallback())
            root.screenState.launcher = false;
    }

    function runSimpleAction(name, failureText): void {
        const action = Native.AppActions ? Native.AppActions[name] : null;
        if (!root.modelData?.id || typeof action !== "function")
            return;
        let accepted = false;
        try {
            accepted = action.call(Native.AppActions, root.modelData.id) === true;
        } catch (error) {
            accepted = false;
        }
        if (accepted)
            root.screenState.launcher = false;
        else
            Toaster.toast(Tr.tr("App action unavailable"), failureText, "error", Toast.Warning);
    }

    StateLayer {
        radius: Tokens.rounding.large
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: event => {
            if (event.button === Qt.RightButton) {
                root.openContextMenu(event);
                return;
            }
            if (event.button !== Qt.LeftButton)
                return;
            // The list launches only a row of the presented generation, so a
            // stale app row cannot launch while the next mode fades in (#198).
            const view = root.view;
            if (typeof view?.activateIndex === "function")
                view.activateIndex(root.index, "normal");
            else
                root.launchNormal();
        }
    }

    Loader {
        id: menuLoader

        active: false
        property real menuX: 0
        property real menuY: 0
        onLoaded: item.popup(root, menuX, menuY)

        sourceComponent: Menu {
            objectName: "appItemContextMenu"
            popupType: Popup.Window
            onClosed: Qt.callLater(() => menuLoader.active = false)

            MenuItem {
                objectName: "appItemRun"
                text: Tr.tr("Run")
                visible: Apps.launchEnabled === true
                enabled: visible
                onTriggered: root.launchNormal()
            }
            // Always listed; disabled with a short reason instead of hidden.
            // A terminal or shell names the program its elevated window runs.
            MenuItem {
                objectName: "appItemRunAsAdmin"
                text: {
                    const base = root.identityLabel
                        ? Tr.tr("Run as administrator (new %1 window)").arg(root.identityLabel)
                        : Tr.tr("Run as administrator");
                    return root.adminState.enabled ? base : base + " · " + root.adminReasonText(root.adminState.reason);
                }
                enabled: root.adminState.enabled
                onTriggered: root.launchElevated()
            }
            MenuItem {
                objectName: "appItemOpenFileLocation"
                text: Tr.tr("Open file location")
                visible: root.actionInfo?.canOpenLocation === true
                enabled: visible
                onTriggered: root.openFileLocation()
            }
            MenuItem {
                objectName: "appItemOpenProperties"
                text: root.actionInfo?.propertiesPending === true
                    ? Tr.tr("Properties") + " · " + Tr.tr("checking")
                    : Tr.tr("Properties")
                visible: (Boolean(root.actionInfo?.canOpenProperties) || root.actionInfo?.propertiesPending === true)
                    && typeof Native.AppActions.openProperties === "function"
                enabled: Boolean(root.actionInfo?.canOpenProperties)
                onTriggered: root.openProperties()
            }
            MenuItem {
                objectName: "appItemOpenSettings"
                text: Tr.tr("App settings")
                visible: root.actionInfo?.packaged === true
                enabled: visible
                onTriggered: root.runSimpleAction("openAppSettings", Tr.tr("Windows could not open the application settings."))
            }
            MenuSeparator {}
            MenuItem {
                objectName: "appItemUninstall"
                text: Tr.tr("Uninstall")
                visible: root.actionInfo?.canUninstall === true
                enabled: visible
                onTriggered: root.runSimpleAction("uninstall", Tr.tr("Windows could not open uninstall for the application."))
            }
        }
    }

    Item {
        anchors.fill: parent
        anchors.leftMargin: Tokens.padding.medium
        anchors.rightMargin: Tokens.padding.medium
        anchors.margins: Tokens.padding.small

        IconImage {
            id: icon

            asynchronous: true
            source: Quickshell.iconPath(root.modelData?.icon, "image-missing")
            implicitSize: parent.height * 0.8

            anchors.verticalCenter: parent.verticalCenter
        }

        Item {
            anchors.left: icon.right
            anchors.leftMargin: Tokens.spacing.medium
            anchors.verticalCenter: icon.verticalCenter

            implicitWidth: parent.width - icon.width - trailing.width
            implicitHeight: name.implicitHeight + comment.implicitHeight

            StyledText {
                id: name

                text: root.modelData?.name ?? ""
                font: Tokens.font.body.medium
                elide: Text.ElideRight
                width: comment.width
            }

            StyledText {
                id: comment

                text: (root.modelData?.comment || root.modelData?.genericName || root.modelData?.name) ?? ""
                font: Tokens.font.body.small
                color: Colours.paletteFor(Config.screen).m3outline

                elide: Text.ElideRight
                width: root.width - icon.width - trailing.width - Tokens.rounding.extraLargeIncreased

                anchors.top: name.bottom
            }
        }

        Row {
            id: trailing

            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            spacing: Tokens.spacing.small

            // Selected-row keyboard hint: the chords that work on this row,
            // or the state of its last elevation request.
            StyledText {
                id: keyHint

                objectName: "appItemKeyHint"
                anchors.verticalCenter: parent.verticalCenter
                visible: (root.current && root.showKeyHint) || root.hint.state !== ""
                text: root.hintText()
                font: Tokens.font.body.small
                color: root.hint.state === "refused" ? Colours.paletteFor(Config.screen).m3error : Colours.paletteFor(Config.screen).m3outline
            }

            Loader {
                id: favouriteIcon

                asynchronous: true
                anchors.verticalCenter: parent.verticalCenter
                active: root.modelData && Strings.testRegexList(GlobalConfig.launcher.favouriteApps, root.modelData.id)
                visible: active

                sourceComponent: MaterialIcon {
                    text: "favorite"
                    fill: 1
                    color: Colours.paletteFor(Config.screen).m3primary
                }
            }

            // Overflow affordance for the row menu; Menu and Shift+F10 open
            // the same menu from the keyboard.
            Controls.IconButton {
                id: overflow

                objectName: "appItemMenuButton"
                anchors.verticalCenter: parent.verticalCenter
                type: Controls.IconButton.Text
                icon: "more_vert"
                isRound: true
                opacity: root.current || hovered ? 1 : 0.45
                Accessible.name: Tr.tr("More actions for %1").arg(root.modelData?.name ?? "")
                onClicked: {
                    const point = overflow.mapToItem(root, 0, overflow.height);
                    root.openContextMenu({ x: point.x, y: point.y });
                }
            }
        }
    }
}
