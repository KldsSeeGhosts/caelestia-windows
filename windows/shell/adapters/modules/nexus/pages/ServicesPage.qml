import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Services
import qs.components
import qs.components.controls
import qs.services
import qs.modules.nexus.common

// Windows adaptation of modules/nexus/pages/ServicesPage.qml.
//
// Polling, unit and scheme controls that the installed shell reads are kept.
// Three controls are removed because the staged Windows graph has no consumer
// for the behavior they configure (the native services behind them are excluded
// from the portable build): the system-stats refresh, the Wi-Fi rescan interval
// and the GPU selection. Media support differs too:
//   * `Lyrics.preferredBackend` comes from the upstream Caelestia.Services
//     module, which the portable Windows build excludes (windows/README.md), so
//     omit the lyrics backend;
//   * the page keeps the default-player select, because the staged Players
//     facade is backed by GSMTC and reports real identities.
PageBase {
    id: root

    // Removed from this Windows page, because the staged graph has no consumer
    // for the behavior they configure:
    //   * dashboard.resourceUpdateInterval (system-stats refresh). The portable
    //     build excludes Caelestia.Services/TickingService; its only staged
    //     use is a NetworkCard sparkline animation, not the CPU/memory/GPU
    //     sampling this row promised;
    //   * nexus.networkRescanInterval (Wi-Fi rescan). The Windows network page
    //     uses the native backend's own 8-second scan timer;
    //   * services.gpuType (GPU selection). The Windows Gpu facade reports the
    //     native SystemMonitor GPU and never selects a vendor type.
    title: Tr.tr("Services")

    readonly property bool agentUsageOn: GlobalConfig.windows?.quota?.enabled ?? true
    readonly property bool cpaHubOn: GlobalConfig.windows?.quota?.cpaHub ?? false

    // Same allowlisted command and autostart choice as the session drawer.
    // The action is shown while unavailable so its reason is visible.
    readonly property var switchBackAction: SessionManager.sessionActionGating === true
        && SessionManager.sessionAction ? SessionManager.sessionAction(["switch-back"]) : null
    readonly property bool switchBackAvailable: switchBackAction !== null
        && switchBackAction.dispatchable === true
    readonly property string switchBackReason: switchBackAction !== null
        ? String(switchBackAction.reason ?? "") : ""
    readonly property bool switchBackPending: SessionManager.switchBackPending === true
    readonly property string switchBackError: String(SessionManager.switchBackError ?? "")

    function switchBack(): void {
        if (!root.switchBackAvailable)
            return;
        SessionManager.exec(["switch-back"]);
    }

    // GlobalConfig.windows is one QVariantMap, not a sub-object: copy it and
    // write it back whole, as the window management page does.
    function setQuota(key: string, on: bool): void {
        const windows = JSON.parse(JSON.stringify(GlobalConfig.windows ?? {}));
        const quota = Object.assign({}, windows.quota ?? {});
        quota[key] = on;
        windows.quota = quota;
        GlobalConfig.windows = windows;
    }

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.extraSmall / 2

        // Detected running players, used as default-player options
        Variants {
            id: playerVariants

            model: [...new Set(Players.list.map(p => Players.getIdentity(p)).filter(id => id))]

            MenuItem {
                required property string modelData

                text: modelData
                icon: modelData === GlobalConfig.services.defaultPlayer ? "check" : ""
                activeIcon: "music_note"
            }
        }

        NavRow {
            first: true
            icon: "notifications"
            text: Tr.tr("Notifications")
            searchKeywords: Tr.tr("Alerts, toasts, banners")
            subtext: Tr.tr("Banners, toasts and timeouts")
            onClicked: root.nState.openSubPage(1)
        }

        NavRow {
            objectName: "adminHelperNavRow"
            last: true
            icon: "admin_panel_settings"
            text: Tr.tr("Admin helper")
            searchKeywords: Tr.tr("Administrator, UAC, sudo, elevation")
            subtext: Tr.tr("Scoped elevated approvals, active grants and audit log")
            onClicked: root.nState.openSubPage(2)
        }

        // Windows session
        SectionHeader {
            text: Tr.tr("Windows session")
        }

        RowButton {
            objectName: "switchBackButton"
            first: true
            icon: "desktop_windows"
            text: Tr.tr("Switch back to Windows")
            subtext: !root.switchBackAvailable
                ? root.switchBackReason
                : root.switchBackPending
                    ? Tr.tr("Waiting for Caelestia to quit")
                    : Tr.tr("Quit Caelestia and restore the Windows taskbar and desktop")
            disabled: !root.switchBackAvailable
            onClicked: root.switchBack()
        }

        ToggleRow {
            objectName: "switchBackAutostartToggle"
            last: root.switchBackError === ""
            text: Tr.tr("Turn off autostart when switching back")
            subtext: Tr.tr("Removes Caelestia's Windows sign-in entry")
            checked: SessionManager.switchBackDisableAutostart
            onToggled: SessionManager.switchBackDisableAutostart = checked
            disabled: !root.switchBackAvailable
        }

        StyledText {
            objectName: "switchBackError"

            visible: root.switchBackError !== ""
            text: root.switchBackError
            color: Colours.paletteFor(Config.screen).m3error
            font: Tokens.font.label.small
            wrapMode: Text.Wrap
            Layout.fillWidth: true
        }

        // Glazier ships with the shell. These rows state the chords the shell
        // owns; there is no separate-install setting.
        SectionHeader {
            text: Tr.tr("Glazier")
        }

        InfoRow {
            first: true
            icon: "screenshot_region"
            label: Tr.tr("Screenshot")
            subtext: Tr.tr("PrintScreen or Win+Shift+S")
            value: Glazier.available ? Tr.trCtx("Available", "Glazier state") : Tr.trCtx("Unavailable", "Glazier state")
        }

        InfoRow {
            last: true
            icon: "screen_record"
            label: Tr.tr("Recording")
            subtext: Tr.tr("Win+Shift+R")
            value: Recorder.available ? Tr.trCtx("Available", "Glazier state") : Tr.trCtx("Unavailable", "Glazier state")
        }

        // The agent usage drawer. Off removes the drawer and its hover strip and
        // stops every CPA request, live. The key is windows.quota.enabled.
        SectionHeader {
            text: Tr.tr("Agent usage")
        }

        ToggleRow {
            objectName: "agentUsageToggle"
            first: true
            text: Tr.tr("Agent usage panel")
            subtext: Tr.tr("Top-right drawer with AI quota. Also needs a CPA config")
            checked: root.agentUsageOn
            onToggled: root.setQuota("enabled", checked)
        }

        // windows.quota.cpaHub: read each CLIProxyAPI login through the hub for
        // token history, Top Models and Limit Resets. Stock CLIProxyAPI, which
        // has no quota summary, always uses this path.
        ToggleRow {
            objectName: "cpaHubToggle"
            last: true
            enabled: root.agentUsageOn
            text: Tr.tr("Detailed usage via CLIProxyAPI")
            subtext: Tr.tr("Adds token history, top models and limit resets. Needs Python")
            checked: root.cpaHubOn
            onToggled: root.setQuota("cpaHub", checked)
        }

        // Polling
        SectionHeader {
            text: Tr.tr("Media")
        }

        StepperRow {
            first: true
            label: Tr.tr("Media refresh")
            // TRANSLATORS: ms is the millisecond unit, leave it untranslated
            subtext: Tr.tr("Position update interval (ms)")
            value: GlobalConfig.dashboard.mediaUpdateInterval
            from: 100
            to: 2000
            stepSize: 50
            onMoved: v => GlobalConfig.dashboard.mediaUpdateInterval = v
        }

        SelectRow {
            objectName: "defaultPlayerSelect"
            MenuItem {
                id: autoPlayer
                text: Tr.trCtx("Auto", "default media player")
                activeIcon: "music_note"
            }
            last: true
            label: Tr.tr("Default player")
            searchKeywords: Tr.tr("Music, media player")
            subtext: Tr.tr("Open a media app to list it here")
            menuItems: [autoPlayer, ...playerVariants.instances]
            active: GlobalConfig.services.defaultPlayer
                ? playerVariants.instances.find(i => i.text === GlobalConfig.services.defaultPlayer) ?? null : autoPlayer
            fallbackIcon: "music_note"
            fallbackText: GlobalConfig.services.defaultPlayer || Tr.trCtx("Auto", "default media player")
            onSelected: item => GlobalConfig.services.defaultPlayer = item === autoPlayer ? "" : item.text
        }

        // Input increments
        SectionHeader {
            text: Tr.tr("Input increments")
        }

        StepperRow {
            first: true
            label: Tr.tr("Volume step")
            searchKeywords: Tr.tr("Sound, audio")
            subtext: Tr.tr("Per scroll step (%)")
            value: Math.round(GlobalConfig.services.audioIncrement * 100)
            from: 1
            to: 50
            stepSize: 1
            onMoved: v => GlobalConfig.services.audioIncrement = v / 100
        }

        StepperRow {
            label: Tr.tr("Brightness step")
            subtext: Tr.tr("Per scroll step (%)")
            value: Math.round(GlobalConfig.services.brightnessIncrement * 100)
            from: 1
            to: 50
            stepSize: 1
            onMoved: v => GlobalConfig.services.brightnessIncrement = v / 100
        }

        StepperRow {
            last: true
            label: Tr.tr("Max volume")
            searchKeywords: Tr.tr("Sound, audio, loudness")
            subtext: Tr.tr("Upper limit for output volume (%)")
            value: Math.round(GlobalConfig.services.maxVolume * 100)
            from: 50
            to: 100
            stepSize: 5
            onMoved: v => GlobalConfig.services.maxVolume = v / 100
        }

        // Service tuning
        SectionHeader {
            text: Tr.tr("Service tuning")
        }

        StepperRow {
            first: true
            // TRANSLATORS: bars of a spectrum analyser, not the taskbar
            label: Tr.tr("Visualiser bars")
            value: GlobalConfig.services.visualiserBars
            from: 10
            to: 120
            stepSize: 2
            onMoved: v => GlobalConfig.services.visualiserBars = v
        }

        ToggleRow {
            last: true
            text: Tr.tr("Smart colour scheme")
            subtext: Tr.tr("Derive theme mode and variant from the wallpaper")
            checked: GlobalConfig.services.smartScheme
            onToggled: GlobalConfig.services.smartScheme = checked
        }

    }
}
