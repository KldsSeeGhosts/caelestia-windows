import QtQuick

// Pure lock state machine. Native effects stay behind the injected backend:
// beginLock/endLock are synchronous preparation and restore operations,
// verifyPassword is asynchronous, and lockWorkstation is the optional real
// Windows-lock escalation. The service is fixture-testable without touching
// the interactive session, keyboard or secure desktop.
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
    property int watchdogIntervalMilliseconds: 250
    property int foregroundLossMilliseconds: 1000
    property int verificationTimeoutMilliseconds: 10000
    property int markerRetryIntervalMilliseconds: 250

    property bool locked: false
    property bool verificationRunning: false
    property bool secureHandoffActive: false
    property string secureHandoffReason: ""
    property bool foregroundWasOwned: false
    property double foregroundLostSinceMilliseconds: 0
    property int failedAttempts: 0
    property int backoffUntilMilliseconds: 0
    property int backoffDelayMilliseconds: 0
    property string statusMessage: ""
    property string unlockSource: ""
    property bool markerCleanupPending: false

    readonly property bool available: settingEnabled && accountLocal && backend !== null
    readonly property bool backoffActive: root.cooldownTimer.running
    readonly property bool inputBusy: verificationRunning || backoffActive
    readonly property bool idleTimerRunning: root.idleTimer.running
    readonly property int idleTimerIntervalMilliseconds: root.idleTimer.interval
    readonly property bool lockOnIdleActive: locked && idleSeconds > 0
    readonly property bool watchdogRunning: root.watchdogTimer.running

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
        secureHandoffActive = false;
        secureHandoffReason = "";
        foregroundWasOwned = false;
        foregroundLostSinceMilliseconds = Date.now();
        failedAttempts = 0;
        backoffUntilMilliseconds = 0;
        backoffDelayMilliseconds = 0;
        markerCleanupPending = false;
        statusMessage = "";
        root.cooldownTimer.stop();
        root.verificationTimer.stop();
        root.markerRetryTimer.stop();
        root.watchdogTimer.interval = watchdogIntervalMilliseconds;
        root.watchdogTimer.restart();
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
            secureHandoff("verification");
            return false;
        }

        verificationRunning = true;
        statusMessage = "";
        passwordClearRequested();
        root.verificationTimer.interval = verificationTimeoutMilliseconds;
        root.verificationTimer.restart();

        let started = false;
        try {
            started = backend.verifyPassword(password) !== false;
        } catch (error) {
            started = false;
        }
        if (!started) {
            root.verificationTimer.stop();
            verificationRunning = false;
            statusMessage = "The Windows password verifier is unavailable.";
            secureHandoff("verification");
            return false;
        }
        return true;
    }

    function completeVerification(success, errorCode): void {
        if (!verificationRunning)
            return;
        verificationRunning = false;
        root.verificationTimer.stop();
        if (success === true) {
            unlock("password");
            return;
        }
        if (errorCode === 1326) {
            recordFailure(errorCode);
            return;
        }
        secureHandoff(errorCode === 1909 ? "account-lockout" : "verification");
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

    function removeRecoveryMarker(): bool {
        if (!backend || typeof backend.removeRecoveryMarker !== "function")
            return false;
        try {
            return backend.removeRecoveryMarker() === true;
        } catch (error) {
            return false;
        }
    }

    function retryMarkerCleanup(): void {
        if (!markerCleanupPending || locked) {
            root.markerRetryTimer.stop();
            return;
        }
        if (!removeRecoveryMarker())
            return;
        markerCleanupPending = false;
        root.markerRetryTimer.stop();
    }

    function unlock(source): bool {
        if (!locked)
            return false;

        root.idleTimer.stop();
        try {
            if (backend && typeof backend.endLock === "function")
                backend.endLock();
        } catch (error) {
        }

        root.watchdogTimer.stop();
        root.verificationTimer.stop();
        locked = false;
        unlockSource = source || "";
        verificationRunning = false;
        secureHandoffActive = false;
        secureHandoffReason = "";
        foregroundWasOwned = false;
        foregroundLostSinceMilliseconds = 0;
        failedAttempts = 0;
        backoffUntilMilliseconds = 0;
        backoffDelayMilliseconds = 0;
        root.cooldownTimer.stop();
        statusMessage = "";
        passwordClearRequested();
        unlocked();

        markerCleanupPending = !removeRecoveryMarker();
        if (markerCleanupPending) {
            root.markerRetryTimer.interval = markerRetryIntervalMilliseconds;
            root.markerRetryTimer.restart();
        } else {
            root.markerRetryTimer.stop();
        }
        return true;
    }

    function sessionUnlock(): bool {
        return unlock("windows-session");
    }

    function idleTimeout(): bool {
        if (!locked || idleSeconds <= 0)
            return false;
        return secureHandoff("idle");
    }

    function secureHandoff(reason): bool {
        if (!locked)
            return false;
        if (secureHandoffActive)
            return true;
        if (!backend || typeof backend.lockWorkstation !== "function")
            return false;

        let accepted = false;
        try {
            accepted = backend.lockWorkstation() === true;
        } catch (error) {
            accepted = false;
        }
        if (accepted) {
            secureHandoffActive = true;
            secureHandoffReason = reason || "";
        }
        return accepted;
    }

    function checkLockIntegrity(): bool {
        if (!locked || secureHandoffActive)
            return false;

        if (backend && typeof backend.taskManagerRunning === "function") {
            let taskManager = false;
            try {
                taskManager = backend.taskManagerRunning() === true;
            } catch (error) {
                taskManager = true;
            }
            if (taskManager)
                return secureHandoff("task-manager");
        }

        if (!backend || typeof backend.foregroundOwned !== "function")
            return false;

        let owned = false;
        try {
            owned = backend.foregroundOwned() === true;
        } catch (error) {
            owned = false;
        }
        if (owned) {
            foregroundWasOwned = true;
            foregroundLostSinceMilliseconds = 0;
            return false;
        }
        const now = Date.now();
        if (foregroundLostSinceMilliseconds === 0) {
            foregroundLostSinceMilliseconds = now;
            return false;
        }
        if (now - foregroundLostSinceMilliseconds < foregroundLossMilliseconds)
            return false;
        return secureHandoff("foreground");
    }

    readonly property Timer idleTimer: Timer {
        repeat: false
        onTriggered: root.idleTimeout()
    }

    readonly property Timer watchdogTimer: Timer {
        repeat: true
        interval: root.watchdogIntervalMilliseconds
        onTriggered: root.checkLockIntegrity()
    }

    readonly property Timer verificationTimer: Timer {
        repeat: false
        onTriggered: {
            if (!root.verificationRunning)
                return;
            root.verificationRunning = false;
            root.statusMessage = "The password could not be verified.";
            root.secureHandoff("verification-timeout");
        }
    }

    readonly property Timer markerRetryTimer: Timer {
        repeat: true
        onTriggered: root.retryMarkerCleanup()
    }

    readonly property Timer cooldownTimer: Timer {
        repeat: false
        onTriggered: {
            root.backoffUntilMilliseconds = 0;
            root.backoffDelayMilliseconds = 0;
        }
    }
}
