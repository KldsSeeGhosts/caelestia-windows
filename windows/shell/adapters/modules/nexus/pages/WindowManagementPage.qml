pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Windows
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.services
import qs.modules.nexus.common
import "ElevatedHelperLogic.js" as ElevatedHelperLogic

// Windows-only page; no upstream counterpart.
PageBase {
    id: root

    readonly property list<MenuItem> modeItems: [
        MenuItem {
            text: Tr.tr("Observe")
        },
        MenuItem {
            text: Tr.tr("Interactive")
        }
    ]

    readonly property bool tilingEnabled: GlobalConfig.windows?.tiling?.enabled ?? false
    readonly property bool tilingInteractive: (GlobalConfig.windows?.tiling?.mode ?? "observe") === "interactive"
    readonly property bool borderColours: GlobalConfig.windows?.tiling?.borderColours ?? true
    readonly property bool focusEnabled: GlobalConfig.windows?.focusFollowsMouse?.enabled ?? false
    readonly property int focusDelay: GlobalConfig.windows?.focusFollowsMouse?.delay ?? 100
    readonly property bool helperSupported: Hotkeys["elevatedHelperSupported"] === true
    readonly property bool helperConnected: Hotkeys["elevatedHelperConnected"] === true
    readonly property string payloadRoot: Quickshell.env("CAELESTIA_PAYLOAD_ROOT") ?? ""
    readonly property string taskPowerShell: Quickshell.env("CAELESTIA_ELEVATED_HELPER_POWERSHELL") ?? ""
    readonly property bool helperAvailable: Quickshell.env("CAELESTIA_PROTECTED_DEPLOYMENT") === "1"
        && Quickshell.env("CAELESTIA_SHELL_SMOKE") !== "1" && payloadRoot !== "" && taskPowerShell !== ""
    readonly property var helperState: ElevatedHelperLogic.view(helperSupported, helperConnected, helperAvailable,
        helperProcess.running, helperStatus)
    property var helperStatus: null
    property string helperOperation: ""
    property string helperError: ""

    title: Tr.tr("Window management")
    Component.onCompleted: runHelper("Status")

    function runHelper(action: string): void {
        if (!helperSupported || !helperAvailable || helperProcess.running
                || (action !== "Status" && action !== helperState.action))
            return;
        helperOperation = action;
        if (action !== "Status")
            helperError = "";
        helperProcess.command = [taskPowerShell, "-NoLogo", "-NoProfile", "-NonInteractive",
            "-WindowStyle", "Hidden", "-File", `${payloadRoot}\\Caelestia-ElevatedHelper.ps1`, "-Action", action];
        helperProcess.running = true;
    }

    function helperLabel(state: string): string {
        switch (state) {
        case "unsupported": return Tr.tr("Unsupported by this backend");
        case "connected": return Tr.tr("Connected");
        case "disconnected": return Tr.tr("Enrolled, not connected");
        case "ineligible": return Tr.tr("Unavailable");
        case "checking": return Tr.tr("Checking");
        case "off": return Tr.tr("Off");
        default: return Tr.tr("Status unavailable");
        }
    }

    property Process helperProcess: Process {
        id: helperProcess
        stdout: StdioCollector { id: helperOutput }
        stderr: StdioCollector { id: helperErrors }
        onExited: code => {
            if (root.helperOperation === "Status") {
                root.helperStatus = ElevatedHelperLogic.parseStatus(code, helperOutput.text);
                if (!root.helperStatus && !root.helperError)
                    root.helperError = Tr.tr("Could not read the elevated helper status.");
            } else {
                if (code !== 0)
                    root.helperError = helperErrors.text.trim() || Tr.tr("Windows did not complete the task change.");
                Qt.callLater(() => root.runHelper("Status"));
            }
        }
    }

    // GlobalConfig.windows is one QVariantMap, not a sub-object: assigning a
    // nested member does not persist, so copy the map and write it back whole.
    function setWindowsOption(group: string, key: string, value: var): void {
        const windows = JSON.parse(JSON.stringify(GlobalConfig.windows ?? {}));
        windows[group] = Object.assign(windows[group] ?? {}, { [key]: value });
        GlobalConfig.windows = windows;
    }

    function surfaceModeLabel(mode: string): string {
        if (mode === "caelestia")
            return Tr.tr("Caelestia");
        if (mode === "off")
            return Tr.tr("Off");
        return Tr.tr("Windows");
    }

    // Collisions with explicit user keybinds, and why a Caelestia surface is
    // still on Windows (not ready, unsupported backend). Empty when the
    // configured mode is in effect without conflicts.
    function surfaceNote(state: var): string {
        if (!state)
            return "";
        const lines = (state.collisions ?? []).filter(item => item.kind === "user").map(item => item.message);
        if (state.mode !== "windows" && state.effectiveMode !== state.mode && lines.length === 0 && state.reason)
            lines.push(state.reason);
        return lines.join("\n");
    }

    readonly property string surfacesBanner: {
        if (!WindowsSurfaces.supported)
            return Tr.tr("This Caelestia backend cannot route surface shortcuts, so Windows handles all of them.");
        if (WindowsSurfaces.status === "refused")
            return Tr.tr("The backend refused the surface shortcuts, so Windows handles all of them.");
        return "";
    }

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.extraSmall / 2

        // Tiling
        SectionHeader {
            first: true
            text: Tr.tr("Tiling")
        }

        ToggleRow {
            first: true
            text: Tr.tr("Tiling")
            subtext: Tr.tr("Turn the window tiler on")
            checked: root.tilingEnabled
            onToggled: root.setWindowsOption("tiling", "enabled", checked)
        }

        SelectRow {
            enabled: root.tilingEnabled
            opacity: enabled ? 1 : 0.38
            label: Tr.tr("Mode")
            subtext: Tr.tr("Interactive tiles only apps in the tiling list")
            menuItems: root.modeItems
            active: root.tilingInteractive ? root.modeItems[1] : root.modeItems[0]
            onSelected: item => root.setWindowsOption("tiling", "mode", item === root.modeItems[1] ? "interactive" : "observe")
        }

        InfoRow {
            label: Tr.tr("Tiling list")
            subtext: Tr.tr("Apps matched by include rules. Edit in shell.json")
            value: {
                const include = GlobalConfig.windows?.tiling?.include;
                // A QVariantList from GlobalConfig fails Array.isArray, so copy it first.
                return typeof include === "string" ? include.split(";").filter(s => s.trim()).length : Array.from(include ?? []).length;
            }
        }

        ToggleRow {
            last: true
            disabled: !root.tilingEnabled
            text: Tr.tr("Border colours")
            subtext: Tr.tr("Colour window borders by focus")
            checked: root.borderColours
            onToggled: root.setWindowsOption("tiling", "borderColours", checked)
        }

        // Gaps
        SectionHeader {
            text: Tr.tr("Gaps")
        }

        StepperRow {
            first: true
            enabled: root.tilingEnabled
            label: Tr.tr("Inner gap")
            subtext: Tr.tr("Space around each window; two windows get double (px)")
            value: GlobalConfig.windows?.tiling?.gapsIn ?? 5
            from: 0
            to: 100
            stepSize: 1
            onMoved: v => root.setWindowsOption("tiling", "gapsIn", v)
        }

        StepperRow {
            enabled: root.tilingEnabled
            label: Tr.tr("Outer gap")
            subtext: Tr.tr("Space between windows and the screen edge (px)")
            value: GlobalConfig.windows?.tiling?.gapsOut ?? 10
            from: 0
            to: 100
            stepSize: 1
            onMoved: v => root.setWindowsOption("tiling", "gapsOut", v)
        }

        StepperRow {
            last: true
            enabled: root.tilingEnabled
            label: Tr.tr("Single window gap")
            subtext: Tr.tr("Edge space when only one window is tiled (px)")
            value: GlobalConfig.windows?.tiling?.singleWindowGapsOut ?? 20
            from: 0
            to: 100
            stepSize: 1
            onMoved: v => root.setWindowsOption("tiling", "singleWindowGapsOut", v)
        }

        // Focus
        SectionHeader {
            text: Tr.tr("Focus")
        }

        ToggleRow {
            first: true
            text: Tr.tr("Focus follows mouse")
            subtext: Tr.tr("Focus the window under the pointer")
            checked: root.focusEnabled
            onToggled: root.setWindowsOption("focusFollowsMouse", "enabled", checked)
        }

        StepperRow {
            enabled: root.focusEnabled
            label: Tr.tr("Focus delay")
            subtext: Tr.tr("Wait before focus changes (ms)")
            value: root.focusDelay
            from: 0
            to: 1000
            stepSize: 50
            onMoved: v => root.setWindowsOption("focusFollowsMouse", "delay", v)
        }

        ToggleRow {
            last: true
            disabled: !root.focusEnabled
            text: Tr.tr("Raise on focus")
            subtext: Tr.tr("Bring the focused window to the front")
            checked: GlobalConfig.windows?.focusFollowsMouse?.raise ?? false
            onToggled: root.setWindowsOption("focusFollowsMouse", "raise", checked)
        }

        SectionHeader {
            text: Tr.tr("Elevated window support")
        }

        InfoRow {
            first: true
            label: Tr.tr("Elevated helper")
            value: root.helperLabel(root.helperState.state)
        }

        ConnectedRect {
            Layout.fillWidth: true
            implicitHeight: helperExplanation.implicitHeight + Tokens.padding.large * 2

            StyledText {
                id: helperExplanation

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Tokens.padding.large
                text: [
                    Tr.tr("Lets configured hotkeys and tiling work over administrator windows while Caelestia stays at normal privileges. Enabling it asks for UAC consent once to enroll a Scheduled Task."),
                    !root.helperAvailable && root.helperSupported
                        ? Tr.tr("Requires an administrator-provisioned install. Developer builds and per-user installs cannot enroll.") : "",
                    root.helperStatus?.message ?? "",
                    root.helperError,
                    Tr.tr("When off, Focus follows mouse still skips elevated windows. Use Super+Shift+Space to open the launcher, or click a normal window to restore focus.")
                ].filter(line => line !== "").join("\n\n")
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.body.small
                wrapMode: Text.WordWrap
            }
        }

        RowButton {
            last: true
            text: root.helperStatus?.enrolled ? Tr.tr("Disable elevated window support") : Tr.tr("Enable elevated window support")
            disabled: root.helperState.action === ""
            onClicked: root.runHelper(root.helperState.action)
        }

        // Windows surfaces (#199). Choices apply at once through an in-memory
        // shortcut overlay; Windows gets every native shortcut back when
        // Caelestia stops.
        SectionHeader {
            text: Tr.tr("Windows surfaces")
        }

        ConnectedRect {
            readonly property bool shown: root.surfacesBanner !== ""

            Layout.topMargin: shown ? 0 : -parent.spacing
            Layout.fillWidth: true
            visible: shown
            implicitHeight: shown ? bannerText.implicitHeight + Tokens.padding.large * 2 : 0
            first: true

            StyledText {
                id: bannerText

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Tokens.padding.large
                text: root.surfacesBanner
                color: Colours.paletteFor(Config.screen).m3error
                font: Tokens.font.body.small
                wrapMode: Text.WordWrap
            }
        }

        Repeater {
            model: WindowsSurfaces.surfaceDefinitions

            ColumnLayout {
                id: surfaceRow

                required property var modelData
                required property int index
                readonly property var surfaceState: WindowsSurfaces.surface(modelData.id)
                readonly property string mode: surfaceState?.mode ?? modelData.defaultMode
                readonly property string note: root.surfaceNote(surfaceState)
                readonly property list<MenuItem> modeItems: [
                    MenuItem {
                        text: root.surfaceModeLabel(surfaceRow.modelData.modes[0])
                    },
                    MenuItem {
                        text: root.surfaceModeLabel(surfaceRow.modelData.modes[1])
                    }
                ]

                Layout.fillWidth: true
                spacing: Tokens.spacing.extraSmall / 2

                SelectRow {
                    first: surfaceRow.index === 0 && root.surfacesBanner === ""
                    label: surfaceRow.modelData.label
                    subtext: surfaceRow.modelData.description
                    menuItems: surfaceRow.modeItems
                    active: surfaceRow.mode === surfaceRow.modelData.modes[1] ? surfaceRow.modeItems[1] : surfaceRow.modeItems[0]
                    onSelected: item => WindowsSurfaces.setMode(surfaceRow.modelData.id,
                        surfaceRow.modelData.modes[item === surfaceRow.modeItems[1] ? 1 : 0])
                }

                // Live collision and readiness explanation for this surface.
                ConnectedRect {
                    readonly property bool shown: surfaceRow.note !== ""

                    Layout.fillWidth: true
                    visible: shown
                    implicitHeight: shown ? noteText.implicitHeight + Tokens.padding.medium * 2 : 0

                    StyledText {
                        id: noteText

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.margins: Tokens.padding.medium
                        anchors.leftMargin: Tokens.padding.largeIncreased
                        anchors.rightMargin: Tokens.padding.largeIncreased
                        text: surfaceRow.note
                        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                        font: Tokens.font.label.small
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }

        // Keep the registered fallback visible while the helper is disconnected.
        ConnectedRect {
            Layout.fillWidth: true
            visible: !root.helperConnected
            implicitHeight: elevatedText.implicitHeight + Tokens.padding.large * 2
            last: true

            StyledText {
                id: elevatedText

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Tokens.padding.large
                text: WindowsSurfaces.elevatedNote
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.body.small
                wrapMode: Text.WordWrap
            }
        }
    }
}
