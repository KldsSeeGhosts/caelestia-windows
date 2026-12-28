pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.services
import qs.modules.launcher.services
import "../../windows/services/apps/ElevationLogic.js" as ElevationLogic

Item {
    id: root

    required property ScreenState screenState
    required property var panels
    required property real maxHeight

    readonly property int padding: Tokens.padding.large
    readonly property int rounding: Tokens.rounding.extraLarge

    // Ctrl+Shift+Enter is elevation-only for an application row. The row itself
    // passes a live QQuickItem to the backend before it closes the launcher.
    // The list decides from its presented model whether the row is an app.
    function launchCurrentAppElevated(): bool {
        if (Apps.launchEnabled !== true)
            return false;
        return list.activateCurrent("elevated");
    }

    function isElevationKeyEvent(event): bool {
        return ElevationLogic.isCtrlShiftEnter(event.key, event.modifiers, {
            returnKey: Qt.Key_Return,
            enterKey: Qt.Key_Enter,
            controlModifier: Qt.ControlModifier,
            shiftModifier: Qt.ShiftModifier,
            keypadModifier: Qt.KeypadModifier
        });
    }

    function isMenuKeyEvent(event): bool {
        return ElevationLogic.isMenuKey(event.key, event.modifiers, {
            menuKey: Qt.Key_Menu,
            f10Key: Qt.Key_F10,
            shiftModifier: Qt.ShiftModifier,
            keypadModifier: Qt.KeypadModifier
        });
    }

    implicitWidth: listWrapper.width + padding * 2
    implicitHeight: search.height + listWrapper.height + padding + search.anchors.bottomMargin

    Item {
        id: listWrapper

        implicitWidth: list.width
        implicitHeight: list.height + root.padding

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: search.top
        anchors.bottomMargin: root.padding

        ContentList {
            id: list

            objectName: "launcherContentList"
            content: root
            screenState: root.screenState
            panels: root.panels
            maxHeight: root.maxHeight - search.implicitHeight - root.padding * 3
            search: search
            padding: root.padding
            rounding: root.rounding
        }
    }

    SearchBar {
        id: search

        objectName: "launcherSearch"

        // Windows port: the field has no visible label, so screen
        // readers otherwise announce an unnamed edit field.
        Accessible.role: Accessible.EditableText
        Accessible.name: "Search apps, files and commands"

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: root.padding
        anchors.bottomMargin: CUtils.clamp(root.padding - Config.border.thickness, 0, root.padding)

        topPadding: Math.round((Tokens.padding.medium + Tokens.padding.large) / 2)
        bottomPadding: Math.round((Tokens.padding.medium + Tokens.padding.large) / 2)

        placeholderText: LauncherSearch.unified ? Tr.tr("Search, or type \"%1\" for commands").arg(GlobalConfig.launcher.actionPrefix)
            : Tr.tr("Type \"%1\" for commands").arg(GlobalConfig.launcher.actionPrefix)

        // Return and keypad Enter. The presented list owns the handler.
        onAccepted: list.activateCurrent("normal")

        Keys.onUpPressed: list.currentList?.decrementCurrentIndex()
        Keys.onDownPressed: list.currentList?.incrementCurrentIndex()
        Keys.onLeftPressed: event => {
            event.accepted = list.showWallpapers && text.trim() === `${GlobalConfig.launcher.actionPrefix}wallpaper`
                && event.modifiers === Qt.NoModifier;
            if (event.accepted)
                list.currentList?.decrementCurrentIndex();
        }
        Keys.onRightPressed: event => {
            event.accepted = list.showWallpapers && text.trim() === `${GlobalConfig.launcher.actionPrefix}wallpaper`
                && event.modifiers === Qt.NoModifier;
            if (event.accepted)
                list.currentList?.incrementCurrentIndex();
        }

        Keys.onEscapePressed: {
            if (!list.handleEscape())
                root.screenState.launcher = false;
        }

        Keys.onPressed: event => {
            if (root.isElevationKeyEvent(event)) {
                event.accepted = true;
                if (!event.isAutoRepeat)
                    root.launchCurrentAppElevated();
                return;
            }
            if (root.isMenuKeyEvent(event)) {
                event.accepted = true;
                if (!event.isAutoRepeat)
                    list.openCurrentMenu();
                return;
            }
            if (list.handleKey(event)) {
                event.accepted = true;
                return;
            }
            if (!GlobalConfig.launcher.vimKeybinds)
                return;

            if (event.modifiers & Qt.ControlModifier) {
                if (event.key === Qt.Key_J || event.key === Qt.Key_N) {
                    list.currentList?.incrementCurrentIndex();
                    event.accepted = true;
                } else if (event.key === Qt.Key_K || event.key === Qt.Key_P) {
                    list.currentList?.decrementCurrentIndex();
                    event.accepted = true;
                }
            } else if (event.key === Qt.Key_Tab) {
                list.currentList?.incrementCurrentIndex();
                event.accepted = true;
            } else if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
                list.currentList?.decrementCurrentIndex();
                event.accepted = true;
            }
        }

        Component.onCompleted: forceActiveFocus()

        Connections {
            // The wrapper destroys this content after its close animation.
            // Retain the search until then so closing the wallpaper picker
            // cannot start an app-list incubation in the dying context.
            function onSessionChanged(): void {
                if (!root.screenState.session)
                    search.forceActiveFocus();
            }
            target: root.screenState
        }
    }
}
