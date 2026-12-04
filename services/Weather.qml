pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.utils

Singleton {
    id: root

    property string city
    property string loc
    property var cc
    property list<var> forecast
    property list<var> hourlyForecast

    property bool ipLocationPending: false
    property bool citiesLoaded: false
    property string pendingCoords
    property string failedLocation

    readonly property list<string> ipLocationProviders: [
        "https://ipapi.co/json/",
        "https://ipwho.is/?fields=success,message,latitude,longitude,city"
    ]
    readonly property var ipLocationBlockedUntil: new Map()

    readonly property string icon: cc ? Icons.getWeatherIcon(cc.weatherCode) : "cloud_alert"
    readonly property string description: cc ? getWeatherCondition(cc.weatherCode) : Tr.tr("No weather")
    readonly property string temp: formatTemp(cc?.tempC)
    readonly property string feelsLike: formatTemp(cc?.feelsLikeC)
    readonly property int humidity: cc?.humidity ?? 0
    readonly property real windSpeed: cc?.windSpeed ?? 0
    readonly property string sunrise: cc ? Tr.formatDateTime(new Date(cc.sunrise), Units.twelveHourClock ? "h:mm A" : "h:mm") : "--:--"
    readonly property string sunset: cc ? Tr.formatDateTime(new Date(cc.sunset), Units.twelveHourClock ? "h:mm A" : "h:mm") : "--:--"

    readonly property var cachedCities: new Map()

    function formatTemp(temp: var, compact = false): string {
        const unit = GlobalConfig.services.weatherUnits;
        const value = temp !== undefined ? Math.round(Units.toTemperature(temp, unit)) : "--";
        return Units.formatTemp(value, unit, compact);
    }

    function reload(): void {
        const configLocation = GlobalConfig.services.weatherLocation;

        if (configLocation) {
            ipLocationRetryTimer.stop();
            if (configLocation.indexOf(",") !== -1 && !isNaN(parseFloat(configLocation.split(",")[0]))) {
                failedLocation = "";
                loc = configLocation;
                fetchCityFromCoords(configLocation);
            } else if (configLocation !== failedLocation) {
                fetchCoordsFromCity(configLocation);
            }
        } else if ((!loc || timer.elapsed() > 900) && !ipLocationPending) {
            fetchIpLocation();
        }
    }

    function fetchIpLocation(): void {
        const now = Date.now();
        let nextRetry = Infinity;
        for (const url of ipLocationProviders) {
            const blockedUntil = ipLocationBlockedUntil.get(url) ?? 0;
            if (blockedUntil > now) {
                nextRetry = Math.min(nextRetry, blockedUntil);
                continue;
            }

            ipLocationRetryTimer.stop();
            ipLocationPending = true;
            Requests.get(url, (text, metadata) => finishIpLocation(url, text, metadata, false),
                (error, metadata) => finishIpLocation(url, error, metadata, true));
            return;
        }

        if (!ipLocationRetryTimer.running) {
            ipLocationRetryTimer.interval = nextRetry - now;
            ipLocationRetryTimer.start();
        }
    }

    function ipCoordinate(value: var, limit: real): real {
        if (typeof value !== "number" && (typeof value !== "string" || !value.trim()))
            return NaN;
        const number = Number(value);
        return Number.isFinite(number) && Math.abs(number) <= limit ? number : NaN;
    }

    function finishIpLocation(url: string, text: string, metadata: var, requestFailed: bool): void {
        ipLocationPending = false;
        let response;
        try {
            response = JSON.parse(text);
        } catch (error) {
            // On HTTP errors Requests supplies an error string and status, not the body.
        }

        const headers = metadata?.headers;
        const remaining = headers?.["x-rl"];
        const exhausted = remaining !== undefined && Number(remaining) === 0;
        const rateLimited = metadata?.statusCode === 403 || metadata?.statusCode === 429 || response?.error === true
            || /rate[\s_-]*limit/i.test(`${response?.reason ?? ""} ${response?.message ?? ""}`);
        const lat = ipCoordinate(response?.latitude, 90);
        const lon = ipCoordinate(response?.longitude, 180);
        const valid = !requestFailed && !rateLimited && response?.success !== false
            && Number.isFinite(lat) && Number.isFinite(lon);

        if (rateLimited || exhausted) {
            const ttl = Number(headers?.["retry-after"] ?? headers?.["x-ttl"]);
            const seconds = Number.isFinite(ttl) && ttl > 0 ? Math.ceil(ttl) + 1 : 3600;
            ipLocationBlockedUntil.set(url, Date.now() + Math.min(seconds * 1000, 2147483647));
        } else if (!valid) {
            ipLocationBlockedUntil.set(url, Date.now() + 60000);
            console.warn(lc, `IP location lookup failed: ${url}`);
        }

        // An automatic response must not overwrite a location set during the request.
        if (GlobalConfig.services.weatherLocation)
            return;

        if (!valid) {
            fetchIpLocation();
            return;
        }

        city = fixCityName(typeof response.city === "string" ? response.city.trim() : "");
        timer.restart();
        loc = `${lat},${lon}`;
    }

    function fixCityName(cityName: string): string {
        if (!cityName)
            return "";
        const mapping = {
            // Polish
            "Poznan": "Poznań",
            "Wroclaw": "Wrocław",
            "Krakow": "Kraków",
            "Gdansk": "Gdańsk",
            "Lodz": "Łódź",
            "Rzeszow": "Rzeszów",
            "Torun": "Toruń",
            "Bialystok": "Białystok",
            "Czestochowa": "Częstochowa",
            "Plock": "Płock",
            "Ruda Slaska": "Ruda Śląska",
            "Dabrowa Gornicza": "Dąbrowa Górnicza",
            "Elblag": "Elbląg",
            "Gorzow Wielkopolski": "Gorzów Wielkopolski",
            "Zielona Gora": "Zielona Góra",
            "Slupsk": "Słupsk",

            // German
            "Munchen": "München",
            "Koln": "Köln",
            "Dusseldorf": "Düsseldorf",
            "Nurnberg": "Nürnberg",

            // French & Spanish & Portuguese
            "Sao Paulo": "São Paulo",
            "Montreal": "Montréal",
            "Quebec": "Québec",
            "Bogota": "Bogotá",
            "Medellin": "Medellín",
            "Cordoba": "Córdoba",

            // Turkish
            "Istanbul": "İstanbul",
            "Izmir": "İzmir",

            // Scandinavian & others
            "Malmo": "Malmö",
            "Goteborg": "Göteborg",
            "Zurich": "Zürich",
            "Geneve": "Genève"
        };
        return mapping[cityName] || cityName;
    }

    function cacheCity(coords: string, cityName: string): void {
        cachedCities.set(coords, cityName);
        citiesSaveTimer.restart();
    }

    function fetchCityFromCoords(coords: string): void {
        if (cachedCities.has(coords)) {
            city = cachedCities.get(coords);
            return;
        }

        // Defer until cache is loaded
        if (!citiesLoaded) {
            pendingCoords = coords;
            return;
        }

        const [lat, lon] = coords.split(",").map(s => s.trim());
        const lang = Tr.locale.name.split("_")[0] || "en";

        const nominatimUrl = `https://nominatim.openstreetmap.org/reverse?lat=${lat}&lon=${lon}&format=geocodejson&accept-language=${lang}`;
        const nominatimHeaders = {
            "User-Agent": `caelestia-shell/${CUtils.version} (+https://github.com/caelestia-dots/shell)`
        };

        Requests.get(nominatimUrl, text => {
            let geo;
            try {
                geo = JSON.parse(text).features?.[0]?.properties.geocoding;
            } catch (error) {
                console.warn(lc, `Unable to parse response from nominatim: ${error}`);
                city = Tr.trCtx("Unknown city", "weather location unavailable");
                return;
            }

            if (geo) {
                const geoCity = geo.type === "city" ? geo.name : geo.city;
                if (geoCity) {
                    city = fixCityName(geoCity);
                    cacheCity(coords, city);
                    return;
                }
            }

            console.warn(lc, "No locality in nominatim response");
            city = Tr.trCtx("Unknown city", "weather location unavailable");
        }, error => {
            console.warn(lc, `Nominatim request failed: ${error}`);
            city = Tr.trCtx("Unknown city", "weather location unavailable");
        }, nominatimHeaders);
    }

    function markCityLookupFailed(cityName: string, reason: string): void {
        console.warn(lc, `Configured weather location geocoding failed: ${reason}`);
        failedLocation = cityName;
        loc = "";
        cc = null;
        forecast = [];
        hourlyForecast = [];
        city = Tr.trCtx("Unknown city", "weather location unavailable");
        cityRetryTimer.restart();
    }

    function fetchCoordsFromCity(cityName: string): void {
        const lang = Tr.locale.name.split("_")[0] || "en";
        const url = `https://geocoding-api.open-meteo.com/v1/search?name=${encodeURIComponent(cityName)}&count=1&language=${lang}&format=json`;

        Requests.get(url, text => {
            if (GlobalConfig.services.weatherLocation !== cityName)
                return;
            let json;
            try {
                json = JSON.parse(text);
            } catch (error) {
                markCityLookupFailed(cityName, `invalid JSON (${error})`);
                return;
            }
            const result = json?.results?.[0];
            const lat = Number(result?.latitude);
            const lon = Number(result?.longitude);
            if (result && Number.isFinite(lat) && Number.isFinite(lon)) {
                failedLocation = "";
                cityRetryTimer.stop();
                loc = `${lat},${lon}`;
                city = fixCityName(result.name ?? cityName);
            } else {
                markCityLookupFailed(cityName, "no matching city");
            }
        }, error => {
            if (GlobalConfig.services.weatherLocation !== cityName)
                return;
            markCityLookupFailed(cityName, String(error));
        });
    }

    function fetchWeatherData(): void {
        const requestedLoc = loc;
        const url = getWeatherUrl();
        if (url === "")
            return;

        Requests.get(url, text => {
            if (!loc || loc !== requestedLoc)
                return;
            let json;
            try {
                json = JSON.parse(text);
            } catch (error) {
                console.warn(lc, `Unable to parse weather forecast response: ${error}`);
                return;
            }
            if (!json?.current || !json?.daily || !json?.hourly)
                return;

            cc = {
                weatherCode: json.current.weather_code,
                tempC: json.current.temperature_2m,
                feelsLikeC: json.current.apparent_temperature,
                humidity: json.current.relative_humidity_2m,
                windSpeed: json.current.wind_speed_10m,
                isDay: json.current.is_day,
                sunrise: json.daily.sunrise[0].replace("T", " "),
                sunset: json.daily.sunset[0].replace("T", " ")
            };

            const forecastList = [];
            for (let i = 0; i < json.daily.time.length; i++)
                forecastList.push({
                    date: json.daily.time[i].replace(/-/g, "/"),
                    maxTempC: json.daily.temperature_2m_max[i],
                    minTempC: json.daily.temperature_2m_min[i],
                    weatherCode: json.daily.weather_code[i],
                    icon: Icons.getWeatherIcon(json.daily.weather_code[i])
                });
            forecast = forecastList;

            const hourlyList = [];
            const now = new Date();
            for (let i = 0; i < json.hourly.time.length; i++) {
                const time = new Date(json.hourly.time[i].replace("T", " "));

                if (time < now)
                    continue;

                hourlyList.push({
                    timestamp: json.hourly.time[i],
                    hour: time.getHours(),
                    tempC: Math.round(json.hourly.temperature_2m[i]),
                    precipChance: json.hourly.precipitation_probability[i],
                    weatherCode: json.hourly.weather_code[i],
                    icon: Icons.getWeatherIcon(json.hourly.weather_code[i])
                });
            }
            hourlyForecast = hourlyList;
        });
    }

    function getWeatherUrl(): string {
        if (!loc || loc.indexOf(",") === -1)
            return "";

        const [lat, lon] = loc.split(",").map(s => s.trim());
        const baseUrl = "https://api.open-meteo.com/v1/forecast";
        const params = ["latitude=" + lat, "longitude=" + lon, "hourly=weather_code,temperature_2m,precipitation_probability", "daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset", "current=temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m", "timezone=auto", "forecast_days=7"];

        return baseUrl + "?" + params.join("&");
    }

    function getWeatherCondition(code: string): string {
        const conditions = {
            "0": Tr.tr("Clear"),
            "1": Tr.tr("Clear"),
            "2": Tr.tr("Partly cloudy"),
            "3": Tr.tr("Overcast"),
            "45": Tr.tr("Fog"),
            "48": Tr.tr("Fog"),
            "51": Tr.tr("Drizzle"),
            "53": Tr.tr("Drizzle"),
            "55": Tr.tr("Drizzle"),
            "56": Tr.tr("Freezing drizzle"),
            "57": Tr.tr("Freezing drizzle"),
            "61": Tr.tr("Light rain"),
            "63": Tr.tr("Rain"),
            "65": Tr.tr("Heavy rain"),
            "66": Tr.tr("Light rain"),
            "67": Tr.tr("Heavy rain"),
            "71": Tr.tr("Light snow"),
            "73": Tr.tr("Snow"),
            "75": Tr.tr("Heavy snow"),
            "77": Tr.tr("Snow"),
            "80": Tr.tr("Light rain"),
            "81": Tr.tr("Rain"),
            "82": Tr.tr("Heavy rain"),
            "85": Tr.tr("Light snow showers"),
            "86": Tr.tr("Heavy snow showers"),
            "95": Tr.tr("Thunderstorm"),
            "96": Tr.tr("Thunderstorm with hail"),
            "99": Tr.tr("Thunderstorm with hail")
        };
        return conditions[code] || Tr.trCtx("Unknown", "weather condition");
    }

    onLocChanged: fetchWeatherData()
    onCitiesLoadedChanged: {
        if (!citiesLoaded || !pendingCoords)
            return;

        const coords = pendingCoords;
        pendingCoords = "";
        fetchCityFromCoords(coords);
    }

    Connections {
        function onWeatherLocationChanged(): void {
            if (GlobalConfig.services.weatherLocation !== root.failedLocation) {
                root.failedLocation = "";
                cityRetryTimer.stop();
            }
            root.reload();
        }

        target: GlobalConfig.services
    }

    Timer {
        interval: 3600000 // 1 hour
        running: true
        repeat: true
        onTriggered: fetchWeatherData()
    }

    Timer {
        id: ipLocationRetryTimer

        repeat: false

        onTriggered: root.reload()
    }

    Timer {
        id: cityRetryTimer

        interval: 600000 // 10 minutes
        repeat: false

        onTriggered: {
            root.failedLocation = "";
            root.reload();
        }
    }

    Timer {
        id: citiesSaveTimer

        interval: 1000
        onTriggered: {
            if (!root.citiesLoaded)
                return;

            const data = {};
            root.cachedCities.forEach((cityName, coords) => data[coords] = cityName);
            citiesStorage.setText(JSON.stringify(data));
        }
    }

    ElapsedTimer {
        id: timer
    }

    FileView {
        id: citiesStorage

        printErrors: false
        path: `${Paths.cache}/cities.json`
        onLoaded: {
            try {
                const data = JSON.parse(text());
                for (const [coords, cityName] of Object.entries(data))
                    if (!root.cachedCities.has(coords))
                        root.cachedCities.set(coords, cityName);
            } catch (error) {
                console.warn(lc, `Unable to parse cached cities: ${error}`);
            }

            root.citiesLoaded = true;
        }
        onLoadFailed: err => {
            root.citiesLoaded = true;
            if (err === FileViewError.FileNotFound)
                Qt.callLater(() => setText("{}"));
            else
                console.warn(lc, `Unable to load cached cities: ${err}`);
        }
    }

    LoggingCategory {
        id: lc

        name: "caelestia.qml.services.weather"
        defaultLogLevel: LoggingCategory.Info
    }
}
