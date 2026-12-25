pragma Singleton

import ".."
import QtQuick
import Quickshell
import Quickshell.Windows as Native
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Services
import qs.services
import qs.utils
import qs.modules.nexus
import "../../../windows/services/apps/ShellActionSchema.js" as ShellActionSchema
import "LauncherActionMigration.js" as Migration

Searcher {
    id: root

    function transformSearch(search: string): string {
        return search.slice(GlobalConfig.launcher.actionPrefix.length);
    }

    list: variants.instances
    useFuzzy: GlobalConfig.launcher.useFuzzy.actions

    property var pendingShellActions: new Map()

    Connections {
        target: root.pendingShellActions.size > 0 ? Native.AppActions : null
        ignoreUnknownSignals: true
        function onShellActionFinished(requestId, status, error): void {
            root.finishShellAction(requestId, status, error);
        }
    }

    function finishShellAction(requestId, status, error): void {
        const pending = new Map(root.pendingShellActions);
        const key = String(requestId);
        const session = pending.get(key);
        if (!pending.delete(key))
            return;
        root.pendingShellActions = pending;
        root.reportShellAction(session, String(status).toLowerCase(), error);
    }

    function reportShellAction(session, status, error): void {
        if (status === "started") {
            ShellActionSchema.dismissLauncherSession(session);
        } else if (status === "cancelled") {
            Toaster.toast(Tr.tr("Launcher action cancelled"), Tr.tr("Windows did not start the action."), "info", Toast.Info);
        } else {
            root.refuseShellAction(error || Tr.tr("Windows refused the configured launcher action."));
        }
    }

    function refuseShellAction(message: string): void {
        Toaster.toast(Tr.tr("Launcher action unavailable"), message, "help_outline", Toast.Warning);
    }

    function isDangerous(action): bool {
        return action.dangerous || ShellActionSchema.isDangerousShellAction(action)
            || ["shutdown", "reboot", "hibernate", "firmware", "logout"].includes(SessionManager.resolveCommand(action.command));
    }

    Variants {
        id: variants

        model: {
            const enableDangerous = GlobalConfig.launcher.enableDangerousActions;
            return Migration.migrateActions(GlobalConfig.launcher.actions.values).filter(action => action.enabled
                && action.decodeValid !== false
                && (enableDangerous || !root.isDangerous(action)));
        }

        Action {}
    }

    component Action: QtObject {
        required property var modelData
        readonly property string name: modelData.name ? Tr.trMarked(modelData.name) : Tr.trCtx("Unnamed", "launcher action with no name")
        readonly property string desc: modelData.description ? Tr.trMarked(modelData.description) : Tr.trCtx("No description", "launcher action with no description")
        readonly property string icon: modelData.icon ?? "help_outline"
        readonly property list<string> command: modelData.command ?? []
        readonly property bool enabled: modelData.enabled ?? true
        readonly property bool dangerous: modelData.dangerous ?? false
        readonly property bool hasShellAction: ShellActionSchema.hasShellAction(modelData)

        function refuseShellAction(message: string): void {
            root.refuseShellAction(message);
        }

        function runShellAction(list: AppList): void {
            const validated = ShellActionSchema.validateShellAction(modelData);
            if (!validated.ok) {
                refuseShellAction(validated.error);
                return;
            }
            if (typeof Native.AppActions.launchShellAction !== "function") {
                refuseShellAction(Tr.tr("This Windows shell backend cannot run configured launcher actions yet."));
                return;
            }
            let result;
            const session = ShellActionSchema.captureLauncherSession(list?.screenState);
            try {
                result = ShellActionSchema.dispatchLauncherAction(Native.AppActions, validated.action, list);
            } catch (error) {
                refuseShellAction(Tr.tr("Windows refused the configured launcher action."));
                return;
            }
            const status = ShellActionSchema.launchStatus(result);
            const requestId = ShellActionSchema.launchRequestId(result);
            if (status === "queued" && requestId && Native.AppActions.shellActionFinished) {
                root.pendingShellActions = new Map([...root.pendingShellActions, [requestId, session]]);
                return;
            }
            root.reportShellAction(session, status, result?.error);
        }

        function onClicked(list: AppList): void {
            if (!enabled || modelData.decodeValid === false
                || (!GlobalConfig.launcher.enableDangerousActions && root.isDangerous(modelData)))
                return;
            if (hasShellAction) {
                runShellAction(list);
                return;
            }
            if (command.length === 0)
                return;

            if (command[0] === "autocomplete" && command[1] === "wallpaper") {
                // Windows: the Wallpaper action opens the full picker (all
                // wallpapers in a grid, per display) instead of the one-row
                // strip. Typing the prefix still shows the strip.
                const screen = list.QsWindow.window?.screen;
                const screenState = list.screenState;
                Wallpapers.openPicker(screen, "", () => {
                    if (screenState)
                        screenState.launcher = false;
                });
            } else if (command[0] === "autocomplete" && command.length > 1) {
                list.search.text = `${GlobalConfig.launcher.actionPrefix}${command[1]} `;
            } else if (command[0] === "settings" && command.length === 1) {
                WindowFactory.create();
                // Transfer foreground before closing the launcher can return
                // it to the previously focused application.
                list.screenState.launcher = false;
            } else if (command[0] === "chooseWallpaper") {
                Wallpapers.choose(Wallpapers.defaultPickerTarget(list.QsWindow.window?.screen));
            } else if (command[0] === "screenshot") {
                CaptureUi.screenshot("open", true);
            } else if (command[0] === "screenshotHistory") {
                list.screenState.launcher = false;
                CaptureUi.showHistory();
            } else if (command[0] === "record") {
                CaptureUi.record();
            } else if ((command[0] === "setMode" || command[0] === "generateMode") && command.length > 1) {
                list.screenState.launcher = false;
                Colours.setMode(command[1]);
            } else {
                if (!SessionManager.resolveCommand(command)) {
                    refuseShellAction(Tr.tr("This launcher command is not supported by the Windows shell."));
                    return;
                }
                const result = SessionManager.request(command);
                if (result.dispatched)
                    list.screenState.launcher = false;
                else
                    refuseShellAction(result.reason);
            }
        }
    }
}
