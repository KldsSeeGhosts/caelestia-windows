pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import M3Shapes
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.services
import qs.utils

// Port of the Linux lock's weather card (caelestia-dots/shell
// modules/lock/WeatherInfo.qml and weather/, GPL-3.0). It shows the weather
// the shell already has. Unlike the reference it never calls Weather.reload(),
// so the lock makes no network requests.
StyledRect {
    id: root

    required property real rootHeight
    readonly property bool showDetails: rootHeight > Tokens.sizes.lock.showWeatherDetailsHeight
    readonly property var today: Weather.forecast[0] ?? null
    readonly property bool showForecast: rootHeight >= Tokens.sizes.lock.showForecastHeight && Weather.hourlyForecast.length > 0

    implicitHeight: brief.implicitHeight + Tokens.padding.extraLarge * 2 + (showForecast ? forecast.implicitHeight + Tokens.spacing.largeIncreased - Tokens.padding.extraLarge + Tokens.padding.large : 0)
    radius: Tokens.rounding.extraExtraLarge
    color: Colours.tPaletteFor(Config.screen).m3surfaceContainer

    ColumnLayout {
        id: brief

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: Tokens.padding.extraLarge
        spacing: Tokens.spacing.extraSmall

        StyledText {
            Layout.alignment: Qt.AlignHCenter
            Layout.maximumWidth: root.width - Tokens.padding.large * 2
            text: Weather.city ? `${Weather.description} • ${Weather.city}` : Weather.description
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            font: Tokens.font.body.large
            elide: Text.ElideRight
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: Tokens.spacing.medium

            StyledText {
                objectName: "lock-weather-temp"
                text: Weather.temp
                color: Colours.paletteFor(Config.screen).m3primary
                font: Tokens.font.headline.builders.large.scale(1.5).weight(Font.DemiBold).width(80).build()
            }

            MaterialIcon {
                text: Weather.icon
                color: Colours.paletteFor(Config.screen).m3secondary
                fontStyle: Tokens.font.headline.builders.large.scale(1.5).build()
            }
        }

        StyledText {
            Layout.alignment: Qt.AlignHCenter
            visible: root.showDetails && Weather.cc?.feelsLikeC !== undefined
            text: `Feels like ${Weather.feelsLike}`
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            font: Tokens.font.body.large
        }

        StyledText {
            Layout.alignment: Qt.AlignHCenter
            visible: root.showDetails && root.today !== null
            text: root.today ? `High ${Weather.formatTemp(root.today.maxTempC)} • Low ${Weather.formatTemp(root.today.minTempC)}` : ""
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            font: Tokens.font.body.medium
        }
    }

    StyledRect {
        id: forecast

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Tokens.padding.large
        visible: root.showForecast
        color: Colours.layer(Colours.paletteFor(Config.screen).m3surfaceContainerHigh, 2)
        radius: Tokens.rounding.extraLargeIncreased
        implicitHeight: header.implicitHeight + hours.implicitHeight + Tokens.padding.largeIncreased * 2 + Tokens.spacing.medium

        RowLayout {
            id: header

            anchors.left: parent.left
            anchors.top: parent.top
            anchors.margins: Tokens.padding.largeIncreased
            spacing: Tokens.spacing.small

            MaterialIcon {
                text: "schedule"
                fontStyle: Tokens.font.icon.medium
            }

            StyledText {
                text: "Hourly forecast"
                font: Tokens.font.title.medium
            }
        }

        RowLayout {
            id: hours

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: Tokens.padding.large
            anchors.bottomMargin: Tokens.padding.largeIncreased
            spacing: Tokens.spacing.small

            Repeater {
                model: Math.max(0, Math.min(Weather.hourlyForecast.length, Math.floor((hours.width + hours.spacing) / (Tokens.sizes.lock.forecastItemWidth + hours.spacing))))

                ColumnLayout {
                    id: hour

                    required property int index
                    readonly property var cond: Weather.hourlyForecast[index]

                    Layout.fillWidth: true
                    spacing: Tokens.spacing.extraSmall

                    MaterialShape {
                        Layout.alignment: Qt.AlignHCenter
                        implicitSize: hourTemp.implicitHeight + Tokens.padding.medium * 2
                        shape: MaterialShape.Cookie4Sided
                        color: Qt.alpha(Colours.paletteFor(Config.screen).m3primary, hour.index === 0 ? 1 : 0)

                        StyledText {
                            id: hourTemp

                            anchors.centerIn: parent
                            text: Weather.formatTemp(hour.cond?.tempC, true)
                            color: hour.index === 0 ? Colours.paletteFor(Config.screen).m3onPrimary : Colours.paletteFor(Config.screen).m3onSurface
                            font: Tokens.font.title.medium
                        }
                    }

                    MaterialIcon {
                        Layout.alignment: Qt.AlignHCenter
                        text: hour.cond?.icon ?? ""
                        color: Colours.paletteFor(Config.screen).m3secondary
                        fontStyle: Tokens.font.icon.large
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        visible: hour.cond?.precipChance !== undefined
                        text: Strings.percent(hour.cond?.precipChance ?? 0)
                        color: Colours.paletteFor(Config.screen).m3primary
                    }

                    StyledText {
                        Layout.topMargin: Tokens.spacing.extraSmall
                        Layout.alignment: Qt.AlignHCenter
                        text: {
                            if (hour.index === 0)
                                return "Now";
                            const stamp = hour.cond?.timestamp;
                            if (!stamp)
                                return "";
                            return Tr.formatDateTime(new Date(String(stamp).replace("T", " ")), Units.twelveHourClock ? "ha" : "hh:00");
                        }
                        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                        font: Tokens.font.body.medium
                    }
                }
            }
        }
    }
}
