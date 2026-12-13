pragma ComponentBehavior: Bound

import QtQuick

// Standalone lock-service fixture. It uses a recording fake backend and never
// invokes LogonUser, LockWorkStation, a registry mutation or a keyboard hook.
// Runner:
// powershell -NoProfile -File windows/scripts/Test-LockScreenService.ps1 -QtPrefix <Windows Qt prefix>
QtObject {
    id: test

    component FakeBackend: QtObject {
        property bool beginResult: true
        property bool endResult: true
        property bool lockResult: true
        property string correctPassword: "fixture-password"
        property var service: null
        property var calls: []

        function beginLock(): bool { calls.push("beginLock"); return beginResult; }
        function endLock(): bool { calls.push("endLock"); return endResult; }
        function lockWorkstation(): bool { calls.push("lockWorkstation"); return lockResult; }
        function verifyPassword(password): void {
            calls.push("verifyPassword");
            if (service)
                service.completeVerification(password === correctPassword, 1326);
        }
    }

    readonly property LockScreenService service: LockScreenService {
        backoffBaseMilliseconds: 20
        backoffMaximumMilliseconds: 40
    }
    readonly property FakeBackend backend: FakeBackend {}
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
                unlockedCount = 0;
                backend.endResult = false;
                equal(service.requestLock(), true, "restore-failure case locks");
                equal(service.submitPassword(backend.correctPassword), true, "restore-failure password accepted");
                equal(countCall("endLock"), 4, "restore failure attempted cleanup");
                equal(service.locked, true, "failed policy restoration stays locked");
                equal(unlockedCount, 0, "failed restoration emits no unlock");
                equal(service.verificationRunning, false, "failed restoration completes verification state");

                backend.endResult = true;
                service.sessionUnlock();
                equal(service.locked, false, "successful retry restores and unlocks");
                equal(unlockedCount, 1, "successful retry emits unlock");
                equal(countCall("endLock"), 5, "successful retry ends native lock");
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
