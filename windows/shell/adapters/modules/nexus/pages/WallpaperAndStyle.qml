pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Components
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.components.widgets
import qs.components.wallpaper
import qs.services
import qs.modules.nexus.common

// Windows keeps the Nexus preview and appearance controls, with display
// targeting and the existing Wallpaper Engine group below the picker buttons.
PageBase {
    id: root

    title: Tr.tr("Wallpaper & style")

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.large

        ClipRect {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: {
                const screen = root.nState?.screen;
                return screen ? implicitHeight / screen.height * screen.width : 0;
            }
            implicitHeight: {
                const screen = root.nState?.screen;
                return screen ? Math.min(Math.round(root.cappedWidth * 0.4),
                    root.cappedWidth / screen.width * screen.height) : 0;
            }
            color: Colours.tPaletteFor(Config.screen).m3surfaceContainer
            radius: Tokens.rounding.large

            Loader {
                anchors.centerIn: parent
                opacity: Config.background.wallpaperEnabled ? 0 : 1
                active: opacity > 0
                sourceComponent: ColumnLayout {
                    spacing: Tokens.spacing.extraSmall
                    MaterialIcon {
                        Layout.alignment: Qt.AlignHCenter
                        text: "hide_image"
                        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                        fontStyle: Tokens.font.icon.extraLarge
                    }
                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        text: Tr.tr("Wallpaper disabled")
                        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                        font: Tokens.font.body.large
                    }
                }
                Behavior on opacity { Anim { type: Anim.SlowEffects } }
            }

            WallpaperImpl {
                anchors.fill: parent
                opacity: Config.background.wallpaperEnabled ? 1 : 0
                source: Wallpapers.currentForScreen(root.nState?.wallpaperTarget)
                Behavior on opacity { Anim { type: Anim.SlowEffects } }
            }
        }

        ButtonRow {
            Layout.alignment: Qt.AlignHCenter
            spacing: Tokens.spacing.small
            IconTextButton {
                icon: "wallpaper"
                text: Tr.tr("Wallpapers")
                font: Tokens.font.body.large
                isRound: true
                shapeMorph: true
                type: IconTextButton.Tonal
                horizontalPadding: Tokens.padding.extraLarge
                verticalPadding: Tokens.padding.medium
                disabled: !Config.background.wallpaperEnabled
                onClicked: root.nState.openSubPage(1)
            }
        }

        WallpaperDisplays {
            Layout.fillWidth: true
            targetScreen: root.nState?.wallpaperTarget
            onTargetSelected: screen => root.nState.wallpaperTarget = screen
        }

        StyledText {
            Layout.fillWidth: true
            visible: text !== ""
            text: Wallpapers.windowsStatusText(root.nState?.wallpaperTarget)
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            font: Tokens.font.body.medium
            wrapMode: Text.WordWrap
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2
            ToggleRow {
                first: true
                text: Tr.tr("Display wallpaper")
                searchKeywords: Tr.tr("Background, desktop")
                checked: Config.background.wallpaperEnabled
                onToggled: GlobalConfig.background.wallpaperEnabled = checked
            }
            ToggleRow {
                last: true
                text: Tr.tr("Transparency")
                searchKeywords: Tr.tr("Opacity, translucent, blur")
                subtext: Tr.tr("Base %1, layers %2").arg(Colours.transparency.base).arg(Colours.transparency.layers)
                checked: Colours.transparency.enabled
                onToggled: GlobalConfig.appearance.transparency.enabled = checked
            }
        }

        // Light, Dark and Auto. Settings: GlobalConfig.windows.colours
        // (ThemeModeLogic.js). The Auto rows join the group only when they
        // apply, so the last visible row takes the rounded bottom corners.
        ColumnLayout {
            id: theme

            readonly property var settings: Colours.themeSettings
            readonly property bool auto: settings.mode === "auto"
            readonly property bool schedule: auto && settings.source === "schedule"
            readonly property list<MenuItem> modeItems: [
                MenuItem { text: Tr.tr("Light") },
                MenuItem { text: Tr.tr("Dark") },
                MenuItem { text: Tr.tr("Auto") }
            ]
            readonly property var modes: ["light", "dark", "auto"]
            readonly property list<MenuItem> sourceItems: [
                MenuItem { text: Tr.tr("Sunrise and sunset") },
                MenuItem { text: Tr.tr("Set times") },
                MenuItem { text: Tr.tr("Windows app mode") },
                MenuItem { text: Tr.tr("Wallpaper brightness") }
            ]
            readonly property var sources: ["sun", "schedule", "windows", "wallpaper"]

            function clock(minutes: real): string {
                const date = new Date(2000, 0, 1, 0, Math.round(minutes));
                return Tr.formatDateTime(date, Units.twelveHourClock ? "h:mm A" : "H:mm");
            }

            function hour(value: real): string {
                return String(Math.round(value)).padStart(2, "0") + ":00";
            }

            function modeSubtext(): string {
                const named = Colours.scheme !== "" && Colours.scheme !== "dynamic";
                if (!auto)
                    return named ? Tr.tr("Named schemes keep the mode you pick") : "";
                if (named)
                    return Tr.tr("Only wallpaper colours switch automatically");
                const window = ThemeMode.lightWindow;
                switch (settings.source) {
                case "sun":
                    if (window.polar)
                        return window.polar === "light"
                            ? Tr.tr("Light all day while the sun stays up")
                            : Tr.tr("Dark all day while the sun stays down");
                    return window.fromSun
                        ? Tr.tr("Sunrise %1, sunset %2").arg(clock(window.light)).arg(clock(window.dark))
                        : Tr.tr("No location yet, light from %1 to %2").arg(clock(window.light)).arg(clock(window.dark));
                case "schedule":
                    return window.light === window.dark ? Tr.tr("Light all day")
                        : Tr.tr("Light from %1 to %2").arg(clock(window.light)).arg(clock(window.dark));
                case "windows":
                    return Tr.tr("Follows the app mode in Windows Settings");
                default:
                    return GlobalConfig.services.smartScheme
                        ? Tr.tr("Light for bright wallpapers, dark for dim ones")
                        : Tr.tr("Needs Smart colour scheme in Services");
                }
            }

            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            SelectRow {
                first: true
                last: !theme.auto
                label: Tr.tr("Theme")
                searchKeywords: Tr.tr("Dark mode, light mode, appearance")
                subtext: theme.modeSubtext()
                menuItems: theme.modeItems
                active: theme.modeItems[theme.modes.indexOf(theme.settings.mode)]
                onSelected: item => {
                    const mode = theme.modes[theme.modeItems.indexOf(item)];
                    if (mode === "auto")
                        Colours.setThemeSetting("mode", "auto");
                    else
                        Colours.setMode(mode);
                }
            }
            SelectRow {
                visible: theme.auto
                last: !theme.schedule
                label: Tr.tr("Switch by")
                menuItems: theme.sourceItems
                active: theme.sourceItems[theme.sources.indexOf(theme.settings.source)]
                onSelected: item => Colours.setThemeSetting("source", theme.sources[theme.sourceItems.indexOf(item)])
            }
            // The steppers move whole hours; the subtext shows the saved time,
            // which shell.json may set to any minute.
            StepperRow {
                visible: theme.schedule
                label: Tr.tr("Light from")
                subtext: theme.clock(theme.settings.light)
                value: Math.floor(theme.settings.light / 60)
                from: 0
                to: 23
                stepSize: 1
                onMoved: v => Colours.setThemeSetting("light", theme.hour(v))
            }
            StepperRow {
                visible: theme.schedule
                last: true
                label: Tr.tr("Dark from")
                subtext: theme.clock(theme.settings.dark)
                value: Math.floor(theme.settings.dark / 60)
                from: 0
                to: 23
                stepSize: 1
                onMoved: v => Colours.setThemeSetting("dark", theme.hour(v))
            }
        }

        // How much of the wallpaper the colours keep.
        ColumnLayout {
            id: colourStyle

            readonly property bool material: Colours.themeSettings.style === "material"
            readonly property list<MenuItem> styleItems: [
                MenuItem { text: Tr.tr("Faithful") },
                MenuItem { text: Tr.tr("Material") }
            ]

            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            SelectRow {
                first: true
                label: Tr.tr("Colour style")
                searchKeywords: Tr.tr("Color scheme, palette, accent colour")
                subtext: colourStyle.material
                    ? Tr.tr("Material You colours from one wallpaper colour")
                    : Tr.tr("Accents and backgrounds from the wallpaper itself")
                menuItems: colourStyle.styleItems
                active: colourStyle.styleItems[colourStyle.material ? 1 : 0]
                onSelected: item => Colours.setColourStyle(item === colourStyle.styleItems[1] ? "material" : "faithful")
            }
            ToggleRow {
                visible: colourStyle.material
                text: Tr.tr("Tint backgrounds")
                subtext: Tr.tr("More wallpaper colour in backgrounds and containers")
                checked: Colours.tintWallpaperSurfaces
                onToggled: Colours.setWallpaperSurfaceTint(checked)
            }
            // Per-display colours (windows.colours.perDisplay). They need
            // the wallpaper scheme, since a named scheme has one palette.
            ToggleRow {
                objectName: "perDisplayColoursRow"
                last: true
                text: Tr.tr("Colours for each display")
                subtext: Colours.scheme === "dynamic" && SchemeGenerator.available
                    ? Tr.tr("Each display's bar and panels follow its own wallpaper")
                    : Tr.tr("Needs the wallpaper colour scheme")
                checked: Colours.perDisplay
                onToggled: Colours.setPerDisplay(checked)
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            ToggleRow {
                first: true
                text: Tr.tr("Sync lock screen wallpaper")
                subtext: Tr.tr("Use a still image of your wallpaper on the Windows lock screen. Turning this off keeps the last image.")
                checked: Wallpapers.syncLockScreen
                onToggled: Wallpapers.setSyncLockScreen(checked)
            }

            ToggleRow {
                last: true
                disabled: !CaelestiaLock.localAccount
                text: Tr.tr("Use Caelestia lock screen")
                subtext: !CaelestiaLock.localAccount
                    ? Tr.tr("Requires a local account")
                    : Tr.tr("Cover the signed-in desktop with the Caelestia lock. Win+L still uses Windows' secure lock.")
                checked: CaelestiaLock.settingEnabled
                onToggled: CaelestiaLock.setEnabled(checked)
            }
        }

        WallpaperEngineSettings {
            Layout.fillWidth: true
        }
    }
}
