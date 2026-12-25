pragma Singleton

import QtQuick

// Counts refresh requests and never touches the network.
QtObject {
    property int reloads: 0
    property string city: "Fixture"
    property list<var> forecast: []
    property string icon: "cloud"
    property string description: "Cloudy"
    property string temp: "20°C"
    property string feelsLike: "19°C"
    property int humidity: 50
    property real windSpeed: 5
    property string sunrise: "6:00"
    property string sunset: "18:00"

    function formatTemp(temp: var, compact = false): string {
        return String(temp);
    }
    function reload(): void {
        reloads++;
    }
}
