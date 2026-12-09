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
            color: Colours.tPalette.m3surfaceContainer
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
                        color: Colours.palette.m3onSurfaceVariant
                        fontStyle: Tokens.font.icon.extraLarge
                    }
                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        text: Tr.tr("Wallpaper disabled")
                        color: Colours.palette.m3onSurfaceVariant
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
            IconTextButton {
                icon: "palette"
                text: Tr.tr("Colours")
                font: Tokens.font.body.large
                isRound: true
                shapeMorph: true
                type: IconTextButton.Tonal
                horizontalPadding: Tokens.padding.extraLarge
                verticalPadding: Tokens.padding.medium
                onClicked: root.nState.openSubPage(3)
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
            color: Colours.palette.m3onSurfaceVariant
            font: Tokens.font.body.medium
            wrapMode: Text.WordWrap
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2
            ToggleRow {
                first: true
                text: Tr.tr("Display wallpaper")
                checked: Config.background.wallpaperEnabled
                onToggled: GlobalConfig.background.wallpaperEnabled = checked
            }
            ToggleRow {
                last: true
                text: Tr.tr("Transparency")
                subtext: Tr.tr("Base %1, layers %2").arg(Colours.transparency.base).arg(Colours.transparency.layers)
                checked: Colours.transparency.enabled
                onToggled: GlobalConfig.appearance.transparency.enabled = checked
            }
        }

        // Light, Dark and Auto, and how much of the wallpaper the colours keep.
        // Settings: GlobalConfig.windows.colours (ThemeModeLogic.js).
        ColumnLayout {
            id: theme

            readonly property var settings: Colours.themeSettings
            readonly property bool auto: settings.mode === "auto"
            readonly property bool schedule: auto && settings.source === "schedule"
            readonly property bool material: settings.style === "material"
            readonly property list<MenuItem> modeItems: [
                MenuItem { text: Tr.tr("Light") },
                MenuItem { text: Tr.tr("Dark") },
                MenuItem { text: Tr.tr("Auto") }
            ]
            readonly property var modes: ["light", "dark", "auto"]
            readonly property list<MenuItem> sourceItems: [
                MenuItem { text: Tr.tr("Sunrise and sunset") },
                MenuItem { text: Tr.tr("Set times") },
                MenuItem { text: Tr.tr("Windows setting") },
                MenuItem { text: Tr.tr("Wallpaper brightness") }
            ]
            readonly property var sources: ["sun", "schedule", "windows", "wallpaper"]
            readonly property list<MenuItem> styleItems: [
                MenuItem { text: Tr.tr("Faithful") },
                MenuItem { text: Tr.tr("Material") }
            ]

            function clock(minutes: real): string {
                const date = new Date(2000, 0, 1, 0, Math.round(minutes));
                return Tr.formatDateTime(date, Units.twelveHourClock ? "h:mm A" : "H:mm");
            }

            function hour(value: real): string {
                return String(Math.round(value)).padStart(2, "0") + ":00";
            }

            function modeSubtext(): string {
                if (!auto)
                    return Colours.scheme === "dynamic" || Colours.scheme === ""
                        ? "" : Tr.tr("Named schemes keep the mode you pick");
                if (Colours.scheme !== "" && Colours.scheme !== "dynamic")
                    return Tr.tr("Auto follows wallpaper colours only");
                const window = ThemeMode.lightWindow;
                switch (settings.source) {
                case "sun":
                    if (window.polar)
                        return window.polar === "light" ? Tr.tr("The sun stays up today") : Tr.tr("The sun stays down today");
                    return window.fromSun
                        ? Tr.tr("Light from sunrise at %1 to sunset at %2").arg(clock(window.light)).arg(clock(window.dark))
                        : Tr.tr("Light from %1 to %2 until the weather location is known").arg(clock(window.light)).arg(clock(window.dark));
                case "schedule":
                    return window.light === window.dark ? Tr.tr("Light all day")
                        : Tr.tr("Light from %1 to %2").arg(clock(window.light)).arg(clock(window.dark));
                case "windows":
                    return Tr.tr("Follows the app mode in Windows' colour settings");
                default:
                    return GlobalConfig.services.smartScheme
                        ? Tr.tr("Light for bright wallpapers, dark for dim ones")
                        : Tr.tr("Turn on Smart scheme in Services to choose by brightness");
                }
            }

            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            SelectRow {
                first: true
                label: Tr.tr("Theme")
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
                label: Tr.tr("Switch by")
                menuItems: theme.sourceItems
                active: theme.sourceItems[theme.sources.indexOf(theme.settings.source)]
                onSelected: item => Colours.setThemeSetting("source", theme.sources[theme.sourceItems.indexOf(item)])
            }
            StepperRow {
                visible: theme.schedule
                label: Tr.tr("Light from")
                subtext: Tr.tr("Hour of the day")
                value: Math.floor(theme.settings.light / 60)
                from: 0
                to: 23
                stepSize: 1
                onMoved: v => Colours.setThemeSetting("light", theme.hour(v))
            }
            StepperRow {
                visible: theme.schedule
                label: Tr.tr("Dark from")
                subtext: Tr.tr("Hour of the day")
                value: Math.floor(theme.settings.dark / 60)
                from: 0
                to: 23
                stepSize: 1
                onMoved: v => Colours.setThemeSetting("dark", theme.hour(v))
            }
            SelectRow {
                last: !theme.material
                label: Tr.tr("Colour style")
                subtext: theme.material
                    ? Tr.tr("Material You colours from one wallpaper colour")
                    : Tr.tr("Accents and backgrounds from the wallpaper itself")
                menuItems: theme.styleItems
                active: theme.material ? theme.styleItems[1] : theme.styleItems[0]
                onSelected: item => Colours.setColourStyle(item === theme.styleItems[1] ? "material" : "faithful")
            }
            ToggleRow {
                visible: theme.material
                last: true
                text: Tr.tr("Tint backgrounds")
                subtext: Tr.tr("Use more of the wallpaper colour in dynamic themes")
                checked: Colours.tintWallpaperSurfaces
                onToggled: Colours.setWallpaperSurfaceTint(checked)
            }
        }

        WallpaperEngineSettings {
            Layout.fillWidth: true
        }
    }
}
