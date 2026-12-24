import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.services
import qs.modules.nexus.common
import "AdminHelperLogic.js" as AdminHelperLogic

PageBase {
    id: root

    title: Tr.tr("Admin helper")
    isSubPage: true

    readonly property string payloadRoot: Quickshell.env("CAELESTIA_PAYLOAD_ROOT") ?? ""
    readonly property string profileRoot: Quickshell.env("CAELESTIA_PROFILE_ROOT") ?? ""
    readonly property string taskPowerShell: Quickshell.env("CAELESTIA_ELEVATED_HELPER_POWERSHELL")
        || Quickshell.env("CAELESTIA_POWERSHELL") || ""
    readonly property bool helperAvailable: Quickshell.env("CAELESTIA_SHELL_SMOKE") !== "1"
        && payloadRoot !== "" && taskPowerShell !== ""
    readonly property string cliPath: payloadRoot !== "" ? `${payloadRoot}\\caelestia-admin.exe` : ""
    readonly property string programDataRoot: Quickshell.env("ProgramData") || "C:\\ProgramData"
    readonly property string auditLogPath: `${programDataRoot}\\Caelestia\\admin-helper\\logs\\admin-helper.jsonl`.replace(/\\/g, "/")

    property var taskStatus: null
    property var pipeStatus: ({ running: false, pid: 0, grants: [] })
    property var auditEntries: []
    property string taskOperation: ""
    property string errorText: ""

    readonly property var view: AdminHelperLogic.viewState(helperAvailable, taskProcess.running, taskStatus, pipeStatus)

    Component.onCompleted: {
        refreshTaskStatus();
        refreshPipeStatus();
    }

    function refreshTaskStatus(): void {
        if (!helperAvailable || taskProcess.running)
            return;
        taskOperation = "Status";
        taskProcess.command = [taskPowerShell, "-NoLogo", "-NoProfile", "-NonInteractive",
            "-WindowStyle", "Hidden", "-File", `${payloadRoot}\\Caelestia-AdminHelper.ps1`, "-Action", "Status"];
        taskProcess.running = true;
    }

    function setHelperEnabled(enabled: bool): void {
        if (!helperAvailable || taskProcess.running || !view.canToggle)
            return;
        errorText = "";
        taskOperation = enabled ? "Enable" : "Disable";
        taskProcess.command = [taskPowerShell, "-NoLogo", "-NoProfile", "-NonInteractive",
            "-WindowStyle", "Hidden", "-File", `${payloadRoot}\\Caelestia-AdminHelper.ps1`, "-Action", taskOperation];
        taskProcess.running = true;
    }

    function refreshPipeStatus(): void {
        if (!helperAvailable || cliPath === "" || pipeProcess.running)
            return;
        pipeProcess.command = [cliPath, "--status", "--json"];
        pipeProcess.running = true;
    }

    function revokeGrant(requesterKey: string): void {
        if (!helperAvailable || cliPath === "" || revokeProcess.running)
            return;
        revokeProcess.command = [cliPath, "--revoke", requesterKey];
        revokeProcess.running = true;
    }

    property Process taskProcess: Process {
        id: taskProcess
        stdout: StdioCollector { id: taskOut }
        stderr: StdioCollector { id: taskErr }
        onExited: code => {
            if (root.taskOperation === "Status") {
                root.taskStatus = AdminHelperLogic.parseTaskStatus(code, taskOut.text);
                if (!root.taskStatus && !root.errorText)
                    root.errorText = Tr.tr("Could not read admin helper task status.");
            } else {
                if (code !== 0)
                    root.errorText = taskErr.text.trim() || Tr.tr("Windows did not complete the task change.");
                Qt.callLater(() => {
                    root.refreshTaskStatus();
                    root.refreshPipeStatus();
                });
            }
        }
    }

    property Process pipeProcess: Process {
        id: pipeProcess
        stdout: StdioCollector { id: pipeOut }
        onExited: code => {
            root.pipeStatus = AdminHelperLogic.parsePipeStatus(code, pipeOut.text);
        }
    }

    property Process revokeProcess: Process {
        id: revokeProcess
        onExited: () => {
            root.refreshPipeStatus();
        }
    }

    property FileView auditFile: FileView {
        id: auditFile
        path: root.auditLogPath
        watchChanges: true
        printErrors: false
        onLoaded: root.auditEntries = AdminHelperLogic.parseAuditLog(text(), 20)
        onFileChanged: reload()
    }

    property Timer pollTimer: Timer {
        id: pollTimer
        interval: 2000
        repeat: true
        running: root.visible && root.helperAvailable
        onTriggered: {
            root.refreshPipeStatus();
            if (root.auditLogPath !== "")
                auditFile.reload();
        }
    }

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.extraSmall / 2

        SectionHeader {
            first: true
            text: Tr.tr("Admin helper")
        }

        ToggleRow {
            objectName: "adminHelperToggle"
            first: true
            text: Tr.tr("Enable admin helper")
            subtext: Tr.tr("Registers a per-user logon task for scoped 15-minute approvals (one UAC prompt)")
            checked: root.view.enrolled
            disabled: !root.view.canToggle
            onToggled: root.setHelperEnabled(checked)
        }

        InfoRow {
            objectName: "adminHelperStatus"
            icon: "shield"
            label: Tr.tr("Status")
            subtext: root.taskStatus?.message || Tr.tr("Shell and supervisor never depend on this helper")
            value: root.view.running && root.pipeStatus.pid > 0
                ? `${root.view.label} (PID ${root.pipeStatus.pid})`
                : root.view.label
        }

        InfoRow {
            last: root.errorText === ""
            icon: "terminal"
            label: Tr.tr("CLI executable")
            subtext: Tr.tr("Runs approved commands under PowerShell 7")
            value: root.cliPath || Tr.tr("Unavailable")
        }

        StyledText {
            objectName: "adminHelperError"
            visible: root.errorText !== ""
            text: root.errorText
            color: Colours.paletteFor(Config.screen).m3error
            font: Tokens.font.label.small
            wrapMode: Text.Wrap
            Layout.fillWidth: true
        }

        SectionHeader {
            text: Tr.tr("Active grants")
        }

        ConnectedRect {
            visible: root.pipeStatus.grants.length === 0
            first: true
            last: true
            Layout.fillWidth: true
            implicitHeight: noGrantsText.implicitHeight + Tokens.padding.large * 2

            StyledText {
                id: noGrantsText
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Tokens.padding.large
                text: Tr.tr("No active 15-minute grants.")
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.body.small
            }
        }

        Repeater {
            model: root.pipeStatus.grants

            ConnectedRect {
                required property var modelData
                required property int index

                first: index === 0
                last: index === root.pipeStatus.grants.length - 1
                Layout.fillWidth: true
                implicitHeight: grantRow.implicitHeight + Tokens.padding.medium * 2

                RowLayout {
                    id: grantRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Tokens.padding.large
                    spacing: Tokens.spacing.normal

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        StyledText {
                            text: `${modelData.name} (PID ${modelData.pid})`
                            font: Tokens.font.body.medium
                            color: Colours.paletteFor(Config.screen).m3onSurface
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        StyledText {
                            text: `${AdminHelperLogic.formatCountdown(modelData.remainingSeconds)} remaining · ${modelData.path}`
                            font: Tokens.font.label.small
                            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                            elide: Text.ElideMiddle
                            Layout.fillWidth: true
                        }
                    }

                    TextButton {
                        text: Tr.tr("Revoke")
                        onClicked: root.revokeGrant(modelData.key)
                    }
                }
            }
        }

        SectionHeader {
            text: Tr.tr("Recent audit log")
        }

        ConnectedRect {
            visible: root.auditEntries.length === 0
            first: true
            last: true
            Layout.fillWidth: true
            implicitHeight: noAuditText.implicitHeight + Tokens.padding.large * 2

            StyledText {
                id: noAuditText
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Tokens.padding.large
                text: Tr.tr("No admin helper requests recorded yet.")
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font: Tokens.font.body.small
            }
        }

        Repeater {
            model: root.auditEntries

            ConnectedRect {
                required property var modelData
                required property int index

                first: index === 0
                last: index === root.auditEntries.length - 1
                Layout.fillWidth: true
                implicitHeight: auditCol.implicitHeight + Tokens.padding.medium * 2

                ColumnLayout {
                    id: auditCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Tokens.padding.large
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spacing.small

                        StyledText {
                            text: `${modelData.requesterName} (${modelData.requesterPid})`
                            font: Tokens.font.body.small
                            color: Colours.paletteFor(Config.screen).m3onSurface
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }

                        StyledText {
                            text: modelData.exitCode !== null
                                ? `${modelData.decision} · exit ${modelData.exitCode}`
                                : modelData.decision
                            font: Tokens.font.label.small
                            color: modelData.decision === "once" || modelData.decision === "grant"
                                ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3error
                        }
                    }

                    StyledText {
                        text: modelData.command
                        font: Tokens.font.label.small
                        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }

                    StyledText {
                        text: modelData.time
                        font: Tokens.font.label.small
                        color: Colours.paletteFor(Config.screen).m3outline
                        Layout.fillWidth: true
                    }
                }
            }
        }
    }
}
