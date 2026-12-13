pragma ComponentBehavior: Bound

import QtQuick

// Standalone session-service fixture. Imports no Quickshell/native module and
// executes no real session action. A recording fake backend is the only target
// of dispatch. Runner:
// powershell -NoProfile -File windows/scripts/Test-SessionService.ps1 -QtPrefix <Windows Qt prefix>
QtObject {
    id: test

    component FakeBackend: QtObject {
        property bool canHibernate: false
        property bool switchBackSupported: true
        property bool switchBackPending: false
        property string switchBackError: ""
        property var calls: []

        function lock(): void { calls.push("lock"); }
        function logout(): void { calls.push("logout"); }
        function shutdown(): void { calls.push("shutdown"); }
        function reboot(): void { calls.push("reboot"); }
        function suspend(): void { calls.push("suspend"); }
        function hibernate(): void { calls.push("hibernate"); }
        function rebootToFirmware(): void { calls.push("rebootToFirmware"); }
        function switchBack(disableAutostart): bool {
            calls.push(disableAutostart === true ? "switchBack:no-autostart" : "switchBack:keep-autostart");
            return true;
        }
    }

    // A backend that declines a new handoff (for example because a previous one
    // is still pending) must be reported as not dispatched, not as requested.
    component DecliningBackend: QtObject {
        property bool canHibernate: false
        property bool switchBackSupported: true
        property bool switchBackPending: true
        property string switchBackError: "A previous handoff is still pending."
        property var calls: []

        function switchBack(disableAutostart): bool {
            calls.push(disableAutostart === true ? "declined:no-autostart" : "declined:keep-autostart");
            return false;
        }
    }

    component FakeLockController: QtObject {
        property bool available: true
        property bool accepted: true
        property bool throwing: false
        property var calls: []

        function requestOverlay(): bool {
            calls.push("requestOverlay");
            if (throwing)
                throw new Error("fixture overlay failure");
            return accepted;
        }
    }

    component ThrowingBackend: QtObject {
        property bool canHibernate: true
        property bool switchBackSupported: true
        property var calls: []

        function lock(): void { throw new Error("fixture failure"); }
        function switchBack(): void { throw new Error("fixture switch-back failure"); }
    }

    readonly property SessionService service: SessionService {}
    readonly property FakeBackend backend: FakeBackend {}
    readonly property ThrowingBackend throwing: ThrowingBackend {}
    readonly property DecliningBackend declining: DecliningBackend {}
    readonly property FakeLockController lockController: FakeLockController {}

    property int assertions: 0

    function check(condition, message): void {
        assertions++;
        if (!condition)
            throw new Error(message);
    }

    function equal(actual, expected, message): void {
        check(actual === expected,
            message + ": " + JSON.stringify(actual) + " != " + JSON.stringify(expected));
    }

    function callsAre(expected, message): void {
        equal(JSON.stringify(backend.calls), JSON.stringify(expected),
            message + " (recorded " + JSON.stringify(backend.calls) + ")");
    }

    function reset(): void {
        backend.calls = [];
        service.lastResult = {};
    }

    function expectOutcome(expected, message): void {
        equal(service.lastResult.outcome, expected, message);
    }

    function expectConsumedNoDispatch(message): void {
        equal(service.lastResult.consumed, true, message + " consumed");
        equal(service.lastResult.dispatched, false, message + " not dispatched");
        equal(service.lastResult.requested, false, message + " not requested");
        equal(service.lastResult.succeeded, false, message + " not succeeded");
    }

    function expectRequested(call, message): void {
        expectOutcome("requested", message + " outcome");
        equal(service.lastResult.dispatched, true, message + " dispatched");
        equal(service.lastResult.requested, true, message + " requested");
        equal(service.lastResult.succeeded, false, message + " not succeeded");
        // The void backend proves dispatch, not success. Its explanatory prose
        // is not part of the command contract.
        callsAre([call], message + " recorded exactly one call");
    }

    function expectActionsUnavailable(message): void {
        for (const action of service.actionNames) {
            const state = service.sessionAction(action);
            check(state && state.available === false, message + " " + action + " unavailable");
            check(state && state.dispatchable === false, message + " " + action + " not dispatchable");
        }
    }

    function run(): void {
        // --- Safe construction and no fallback surface -----------------------
        equal(service.enabled, false, "disabled construction");
        equal(service.actionsEnabled, false, "actions disabled construction");
        equal(service.backend, null, "no backend construction");
        equal(service.backendError, "", "no construction error");
        equal(service.dispatchEnabled, false, "dispatch disabled construction");
        equal(service.status, "disabled", "status disabled");
        check(service.reason.length > 0, "disabled reason");
        equal(service.available, false, "disabled not available");
        equal(service.hibernateCapabilityKnown, false, "disabled hibernate unknown");
        equal(service.hibernateSupported, false, "disabled hibernate unsupported");
        equal(service.canHibernate, false, "disabled canHibernate false");
        equal(service.switchBackSupported, false, "disabled switch back unsupported");
        equal(service.switchBackPending, false, "disabled switch back not pending");
        equal(service.switchBackError, "", "disabled switch back has no error");
        equal(service.switchBackDisableAutostart, false, "switch back keeps autostart by default");
        // The confirmation gate is gone: destructive actions dispatch directly,
        // so no confirm surface exists on the service.
        equal(service.confirm, undefined, "no confirm step");
        check(service.actionNames.length === 8, "eight explicit actions");
        for (const action of ["lock", "logout", "shutdown", "reboot", "suspend", "hibernate", "firmware", "switchback"]) {
            check(service.actionDefinitions[action], "definition " + action);
        }
        check(service.actionDefinitions.suspendthenhibernate, "explicit unsupported combined action");

        // The adapter must expose no process/detached execution API.
        for (const name of ["execDetached", "Process", "createProcess", "runProcess", "spawn"]) {
            equal(service[name], undefined, "no fallback member " + name);
        }

        equal(service.exec(["lock"]), true, "disabled command consumed");
        expectOutcome("disabled", "disabled outcome");
        expectConsumedNoDispatch("disabled command");
        service.request(["lock"]);
        expectOutcome("disabled", "disabled request outcome");

        // --- Allowlist resolution -------------------------------------------
        equal(service.resolveCommand(["lock"]), "lock", "canonical lock");
        equal(service.resolveCommand(["loginctl", "lock-session"]), "lock", "loginctl lock alias");
        equal(service.resolveCommand(["systemctl", "poweroff"]), "shutdown", "systemctl poweroff alias");
        equal(service.resolveCommand(["loginctl", "terminate-user", ""]), "logout", "terminate-user alias");
        equal(service.resolveCommand(["shutdown"]), "shutdown", "canonical shutdown");
        equal(service.resolveCommand(["poweroff"]), "shutdown", "poweroff alias");
        equal(service.resolveCommand(["reboot"]), "reboot", "canonical reboot");
        equal(service.resolveCommand(["suspend"]), "suspend", "canonical suspend");
        equal(service.resolveCommand(["hibernate"]), "hibernate", "canonical hibernate");
        equal(service.resolveCommand(["firmware"]), "firmware", "canonical firmware");
        equal(service.resolveCommand(["firmware-reboot"]), "firmware", "hyphenated firmware");
        equal(service.resolveCommand(["Firmware_Reboot"]), "firmware", "case/underscore firmware");
        equal(service.resolveCommand(["switch-back"]), "switchback", "hyphenated switch back");
        equal(service.resolveCommand(["Switch_Back"]), "switchback", "case/underscore switch back");
        equal(service.resolveCommand(["switch-back-to-windows"]), "switchback", "explicit switch back target");
        equal(service.resolveCommand(["switch-back", "now"]), "", "switch back extra arguments refused");
        equal(service.resolveCommand(["suspendThenHibernate"]), "suspendthenhibernate", "combined action recognized");
        equal(service.resolveCommand(["reboot", "now"]), "", "extra arguments refused");
        equal(service.resolveCommand(["loginctl", "reboot", "now"]), "", "aliased extra arguments refused");
        equal(service.resolveCommand(["rm", "-rf", "/"]), "", "arbitrary command refused");
        equal(service.resolveCommand(["lock", 1]), "", "non-string argument refused");
        equal(service.resolveCommand([]), "", "empty command refused");
        equal(service.resolveCommand(null), "", "null command refused");
        equal(service.resolveCommand("lock"), "", "bare string is not a list");

        equal(service.sessionAction("lock").supported, true, "lock supported contract");
        equal(service.sessionAction("lock").available, false, "lock unavailable while disabled");
        equal(service.sessionAction(["logout"]).destructive, true, "logout is destructive (information only)");
        equal(service.sessionAction(["logout"]).available, false, "logout unavailable while disabled");
        equal(service.sessionAction(["switch-back"]).supported, true, "switch back supported contract");
        equal(service.sessionAction(["switch-back"]).available, false, "switch back unavailable while disabled");
        equal(service.sessionAction("bogus").supported, false, "unknown action unsupported");
        equal(service.sessionAction([]).supported, false, "empty action unsupported");

        // --- Enabled without a backend --------------------------------------
        service.enabled = true;
        equal(service.status, "unavailable", "enabled without backend unavailable");
        equal(service.available, false, "enabled without backend not available");
        equal(service.switchBackSupported, false, "enabled without backend switch back unsupported");
        equal(service.exec(["lock"]), true, "missing backend command consumed");
        expectOutcome("unavailable", "missing backend outcome");
        expectConsumedNoDispatch("missing backend");
        equal(service.sessionAction("lock").capability, false, "missing backend lock capability false");
        equal(service.sessionAction("switchback").capability, false, "missing backend switch back capability false");

        service.backendError = "Fixture facade load failure";
        equal(service.status, "unavailable", "facade failure unavailable");
        equal(service.reason, service.backendError, "facade failure reason verbatim");
        service.backendError = "";

        // --- Observe-only mode ----------------------------------------------
        service.backend = backend;
        equal(service.status, "observing", "observe status");
        equal(service.available, true, "observe available");
        equal(service.hibernateCapabilityKnown, true, "observe capability known");
        equal(service.hibernateSupported, false, "observe hibernate unavailable by default");
        service.actionsEnabled = false;
        equal(service.exec(["lock"]), true, "observe command consumed");
        expectOutcome("actions-disabled", "observe refusal outcome");
        expectConsumedNoDispatch("observe refusal");
        callsAre([], "observe refusal sends no call");
        equal(service.sessionAction("lock").capability, true, "observe lock capability observed");
        equal(service.sessionAction("lock").dispatchable, false, "observe lock not dispatchable");
        equal(service.sessionAction("lock").available, false, "observe lock unavailable for UI");
        equal(service.switchBackSupported, true, "observe switch back capability observed");
        equal(service.sessionAction("switchback").capability, true, "observe switch back capability");
        equal(service.sessionAction("switchback").available, false, "observe switch back unavailable for UI");
        equal(service.dispatchEnabled, false, "observe mode keeps dispatch disabled");
        expectActionsUnavailable("observe mode");

        equal(service.exec(["caelestia-m1-unavailable-probe"]), true, "observe unknown consumed");
        expectOutcome("unsupported", "observe unknown outcome");
        expectConsumedNoDispatch("observe unknown");
        callsAre([], "observe unknown sends no call");

        backend.canHibernate = true;
        equal(service.hibernateSupported, true, "observe hibernate capability follows backend");
        equal(service.sessionAction("hibernate").capability, true, "observe hibernate capability true");
        equal(service.sessionAction("hibernate").available, false, "observe hibernate still unavailable for UI");
        backend.canHibernate = false;

        // --- Dispatch opt-in: non-destructive actions -----------------------
        service.actionsEnabled = true;
        equal(service.status, "actions-enabled", "actions status");
        equal(service.dispatchEnabled, true, "dispatch enabled");
        equal(service.sessionAction("lock").available, true, "lock available with actions opt-in");
        equal(service.sessionAction("suspend").available, true, "suspend available with actions opt-in");
        equal(service.sessionAction("hibernate").available, false, "hibernate unavailable without capability");
        equal(service.sessionAction("hibernate").capability, false, "hibernate capability false");
        equal(service.sessionAction("switchback").available, true, "switch back available with actions opt-in");
        equal(service.sessionAction("switchback").capability, true, "switch back capability true");

        reset();
        equal(service.exec(["lock"]), true, "lock exec consumed");
        expectRequested("lock", "lock dispatch");
        equal(service.lastResult.action, "lock", "lock action recorded");
        equal(service.lastResult.command.length, 1, "lock command recorded");
        equal(service.lastResult.command[0], "lock", "lock token recorded");
        callsAre(["lock"], "lock called once");

        reset();
        equal(service.exec(["loginctl", "lock-session"]), true, "lock alias consumed");
        expectRequested("lock", "lock alias dispatch");

        // The opt-in overlay is a lock-controller handoff, not a new arbitrary
        // command. An accepted request consumes the trigger without invoking
        // LockWorkStation; refusal or failure falls back to the real lock.
        lockController.available = true;
        lockController.accepted = true;
        lockController.throwing = false;
        lockController.calls = [];
        service.lockController = lockController;
        reset();
        equal(service.exec(["lock"]), true, "overlay lock consumed");
        expectOutcome("requested", "overlay lock outcome");
        equal(service.lastResult.dispatched, true, "overlay lock dispatched");
        equal(service.lastResult.succeeded, false, "overlay lock does not claim unlock success");
        callsAre([], "accepted overlay skips Windows lock backend");
        equal(JSON.stringify(lockController.calls), JSON.stringify(["requestOverlay"]),
            "accepted overlay invoked controller once");

        lockController.accepted = false;
        lockController.calls = [];
        reset();
        equal(service.exec(["lock"]), true, "refused overlay lock consumed");
        expectRequested("lock", "refused overlay falls back to Windows lock");
        equal(JSON.stringify(lockController.calls), JSON.stringify(["requestOverlay"]),
            "refused overlay still tried controller once");

        lockController.accepted = true;
        lockController.throwing = true;
        lockController.calls = [];
        reset();
        equal(service.exec(["lock"]), true, "throwing overlay lock consumed");
        expectRequested("lock", "throwing overlay falls back to Windows lock");
        equal(JSON.stringify(lockController.calls), JSON.stringify(["requestOverlay"]),
            "throwing overlay tried controller once");

        lockController.throwing = false;
        lockController.available = false;
        lockController.calls = [];
        reset();
        equal(service.exec(["lock"]), true, "unavailable overlay lock consumed");
        expectRequested("lock", "unavailable overlay uses Windows lock");
        callsAre(["lock"], "unavailable overlay reaches Windows lock exactly once");
        equal(lockController.calls.length, 0, "unavailable overlay is not invoked");
        service.lockController = null;

        reset();
        service.request(["suspend"]);
        expectRequested("suspend", "suspend dispatch");

        reset();
        service.request(["systemctl", "suspend"]);
        expectRequested("suspend", "suspend alias dispatch");

        // --- Switch back to Windows ----------------------------------------
        // The shell acknowledges the action like any other session command and
        // hands the autostart choice to the installed launcher. Neither branch
        // has a detached fallback in this service.
        reset();
        service.switchBackDisableAutostart = true;
        equal(service.exec(["switch-back"]), true, "switch back exec consumed");
        expectRequested("switchBack:no-autostart", "switch back dispatch removes autostart");
        equal(service.lastResult.action, "switchback", "switch back action recorded");
        equal(service.lastResult.command.length, 1, "switch back command recorded");
        equal(service.lastResult.command[0], "switch-back", "switch back token recorded");
        callsAre(["switchBack:no-autostart"], "switch back called once");

        reset();
        service.switchBackDisableAutostart = false;
        service.request(["switchback"]);
        expectRequested("switchBack:keep-autostart", "switch back dispatch keeps autostart");
        equal(service.lastResult.action, "switchback", "native switch back spelling recorded");

        // Pending/error are observable pass-throughs from the backend so the UI
        // can acknowledge the handoff and show the bounded timeout failure.
        reset();
        backend.switchBackPending = true;
        backend.switchBackError = "Fixture handoff timeout.";
        equal(service.switchBackPending, true, "pending handoff is observable");
        equal(service.switchBackError, "Fixture handoff timeout.", "handoff error is observable");
        backend.switchBackPending = false;
        backend.switchBackError = "";

        // The installed launcher is the capability. Without it the command is
        // still consumed so the caller can never reach execDetached.
        reset();
        backend.switchBackSupported = false;
        equal(service.switchBackSupported, false, "switch back capability follows backend");
        equal(service.sessionAction("switchback").capability, false, "gated switch back capability false");
        equal(service.sessionAction("switchback").available, false, "gated switch back unavailable");
        equal(service.exec(["switch-back"]), true, "gated switch back consumed");
        expectOutcome("unsupported", "gated switch back outcome");
        expectConsumedNoDispatch("gated switch back");
        callsAre([], "gated switch back sends no call");
        backend.switchBackSupported = true;

        reset();
        backend.canHibernate = true;
        equal(service.hibernateSupported, true, "hibernate capability after backend update");
        equal(service.sessionAction("hibernate").available, true, "hibernate available with capability");
        equal(service.sessionAction("hibernate").capability, true, "hibernate capability true");
        equal(service.exec(["hibernate"]), true, "hibernate exec consumed");
        expectRequested("hibernate", "hibernate dispatch");

        // --- Hibernate capability gating ------------------------------------
        reset();
        backend.canHibernate = false;
        equal(service.hibernateSupported, false, "hibernate gated off when unavailable");
        equal(service.sessionAction("hibernate").capability, false, "gated hibernate capability false");
        equal(service.sessionAction("hibernate").available, false, "gated hibernate unavailable");
        equal(service.exec(["hibernate"]), true, "gated hibernate consumed");
        expectOutcome("unsupported", "gated hibernate outcome");
        expectConsumedNoDispatch("gated hibernate");
        callsAre([], "gated hibernate sends no call");

        equal(service.exec(["suspendThenHibernate"]), true, "combined action consumed");
        expectOutcome("unsupported", "combined action unsupported");
        expectConsumedNoDispatch("combined action");
        callsAre([], "combined action sends no call");

        // --- Destructive actions dispatch immediately ------------------------
        // Upstream Caelestia's session panel calls exec() straight through, so
        // each destructive command is exactly one backend call, first try.
        for (const row of [
            {command: ["logout"], action: "logout", call: "logout"},
            {command: ["shutdown"], action: "shutdown", call: "shutdown"},
            {command: ["poweroff"], action: "shutdown", call: "shutdown"},
            {command: ["reboot"], action: "reboot", call: "reboot"},
            {command: ["firmware-reboot"], action: "firmware", call: "rebootToFirmware"}
        ]) {
            reset();
            equal(service.exec(row.command), true, row.command[0] + " exec consumed");
            expectRequested(row.call, row.command[0] + " dispatch");
            equal(service.lastResult.action, row.action, row.command[0] + " action recorded");
            equal(service.sessionAction(row.action).destructive, true,
                row.action + " stays marked destructive as information only");
            equal(service.sessionAction(row.action).available, true,
                row.action + " available with dispatch opt-in");
        }

        // The dispatch opt-in is still the only gate: with it off, none of the
        // destructive actions reaches the backend.
        service.actionsEnabled = false;
        for (const command of [["logout"], ["shutdown"], ["poweroff"], ["reboot"], ["firmware-reboot"]]) {
            reset();
            equal(service.exec(command), true, "disabled " + command[0] + " consumed");
            expectOutcome("actions-disabled", "disabled " + command[0] + " outcome");
            expectConsumedNoDispatch("disabled " + command[0]);
            callsAre([], "disabled " + command[0] + " sends no call");
        }
        service.actionsEnabled = true;

        // Two destructive commands in a row dispatch twice; nothing is held or
        // replaced between them.
        reset();
        equal(service.exec(["logout"]), true, "first immediate logout consumed");
        equal(service.exec(["shutdown"]), true, "second immediate shutdown consumed");
        expectOutcome("requested", "second destructive dispatch outcome");
        equal(service.lastResult.action, "shutdown", "second destructive action recorded");
        equal(service.lastResult.dispatched, true, "second destructive dispatched");
        callsAre(["logout", "shutdown"], "both destructive commands dispatched once each");

        // --- Unknown/arbitrary commands consumed without execution ----------
        reset();
        equal(service.exec(["rm", "-rf", "/"]), true, "arbitrary command consumed");
        expectOutcome("unsupported", "arbitrary command outcome");
        expectConsumedNoDispatch("arbitrary command");
        equal(service.lastResult.action, "", "arbitrary command has no action");
        equal(service.lastResult.command.length, 3, "arbitrary command is recorded verbatim");
        callsAre([], "arbitrary command sends no call");

        equal(service.exec([]), true, "empty command consumed");
        expectOutcome("unsupported", "empty command outcome");
        equal(service.exec(null), true, "null command consumed");
        expectOutcome("unsupported", "null command outcome");
        equal(service.exec("reboot"), true, "bare string command consumed");
        expectOutcome("unsupported", "bare string command outcome");
        equal(service.exec(["reboot", "now"]), true, "extra-argument command consumed");
        expectOutcome("unsupported", "extra-argument command outcome");
        equal(service.exec(["reboot", 1]), true, "non-string token consumed");
        expectOutcome("unsupported", "non-string token outcome");
        callsAre([], "malformed commands send no call");

        // --- Backend shape robustness ---------------------------------------
        reset();
        service.backend = {canHibernate: true};
        equal(service.hibernateSupported, true, "bare backend canHibernate observed");
        equal(service.sessionAction("lock").capability, true, "bare backend capability reported");
        equal(service.exec(["lock"]), true, "bare backend command consumed");
        expectOutcome("unsupported", "missing backend method unsupported");
        expectConsumedNoDispatch("missing backend method");
        callsAre([], "missing backend method sends no call");
        equal(service.switchBackSupported, false, "bare backend switch back unsupported");
        equal(service.exec(["switch-back"]), true, "bare backend switch back consumed");
        expectOutcome("unsupported", "missing switch back method unsupported");
        expectConsumedNoDispatch("missing switch back method");
        callsAre([], "missing switch back method sends no call");

        service.backend = {canHibernate: 1};
        equal(service.hibernateSupported, false, "non-boolean hibernate capability rejected");
        equal(service.exec(["hibernate"]), true, "non-boolean hibernate consumed");
        expectOutcome("unsupported", "non-boolean hibernate unsupported");

        service.backend = throwing;
        equal(service.exec(["lock"]), true, "throwing backend command consumed");
        expectOutcome("failed", "throwing backend outcome");
        equal(service.lastResult.dispatched, false, "throwing backend not dispatched");
        equal(service.lastResult.succeeded, false, "throwing backend not succeeded");
        callsAre([], "throwing backend records no successful call");
        equal(service.exec(["switch-back"]), true, "throwing switch back consumed");
        expectOutcome("failed", "throwing switch back outcome");
        equal(service.lastResult.dispatched, false, "throwing switch back not dispatched");
        callsAre([], "throwing switch back records no successful call");

        // A declined handoff is not a request. The backend is the only layer
        // that can see its own pending guard, so its false result is honored.
        service.backend = declining;
        equal(service.switchBackPending, true, "declining backend pending state observed");
        equal(service.switchBackError, "A previous handoff is still pending.", "declining backend error observed");
        equal(service.exec(["switch-back"]), true, "declined switch back consumed");
        expectOutcome("failed", "declined switch back outcome");
        equal(service.lastResult.dispatched, false, "declined switch back not dispatched");
        equal(service.lastResult.succeeded, false, "declined switch back not succeeded");
        equal(JSON.stringify(declining.calls), JSON.stringify(["declined:keep-autostart"]),
            "declined switch back called once");
        service.backend = backend;
        reset();
        backend.canHibernate = true;

        // --- Disable clears observation and dispatch ------------------------
        service.exec(["shutdown"]);
        expectRequested("shutdown", "shutdown dispatches immediately before disable");
        service.enabled = false;
        equal(service.status, "disabled", "disable returns to disabled");
        equal(service.available, false, "disable clears availability");
        equal(service.hibernateSupported, false, "disable clears hibernate capability");
        expectActionsUnavailable("disabled after use");
        equal(service.exec(["lock"]), true, "post-disable command consumed");
        expectOutcome("disabled", "post-disable outcome");
        expectConsumedNoDispatch("post-disable");
        callsAre(["shutdown"], "disable prevents any further dispatch");

        // --- Verified result and capability counts --------------------------
        equal(service.lastResult.succeeded, false, "no success claim");
        equal(service.lastResult.requested, false, "disabled result is not a request");
        check(JSON.stringify(service.lastResult).indexOf("\"succeeded\":true") < 0,
            "serialized result never claims success");

        console.log("CAELESTIA_SESSION_FIXTURE_PASS " + JSON.stringify({assertions: assertions}));
        Qt.quit();
    }

    Component.onCompleted: Qt.callLater(() => {
        try {
            test.run();
        } catch (error) {
            console.error("CAELESTIA_SESSION_FIXTURE_FAIL " + error.message);
            Qt.exit(1);
        }
    })
}
