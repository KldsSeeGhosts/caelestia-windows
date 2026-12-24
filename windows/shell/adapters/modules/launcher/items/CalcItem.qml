import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.services
import qs.modules.launcher.services

Item {
    id: root

    required property var list
    readonly property string math: list.search.text.slice(`${GlobalConfig.launcher.actionPrefix}calc `.length)

    function onClicked(): void {
        if (Quickshell.env("CAELESTIA_COMBINED_LIVE") !== "1" || Quickshell.env("CAELESTIA_SHELL_SMOKE") === "1") return;
        Quickshell.clipboardText = WindowsCalculator.rawResult;
        root.list.screenState.launcher = false;
    }

    onMathChanged: {
        if (math.length > 0)
            WindowsCalculator.evalAsync(math);
    }

    implicitHeight: Tokens.sizes.launcher.itemHeight

    anchors.left: parent?.left
    anchors.right: parent?.right

    // Windows port: expose the current result text instead of only
    // painting it. "Calculating..." is the real current state, not placeholder.
    Accessible.role: Accessible.ListItem
    Accessible.selectable: true
    Accessible.selected: root.ListView.isCurrentItem
    Accessible.name: result.text

    StateLayer {
        radius: Tokens.rounding.large
        // Route through the list so only a presented calculator row copies.
        onClicked: {
            if (typeof root.list?.activateIndex === "function")
                root.list.activateIndex(0, "normal");
            else
                root.onClicked();
        }
    }

    RowLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Tokens.padding.medium

        spacing: Tokens.spacing.medium

        MaterialIcon {
            text: "function"
            fontStyle: Tokens.font.icon.extraLarge
            Layout.alignment: Qt.AlignVCenter
        }

        StyledText {
            id: result

            color: {
                if (text.includes("error: ") || text.includes("warning: "))
                    return Colours.paletteFor(Config.screen).m3error;
                if (!root.math)
                    return Colours.paletteFor(Config.screen).m3onSurfaceVariant;
                return Colours.paletteFor(Config.screen).m3onSurface;
            }

            text: root.math.length > 0 ? (WindowsCalculator.result ? Tr.trMarked(WindowsCalculator.result) : Tr.tr("Calculating...")) : Tr.tr("Type an expression to calculate")
            elide: Text.ElideLeft

            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
        }

        StyledRect {
            color: Colours.paletteFor(Config.screen).m3tertiary
            radius: Tokens.rounding.large
            clip: true

            implicitWidth: (stateLayer.containsMouse ? label.implicitWidth + label.anchors.rightMargin : 0) + icon.implicitWidth + Tokens.padding.medium * 2
            implicitHeight: Math.max(label.implicitHeight, icon.implicitHeight) + Tokens.padding.small

            Layout.alignment: Qt.AlignVCenter

            StateLayer {
                id: stateLayer

                onClicked: {
                    if (Quickshell.env("CAELESTIA_COMBINED_LIVE") === "1" && Quickshell.env("CAELESTIA_SHELL_SMOKE") !== "1") Quickshell.execDetached(["calc.exe"]);
                    root.list.screenState.launcher = false;
                }

                color: Colours.paletteFor(Config.screen).m3onTertiary
            }

            StyledText {
                id: label

                anchors.verticalCenter: parent.verticalCenter
                anchors.right: icon.left
                anchors.rightMargin: Tokens.spacing.small

                text: Tr.tr("Open in calculator")
                color: Colours.paletteFor(Config.screen).m3onTertiary
                font: Tokens.font.label.medium

                opacity: stateLayer.containsMouse ? 1 : 0

                Behavior on opacity {
                    Anim {
                        type: Anim.DefaultEffects
                    }
                }
            }

            MaterialIcon {
                id: icon

                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: Tokens.padding.medium

                text: "open_in_new"
                color: Colours.paletteFor(Config.screen).m3onTertiary
                fontStyle: Tokens.font.icon.large
            }

            Behavior on implicitWidth {
                Anim {
                    type: Anim.Emphasized
                }
            }
        }
    }
}
