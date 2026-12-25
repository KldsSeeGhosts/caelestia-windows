pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.filedialog
import qs.services
import qs.utils

Item {
    id: root

    required property ScreenState screenState
    // Windows has no supported way to change the account picture, so the picked
    // image is copied into the shell's own state folder and shown in the
    // dashboard only. The copy happens here, not in dash/User.qml: the native
    // dialog takes focus and the dashboard can close (destroying User) before
    // the dialog is accepted, as upstream's own handler also lives here.
    readonly property FileDialog facePicker: FileDialog {
        title: Tr.tr("Select a profile picture")
        nameFilters: ["Images (*.png *.jpg *.jpeg *.bmp *.webp)"]
        onAccepted: {
            const target = Paths.absolutePath(Paths.joinPath(Quickshell.stateDir, "profile-picture"));
            if (CUtils.copyFile(selectedFile, Qt.resolvedUrl(target))) {
                selected(String(selectedFile));
                // The other monitors keep their dashboards loaded and share the picture.
                for (const screen of Quickshell.screens) {
                    const picker = ShellState.componentsFor(screen)?.panels?.dashboard.facePicker;
                    if (picker && picker !== root.facePicker)
                        picker.selected(String(selectedFile));
                }
                Toaster.toast("Profile image", "Profile image changed. This does not change your Windows account picture.", "person");
            } else {
                Toaster.toast("Profile image", "Could not use that image as the profile image.", "person");
            }
        }
    }

    readonly property real contentScale: Math.min(1, Math.max(1, parent.width - Tokens.padding.large * 2) / Math.max(1, content.implicitWidth))
    readonly property real nonAnimHeight: ((content.item as Content)?.nonAnimHeight ?? 0) * contentScale
    readonly property bool dashboardEnabled: Config.dashboard.enabled
    readonly property bool shouldBeActive: screenState.dashboard && dashboardEnabled
    readonly property bool shown: shouldBeActive || visible
    property real offsetScale: shouldBeActive && content.status === Loader.Ready ? 0 : 1

    // The content loads quietly a few seconds after the shell starts (just after
    // the quota drawer) and then stays, so a hover slides the dashboard out at
    // once. Everything inside that ticks, samples or animates stops while it is
    // hidden. A new day rebuilds it, because the calendar and weather dates are
    // read when they are created.
    property bool warm: false
    readonly property int today: Time.date.getDate()
    onTodayChanged: warm = false
    onVisibleChanged: {
        if (visible)
            warm = true;
        else
            releaseFocus();
    }

    // A hidden item keeps its focus, so the next open would restore it.
    function releaseFocus(): void {
        const focused = content.Window.activeFocusItem;
        for (let item = focused; item; item = item.parent) {
            if (item === content.item) {
                focused.focus = false;
                return;
            }
        }
    }

    Timer {
        interval: 4000
        running: root.dashboardEnabled && !root.warm && !root.shown
        onTriggered: root.warm = true
    }

    visible: offsetScale < 1
    anchors.topMargin: (-implicitHeight - 5) * offsetScale
    // Closed, it keeps the same empty size and hover width whether or not the
    // content is loaded.
    implicitHeight: shown ? content.implicitHeight * contentScale : 0
    implicitWidth: shown && content.implicitWidth > 0 ? content.implicitWidth * contentScale : 854 // Hard coded fallback while closed
    opacity: 1 - offsetScale

    Behavior on offsetScale {
        Anim {}
    }

    Loader {
        id: content
        scale: root.contentScale
        transformOrigin: Item.Bottom

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom

        active: root.shown || (root.warm && root.dashboardEnabled)
        // Also when opened before the warm-up is done: the slide waits for a
        // complete item.
        asynchronous: true
        onLoaded: (item as Content).built = true

        sourceComponent: Content {
            objectName: "combinedDashboardContent"
            screenState: root.screenState
            facePicker: root.facePicker
        }
    }
}
