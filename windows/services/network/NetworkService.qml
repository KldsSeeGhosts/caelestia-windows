import QtQuick

// Windows adaptation of the bounded state of services/Nmcli.qml. This object
// imports no Quickshell or native module and runs no process: it projects the
// pinned Windows backend's connectivity/WLAN state, exposes the explicit
// Windows states, and gates every mutating request behind the separate controls
// opt-in. Backends may be injected in tests.
//
// The backend reports when WLAN initialization settled and why it failed: a
// failed open, interface enumeration or notification subscription is published
// as an error, while a successful open with an empty interface list is "no
// adapter" (native backend; the facade keeps a bounded fallback for older
// pins). Construction starts connectivity and WLAN observation after the first
// frame, and a successful WLAN open performs one available-network query even
// while the list is hidden. A denied refresh is the only thing that can clear
// the native denial flag, so reopening the visible list arms one retry; a
// denied result stops the timer and nothing retries until the list is reopened
// again. This adapter distinguishes what it observes from what it can only
// request:
//   - initialized is the native WLAN initialization result;
//   - nativeError carries a refused subscription or failed open, so it is never
//     presented as a ready or no-adapter state;
//   - connect has a real result signal (wifiConnectResult); newer runtimes
//     answer a radio request synchronously with accepted or denied, which is
//     still not proof the radio changed; disconnect, forget, scan and the older
//     radio setter have no result. Requests without a result are never
//     reported applied.
//
// There is deliberately no password argument or credential store here. A
// secured network without a saved Windows profile is not connected by this
// slice; Windows Settings owns that credential prompt.
QtObject {
    id: root

    // The injected backend is the NativeNetworkBackend facade (or a test fake)
    // exposing initialized, nativeError, wifiAdapterPresent, wifiRadioOn, wifiScanning, wifiSnapshot,
    // wifiConnecting, wifiConnectingSsid, activeSsid, activeBssid,
    // activeSignalQuality, activeSecurity, wifiStatus, hasInternet,
    // needsLocationPermission, ethernetConnected, networks (.values),
    // setWifiListVisible(), scanWifiNetworks(), connectToNetwork(ssid, ""),
    // optional selectionIdentityAvailable and ID-based connect/forget methods,
    // disconnectActive(), forgetNetwork(ssid), setWifiRadioEnabled(),
    // optional requestWifiRadioEnabled() with supportsWifiRadioRequest(),
    // openWifiSettings(), openLocationSettings() and the
    // connectResult(ssid, success, reason) signal.
    property var backend: null
    property bool enabled: false
    property bool controlsEnabled: false

    // A loader can supply a known component failure. Native status is observed
    // through the backend contract instead.
    property string backendError: ""

    // Bounded lifecycle flag supplied by the native wrapper. A truthy
    // non-boolean is not accepted.
    readonly property bool nativeInitialized: enabled && !backendError && backend !== null
        && backend.initialized === true

    // A failed initialization leaves the adapter unusable even when the driver
    // still reports one, so capability flags require a reported error to be
    // absent as well.
    readonly property string nativeError: {
        const error = root.backend?.nativeError;
        return typeof error === "string" ? error : "";
    }
    readonly property bool adapterPresent: nativeInitialized && nativeError === ""
        && backend.wifiAdapterPresent === true
    readonly property bool radioOn: adapterPresent && backend.wifiRadioOn === true
    readonly property bool locationDenied: nativeInitialized && backend.needsLocationPermission === true

    // A denied current-connection query returns before writing state
    // (NetworkWifiBackend::refreshCurrentConnection), so a previous SSID can survive. While
    // location is denied the adapter reports no current connection rather than
    // repeating an unverifiable value.
    readonly property string activeSsid: {
        if (!radioOn || locationDenied)
            return "";

        const ssid = backend?.activeSsid;
        return typeof ssid === "string" ? ssid : "";
    }
    readonly property string activeBssid: {
        if (!radioOn || locationDenied)
            return "";
        const bssid = backend?.activeBssid;
        return typeof bssid === "string" ? bssid : "";
    }
    readonly property int activeSignalQuality: {
        if (!radioOn || locationDenied)
            return 0;
        const quality = backend?.activeSignalQuality;
        return Number.isFinite(quality) ? Math.max(0, Math.min(100, Math.round(quality))) : 0;
    }
    readonly property string activeSecurity: {
        if (!radioOn || locationDenied)
            return "";
        const security = backend?.activeSecurity;
        return typeof security === "string" ? security : "";
    }

    readonly property bool hasInternet: nativeInitialized && backend.hasInternet === true
    readonly property bool limited: activeSsid !== "" && !hasInternet
    readonly property string wifiStatus: {
        if (!nativeInitialized)
            return "";
        const status = backend.wifiStatus;
        return typeof status === "string" ? status : "";
    }

    readonly property bool scanning: nativeInitialized && backend.wifiScanning === true
    readonly property bool connecting: nativeInitialized && backend.wifiConnecting === true
    readonly property string connectingSsid: {
        if (!connecting)
            return "";
        const ssid = backend?.wifiConnectingSsid;
        return typeof ssid === "string" ? ssid : "";
    }

    // Eight explicit states. "initializing" waits for the backend's
    // initialization result; "unavailable" is a component load failure or a
    // native WLAN initialization error. The remaining order is adapter,
    // location, radio, connection, so a denied list is never presented as a
    // connected or disconnected observation.
    readonly property string status: {
        if (!enabled)
            return "disabled";
        if (backendError)
            return "unavailable";
        if (nativeError !== "")
            return "unavailable";
        if (!nativeInitialized)
            return "initializing";
        if (!adapterPresent)
            return "no-adapter";
        if (locationDenied)
            return "location-denied";
        if (!radioOn)
            return "radio-off";
        if (connecting)
            return "connecting";
        if (activeSsid !== "")
            return "connected";
        return "disconnected";
    }

    // Lists are only truthful while the adapter, radio and location permission
    // allow a WLAN query. Windows hides nearby networks without location
    // permission, and a radio-off list would only be a stale snapshot.
    readonly property bool listAvailable: status === "connected" || status === "connecting"
        || status === "disconnected"
    readonly property bool listHidden: enabled && !listAvailable

    readonly property string reason: {
        switch (root.status) {
        case "disabled":
            return "Windows network is disabled.";
        case "unavailable":
            return root.backendError || root.nativeError;
        case "initializing":
            return "Waiting for the Windows network backend to report adapter and radio state.";
        case "no-adapter":
            return "No Wi-Fi interface was reported by Windows. Wired status is still observed.";
        case "location-denied":
            return "Windows location permission is required to list Wi-Fi networks. The network list stays hidden.";
        case "radio-off":
            return "Wi-Fi is turned off.";
        case "connecting":
            return "Connecting to " + (root.connectingSsid || "a network") + "...";
        case "connected":
            return "Connected to " + root.activeSsid + (root.limited ? " without internet access." : ".");
        default:
            return "Wi-Fi is on; no network is connected.";
        }
    }

    // The visible AP projection. Only object entries with a non-empty string
    // SSID are accepted; the array identity changes only when list membership
    // or an SSID changes, so per-AP signal updates do not rebuild the repeater.
    readonly property var networkSources: {
        if (!root.listAvailable)
            return [];

        const values = root.backend?.networks?.values;
        if (!Array.isArray(values))
            return [];

        const list = [];
        for (let i = 0; i < values.length; i++) {
            const value = values[i];
            if (!value || typeof value !== "object")
                continue;
            const ssid = value.ssid;
            if (typeof ssid !== "string" || ssid.length === 0)
                continue;
            list.push(value);
        }
        return list;
    }
    readonly property int networkCount: networkSources.length
    readonly property var activeSource: networkSources.find(network => network.active === true) ?? null

    // The native completed-refresh generation: each value is one finished
    // available-network query whose rows the backend already reconciled into
    // `networks`. A refresh that found the same rows still advances it, which is
    // what lets a consumer confirm that a missing row stays missing.
    readonly property int backendSnapshot: Number.isFinite(root.backend?.wifiSnapshot)
        ? root.backend.wifiSnapshot : 0

    // The generation consumers may act on. It advances only after derived
    // wrapper objects are rebuilt, so a consumer that reads `networks` from this
    // property's change handler sees that refresh's rows. Nmcli supplies the
    // rebuild step; a bare service follows the backend directly.
    property var snapshotReconciler: null
    property int networkSnapshot: 0

    function publishSnapshot(): void {
        root.networkSnapshot = root.backendSnapshot;
    }

    onBackendSnapshotChanged: {
        if (root.snapshotReconciler)
            root.snapshotReconciler();
        else
            root.publishSnapshot();
    }

    readonly property bool ethernetConnected: nativeInitialized && backend.ethernetConnected === true
    // The pinned backend exposes only a connected flag for wired networking: no
    // adapter list, link speed, usage, address or saved-connection details
    // (network.hpp:27-41 keeps Ethernet to two booleans). Controls and advanced
    // configuration are therefore unavailable rather than approximated.
    readonly property bool ethernetControlSupported: false
    readonly property bool ethernetConfigSupported: false
    readonly property var ethernetSources: root.ethernetConnected ? [{
        iface: "",
        type: "ethernet",
        state: "connected",
        connection: "",
        connected: true,
        ipAddress: "",
        gateway: "",
        dns: [],
        subnet: "",
        macAddress: "",
        speed: ""
    }] : []
    readonly property int ethernetDeviceCount: ethernetSources.length
    readonly property var activeEthernetSource: root.ethernetConnected ? root.ethernetSources[0] : null

    // Explicit command feedback. A request is not a result: verified is true
    // only when a native signal reported the outcome (connect), while radio,
    // disconnect and forget stay requested/unverified.
    property var lastResult: null
    property int resultSequence: 0
    property int commandsSent: 0
    property int scansRequested: 0
    property string pendingSsid: ""
    property string pendingSelectionId: ""
    readonly property bool selectionIdentityAvailable: root.backend?.selectionIdentityAvailable === true

    readonly property string resultText: lastResult?.text ?? ""
    readonly property string resultKind: lastResult?.kind ?? ""
    readonly property string resultSsid: lastResult?.ssid ?? ""
    readonly property bool resultVerified: lastResult?.verified === true
    readonly property bool resultRequested: lastResult?.requested === true
    readonly property bool resultSucceeded: lastResult?.success === true
    // Only an explicit false is a failure. An unverified request (success
    // unknown) is neutral, so consumers must not use !resultSucceeded for errors.
    readonly property bool resultFailed: lastResult?.success === false

    // List visibility is caller intent. The backend starts its eight-second
    // scan timer only through setWifiListVisible(true) (network.cpp:71-82), so
    // this adapter never asks for a scan or a visibility refresh while hidden.
    // Callers register an owner instead of writing this bool: several Nexus
    // windows (and their sub-pages) can be open at once, and closing one must
    // not stop another one's scans.
    property bool listVisible: false
    property var listVisibilityOwners: []

    // Tracks the last visibility written to the current backend so a loader
    // swap or a state change does not repeat an identical request.
    property bool backendListVisible: false

    // One denied-refresh probe per list open. setWifiListVisible(true) runs the
    // query that can clear needsLocationPermission; while denied, listAvailable
    // is false and the normal visibility rule would never send it. The probe is
    // consumed before the native call and a still-denied result immediately
    // writes false, so it cannot become a denied-state scan loop.
    property bool locationRetryPending: false

    onBackendChanged: {
        root.backendListVisible = false;
        root.locationRetryPending = false;
        root._applyListVisibility();
    }

    function _result(kind, ssid, requested, verified, success, reason, text): void {
        root.resultSequence++;
        root.lastResult = {
            kind: kind,
            ssid: ssid ?? "",
            requested: requested === true,
            verified: verified === true,
            success: success === true ? true : (success === false ? false : null),
            reason: reason ?? "",
            text: text ?? "",
            sequence: root.resultSequence
        };
    }

    function _refusalText(action): string {
        if (!root.enabled)
            return action + " is unavailable because Windows network is disabled.";
        if (root.backendError)
            return action + " is unavailable: " + root.backendError;
        if (root.nativeError !== "")
            return action + " is unavailable: " + root.nativeError;
        if (root.backend === null || root.backend.initialized !== true)
            return action + " is unavailable while the Windows network backend initializes.";
        switch (root.status) {
        case "no-adapter":
            return action + " is unavailable: no Wi-Fi adapter was reported.";
        case "location-denied":
            return action + " is unavailable until Windows location permission is granted.";
        case "radio-off":
            return action + " is unavailable while Wi-Fi is off.";
        default:
            return action + " is unavailable.";
        }
    }

    function _refuse(action): void {
        root._result("refused", "", false, true, false, "controls-disabled",
            root.controlsEnabled ? root._refusalText(action) : action
            + " is disabled for read-only observation.");
    }

    function connectReasonText(reason): string {
        switch (reason) {
        case "auth":
            return "authentication failed";
        case "other":
            return "Windows reported an unspecified failure";
        default:
            return typeof reason === "string" && reason.length > 0 ? reason : "no reason reported";
        }
    }

    function findNetwork(ssid): var {
        if (typeof ssid !== "string" || ssid.length === 0)
            return null;
        const matches = root.networkSources.filter(network => network.ssid === ssid);
        return matches.length === 1 ? matches[0] : null;
    }

    function hasSavedProfile(ssid): bool {
        return root.findNetwork(ssid)?.hasProfile === true;
    }

    function isKnownSource(source): bool {
        return !!source && root.networkSources.indexOf(source) >= 0;
    }

    // Radio requests. Newer runtimes expose
    // Network.requestWifiRadioEnabled(bool), which never opens Windows and
    // synchronously returns {status: "accepted", reason: ""} or
    // {status: "denied", reason: "no-adapter" | "access-denied" | "request-failed"}.
    // The route is chosen when the request is dispatched; only a backend without
    // that method uses the older setWifiRadioEnabled(), which may open Windows
    // Settings on failure and has no result. Exactly one native call is made per
    // request: a denied, malformed or thrown result is reported, never retried
    // and never followed by the older setter or by Windows Settings.
    //
    // "accepted" only means Windows took the request. wifiRadioOn stays the
    // authority, so an accepted request is unverified (success unknown), while a
    // denied, malformed or thrown request is a failure (success false).
    readonly property var radioDeniedReasons: ["no-adapter", "access-denied", "request-failed"]

    function radioDenialText(action, reason): string {
        switch (reason) {
        case "no-adapter":
            return action + " failed: Windows reported no Wi-Fi adapter. Check the adapter in Windows Wi-Fi settings.";
        case "access-denied":
            return action + " failed: Windows denied access to the Wi-Fi radio. Change it in Windows Wi-Fi settings.";
        case "malformed":
            return action + " failed: Windows returned an unrecognised answer. Check Windows Wi-Fi settings.";
        default:
            return action + " failed: Windows could not change the Wi-Fi radio. Try again or use Windows Wi-Fi settings.";
        }
    }

    // Returns the recorded result so a caller without its own feedback line can
    // present it once (the utilities toggle).
    function requestRadio(on): var {
        const enable = on === true;
        const action = enable ? "Turning Wi-Fi on" : "Turning Wi-Fi off";
        if (!root.controlsEnabled) {
            root._refuse(action);
            return root.lastResult;
        }
        if (!root.adapterPresent) {
            root._result("refused", "", false, true, false, "unavailable", root._refusalText(action));
            return root.lastResult;
        }
        const backend = root.backend;
        // A facade always declares the method, so it also reports whether its
        // runtime supplies the native one.
        const preferred = typeof backend.requestWifiRadioEnabled === "function"
            && (typeof backend.supportsWifiRadioRequest !== "function"
                || backend.supportsWifiRadioRequest() === true);
        root.commandsSent++;
        if (!preferred) {
            backend.setWifiRadioEnabled(enable);
            root._result("radio", "", true, false, null, "",
                action + " requested. Windows has not confirmed the change.");
            return root.lastResult;
        }

        let answer;
        try {
            answer = backend.requestWifiRadioEnabled(enable);
        } catch (error) {
            root._result("radio", "", true, false, false, "request-failed",
                root.radioDenialText(action, "request-failed"));
            return root.lastResult;
        }
        const status = answer && typeof answer === "object" ? answer.status : undefined;
        const reason = answer && typeof answer === "object" ? answer.reason : undefined;
        if (status === "accepted" && (reason === "" || reason === undefined)) {
            root._result("radio", "", true, false, null, "",
                action + " requested. Windows accepted the request; the switch shows the state Windows reports.");
        } else if (status === "denied" && root.radioDeniedReasons.indexOf(reason) >= 0) {
            root._result("radio", "", true, true, false, reason, root.radioDenialText(action, reason));
        } else {
            root._result("radio", "", true, false, false, "malformed",
                root.radioDenialText(action, "malformed"));
        }
        return root.lastResult;
    }

    // A failed radio request offers Windows Wi-Fi settings as an explicit,
    // user-started fallback. Using it replaces the result, so it is offered once.
    readonly property bool radioRecoveryAvailable: root.enabled && root.resultKind === "radio"
        && root.resultFailed && root.backend !== null
        && typeof root.backend.openWifiSettings === "function"

    // New backends consume the exact native selection ID. Legacy backends may
    // treat an unknown name as an open network; membership, uniqueness, state
    // and credential policy must therefore be checked before either route.
    function requestConnect(source): void {
        if (!root.controlsEnabled) {
            root._refuse("Connecting");
            return;
        }
        if (!root.listAvailable || !root.adapterPresent) {
            root._result("refused", "", false, true, false, "unavailable", root._refusalText("Connecting"));
            return;
        }
        if (root.connecting || root.pendingSsid !== "") {
            root._result("refused", "", false, true, false, "busy",
                "Connecting was not requested because another connection request is in progress.");
            return;
        }
        if (!root.isKnownSource(source)) {
            root._result("refused", "", false, true, false, "stale",
                "Connecting was not requested because that network is no longer in the visible list.");
            return;
        }

        const ssid = source.ssid;
        const selectionId = typeof source.selectionId === "string" ? source.selectionId : "";
        if ((root.selectionIdentityAvailable && (!selectionId
                || typeof root.backend.connectToNetworkById !== "function"))
                || (!root.selectionIdentityAvailable
                    && root.networkSources.filter(network => network.ssid === ssid).length !== 1)) {
            root._result("refused", ssid, false, true, false, "stale-or-ambiguous",
                "Connecting requires an unambiguous current network identity.");
            return;
        }
        if (source.active === true) {
            root._result("refused", ssid, false, true, false, "active", ssid + " is already connected.");
            return;
        }

        const security = typeof source.security === "string" ? source.security : "";
        if (security.length > 0 && source.hasProfile !== true) {
            root._result("settings", ssid, false, true, false, "no-profile",
                ssid + " has no saved Windows profile. Connect to it in Windows Settings; this slice collects no credentials.");
            return;
        }

        // Record the pending request first: native profile/connect failures
        // emit wifiConnectResult synchronously (NetworkWifiBackend::connectToNetwork), and
        // that verified failure must not be overwritten afterwards.
        root.pendingSsid = ssid;
        root.pendingSelectionId = root.selectionIdentityAvailable ? selectionId : "";
        root.commandsSent++;
        root._result("connect", ssid, true, false, null, "", "Connecting to " + ssid + "...");
        if (root.selectionIdentityAvailable)
            root.backend.connectToNetworkById(selectionId, ssid, "");
        else
            root.backend.connectToNetwork(ssid, "");
    }

    // Disconnect has no native result (NetworkWifiBackend::disconnectActive).
    function requestDisconnect(): void {
        if (!root.controlsEnabled) {
            root._refuse("Disconnecting");
            return;
        }
        if (!root.nativeInitialized || !root.adapterPresent) {
            root._result("refused", "", false, true, false, "unavailable", root._refusalText("Disconnecting"));
            return;
        }
        if (root.activeSsid === "") {
            root._result("refused", "", false, true, false, "not-connected",
                "Disconnecting was not requested because no Wi-Fi network is connected.");
            return;
        }
        root.commandsSent++;
        root.backend.disconnectActive();
        root._result("disconnect", root.activeSsid, true, false, null, "",
            "Disconnect requested for " + root.activeSsid + ". Windows has not confirmed the change.");
    }

    // Forget deletes the profile named by the SSID when no profile name is
    // known (NetworkWifiBackend::forgetNetwork). Only a visible AP with a saved profile
    // may reach it.
    function requestForget(ssid): void {
        const action = "Forgetting a network";
        if (!root.controlsEnabled) {
            root._refuse(action);
            return;
        }
        if (!root.listAvailable) {
            root._result("refused", typeof ssid === "string" ? ssid : "", false, true, false,
                "unavailable", root._refusalText(action));
            return;
        }
        if (typeof ssid !== "string" || ssid.length === 0) {
            root._result("refused", "", false, true, false, "invalid",
                "Forgetting requires a network name.");
            return;
        }
        const found = root.findNetwork(ssid);
        const source = found?.raw ?? found;
        if (!source && root.networkSources.some(network => network.ssid === ssid)) {
            root._result("refused", ssid, false, true, false, "stale-or-ambiguous",
                "Forgetting requires an unambiguous current network identity.");
            return;
        }
        if (root.selectionIdentityAvailable && source) {
            root.requestForgetSource(source);
            return;
        }
        if (!root.hasSavedProfile(ssid)) {
            root._result("refused", ssid, false, true, false, "no-profile",
                "Forgetting was not requested because " + ssid + " has no saved Windows profile.");
            return;
        }
        root.commandsSent++;
        root.backend.forgetNetwork(ssid);
        root._result("forget", ssid, true, false, null, "",
            "Forget requested for " + ssid + ". Windows has not confirmed the change.");
    }

    function requestForgetSource(source): void {
        if (!root.controlsEnabled) {
            root._refuse("Forgetting a network");
            return;
        }
        if (!root.listAvailable || !root.isKnownSource(source) || source.hasProfile !== true) {
            root._result("refused", source?.ssid ?? "", false, true, false, "stale-or-ambiguous",
                "Forgetting requires a current saved network.");
            return;
        }
        if (!root.selectionIdentityAvailable) {
            root.requestForget(source.ssid);
            return;
        }
        const selectionId = typeof source.selectionId === "string" ? source.selectionId : "";
        if (!selectionId || typeof root.backend.forgetNetworkById !== "function") {
            root._result("refused", source.ssid, false, true, false, "stale-or-ambiguous",
                "The saved network's selection identity is unavailable.");
            return;
        }
        root.commandsSent++;
        root.backend.forgetNetworkById(selectionId);
        root._result("forget", source.ssid, true, false, null, "",
            "Forget requested for " + source.ssid + ". Windows has not confirmed the change.");
    }

    function setListVisible(visible): void {
        const next = visible === true;
        if (root.listVisible === next)
            return;
        root.listVisible = next;
        if (next)
            root._armLocationRetry();
        root._applyListVisibility();
    }

    // A denied list cannot run its normal visibility rule, which requires
    // listAvailable. Opening it is the user action that gets one probe after
    // they may have changed Windows location permission.
    function _armLocationRetry(): void {
        if (root.enabled && root.controlsEnabled && root.listVisible
                && root.locationDenied && root.adapterPresent && root.radioOn)
            root.locationRetryPending = true;
    }

    // Caller-scoped visibility. Every page instance passes itself, so duplicate
    // calls from the same page are idempotent and one page's destruction/hide
    // cannot clear another page's intent.
    function acquireListVisibility(owner): void {
        if (!owner)
            return;
        const added = root.listVisibilityOwners.indexOf(owner) < 0;
        if (added)
            root.listVisibilityOwners = [...root.listVisibilityOwners, owner];
        const wasVisible = root.listVisible;
        root.setListVisible(true);
        if (added && wasVisible) {
            // The list was already open (for example the page regained
            // visibility after Windows Settings). A new owner is a new open,
            // so it gets its own single denied-refresh probe.
            root._armLocationRetry();
            root._applyListVisibility();
        }
    }

    function releaseListVisibility(owner): void {
        if (!owner)
            return;
        const next = root.listVisibilityOwners.filter(item => item !== owner);
        if (next.length === root.listVisibilityOwners.length)
            return;
        root.listVisibilityOwners = next;
        if (next.length === 0)
            root.setListVisible(false);
    }

    property bool _applyingVisibility: false
    property bool _visibilityDirty: false

    function _applyListVisibility(): void {
        if (!root.backend || typeof root.backend.setWifiListVisible !== "function")
            return;
        // setWifiListVisible(true) refreshes synchronously before starting the
        // scan timer (network.cpp:75-78); a denial reported during that refresh
        // re-enters here. Serialize and reconcile the final desired state after
        // the native call returns so a stale true never leaves the timer on.
        if (root._applyingVisibility) {
            root._visibilityDirty = true;
            return;
        }
        root._applyingVisibility = true;
        do {
            root._visibilityDirty = false;
            // Periodic scans are radio activity: they need the controls opt-in
            // as well as a visible, queryable list. A one-shot denied probe is
            // allowed through even though listAvailable is false; it is
            // consumed here and the native call's synchronous result decides
            // whether a later iteration keeps the timer on or stops it.
            const retry = root.locationRetryPending;
            root.locationRetryPending = false;
            const next = root.enabled && root.controlsEnabled && root.listVisible
                && (root.listAvailable || retry);
            if (root.backendListVisible !== next) {
                root.backendListVisible = next;
                root.backend.setWifiListVisible(next);
            }
            // A still-denied probe must reconcile once more so the scan timer
            // is stopped; a synchronous grant is already satisfied by the
            // normal rule and produces no extra backend call.
            if (retry)
                root._visibilityDirty = true;
        } while (root._visibilityDirty);
        root._applyingVisibility = false;
    }

    // No native result exists for a scan. wifiScanning is the only evidence.
    function requestScan(): void {
        if (!root.enabled) {
            root._result("refused", "", false, true, false, "disabled", root._refusalText("Scanning"));
            return;
        }
        if (!root.controlsEnabled) {
            root._refuse("Scanning");
            return;
        }
        if (!root.listVisible) {
            root._result("refused", "", false, true, false, "hidden",
                "Network scans run only while the network list is visible.");
            return;
        }
        if (!root.listAvailable) {
            root._result("refused", "", false, true, false, "unavailable", root._refusalText("Scanning"));
            return;
        }
        if (!root.backend || typeof root.backend.scanWifiNetworks !== "function") {
            root._result("refused", "", false, true, false, "unavailable", root._refusalText("Scanning"));
            return;
        }
        root.scansRequested++;
        root.backend.scanWifiNetworks();
        root._result("scan", "", true, false, null, "",
            "Network scan requested. Windows reports scanning state; there is no per-scan result.");
    }

    function requestWifiSettings(): void {
        if (!root.enabled || !root.backend || typeof root.backend.openWifiSettings !== "function")
            return;
        root.backend.openWifiSettings();
        root._result("settings", "", true, false, null, "", "Windows Wi-Fi settings requested.");
    }

    function requestLocationSettings(): void {
        if (!root.enabled || !root.backend || typeof root.backend.openLocationSettings !== "function")
            return;
        root.backend.openLocationSettings();
        root._result("settings", "", true, false, null, "", "Windows location settings requested.");
    }

    function reportEthernetUnavailable(): void {
        root._result("unsupported", "", false, true, false, "unsupported",
            "Ethernet control is unavailable: the Windows backend exposes only a connected flag.");
    }

    onListAvailableChanged: root._applyListVisibility()
    onControlsEnabledChanged: root._applyListVisibility()
    onEnabledChanged: {
        if (!root.enabled) {
            root.listVisible = false;
            root.locationRetryPending = false;
            root.pendingSsid = "";
            root.pendingSelectionId = "";
            root.lastResult = null;
            root.commandsSent = 0;
            root.scansRequested = 0;
            root._applyListVisibility();
        }
    }
    Component.onDestruction: {
        if (root.backend && typeof root.backend.setWifiListVisible === "function")
            root.backend.setWifiListVisible(false);
    }

    readonly property var connectTarget: root.backend
        && typeof root.backend.setWifiListVisible === "function" ? root.backend : null

    readonly property Connections connectResultWatch: Connections {
        target: root.connectTarget
        ignoreUnknownSignals: true

        // Only a result for this adapter's pending request may change the
        // command state. Connection notifications also fire for changes made
        // outside this adapter (Windows UI, another tool); those are not our
        // success to claim.
        function onConnectResult(ssid, success, reason): void {
            if (root.pendingSelectionId !== "")
                return;
            root.finishConnect(ssid, success, reason);
        }

        function onConnectResultById(selectionId, ssid, success, reason): void {
            if (typeof selectionId !== "string" || selectionId === ""
                    || selectionId !== root.pendingSelectionId)
                return;
            root.finishConnect(ssid, success, reason);
        }
    }

    function finishConnect(ssid, success, reason): void {
        if (typeof ssid !== "string" || ssid === "" || ssid !== root.pendingSsid)
            return;

        root.pendingSsid = "";
        root.pendingSelectionId = "";
        const ok = success === true;
        root._result("connect", ssid, true, true, ok, reason,
            ok ? "Connected to " + ssid + "." : "Could not connect to " + ssid + ": "
                + root.connectReasonText(reason) + ".");
    }
}
