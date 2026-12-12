import QtQuick

// Offscreen fixture stand-in for services/NativeNetworkBackend.qml. Staged over
// the production facade so the real Nmcli loader resolves it: no Quickshell
// Windows module, WLAN handle, radio, Windows Settings or credential is touched.
// Every write is only counted, and the radio answer is scripted by the test.
QtObject {
    readonly property bool isWifiRadioFake: true

    property bool initialized: true
    property string nativeError: ""
    property bool wifiAdapterPresent: true
    property bool wifiRadioOn: false
    property bool wifiScanning: false
    property int wifiSnapshot: 0
    property bool wifiConnecting: false
    property string wifiConnectingSsid: ""
    property string activeSsid: ""
    property string activeBssid: ""
    property int activeSignalQuality: 0
    property string activeSecurity: ""
    property string wifiStatus: "disabled"
    property bool needsLocationPermission: false
    property bool hasInternet: false
    property bool ethernetConnected: false
    property var networks: ({ values: [] })
    readonly property bool selectionIdentityAvailable: false

    signal connectResult(string ssid, bool success, string reason)
    signal connectResultById(string selectionId, string ssid, bool success, string reason)

    // false models an older runtime without Network.requestWifiRadioEnabled.
    property bool nativeRequestPresent: true
    property var radioAnswer: ({ status: "accepted", reason: "" })
    property bool appliesOnAccept: false
    property int radioRequests: 0
    property int radioSetterCalls: 0
    property int wifiSettingsCalls: 0
    property int locationSettingsCalls: 0
    property int writes: 0

    function supportsWifiRadioRequest(): bool {
        return nativeRequestPresent;
    }
    function requestWifiRadioEnabled(enabled): var {
        radioRequests++;
        if (appliesOnAccept && radioAnswer?.status === "accepted")
            wifiRadioOn = enabled === true;
        return radioAnswer;
    }
    function setWifiRadioEnabled(enabled): void { radioSetterCalls++; }
    function setWifiListVisible(visible): void {}
    function scanWifiNetworks(): void { writes++; }
    function connectToNetwork(ssid, password): void { writes++; }
    function disconnectActive(): void { writes++; }
    function forgetNetwork(ssid): void { writes++; }
    function openWifiSettings(): void { wifiSettingsCalls++; }
    function openLocationSettings(): void { locationSettingsCalls++; }
}
