pragma ComponentBehavior: Bound

import QtQuick

// Standalone lock-service fixture. It uses a recording fake backend and never
// invokes LogonUser, LockWorkStation or a keyboard hook.
// Runner:
// powershell -NoProfile -File windows/scripts/Test-LockScreenService.ps1 -QtPrefix <Windows Qt prefix>
QtObject {
    id: test

    component FakeBackend: QtObject {
        property bool beginResult: true
        property bool endResult: true
        property bool removeMarkerResult: true
        property bool lockResult: true
        property bool taskManagerDetected: false
        property bool foregroundOwnedValue: true
        property string correctPassword: "fixture-password"
        property string verifyMode: "sync"
        property var service: null
        property var calls: []

        function beginLock(): bool { calls.push("beginLock"); return beginResult; }
        function endLock(): bool { calls.push("endLock"); return endResult; }
        function removeRecoveryMarker(): bool { calls.push("removeRecoveryMarker"); return removeMarkerResult; }
        function lockWorkstation(): bool { calls.push("lockWorkstation"); return lockResult; }
        function taskManagerRunning(): bool { return taskManagerDetected; }
        function foregroundOwned(): bool { return foregroundOwnedValue; }
        function verifyPassword(password): bool {
            calls.push("verifyPassword");
            if (verifyMode === "throw")
                throw new Error("verifier unavailable");
            if (verifyMode === "refuse")
                return false;
            if (verifyMode === "stall")
                return true;
            if (service) {
                const lockedOut = verifyMode === "lockout";
                service.completeVerification(!lockedOut && password === correctPassword, lockedOut ? 1909 : 1326);
            }
            return true;
        }
    }

    component BackendWithoutVerifier: QtObject {
        property var calls: []
        function beginLock(): bool { calls.push("beginLock"); return true; }
        function endLock(): bool { calls.push("endLock"); return true; }
        function removeRecoveryMarker(): bool { calls.push("removeRecoveryMarker"); return true; }
        function lockWorkstation(): bool { calls.push("lockWorkstation"); return true; }
        function taskManagerRunning(): bool { return false; }
        function foregroundOwned(): bool { return true; }
    }

    readonly property LockScreenService service: LockScreenService {
        backoffBaseMilliseconds: 20
        backoffMaximumMilliseconds: 40
        foregroundLossMilliseconds: 20
        verificationTimeoutMilliseconds: 50
        markerRetryIntervalMilliseconds: 10
    }
    readonly property FakeBackend backend: FakeBackend {}
    readonly property BackendWithoutVerifier backendWithoutVerifier: BackendWithoutVerifier {}
    property int assertions: 0
    property int unlockedCount: 0
    property int clearCount: 0
    property int stepIndex: 0
    property var steps: []

    readonly property Connections serviceSignals: Connections {
        target: test.service
        function onUnlocked() { test.unlockedCount++; }
        function onPasswordClearRequested() { test.clearCount++; }
    }

    function check(condition, message): void {
        assertions++;
        if (!condition)
            throw new Error(message);
    }

    function equal(actual, expected, message): void {
        check(actual === expected,
            message + ": " + JSON.stringify(actual) + " != " + JSON.stringify(expected));
    }

    function countCall(name): int {
        return backend.calls.filter(entry => entry === name).length;
    }

    function callsAre(expected, message): void {
        equal(JSON.stringify(backend.calls), JSON.stringify(expected), message);
    }

    function configureEligible(): void {
        backend.calls = [];
        backend.beginResult = true;
        backend.endResult = true;
        backend.removeMarkerResult = true;
        backend.lockResult = true;
        backend.taskManagerDetected = false;
        backend.foregroundOwnedValue = true;
        backend.verifyMode = "sync";
        service.accountLocal = true;
        service.settingEnabled = true;
        service.idleSeconds = 0;
        service.backend = backend;
    }

    function finish(error): void {
        if (error) {
            console.error("CAELESTIA_LOCK_FIXTURE_FAIL " + error.message);
            Qt.exit(1);
            return;
        }
        console.log("CAELESTIA_LOCK_FIXTURE_PASS " + JSON.stringify({assertions: assertions}));
        Qt.quit();
    }

    function schedule(index): void {
        stepIndex = index;
        stepTimer.interval = steps[index].delay;
        stepTimer.restart();
    }

    function run(): void {
        backend.service = service;
        service.backend = backend;
        steps = [
            {delay: 1, run: function() {
                equal(service.locked, false, "initially unlocked");
                equal(service.available, false, "initially unavailable");
                equal(service.settingEnabled, false, "setting defaults off in the pure service");
                equal(service.accountLocal, false, "account defaults unavailable in the pure service");
                equal(service.idleSeconds, 0, "idle fallback defaults to never");
                equal(service.lockOnIdleActive, false, "idle fallback initially inactive");
                equal(service.backoffDelayMilliseconds, 0, "no initial backoff");
                equal(service.failedAttempts, 0, "no initial failures");
                equal(service.verificationRunning, false, "no initial verification");
                callsAre([], "construction calls no native function");

                service.accountLocal = false;
                service.settingEnabled = true;
                equal(service.requestLock(), false, "non-local account refuses overlay");
                equal(service.locked, false, "non-local account stays unlocked");
                callsAre([], "non-local account never begins native lock");

                service.accountLocal = true;
                service.settingEnabled = false;
                equal(service.requestLock(), false, "setting off refuses overlay");
                equal(service.locked, false, "setting off stays unlocked");
                callsAre([], "setting off never begins native lock");

                configureEligible();
                equal(service.available, true, "eligible local opt-in available");
                equal(service.requestLock(), true, "eligible request accepted");
                equal(service.locked, true, "eligible request locks");
                equal(countCall("beginLock"), 1, "native lock preparation once");
                equal(service.idleTimerRunning, false, "zero idle seconds disables fallback timer");
                equal(service.lockOnIdleActive, false, "zero idle seconds has no fallback activity");
                equal(clearCount, 1, "locking requests stale password clearance");
                equal(service.requestLock(), true, "repeat lock is idempotent");
                equal(countCall("beginLock"), 1, "repeat lock does not prepare twice");
            }},
            {delay: 120, run: function() {
                equal(countCall("lockWorkstation"), 0, "default never locks Windows automatically");
                equal(service.submitPassword("wrong"), true, "wrong password accepted for verification");
                equal(countCall("verifyPassword"), 1, "wrong password verified once");
                equal(service.locked, true, "wrong password stays locked");
                equal(service.failedAttempts, 1, "first failure counted");
                equal(service.backoffActive, true, "first failure starts backoff");
                equal(service.backoffDelayMilliseconds, 20, "first backoff delay");
                equal(countCall("endLock"), 0, "wrong password does not end native lock");
                equal(unlockedCount, 0, "wrong password does not unlock");
                equal(service.submitPassword(backend.correctPassword), false, "backoff refuses immediate retry");
                equal(countCall("verifyPassword"), 1, "backoff sends no second verification");
            }},
            {delay: 35, run: function() {
                equal(service.submitPassword("wrong"), true, "wrong retry accepted after backoff");
                equal(service.failedAttempts, 2, "second failure counted");
                equal(service.backoffDelayMilliseconds, 40, "failure backoff doubles");
                equal(countCall("verifyPassword"), 2, "second wrong password verified");
                equal(service.submitPassword(backend.correctPassword), false, "doubled backoff refuses correct retry");
                equal(countCall("verifyPassword"), 2, "refused retry does not verify");
            }},
            {delay: 55, run: function() {
                clearCount = 0;
                equal(service.submitPassword(backend.correctPassword), true, "correct password accepted after backoff");
                equal(countCall("verifyPassword"), 3, "correct password verified");
                equal(service.locked, false, "correct password unlocks");
                equal(unlockedCount, 1, "correct password emits unlock once");
                equal(countCall("endLock"), 1, "correct password ends native preparation");
                equal(clearCount, 2, "successful unlock clears password field");
                equal(service.failedAttempts, 0, "success resets failure count");
                equal(service.backoffDelayMilliseconds, 0, "success resets backoff");
                equal(service.verificationRunning, false, "verification state cleared");
            }},
            {delay: 10, run: function() {
                equal(service.requestLock(), true, "relock accepted");
                equal(service.locked, true, "relock state active");
                service.sessionUnlock();
                equal(service.locked, false, "session unlock dismisses overlay");
                equal(unlockedCount, 2, "session unlock emits unlock");
                equal(countCall("endLock"), 2, "session unlock ends native preparation");
            }},
            {delay: 10, run: function() {
                service.idleSeconds = 1;
                equal(service.requestLock(), true, "idle fallback lock accepted");
                equal(service.locked, true, "idle fallback lock active");
                equal(service.idleTimerRunning, true, "positive idle seconds starts timer");
                equal(service.idleTimerIntervalMilliseconds, 1000, "idle seconds converted to milliseconds");
            }},
            {delay: 1300, run: function() {
                equal(countCall("lockWorkstation"), 1, "positive idle timeout calls LockWorkStation");
                equal(service.locked, true, "idle fallback leaves Caelestia lock engaged");
                equal(unlockedCount, 2, "idle fallback alone does not dismiss overlay");
                service.sessionUnlock();
                equal(service.locked, false, "reset after idle fallback");
                equal(countCall("endLock"), 3, "idle reset ends native lock");
            }},
            {delay: 10, run: function() {
                service.idleSeconds = 0;
                equal(service.requestLock(), true, "task manager detector case locks");
                equal(service.watchdogRunning, true, "locked state runs the integrity watchdog");
                backend.taskManagerDetected = true;
                equal(service.checkLockIntegrity(), true, "task manager probe requests Windows lock");
                equal(countCall("lockWorkstation"), 2, "task manager probe calls LockWorkStation once");
                equal(service.secureHandoffActive, true, "task manager handoff marked active");
                equal(service.secureHandoffReason, "task-manager", "task manager handoff reason recorded");
                equal(service.checkLockIntegrity(), false, "active handoff does not repeat detection");
                equal(countCall("lockWorkstation"), 2, "task manager handoff is not repeated");
                service.sessionUnlock();
                equal(service.locked, false, "task manager case resets after Windows unlock");
                equal(countCall("endLock"), 4, "task manager case ends native lock");
                equal(service.secureHandoffActive, false, "unlock clears handoff state");
            }},
            {delay: 10, run: function() {
                backend.taskManagerDetected = false;
                equal(service.requestLock(), true, "foreground detector case locks");
                check(service.foregroundLostSinceMilliseconds > 0, "foreground grace starts when the lock begins");
                backend.foregroundOwnedValue = false;
                equal(service.checkLockIntegrity(), false, "initial foreign foreground inside grace does not lock");
                equal(countCall("lockWorkstation"), 2, "initial foreground grace does not lock");
                backend.foregroundOwnedValue = true;
                equal(service.checkLockIntegrity(), false, "owned foreground clears the grace period");
                equal(service.foregroundWasOwned, true, "owned foreground observed");
                equal(service.foregroundLostSinceMilliseconds, 0, "foreground ownership clears the loss timestamp");
                backend.foregroundOwnedValue = false;
                equal(service.checkLockIntegrity(), false, "foreground loss starts a new grace period");
                check(service.foregroundLostSinceMilliseconds > 0, "foreground loss timestamp recorded");
                equal(countCall("lockWorkstation"), 2, "short foreground loss does not lock");
            }},
            {delay: 35, run: function() {
                equal(service.checkLockIntegrity(), true, "sustained foreground loss requests Windows lock");
                equal(countCall("lockWorkstation"), 3, "sustained foreground loss calls LockWorkStation");
                equal(service.secureHandoffReason, "foreground", "foreground handoff reason recorded");
                service.sessionUnlock();
                equal(service.locked, false, "foreground case resets after Windows unlock");
                equal(countCall("endLock"), 5, "foreground case ends native lock");
            }},
            {delay: 10, run: function() {
                service.idleSeconds = 0;
                unlockedCount = 0;
                backend.removeMarkerResult = false;
                equal(service.requestLock(), true, "marker-failure case locks");
                equal(service.submitPassword(backend.correctPassword), true, "marker-failure password accepted");
                equal(countCall("endLock"), 6, "confirmed authentication releases the native lock");
                equal(countCall("removeRecoveryMarker"), 6, "marker removal starts after unlock");
                equal(service.locked, false, "marker failure does not keep the overlay up");
                equal(unlockedCount, 1, "marker failure still emits unlock");
                equal(service.markerCleanupPending, true, "failed marker removal is pending");
                backend.removeMarkerResult = true;
            }},
            {delay: 25, run: function() {
                equal(countCall("removeRecoveryMarker"), 7, "marker removal retries after unlock");
                equal(service.markerCleanupPending, false, "marker retry clears pending state");
            }},
            {delay: 10, run: function() {
                service.backend = backendWithoutVerifier;
                backendWithoutVerifier.calls = [];
                equal(service.requestLock(), true, "missing-verifier case locks");
                equal(service.submitPassword("anything"), false, "missing verifier cannot start authentication");
                equal(backendWithoutVerifier.calls.filter(entry => entry === "lockWorkstation").length, 1,
                    "missing verifier calls LockWorkStation");
                equal(service.secureHandoffReason, "verification", "missing verifier handoff reason recorded");
                service.sessionUnlock();
                equal(service.locked, false, "missing-verifier case resets after Windows unlock");
                service.backend = backend;
            }},
            {delay: 10, run: function() {
                backend.verifyMode = "throw";
                equal(service.requestLock(), true, "throwing-verifier case locks");
                equal(service.submitPassword(backend.correctPassword), false, "throwing verifier cannot start authentication");
                equal(countCall("lockWorkstation"), 4, "throwing verifier calls LockWorkStation");
                equal(service.secureHandoffReason, "verification", "throwing verifier handoff reason recorded");
                service.sessionUnlock();

                backend.verifyMode = "refuse";
                equal(service.requestLock(), true, "refusing-verifier case locks");
                equal(service.submitPassword(backend.correctPassword), false, "refusing verifier cannot start authentication");
                equal(countCall("lockWorkstation"), 5, "refusing verifier calls LockWorkStation");
                equal(service.secureHandoffReason, "verification", "refusing verifier handoff reason recorded");
                service.sessionUnlock();

                backend.verifyMode = "lockout";
                equal(service.requestLock(), true, "account-lockout case locks");
                equal(service.submitPassword(backend.correctPassword), true, "account lockout verification starts");
                equal(countCall("lockWorkstation"), 6, "account lockout calls LockWorkStation");
                equal(service.secureHandoffReason, "account-lockout", "account lockout handoff reason recorded");
                service.sessionUnlock();

                backend.verifyMode = "stall";
                equal(service.requestLock(), true, "stalled-verifier case locks");
                equal(service.submitPassword(backend.correctPassword), true, "stalled verification starts");
                equal(service.verificationRunning, true, "stalled verification remains running before timeout");
                equal(countCall("lockWorkstation"), 6, "stalled verifier does not lock before timeout");
            }},
            {delay: 75, run: function() {
                equal(service.verificationRunning, false, "verification timeout clears running state");
                equal(countCall("lockWorkstation"), 7, "stalled verifier times out into LockWorkStation");
                equal(service.secureHandoffReason, "verification-timeout", "verification timeout handoff reason recorded");
                service.sessionUnlock();
                equal(service.locked, false, "stalled-verifier case resets after Windows unlock");
                backend.verifyMode = "sync";
                check(JSON.stringify(backend.calls).indexOf("fixture-password") < 0,
                    "fake backend never records password text");
            }}
        ];
        schedule(0);
    }

    readonly property Timer stepTimer: Timer {
        id: stepTimer
        repeat: true
        onTriggered: {
            try {
                const step = test.steps[test.stepIndex];
                step.run();
                if (test.stepIndex + 1 >= test.steps.length) {
                    stop();
                    test.finish(null);
                } else {
                    test.schedule(test.stepIndex + 1);
                }
            } catch (error) {
                stop();
                test.finish(error);
            }
        }
    }

    Component.onCompleted: Qt.callLater(() => {
        try {
            test.run();
        } catch (error) {
            test.finish(error);
        }
    })
}
