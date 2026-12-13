import QtQuick

// Pure lock state machine. Native effects stay behind the injected backend:
// beginLock/endLock are synchronous preparation and restore operations,
// verifyPassword is asynchronous, and lockWorkstation is the optional real
// Windows-lock escalation. The service is fixture-testable without touching
// the interactive session, registry, keyboard or secure desktop.
QtObject {
    id: root

    // Product configuration and account gate. available means the Caelestia
    // overlay is the right lock implementation; otherwise callers fall back
    // to Windows' real lock.
    property bool settingEnabled: false
    property bool accountLocal: false
    property int idleSeconds: 0
    property var backend: null

    property int backoffBaseMilliseconds: 1000
    property int backoffMaximumMilliseconds: 8000

    property bool locked: false
    property bool verificationRunning: false
    property int failedAttempts: 0
    property int backoffUntilMilliseconds: 0
    property int backoffDelayMilliseconds: 0
    property string statusMessage: ""
    property string unlockSource: ""

    readonly property bool available: settingEnabled && accountLocal && backend !== null
    readonly property bool backoffActive: root.cooldownTimer.running
    readonly property bool inputBusy: verificationRunning || backoffActive
    readonly property bool idleTimerRunning: root.idleTimer.running
    readonly property int idleTimerIntervalMilliseconds: root.idleTimer.interval
    readonly property bool lockOnIdleActive: locked && idleSeconds > 0

    signal lockShown
    signal unlocked
    signal authenticationFailed(string message)
    signal passwordClearRequested

    function backoffDelay(attempt): int {
        const exponential = backoffBaseMilliseconds * Math.pow(2, Math.max(0, attempt - 1));
        return Math.min(backoffMaximumMilliseconds, Math.max(0, exponential));
    }

    function failureMessage(errorCode): string {
        if (errorCode === 1326)
            return "Incorrect password. Try again.";
        if (errorCode === 1909)
            return "This account is locked. Use Windows' lock screen or another sign-in method.";
        if (errorCode === 1331)
            return "This account is disabled.";
        if (errorCode > 0)
            return "Windows could not verify the password.";
        return "The password could not be verified.";
    }

    function requestLock(): bool {
        if (locked)
            return true;
        if (!available)
            return false;
        if (!backend || typeof backend.beginLock !== "function") {
            statusMessage = "The Windows lock backend is unavailable.";
            return false;
        }

        let began = false;
        try {
            began = backend.beginLock() === true;
        } catch (error) {
            began = false;
        }
        if (!began) {
            statusMessage = "The Caelestia lock could not be prepared.";
            return false;
        }

        locked = true;
        unlockSource = "";
        verificationRunning = false;
        failedAttempts = 0;
        backoffUntilMilliseconds = 0;
        backoffDelayMilliseconds = 0;
        statusMessage = "";
        root.cooldownTimer.stop();
        if (idleSeconds > 0) {
            root.idleTimer.interval = idleSeconds * 1000;
            root.idleTimer.restart();
        } else {
            root.idleTimer.stop();
        }
        passwordClearRequested();
        lockShown();
        return true;
    }

    function submitPassword(password): bool {
        if (!locked || verificationRunning || backoffActive)
            return false;
        if (typeof password !== "string" || password.length === 0)
            return false;
        if (!backend || typeof backend.verifyPassword !== "function") {
            statusMessage = "The Windows password verifier is unavailable.";
            return false;
        }

        verificationRunning = true;
        statusMessage = "";
        passwordClearRequested();
        try {
            backend.verifyPassword(password);
        } catch (error) {
            verificationRunning = false;
            recordFailure(0);
            return false;
        }
        return true;
    }

    function completeVerification(success, errorCode): void {
        if (!verificationRunning)
            return;
        verificationRunning = false;
        if (success === true) {
            unlock("password");
            return;
        }
        recordFailure(errorCode);
    }

    function recordFailure(errorCode): void {
        if (!locked)
            return;
        ++failedAttempts;
        const delay = backoffDelay(failedAttempts);
        backoffDelayMilliseconds = delay;
        backoffUntilMilliseconds = Date.now() + delay;
        root.cooldownTimer.interval = delay;
        root.cooldownTimer.restart();
        statusMessage = failureMessage(errorCode);
        authenticationFailed(statusMessage);
    }

    function unlock(source): bool {
        if (!locked)
            return false;

        root.idleTimer.stop();
        let restored = false;
        try {
            restored = backend && typeof backend.endLock === "function" && backend.endLock() === true;
        } catch (error) {
            restored = false;
        }
        if (!restored) {
            statusMessage = "Windows could not restore the session lock policy. Try again.";
            return false;
        }

        locked = false;
        unlockSource = source || "";
        verificationRunning = false;
        failedAttempts = 0;
        backoffUntilMilliseconds = 0;
        backoffDelayMilliseconds = 0;
        root.cooldownTimer.stop();
        statusMessage = "";
        passwordClearRequested();
        unlocked();
        return true;
    }

    function sessionUnlock(): bool {
        return unlock("windows-session");
    }

    function idleTimeout(): bool {
        if (!locked || idleSeconds <= 0)
            return false;
        if (!backend || typeof backend.lockWorkstation !== "function")
            return false;
        try {
            return backend.lockWorkstation() === true;
        } catch (error) {
            return false;
        }
    }

    readonly property Timer idleTimer: Timer {
        repeat: false
        onTriggered: root.idleTimeout()
    }

    readonly property Timer cooldownTimer: Timer {
        repeat: false
        onTriggered: {
            root.backoffUntilMilliseconds = 0;
            root.backoffDelayMilliseconds = 0;
        }
    }
}
