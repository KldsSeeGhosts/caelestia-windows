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

    component OptionRow: SelectRow {
        property var optionValues: []
        property string currentValue: ""
        signal optionSelected(value: string)

        active: menuItems[Math.max(0, optionValues.indexOf(currentValue))] ?? null
        onSelected: item => {
            const index = menuItems.indexOf(item);
            if (index >= 0 && index < optionValues.length)
                optionSelected(optionValues[index]);
        }
    }

    readonly property list<MenuItem> modeItems: [
        MenuItem {
            text: Tr.tr("Observe")
        },
        MenuItem {
            text: Tr.tr("Interactive")
        }
    ]
    readonly property var modeValues: ["observe", "interactive"]

    readonly property list<MenuItem> layoutItems: [
        MenuItem {
            text: Tr.tr("Dwindle")
        },
        MenuItem {
            text: Tr.tr("Master")
        },
        MenuItem {
            text: Tr.tr("Scrolling")
        }
    ]
    readonly property var layoutValues: ["dwindle", "master", "scrolling"]

    readonly property list<MenuItem> masterOrientationItems: [
        MenuItem {
            text: Tr.tr("Left")
        },
        MenuItem {
            text: Tr.tr("Right")
        },
        MenuItem {
            text: Tr.tr("Top")
        },
        MenuItem {
            text: Tr.tr("Bottom")
        },
        MenuItem {
            text: Tr.tr("Center")
        }
    ]
    readonly property var masterOrientationValues: ["left", "right", "top", "bottom", "center"]

    readonly property list<MenuItem> scrollingCenterItems: [
        MenuItem {
            text: Tr.tr("On overflow")
        },
        MenuItem {
            text: Tr.tr("Always")
        },
        MenuItem {
            text: Tr.tr("Never")
        }
    ]
    readonly property var scrollingCenterValues: ["overflow", "always", "never"]

    function normalizedLayout(value: var): string {
        if (typeof value === "string") {
            const normalized = value.trim().toLowerCase();
            if (normalized === "dwindle" || normalized === "master" || normalized === "scrolling")
                return normalized;
        }
        return "dwindle";
    }

    function normalizedMasterOrientation(value: var): string {
        if (typeof value === "string") {
            const normalized = value.trim().toLowerCase();
            if (normalized === "left" || normalized === "right" || normalized === "top"
                    || normalized === "bottom" || normalized === "center")
                return normalized;
        }
        return "left";
    }

    function normalizedMasterFactor(value: var): real {
        return typeof value === "number" && Number.isFinite(value)
            ? Math.max(0.05, Math.min(0.95, value)) : 0.55;
    }

    function normalizedScrollingColumnWidth(value: var): real {
        return typeof value === "number" && Number.isFinite(value)
            ? Math.max(0.1, Math.min(1.0, value)) : 0.5;
    }

    function normalizedScrollingCenter(value: var): string {
        if (typeof value === "string") {
            const normalized = value.trim().toLowerCase();
            if (normalized === "overflow" || normalized === "on-overflow")
                return "overflow";
            if (normalized === "always" || normalized === "never")
                return normalized;
        }
        return "overflow";
    }

    function layoutSubtext(layout: string): string {
        if (layout === "master")
            return Tr.tr("Main window beside a stack");
        if (layout === "scrolling")
            return Tr.tr("Horizontal strip of columns");
        return Tr.tr("Split windows horizontally and vertically");
    }

    readonly property var tilingConfig: GlobalConfig.windows?.tiling
    readonly property bool tilingEnabled: tilingConfig?.enabled ?? false
    readonly property string tilingMode: (tilingConfig?.mode ?? "observe") === "interactive" ? "interactive" : "observe"
    readonly property bool tilingInteractive: tilingMode === "interactive"
    readonly property string tilingLayout: tilingConfig?.layout !== undefined
        ? normalizedLayout(tilingConfig.layout) : Tiling.layout
    readonly property string masterOrientation: tilingConfig?.masterOrientation !== undefined
        ? normalizedMasterOrientation(tilingConfig.masterOrientation) : Tiling.masterOrientation
    readonly property real masterFactor: tilingConfig?.masterFactor !== undefined
        ? normalizedMasterFactor(tilingConfig.masterFactor) : Tiling.masterFactor
    readonly property real scrollingColumnWidth: tilingConfig?.scrollingColumnWidth !== undefined
        ? normalizedScrollingColumnWidth(tilingConfig.scrollingColumnWidth) : Tiling.scrollingColumnWidth
    readonly property string scrollingCenter: tilingConfig?.scrollingCenter !== undefined
        ? normalizedScrollingCenter(tilingConfig.scrollingCenter) : Tiling.scrollingCenter
    readonly property bool borderColours: tilingConfig?.borderColours ?? true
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
        const current = windows[group] && typeof windows[group] === "object" && !Array.isArray(windows[group])
            ? windows[group] : {};
        windows[group] = Object.assign({}, current, { [key]: value });
        GlobalConfig.windows = windows;
    }

    function fileManagerPreference(): string {
        const value = GlobalConfig.windows?.fileManager?.preferred;
        return typeof value === "string" && value.toLowerCase() === "arke" ? "arke" : "windows";
    }

    function fileManagerStatusText(): string {
        const texts = ({
            "invalid-configured": Tr.tr("The configured Arke executable is not a valid local path"),
            "missing-configured": Tr.tr("The configured Arke executable was not found"),
            "not-found": Tr.tr("Arke was not found in its standard per-user, Scoop or system locations")
        });
        if (FileManager.detectionState !== "ready")
            return texts[FileManager.detectionState] || Tr.tr("Checking for Arke");
        if (!FileManager.permitted)
            return Tr.tr("Arke was found; process integration is available in the installed shell");
        return FileManager.detectionSource === "configured" ? Tr.tr("Ready using the configured executable") : Tr.tr("Ready using the detected executable");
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

    // Ownership of one tiling preset chord, from WindowsTilingShortcuts.
    function presetStatusLabel(status: string): string {
        switch (status) {
        case "preset": return Tr.tr("In keybinds.json");
        case "yours": return Tr.tr("Your bind wins");
        case "shipped": return Tr.tr("Shipped default");
        case "reserved": return Tr.tr("Reserved by Windows");
        case "unknown": return Tr.tr("Not checked");
        case "active": return Tr.tr("Active");
        case "withheld": return Tr.tr("Not applied");
        default: return Tr.tr("Not bound in Caelestia");
        }
    }

    readonly property string surfacesBanner: {
        if (!WindowsSurfaces.supported)
            return Tr.tr("This Caelestia backend cannot route surface shortcuts, so Windows handles all of them.");
        if (WindowsSurfaces.status === "refused")
            return Tr.tr("The backend refused the surface shortcuts, so Windows handles all of them.");
        if (WindowsSurfaces.status === "unavailable")
            return Tr.tr("Caelestia could not read the active keybinds, so Windows handles all surface shortcuts.");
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
            objectName: "tilingEnabledToggle"
            first: true
            text: Tr.tr("Enable tiling")
            searchKeywords: Tr.tr("Tile windows, snap, window layout")
            subtext: !root.tilingEnabled ? Tr.tr("Layout changes are saved while off") : ""
            checked: root.tilingEnabled
            onToggled: root.setWindowsOption("tiling", "enabled", checked)
        }

        OptionRow {
            objectName: "tilingModeSelect"
            enabled: root.tilingEnabled
            label: Tr.tr("Mode")
            subtext: root.tilingInteractive ? Tr.tr("Tiles only listed apps") : Tr.tr("Observe does not move windows")
            menuItems: root.modeItems
            optionValues: root.modeValues
            currentValue: root.tilingMode
            onOptionSelected: value => root.setWindowsOption("tiling", "mode", value)
        }

        OptionRow {
            objectName: "tilingLayoutSelect"
            label: Tr.tr("Layout")
            searchKeywords: Tr.tr("Dwindle, master, scrolling, columns")
            subtext: root.layoutSubtext(root.tilingLayout)
            menuItems: root.layoutItems
            optionValues: root.layoutValues
            currentValue: root.tilingLayout
            onOptionSelected: value => root.setWindowsOption("tiling", "layout", value)
        }

        OptionRow {
            objectName: "tilingMasterOrientationSelect"
            visible: root.tilingLayout === "master"
            label: Tr.tr("Master side")
            menuItems: root.masterOrientationItems
            optionValues: root.masterOrientationValues
            currentValue: root.masterOrientation
            onOptionSelected: value => root.setWindowsOption("tiling", "masterOrientation", value)
        }

        StepperRow {
            objectName: "tilingMasterFactorStepper"
            visible: root.tilingLayout === "master"
            label: Tr.tr("Master size")
            subtext: Tr.tr("Share of screen for the main window (%)")
            value: Math.round(root.masterFactor * 100)
            from: 5
            to: 95
            stepSize: 5
            onMoved: v => root.setWindowsOption("tiling", "masterFactor", Math.round(v) / 100)
        }

        StepperRow {
            objectName: "tilingScrollingColumnWidthStepper"
            visible: root.tilingLayout === "scrolling"
            label: Tr.tr("Column width")
            subtext: Tr.tr("Default width for new columns (%)")
            value: Math.round(root.scrollingColumnWidth * 100)
            from: 10
            to: 100
            stepSize: 5
            onMoved: v => root.setWindowsOption("tiling", "scrollingColumnWidth", Math.round(v) / 100)
        }

        OptionRow {
            objectName: "tilingScrollingCenterSelect"
            visible: root.tilingLayout === "scrolling"
            label: Tr.tr("Column centering")
            subtext: Tr.tr("When the strip centers the focused column")
            menuItems: root.scrollingCenterItems
            optionValues: root.scrollingCenterValues
            currentValue: root.scrollingCenter
            onOptionSelected: value => root.setWindowsOption("tiling", "scrollingCenter", value)
        }

        ToggleRow {
            last: true
            text: Tr.tr("Colour borders by focus")
            checked: root.borderColours
            onToggled: root.setWindowsOption("tiling", "borderColours", checked)
        }

        SectionHeader {
            text: Tr.tr("Application rules")
        }

        TilingRuleEditor {
            first: true
            ruleKey: "include"
            settings: root.tilingConfig
            onSaved: value => root.setWindowsOption("tiling", ruleKey, value)
        }

        TilingRuleEditor {
            last: true
            ruleKey: "exclude"
            settings: root.tilingConfig
            onSaved: value => root.setWindowsOption("tiling", ruleKey, value)
        }

        // Tiling shortcut preset. The toggle saves the activation choice in
        // shell.json; WindowsSurfaces applies the free chords through the
        // in-memory policy overlay while interactive Scrolling tiling is
        // active. Nexus never edits keybinds.json. Rows below preview chord
        // ownership before opt-in and read Active only once the backend
        // reports the overlay bind.
        SectionHeader {
            text: Tr.tr("Tiling shortcuts")
        }

        ToggleRow {
            objectName: "tilingShortcutPresetToggle"
            first: true
            text: Tr.tr("Tiling shortcut preset")
            subtext: Tr.tr("Use free shortcuts in interactive Scrolling mode")
            checked: WindowsSurfaces.tilingActivation
            onToggled: WindowsSurfaces.setTilingActivate(checked)
        }

        ConnectedRect {
            readonly property bool shown: WindowsTilingShortcuts.summaryText !== ""

            Layout.fillWidth: true
            visible: shown
            implicitHeight: shown ? presetSummaryText.implicitHeight + Tokens.padding.medium * 2 : 0

            StyledText {
                id: presetSummaryText

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Tokens.padding.medium
                anchors.leftMargin: Tokens.padding.largeIncreased
                anchors.rightMargin: Tokens.padding.largeIncreased
                text: WindowsTilingShortcuts.summaryText
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.label.small
                wrapMode: Text.WordWrap
            }
        }

        RowButton {
            id: shortcutDetails
            property bool expanded: false
            visible: WindowsTilingShortcuts.entries.length > 0
            last: !expanded
            text: expanded ? Tr.tr("Hide shortcuts") : Tr.tr("Show shortcuts")
            onClicked: expanded = !expanded
        }

        Repeater {
            model: shortcutDetails.expanded ? WindowsTilingShortcuts.entries : []

            InfoRow {
                required property var modelData
                required property int index

                first: index === 0
                last: index === WindowsTilingShortcuts.entries.length - 1
                label: modelData.keys
                subtext: modelData.description
                value: root.presetStatusLabel(modelData.status)
            }
        }

        // Gaps
        SectionHeader {
            text: Tr.tr("Gaps")
        }

        StepperRow {
            first: true
            label: Tr.tr("Inner gap")
            subtext: Tr.tr("Per window, doubled between tiles (px)")
            value: GlobalConfig.windows?.tiling?.gapsIn ?? 5
            from: 0
            to: 100
            stepSize: 1
            onMoved: v => root.setWindowsOption("tiling", "gapsIn", v)
        }

        StepperRow {
            label: Tr.tr("Outer gap")
            subtext: Tr.tr("Screen edge (px)")
            value: GlobalConfig.windows?.tiling?.gapsOut ?? 10
            from: 0
            to: 100
            stepSize: 1
            onMoved: v => root.setWindowsOption("tiling", "gapsOut", v)
        }

        StepperRow {
            last: true
            label: Tr.tr("Single window gap")
            subtext: Tr.tr("Screen edge for one tile (px)")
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
            searchKeywords: Tr.tr("Hover to focus, pointer focus")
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
            checked: GlobalConfig.windows?.focusFollowsMouse?.raise ?? false
            onToggled: root.setWindowsOption("focusFollowsMouse", "raise", checked)
        }

        SectionHeader {
            text: Tr.tr("Elevated window support")
        }

        InfoRow {
            first: true
            label: Tr.tr("Elevated helper")
            searchKeywords: Tr.tr("Administrator windows, UAC")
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
                    searchKeywords: Tr.tr("Taskbar, Start, Windows key, shortcut, replace Windows")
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

        SectionHeader {
            text: Tr.tr("File manager")
        }

        SelectRow {
            first: true
            label: Tr.tr("Preferred file manager")
            searchKeywords: Tr.tr("File Explorer, Arke, folders")
            subtext: Tr.tr("Folder and reveal actions; opening files still uses their applications")
            menuItems: [MenuItem { text: Tr.tr("Windows Explorer") }, MenuItem { text: "Arke" }]
            active: root.fileManagerPreference() === "arke" ? menuItems[1] : menuItems[0]
            onSelected: item => root.setWindowsOption("fileManager", "preferred", item === menuItems[1] ? "arke" : "windows")
        }

        TextFieldRow {
            id: arkePathRow

            objectName: "arkeExecutableRow"
            label: Tr.tr("Arke executable")
            searchKeywords: Tr.tr("File manager path, portable")
            subtext: Tr.tr("Optional local absolute path for a portable install")
            errorText: Tr.tr("Use a local absolute path, for example C:\\Tools\\Arke\\arke.exe")
            value: GlobalConfig.windows?.fileManager?.arkePath ?? ""
            placeholderText: "C:\\Tools\\Arke\\arke.exe"
            validate: value => FileManager.validExecutableInput(value)
            onEditingFinished: value => {
                if (!arkePathRow.field.valid)
                    return;
                root.setWindowsOption("fileManager", "arkePath", value.trim());
            }
        }

        InfoRow {
            label: Tr.tr("Arke status")
            subtext: Tr.tr("Detection checks fixed install locations only; PATH is never searched")
            value: root.fileManagerStatusText()
        }

        RowButton {
            last: true
            icon: "settings"
            text: Tr.tr("Open Arke settings")
            subtext: Tr.tr("Choose folder and browser integration in Arke. Caelestia does not change Windows associations.")
            disabled: !FileManager.arkeExecutableReady
            onClicked: FileManager.openArkeSettings()
        }
    }
}
