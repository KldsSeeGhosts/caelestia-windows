.pragma library

// Light, Dark and Auto theme, and the colour style, for the Windows shell.
//
// Settings live in GlobalConfig.windows.colours:
//   mode:   "light" | "dark" | "auto"
//   source: "sun" | "schedule" | "windows" | "wallpaper"   (what Auto follows)
//   light:  "HH:MM"   start of light, for "schedule" and as the "sun" fallback
//   dark:   "HH:MM"   start of dark
//   style:  "faithful" | "material"
//   perDisplay: true | false   each display's shell takes its own wallpaper's colours
//
// A profile without these keeps today's behaviour: Auto that follows the
// wallpaper, which is the smart scheme's brightness check, and the Faithful
// style, which falls back to Material when a palette carries no Faithful roles.
//
// desiredMode() returns "light" or "dark" when the shell decides the mode,
// and "" when the wallpaper (smart scheme) decides it.

var MODES = ["light", "dark", "auto"];
var SOURCES = ["sun", "schedule", "windows", "wallpaper"];
var STYLES = ["faithful", "material"];
var DEFAULT_LIGHT = "07:00";
var DEFAULT_DARK = "19:00";

function parseTime(value, fallback) {
    var match = /^(\d{1,2}):(\d{2})$/.exec(String(value === undefined || value === null ? "" : value).trim());
    if (match) {
        var hours = Number(match[1]);
        var minutes = Number(match[2]);
        if (hours < 24 && minutes < 60)
            return hours * 60 + minutes;
    }
    return fallback === undefined ? null : parseTime(fallback);
}

function formatTime(minutes) {
    var total = ((Math.round(minutes) % 1440) + 1440) % 1440;
    var hours = Math.floor(total / 60);
    var rest = total % 60;
    return (hours < 10 ? "0" : "") + hours + ":" + (rest < 10 ? "0" : "") + rest;
}

function settings(raw) {
    var value = raw && typeof raw === "object" ? raw : {};
    return {
        mode: MODES.indexOf(value.mode) >= 0 ? value.mode : "auto",
        source: SOURCES.indexOf(value.source) >= 0 ? value.source : "wallpaper",
        light: parseTime(value.light, DEFAULT_LIGHT),
        dark: parseTime(value.dark, DEFAULT_DARK),
        style: STYLES.indexOf(value.style) >= 0 ? value.style : "faithful",
        perDisplay: value.perDisplay === true
    };
}

// A copy of the colours settings with one key changed, for a whole-map write.
function withSetting(raw, key, value) {
    var next = {};
    var source = raw && typeof raw === "object" ? raw : {};
    for (var name in source)
        next[name] = source[name];
    next[key] = value;
    return next;
}

function minutesOfDay(date) {
    return date.getHours() * 60 + date.getMinutes() + date.getSeconds() / 60;
}

// Light from `light` until `dark`, across midnight when light starts later.
// Equal times mean light all day.
function inLightWindow(now, light, dark) {
    if (light === dark)
        return true;
    return light < dark ? now >= light && now < dark : now >= light || now < dark;
}

function parseLocation(value) {
    var parts = String(value === undefined || value === null ? "" : value).split(",");
    if (parts.length !== 2)
        return null;
    var lat = Number(parts[0]);
    var lon = Number(parts[1]);
    if (!isFinite(lat) || !isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180)
        return null;
    return { lat: lat, lon: lon };
}

// Sunrise and sunset for the calendar day of `date`, in that machine's local
// minutes, from the NOAA approximation (within a few minutes below the polar
// circles). Returns {polar: "light"|"dark"} when the sun does not cross the
// horizon that day, and null without a location.
function sunTimes(date, location) {
    if (!location)
        return null;
    var rad = Math.PI / 180;
    var startOfYear = Date.UTC(date.getFullYear(), 0, 1);
    var day = Math.floor((Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()) - startOfYear) / 86400000);
    var gamma = 2 * Math.PI / 365 * day;
    var equation = 229.18 * (0.000075 + 0.001868 * Math.cos(gamma) - 0.032077 * Math.sin(gamma)
        - 0.014615 * Math.cos(2 * gamma) - 0.040849 * Math.sin(2 * gamma));
    var declination = 0.006918 - 0.399912 * Math.cos(gamma) + 0.070257 * Math.sin(gamma)
        - 0.006758 * Math.cos(2 * gamma) + 0.000907 * Math.sin(2 * gamma)
        - 0.002697 * Math.cos(3 * gamma) + 0.00148 * Math.sin(3 * gamma);
    var lat = location.lat * rad;
    var cosHour = Math.cos(90.833 * rad) / (Math.cos(lat) * Math.cos(declination)) - Math.tan(lat) * Math.tan(declination);
    if (cosHour > 1)
        return { polar: "dark" };
    if (cosHour < -1)
        return { polar: "light" };
    var hourAngle = Math.acos(cosHour) / rad;
    var noonUtc = 720 - 4 * location.lon - equation;
    // Minutes after UTC midnight of that date, moved to local minutes with the
    // machine's offset on that date.
    var midnight = new Date(date.getFullYear(), date.getMonth(), date.getDate());
    var offset = -midnight.getTimezoneOffset();
    return {
        sunrise: noonUtc - 4 * hourAngle + offset,
        sunset: noonUtc + 4 * hourAngle + offset
    };
}

// Context: {location: {lat, lon} | null, windowsScheme: 0 unknown | 1 light | 2 dark}.
function desiredMode(config, now, context) {
    var value = config || settings(null);
    if (value.mode === "light" || value.mode === "dark")
        return value.mode;
    var ctx = context || {};
    if (value.source === "wallpaper")
        return "";
    if (value.source === "windows")
        return ctx.windowsScheme === 2 ? "dark" : ctx.windowsScheme === 1 ? "light" : "";
    var window = lightWindow(value, now, ctx);
    if (window.polar)
        return window.polar;
    return inLightWindow(minutesOfDay(now), window.light, window.dark) ? "light" : "dark";
}

// The light window Auto uses today: {light, dark} in local minutes, or
// {polar}. "sun" without a location uses the set times.
function lightWindow(config, now, context) {
    var value = config || settings(null);
    if (value.source === "sun") {
        var sun = sunTimes(now, context ? context.location : null);
        if (sun && sun.polar)
            return { polar: sun.polar, fromSun: true };
        if (sun)
            return { light: sun.sunrise, dark: sun.sunset, fromSun: true };
    }
    return { light: value.light, dark: value.dark, fromSun: false };
}
