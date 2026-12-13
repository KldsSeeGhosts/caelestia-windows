pragma Singleton

import QtQuick
import Quickshell

// Lock surface fixture double. It replaces the staged CaelestiaLock so the
// overlay renders without WindowsSessionLock: no keyboard hook, no password
// verification, no Windows lock and no recovery marker. The fixture drives
// every state directly and records each submitted password.
Singleton {
    id: root

    property bool locked: true
    property bool available: true
    property bool localAccount: true
    property string userName: "caelestia"
    property string displayName: "Caelestia"
    property bool verificationRunning: false
    property bool inputBusy: false
    property int failedAttempts: 0
    property string statusMessage: ""
    property string unlockSource: ""
    property var submissions: []

    function requestOverlay(): bool {
        return true;
    }

    function lock(): bool {
        locked = true;
        return true;
    }

    function submitPassword(password): bool {
        if (!locked || inputBusy || typeof password !== "string" || password.length === 0)
            return false;
        submissions = submissions.concat([password]);
        verificationRunning = true;
        inputBusy = true;
        statusMessage = "";
        service.passwordClearRequested();
        return true;
    }

    function failVerification(): void {
        verificationRunning = false;
        ++failedAttempts;
        statusMessage = "Incorrect password. Try again.";
        service.authenticationFailed(statusMessage);
    }

    function setEnabled(enabled: bool): void {
    }

    readonly property QtObject service: QtObject {
        signal lockShown
        signal unlocked
        signal authenticationFailed(string message)
        signal passwordClearRequested
    }
}
