pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Windows
import Caelestia

// Windows localized adapter for the original utils/SysInfo.qml singleton.
// The original reads /etc/os-release, /proc and DMI files, none of which exist
// on Windows. The combined prototype's bar logo (modules/bar/components/
// OsIcon.qml) only consumes isDefaultLogo and osLogo, so this adapter keeps
// the default Caelestia vector logo. The OS name, build, host name and uptime
// are read from the native SystemMonitor, which fills them once it has sampled
// (while a dashboard or the lock screen is shown). Linux-only values stay
// empty rather than guessing.
QtObject {
    readonly property string osName: "Windows"
    readonly property string osPrettyName: SystemMonitor.osName || "Windows"
    readonly property string osBuild: SystemMonitor.osBuild
    readonly property string osId: "windows"
    readonly property list<string> osIdLike: []
    readonly property string osLogo: ""
    readonly property bool isDefaultLogo: true

    // For the lock's fetch card, e.g. "2d 3h 12m"; empty until sampled.
    readonly property string uptime: {
        const total = SystemMonitor.uptimeSeconds;
        if (!(total > 0))
            return "";
        const days = Math.floor(total / 86400);
        const hours = Math.floor(total / 3600) % 24;
        const mins = Math.floor(total / 60) % 60;
        return days > 0 ? `${days}d ${hours}h ${mins}m` : `${hours}h ${mins}m`;
    }
    readonly property string uptimeShort: Math.floor(SystemMonitor.uptimeSeconds / 3600) + "h " + Math.floor(SystemMonitor.uptimeSeconds / 60) % 60 + "m"
    readonly property string user: Quickshell.env("USERNAME")
    readonly property string wm: "DWM"
    readonly property string shell: ""
    // The Caelestia shell build, for the lock's fetch card.
    readonly property string shellVersion: CUtils.version ? `caelestia ${CUtils.version}` : ""
    readonly property string kernel: ""
    readonly property string hostname: SystemMonitor.hostName || Quickshell.env("COMPUTERNAME") || ""
    readonly property string firmware: ""
    readonly property string boardVendor: ""
    readonly property string boardName: ""
    readonly property string device: ""
}
