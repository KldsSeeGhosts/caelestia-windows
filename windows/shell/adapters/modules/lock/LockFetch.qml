pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.services
import qs.utils

// Port of the Linux lock's caelestiafetch card (caelestia-dots/shell
// modules/lock/Fetch.qml, GPL-3.0). The lines come from SysInfo, which reads
// the native SystemMonitor; nothing here starts a process. A value Windows
// does not report is left out instead of showing a placeholder.
StyledRect {
    id: root

    required property real rootHeight
    property string userName

    readonly property int boxSize: Tokens.font.body.medium.pointSize * 2
    readonly property font monoFont: width > Tokens.sizes.lock.largeFontWidth ? Tokens.font.mono.medium : Tokens.font.mono.small
    readonly property bool showLogo: width > Tokens.sizes.lock.largeLogoWidth
    readonly property bool showColours: rootHeight > Tokens.sizes.lock.showColourBoxRowHeight

    // The labels are padded to four characters, as in the reference, so the
    // values line up.
    readonly property var lines: {
        const tall = rootHeight > Tokens.sizes.lock.fetch4LinesHeight;
        const items = [
            ["OS  ", SysInfo.osPrettyName],
            ["BLD ", SysInfo.osBuild],
            ["HOST", tall ? SysInfo.hostname : ""],
            ["USER", userName || SysInfo.user],
            ["UP  ", SysInfo.uptime],
            ["SH  ", tall ? SysInfo.shellVersion : ""]
        ];
        return items.filter(item => item[1]).map(item => `${item[0]}: ${item[1]}`);
    }

    implicitHeight: layout.implicitHeight + Tokens.padding.extraLarge * 2
    radius: Tokens.rounding.medium
    color: Colours.tPaletteFor(Config.screen).m3surfaceContainer
    clip: true

    ColumnLayout {
        id: layout

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Tokens.padding.extraLarge
        spacing: Tokens.spacing.small

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.medium

            StyledRect {
                implicitWidth: prompt.implicitWidth + Tokens.padding.medium * 2
                implicitHeight: prompt.implicitHeight + Tokens.padding.small * 2
                color: Colours.paletteFor(Config.screen).m3primary
                radius: Tokens.rounding.medium

                StyledText {
                    id: prompt

                    anchors.centerIn: parent
                    text: ">"
                    color: Colours.paletteFor(Config.screen).m3onPrimary
                    font: root.monoFont
                }
            }

            StyledText {
                Layout.fillWidth: true
                text: "caelestiafetch.sh"
                elide: Text.ElideRight
                color: Colours.paletteFor(Config.screen).m3onSurface
                font: root.monoFont
            }

            // The reference shows a small logo in the prompt row when there is
            // no room for the large one.
            Logo {
                Layout.preferredHeight: prompt.implicitHeight + Tokens.padding.small * 2
                Layout.preferredWidth: Layout.preferredHeight * implicitWidth / Math.max(1, implicitHeight)
                visible: !root.showLogo
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraLarge

            Logo {
                Layout.preferredWidth: Math.min(root.width * 0.22, info.implicitHeight * implicitWidth / Math.max(1, implicitHeight))
                Layout.preferredHeight: Layout.preferredWidth * implicitHeight / Math.max(1, implicitWidth)
                Layout.alignment: Qt.AlignVCenter
                visible: root.showLogo
            }

            ColumnLayout {
                id: info

                Layout.fillWidth: true
                Layout.topMargin: Tokens.padding.medium
                Layout.bottomMargin: Tokens.padding.medium
                spacing: Tokens.spacing.medium

                Repeater {
                    model: root.lines

                    StyledText {
                        required property string modelData

                        Layout.fillWidth: true
                        text: modelData
                        elide: Text.ElideRight
                        color: Colours.paletteFor(Config.screen).m3onSurface
                        font: root.monoFont
                    }
                }
            }
        }

        RowLayout {
            id: coloursRow

            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: Tokens.spacing.small
            visible: root.showColours
            spacing: Tokens.spacing.largeIncreased

            Repeater {
                model: Math.max(0, Math.min(8, Math.floor((layout.width + coloursRow.spacing) / (root.boxSize + coloursRow.spacing))))

                StyledRect {
                    required property int index

                    implicitWidth: root.boxSize
                    implicitHeight: root.boxSize
                    radius: Tokens.rounding.medium
                    color: Colours.paletteFor(Config.screen)[`term${index}`] ?? [Colours.paletteFor(Config.screen).m3primary, Colours.paletteFor(Config.screen).m3secondary, Colours.paletteFor(Config.screen).m3tertiary, Colours.paletteFor(Config.screen).m3error, Colours.paletteFor(Config.screen).m3primaryContainer, Colours.paletteFor(Config.screen).m3secondaryContainer, Colours.paletteFor(Config.screen).m3tertiaryContainer, Colours.paletteFor(Config.screen).m3onSurface][index]
                }
            }
        }
    }
}
