pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import M3Shapes
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Services
import qs.components
import qs.components.effects
import qs.services
import qs.utils

// Port of the Linux lock's resource gauges (caelestia-dots/shell
// modules/lock/Resources.qml, GPL-3.0) over the same Cpu, Memory, Gpu and
// Storage facades the dashboard reads. The native SystemMonitor samples them
// while the lock is shown. The reference's hover session buttons are left
// out: nothing on the lock may run a command. The GPU gauge appears only when
// the monitor reports a usable adapter.
StyledRect {
    id: root

    readonly property bool hasGpu: Gpu.gpu !== null && Gpu.gpu !== undefined && isFinite(Gpu.percentage)

    implicitHeight: layout.implicitHeight + Tokens.padding.large * 2
    radius: Tokens.rounding.extraLarge
    color: Colours.tPaletteFor(Config.screen).m3surfaceContainer

    RowLayout {
        id: layout

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Tokens.padding.large
        spacing: Tokens.spacing.large

        Resource {
            id: cpu

            objectName: "lock-resource-cpu"
            icon: "memory"
            fillValue: Cpu.percentage
            colour: Colours.paletteFor(Config.screen).m3primary
            shapeColour: Colours.paletteFor(Config.screen).m3primaryContainer
            fillColour: Qt.alpha(Colours.paletteFor(Config.screen).m3secondary, 0.3)
            shape: MaterialShape.Pentagon

            // CPU temperature badge, shown only when a sensor reports one.
            MaterialShape {
                readonly property bool hot: Cpu.temperature > 90

                x: cpu.mShape.pointAtAngle(45).x - implicitSize / 2 + Tokens.padding.medium
                y: Math.max(cpu.mShape.pointAtAngle(45).y - implicitSize / 2, 1 - Tokens.padding.large)
                visible: isFinite(Cpu.temperature) && Cpu.temperature > 0
                shape: hot ? MaterialShape.SoftBurst : MaterialShape.Circle
                color: hot ? Colours.paletteFor(Config.screen).m3errorContainer : Colours.paletteFor(Config.screen).m3secondaryContainer
                implicitSize: {
                    const size = Math.round(tempLabel.implicitHeight * 2);
                    return size % 2 === 0 ? size : size + 1;
                }

                StyledText {
                    id: tempLabel

                    anchors.centerIn: parent
                    text: isFinite(Cpu.temperature) ? Units.formatSensorTemp(Cpu.temperature) : ""
                    color: parent.hot ? Colours.paletteFor(Config.screen).m3onErrorContainer : Colours.paletteFor(Config.screen).m3secondary
                    font: Tokens.font.title.builders.medium.scale(cpu.width / 112).width(50).build()
                }
            }
        }

        Resource {
            objectName: "lock-resource-memory"
            icon: "memory_alt"
            fillValue: Memory.percentage
            colour: Colours.paletteFor(Config.screen).m3tertiary
            shapeColour: Colours.paletteFor(Config.screen).m3onTertiary
            fillColour: Qt.alpha(Colours.paletteFor(Config.screen).m3tertiary, 0.3)
            shape: MaterialShape.Slanted
        }

        Resource {
            objectName: "lock-resource-gpu"
            visible: root.hasGpu
            icon: "developer_board"
            fillValue: root.hasGpu ? Gpu.percentage : 0
            colour: Colours.paletteFor(Config.screen).m3primary
            shapeColour: Colours.paletteFor(Config.screen).m3secondaryContainer
            fillColour: Qt.alpha(Colours.paletteFor(Config.screen).m3primary, 0.3)
            shape: MaterialShape.Cookie6Sided
        }

        Resource {
            objectName: "lock-resource-storage"
            icon: "hard_disk"
            fillValue: Storage.percentage
            colour: Colours.paletteFor(Config.screen).m3secondary
            shapeColour: Colours.paletteFor(Config.screen).m3secondaryContainer
            fillColour: Qt.alpha(Colours.paletteFor(Config.screen).m3secondary, 0.4)
            shape: MaterialShape.Gem
        }
    }

    component Resource: Item {
        id: res

        required property string icon
        required property color colour
        required property color shapeColour
        property color fillColour
        property real fillValue
        readonly property real clampedValue: isFinite(fillValue) ? Math.max(0, Math.min(1, fillValue)) : 0
        readonly property string value: Strings.percentOne(clampedValue)
        // Four gauges share the width the reference gives three.
        readonly property real fontScale: Math.max(0.85, width / 100)
        property alias shape: shape.shape
        readonly property alias mShape: shape

        Layout.fillWidth: true
        Layout.preferredWidth: 1
        implicitHeight: width

        MaterialShape {
            id: shape

            implicitSize: res.width
            color: Qt.alpha(res.shapeColour, 1)
            opacity: res.shapeColour.a
            layer.enabled: true
        }

        // The reference fills the shape from the bottom with a wavy edge; a
        // flat edge keeps this port to the shared components.
        Item {
            anchors.fill: shape
            layer.enabled: true
            layer.effect: Mask {
                maskSource: shape
            }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: parent.height * res.clampedValue
                color: res.fillColour

                Behavior on height {
                    Anim {}
                }
            }
        }

        ColumnLayout {
            anchors.centerIn: parent
            spacing: -Tokens.spacing.extraSmall

            MaterialIcon {
                Layout.alignment: Qt.AlignHCenter
                text: res.icon
                color: Colours.paletteFor(Config.screen).m3secondary
                fontStyle: Tokens.font.icon.builders.medium.scale(res.fontScale).build()
            }

            StyledText {
                Layout.alignment: Qt.AlignHCenter
                text: res.value
                color: res.colour
                font: Tokens.font.headline.builders.medium.scale(res.fontScale).width(50).build()
            }
        }
    }
}
