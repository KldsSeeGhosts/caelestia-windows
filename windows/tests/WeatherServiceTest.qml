import QtQuick
import Caelestia
import qs

Item {
    id: root

    readonly property string primaryUrl: "https://ipapi.co/json/"
    readonly property string fallbackUrl: "https://ipwho.is/?fields=success,message,latitude,longitude,city"
    property int assertions

    function check(condition: bool, message: string): void {
        if (!condition)
            throw new Error(message);
        ++assertions;
    }

    function reloadRepeatedly(): void {
        for (let i = 0; i < 10; ++i)
            Weather.reload();
    }

    Component.onCompleted: Qt.callLater(() => {
        try {
            reloadRepeatedly();
            check(Requests.calls.length === 1, "Only one primary lookup may be in flight");
            check(Requests.calls[0].url === primaryUrl, "ipapi.co must be tried first");
            // Requests exposes HTTP status but discards the RateLimited body on error.
            Requests.calls[0].fail("Server replied: status code 403", {statusCode: 403, headers: {}});
            check(Requests.calls.length === 2, "HTTP 403 must trigger an immediate fallback");
            check(Requests.calls[1].url === fallbackUrl, "Fallback must use the keyless HTTPS endpoint");
            check(Requests.calls[1].headers === undefined, "Fallback must not add identifying headers");
            reloadRepeatedly();
            check(Requests.calls.length === 2, "Reload must not duplicate a pending fallback");

            Requests.calls[1].succeed('{"success":true,"latitude":"52.4","longitude":16.9,"city":"Poznan"}');
            check(Weather.loc === "52.4,16.9", "Fallback coordinates must set loc");
            check(Weather.city === "Poznań", "Fallback city must use the existing display normalization");
            check(Requests.calls.length === 3
                && Requests.calls[2].url.startsWith("https://api.open-meteo.com/v1/forecast?latitude=52.4&longitude=16.9&"),
                "Updating loc must fetch the forecast for the fallback coordinates");
            reloadRepeatedly();
            check(Requests.calls.length === 3, "A successful lookup must retain the refresh interval");

            // Force another location lookup while the primary's cooldown is active.
            Weather.loc = "";
            reloadRepeatedly();
            check(Requests.calls.length === 4 && Requests.calls[3].url === fallbackUrl,
                "The fallback must still work while ipapi.co is in cooldown");
            Requests.calls[3].succeed('{"reason":"RateLimited"}', {statusCode: 200, headers: {"retry-after": "1"}});
            reloadRepeatedly();
            check(Requests.calls.length === 4 && Weather.loc === "", "Both blocked providers must back off");
            retryCheck.start();
        } catch (error) {
            console.error("CAELESTIA_WEATHER_FIXTURE_FAIL", error);
            Qt.exit(1);
        }
    })

    Timer {
        id: retryCheck

        interval: 3000
        onTriggered: {
            try {
                root.check(Requests.calls.length === 5 && Requests.calls[4].url === root.fallbackUrl,
                    "Retry once when the fallback cooldown expires, without retrying ipapi.co");
                // JSON null and blank strings must not coerce to a point at 0,0.
                Requests.calls[4].succeed('{"success":true,"latitude":null,"longitude":"","city":"Invalid"}');
                root.reloadRepeatedly();
                root.check(Requests.calls.length === 5 && Weather.loc === "", "Invalid coordinates must back off without fetching weather");
                console.info("CAELESTIA_WEATHER_FIXTURE_PASS", root.assertions);
                Qt.exit(0);
            } catch (error) {
                console.error("CAELESTIA_WEATHER_FIXTURE_FAIL", error);
                Qt.exit(1);
            }
        }
    }
}
