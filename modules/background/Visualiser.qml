pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import Quickshell
import Caelestia.Components
import Caelestia.Config
import Caelestia.Services
import qs.components
import qs.services

Item {
    id: root

    required property ShellScreen screen
    required property Item wallpaper

    readonly property bool shouldBeActive: Config.background.visualiser.enabled && (!Config.background.visualiser.autoHide || (Hypr.monitorFor(screen)?.activeWorkspace?.toplevels?.values.every(t => t.lastIpcObject?.floating) ?? true))
    property real offset: shouldBeActive ? 0 : screen.height * 0.2

    readonly property real blurRadius: 32
    // The capture rectangle is fixed for the whole reveal/fade and bar-margin
    // animation. Border thickness is the smallest possible left margin; the
    // right edge already covers every wider bar position. Spatial overshoot can
    // carry the bars above their settled top while they return on screen.
    readonly property real barsCaptureLeft: Config.border.thickness + Tokens.spacing.small * Config.background.visualiser.spacing
    readonly property real barsTop: Config.border.thickness + (root.height - Config.border.thickness * 2) * 0.6
    readonly property real barsBottom: root.height - Config.border.thickness
    readonly property real barsOvershootHeadroom: Math.max(64, screen.height * 0.2 * 0.2)
    readonly property rect blurCaptureRect: {
        const padding = root.blurRadius + 1;
        const x0 = Math.max(0, root.barsCaptureLeft - padding);
        const y0 = Math.max(0, root.barsTop - padding - root.barsOvershootHeadroom);
        const x1 = Math.min(root.width, root.width - Config.border.thickness + padding);
        const y1 = Math.min(root.height, root.barsBottom + padding);
        return Qt.rect(x0, y0, Math.max(0, x1 - x0), Math.max(0, y1 - y0));
    }
    readonly property bool blurCaptureVisible: blurCaptureRect.width > 0 && blurCaptureRect.height > 0

    opacity: shouldBeActive ? 1 : 0

    Loader {
        asynchronous: true
        anchors.fill: parent
        active: root.opacity > 0 && Config.background.visualiser.blur && root.blurCaptureVisible

        sourceComponent: Item {
            anchors.fill: parent

            // An inline MultiEffect.source value has no visual parent and
            // keeps a window reference on the wallpaper when a per-screen
            // window is recreated. Keep this capture parented; do not fold it
            // back into the source property.
            ShaderEffectSource {
                id: visualiserBlurSource

                sourceItem: root.wallpaper
                sourceRect: root.blurCaptureRect
            }

            ShaderEffectSource {
                id: visualiserMaskSource

                sourceItem: wrapper
                sourceRect: root.blurCaptureRect
            }

            MultiEffect {
                x: root.blurCaptureRect.x
                y: root.blurCaptureRect.y
                width: root.blurCaptureRect.width
                height: root.blurCaptureRect.height
                source: visualiserBlurSource
                maskSource: visualiserMaskSource
                maskEnabled: true
                blurEnabled: true
                blur: 1
                blurMax: root.blurRadius
                autoPaddingEnabled: false
            }
        }
    }

    Item {
        id: wrapper

        anchors.fill: parent

        Loader {
            asynchronous: true
            anchors.fill: parent
            anchors.topMargin: root.offset
            anchors.bottomMargin: -root.offset

            active: root.opacity > 0

            sourceComponent: Item {
                ServiceRef {
                    service: Audio.cava
                }

                VisualiserBars {
                    id: bars

                    anchors.fill: parent
                    anchors.margins: Config.border.thickness
                    anchors.leftMargin: (ShellState.componentsFor(root.screen)?.bar?.exclusiveZone ?? 0) + Tokens.spacing.small * Config.background.visualiser.spacing

                    values: Audio.cava.values
                    primaryColor: Qt.alpha(Colours.paletteFor(Config.screen).m3primary, 0.7)
                    secondaryColor: Qt.alpha(Colours.paletteFor(Config.screen).m3inversePrimary, 0.7)
                    rounding: Tokens.rounding.medium * Config.background.visualiser.rounding
                    spacing: Tokens.spacing.extraSmall * Config.background.visualiser.spacing
                    animationDuration: Tokens.anim.durations.normal

                    Behavior on anchors.leftMargin {
                        Anim {}
                    }
                }

                FrameAnimation {
                    running: root.opacity > 0 && !bars.settled
                    onTriggered: bars.advance(frameTime)
                }
            }
        }
    }

    Behavior on offset {
        Anim {}
    }

    Behavior on opacity {
        Anim {
            type: Anim.DefaultEffects
        }
    }
}
