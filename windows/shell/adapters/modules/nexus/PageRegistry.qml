pragma Singleton

import QtQuick
import Caelestia.I18n

QtObject {
    id: root

    // Pages for the nav list and search. `keywords` are extra search words for
    // the page itself; individual settings come from SearchIndex.js, which
    // windows/scripts/nexus-search-index.js derives from the page sources.
    readonly property list<var> pages: [
        // Appearance
        {
            label: Tr.tr("Wallpaper & style"),
            icon: "palette",
            description: Tr.tr("Wallpaper, colours, theme"),
            keywords: Tr.tr("Background, Wallpaper Engine, displays, monitor, dark mode, light mode, colors"),
            category: "appearance"
        },

        // Connectivity
        // TODO
        // {
        //     label: Tr.tr("Display"),
        //     icon: "monitor",
        //     description: Tr.tr("Output configuration"),
        //     category: "connectivity"
        // },
        {
            label: Tr.tr("Network"),
            icon: "wifi",
            description: Tr.tr("Wi-Fi, ethernet, VPN"),
            keywords: Tr.tr("Internet, wireless, WLAN"),
            category: "connectivity"
        },
        {
            label: Tr.tr("Connected devices"),
            icon: "devices_other",
            description: Tr.tr("Bluetooth, pairing"),
            keywords: Tr.tr("Wireless devices, headphones, pair device"),
            category: "connectivity",
            noFill: true
        },
        {
            label: Tr.tr("Audio"),
            icon: "volume_up",
            description: Tr.tr("App volumes, sound devices"),
            keywords: Tr.tr("Sound, speakers, microphone, volume"),
            category: "connectivity"
        },

        // System
        {
            label: Tr.tr("Updates"),
            icon: "update",
            description: Tr.tr("Installed versions, rollback"),
            keywords: Tr.tr("Update, upgrade, version, release"),
            category: "system"
        },
        {
            label: Tr.tr("Plugins"),
            icon: "extension",
            hidden: true, // Keep the reserved page index until a plugin manager exists.
            category: "system"
        },

        // Shell
        {
            label: Tr.tr("Panels"),
            icon: "dock_to_bottom",
            description: Tr.tr("Dashboard, taskbar, launcher, sidebar"),
            keywords: Tr.tr("Bar, panel, Start menu"),
            category: "shell"
        },
        // Windows: window management page
        {
            label: Tr.tr("Window management"),
            icon: "view_quilt",
            description: Tr.tr("Tiling, layouts, gaps, focus"),
            keywords: Tr.tr("Windows surfaces, snap, file manager, shortcuts"),
            category: "shell"
        },
        {
            label: Tr.tr("Apps"),
            icon: "apps",
            description: Tr.tr("Default apps, favourites, hidden apps"),
            keywords: Tr.tr("Applications, programs, favorites"),
            category: "shell"
        },
        {
            label: Tr.tr("Services"),
            icon: "build",
            description: Tr.tr("Notifications, media, Windows session"),
            keywords: Tr.tr("Alerts, admin helper, media player"),
            category: "shell"
        },
        {
            label: Tr.tr("Language & region"),
            icon: "globe",
            description: Tr.tr("Language, units, time format"),
            keywords: Tr.tr("Locale, clock, temperature"),
            category: "shell"
        },

        // About
        {
            label: Tr.tr("About"),
            icon: "info",
            description: Tr.tr("System information, credits"),
            keywords: Tr.tr("Version, hostname, device"),
            category: "about"
        },
    ]
}
