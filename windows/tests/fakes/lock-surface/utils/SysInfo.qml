pragma Singleton

import QtQuick

// Lock surface fixture double for SysInfo. Fixed values keep the renders free
// of the test machine's host and account names.
QtObject {
    property string osName: "Windows"
    property string osPrettyName: "Windows 11 Pro"
    property string osBuild: "26300.7309"
    property string osId: "windows"
    property list<string> osIdLike: []
    property string osLogo: ""
    property bool isDefaultLogo: true
    property string uptime: "3h 12m"
    property string uptimeShort: "3h 12m"
    property string user: "caelestia"
    property string wm: "DWM"
    property string shell: ""
    property string shellVersion: "caelestia 0.7.62"
    property string kernel: ""
    property string hostname: "caelestia-pc"
    property string firmware: ""
    property string boardVendor: ""
    property string boardName: ""
    property string device: ""
}
