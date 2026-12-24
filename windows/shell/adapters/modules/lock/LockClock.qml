pragma ComponentBehavior: Bound

import QtQuick
import Caelestia.Config
import qs.components
import qs.services

// Split hour/minute clock from caelestia-sddm's locklike theme and the Linux
// Caelestia lock (modules/lock/center/Clock.qml, GPL-3.0). The hour uses the
// primary colour and the minutes the secondary colour; a 12-hour clock puts a
// small AM/PM chip under shortened minutes.
Item {
    id: root

    required property real centerScale

    function calcTopOff(metrics: TextMetrics): real {
        return metrics.tightBoundingRect.y - metrics.boundingRect.y;
    }

    implicitWidth: hours.implicitWidth + minutes.implicitWidth + Tokens.spacing.small
    implicitHeight: hourMetrics.tightBoundingRect.height

    StyledText {
        id: hours

        y: -root.calcTopOff(hourMetrics)
        text: Time.hourStr
        color: Colours.paletteFor(Config.screen).m3primary
        font: Tokens.font.headline.builders.large.scale(7 * root.centerScale).width(30).build()

        TextMetrics {
            id: hourMetrics

            text: hours.text
            font: hours.font
        }
    }

    StyledText {
        id: minutes

        anchors.right: parent.right
        y: -root.calcTopOff(minuteMetrics)
        text: Time.minuteStr
        color: Colours.paletteFor(Config.screen).m3secondary
        font: Tokens.font.headline.builders.large.scale((Time.amPmStr ? 3.8 : 7) * root.centerScale).width(30).build()

        TextMetrics {
            id: minuteMetrics

            text: minutes.text
            font: minutes.font
        }
    }

    StyledRect {
        anchors.left: minutes.left
        anchors.leftMargin: minuteMetrics.tightBoundingRect.x
        y: hourMetrics.tightBoundingRect.height - height
        visible: Time.amPmStr.length > 0

        implicitWidth: minuteMetrics.tightBoundingRect.width
        implicitHeight: amPmMetrics.tightBoundingRect.height + Tokens.padding.large * 2
        color: Colours.tPaletteFor(Config.screen).m3surfaceContainerHigh
        radius: Tokens.rounding.large

        StyledText {
            id: amPm

            anchors.centerIn: parent
            width: amPmMetrics.tightBoundingRect.width
            height: amPmMetrics.tightBoundingRect.height
            transform: Translate {
                x: -amPmMetrics.tightBoundingRect.x
                y: -root.calcTopOff(amPmMetrics)
            }

            text: Time.amPmStr
            color: Colours.paletteFor(Config.screen).m3onSurface
            font: Tokens.font.headline.builders.small.scale(2 * root.centerScale).width(30).build()

            TextMetrics {
                id: amPmMetrics

                text: amPm.text
                font: amPm.font
            }
        }
    }
}
