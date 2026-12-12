import QtQuick
import qs.services

// Windows combined host wiring for the original network popout, matching the
// bounded network prototype host. The read-only facade refuses every radio,
// connect, disconnect and forget request and never requests a scan, so the
// original list stays a read-only observation and the password dialog is
// unreachable. Open settings follows the audio popout: the Windows popout
// Wrapper routes detachRequested("network") to Nexus Network for both the
// wireless and the wired view.
//
// With controls on, the facade's last result is the popout's only feedback
// line: a denied radio request shows in the error colour, an accepted one stays
// neutral, and the switch follows the observed radio state, not the click.
NetworkContent {
    view: Nmcli.activeEthernet ? "ethernet" : "wireless"
    controlsEnabled: Nmcli.controlsEnabled
    nativeConnect: true
    onConnectRequested: accessPoint => Nmcli.connectToAccessPoint(accessPoint)
    nativeConnectingSsid: Nmcli.connectingSsid
    ethernetControlAvailable: Nmcli.ethernetControlSupported
    settingsEnabled: true
    wifiToggleFollowsObservation: true
    statusText: Nmcli.resultText.length > 0
        ? Nmcli.resultText : (Nmcli.listHidden ? Nmcli.reason : "")
    statusIsError: Nmcli.resultText.length > 0 && Nmcli.resultFailed
}
