pragma Singleton
import QtQuick
import Quickshell

// Page-fixture stand-in for the Notifs facade. It exposes only the derived
// status the Nexus Notifications page reads; no backend, helper, history file
// or access request exists behind it.
Singleton {
    property bool bannerReplacementFailed: false
}
