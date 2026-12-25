pragma ComponentBehavior: Bound

import QtQuick

// Standalone lifecycle fixture. Imports no Quickshell/native notification
// module or configuration object, creates no NotificationServer, reads no
// environment or hardware, and never constructs Notifs.qml.
// Intended runner:
//   powershell -NoProfile -File windows/scripts/Test-NotificationService.ps1 -QtPrefix <Windows Qt prefix>
// The runner uses Qt qml.exe offscreen with only this file and
// NotificationsService.qml.
QtObject {
    id: test

    component FakeAction: QtObject {
        property string identifier: ""
        property string text: ""
        property var notification: null
        property int invokeCalls: 0

        // Models the native action invoke: a non-resident notification is
        // closed as dismissed, which for a mirrored record removes the real
        // Windows toast. The notification is wired per test so local-action
        // contracts stay observable independently of the auto-close.
        function invoke(): void {
            invokeCalls++;
            if (notification && !notification.resident)
                notification.dismiss();
        }
    }

    component FakeNotification: QtObject {
        id: fake

        property int id: 1
        property string appName: "Fixture"
        property string appIcon: ""
        property string summary: "Fixture summary"
        property string body: "Fixture body"
        property string image: ""
        property var hints: ({})
        property real expireTimeout: 5000
        property int urgency: 1
        property bool resident: false
        property bool hasActionIcons: false
        property var actions: []
        property string desktopEntry: ""

        property int dismissCalls: 0
        property int expireCalls: 0
        signal closed(int reason)

        function dismiss(): void {
            dismissCalls++;
            closed(2);
        }

        function expire(): void {
            expireCalls++;
            closed(1);
        }
    }

    component FakeBackend: QtObject {
        property bool ready: true
        property string ownership: "owner"
        property bool mirrorSystemNotifications: false
        property bool systemMirrorActive: false
        property int systemNotificationAccess: 0
        // Process-lifetime consent latch, as the consent-fix backend keeps it.
        property bool accessRequested: false
        property int requestAccessCalls: 0
        property int setMirroringCalls: 0
        property bool lastMirroringValue: false
        property int setAccessObservationCalls: 0
        property bool lastAccessObservation: false
        property int refreshAccessStatusCalls: 0
        property int activateMirroredCalls: 0
        property var activateMirroredIds: []
        property var refreshHandler: null
        signal notificationReceived(var notification)

        // Mirrors the native wrapper's explicit consent/enable path so the
        // fixture can prove when and how often the service reaches it. The
        // request latches, exactly as the process-lifetime backend latch.
        function requestAccess(): void {
            requestAccessCalls++;
            accessRequested = true;
        }

        function setMirroring(enabled): void {
            setMirroringCalls++;
            lastMirroringValue = enabled === true;
            mirrorSystemNotifications = enabled === true;
        }

        // Non-prompting consent observation, separate from mirroring, owned by
        // generation like the native backend. With a host the generation and the
        // observing state are process-lifetime and shared across backends.
        property var host: null
        property int localGeneration: 0
        property int claimCalls: 0
        property int lastObservationToken: 0

        property int claimedToken: 0

        function claimAccessObservation(): int {
            claimCalls++;
            claimedToken = host ? host.claim() : ++localGeneration;
            return claimedToken;
        }

        // The native facade holds its claimed generation as a lease and
        // releases it when destroyed, through the same generation check.
        Component.onDestruction: {
            if (host && claimedToken !== 0)
                host.write(false, claimedToken);
        }

        function setAccessObservation(enabled, token): void {
            setAccessObservationCalls++;
            lastAccessObservation = enabled === true;
            lastObservationToken = token;
            if (host)
                host.write(enabled === true, token);
        }

        // The consent-fix revision's non-prompting status query.
        function refreshAccessStatus(): void {
            refreshAccessStatusCalls++;
            if (typeof refreshHandler === "function")
                refreshHandler();
        }

        // The consent-fix revision's mirrored activation without dismissal.
        function activateMirrored(id): bool {
            activateMirroredCalls++;
            activateMirroredIds.push(String(id));
            return true;
        }
    }

    // The process-lifetime observation state of the native server: it outlives
    // every service object, hands out generations and ignores a write from any
    // generation but the latest (token 0 is never valid).
    component ObservationHost: QtObject {
        property int generation: 0
        property bool observing: false
        property int writes: 0
        property int refused: 0
        property var history: []

        function claim(): int {
            return ++generation;
        }

        function write(enabled, token): bool {
            history.push((enabled ? "on" : "off") + "@" + token);
            if (token === 0 || token !== generation) {
                refused++;
                return false;
            }
            writes++;
            observing = enabled;
            return true;
        }
    }

    // The pinned backend revision: no process latch, no non-prompting query
    // and no mirrored activation member. The service must feature-detect all
    // three and stay consent-safe against it.
    component PinnedFakeBackend: QtObject {
        property bool ready: true
        property string ownership: "owner"
        property bool mirrorSystemNotifications: false
        property bool systemMirrorActive: false
        property int systemNotificationAccess: 0
        property int requestAccessCalls: 0
        property int setMirroringCalls: 0
        property bool lastMirroringValue: false
        signal notificationReceived(var notification)

        function requestAccess(): void {
            requestAccessCalls++;
        }

        function setMirroring(enabled): void {
            setMirroringCalls++;
            lastMirroringValue = enabled === true;
            mirrorSystemNotifications = enabled === true;
        }
    }

    readonly property FakeBackend fixture: FakeBackend {}

    readonly property NotificationsService service: NotificationsService {
        enabled: false
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        shellAssetsDirectory: "C:/fixtures/shell/assets"
        defaultExpireTimeout: 5000
        fullscreenExpireTimeout: 2000
        expirePopups: true
    }

    readonly property NotificationsService restoredService: NotificationsService {
        enabled: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        shellAssetsDirectory: "C:/fixtures/shell/assets"
        defaultExpireTimeout: 5000
    }

    // Independent backends/services keep each mirroring policy isolated so a
    // consent or dismissal test cannot mask another.
    readonly property FakeBackend mirrorFixture: FakeBackend {}
    readonly property FakeBackend replacementFixture: FakeBackend {}
    readonly property FakeBackend dismissFixture: FakeBackend {}
    readonly property FakeBackend appOpenFixture: FakeBackend {}
    readonly property FakeBackend nextBackend: FakeBackend { ready: true }
    readonly property FakeBackend deniedFixture: FakeBackend {}

    readonly property NotificationsService replacementService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        backend: replacementFixture
    }
    readonly property FakeBackend autoFixture: FakeBackend {}
    readonly property FakeBackend recoveryFixture: FakeBackend {}
    readonly property FakeBackend reloadFixture: FakeBackend {}
    readonly property FakeBackend existingAccessFixture: FakeBackend { ready: false }
    readonly property PinnedFakeBackend pinnedFixture: PinnedFakeBackend {}

    readonly property NotificationsService existingAccessService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        useExistingAccess: true
        backend: existingAccessFixture
    }

    readonly property NotificationsService mirrorService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        defaultExpireTimeout: 5000
        backend: mirrorFixture
        accessPollBudget: 5
    }

    readonly property NotificationsService dismissService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        windowsDismissOptIn: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        backend: dismissFixture
    }

    readonly property NotificationsService appOpenService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        appOpenOptIn: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        backend: appOpenFixture
    }

    readonly property NotificationsService deniedService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        backend: deniedFixture
        accessPollBudget: 5
    }

    // Ownership transitions and the closed-centre re-grant path keep their own
    // counters so the long mirroring fixture stays readable.
    readonly property FakeBackend ownershipFixture: FakeBackend {}
    readonly property NotificationsService ownershipService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        useExistingAccess: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        backend: ownershipFixture
    }

    readonly property FakeBackend revocationFixture: FakeBackend {}
    readonly property NotificationsService revocationService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        backend: revocationFixture
        accessPollBudget: 5
    }

    readonly property NotificationsService autoService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        backend: autoFixture
    }

    // Finding 4: a bounded denied poll observes recovery through the
    // non-prompting access query.
    readonly property NotificationsService recoveryService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        backend: recoveryFixture
        accessPollBudget: 5
    }

    // Finding 5: a fresh service object reconciling with the process-lifetime
    // consent latch of an already-used backend, as after a QML reload.
    readonly property NotificationsService reloadService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        backend: reloadFixture
    }

    // The shared build at the pinned backend revision: no latch, no query and
    // no mirrored activation member may ever be assumed.
    readonly property NotificationsService pinnedService: NotificationsService {
        enabled: true
        mirrorOptIn: true
        appOpenOptIn: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        backend: pinnedFixture
    }

    // Third isolated instance used only for the startup-history merge case: it
    // is enabled per test and delivered to directly, so the shared fixture
    // signal cannot leak records into it.
    readonly property NotificationsService mergeService: NotificationsService {
        enabled: false
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        shellAssetsDirectory: "C:/fixtures/shell/assets"
        defaultExpireTimeout: 5000
        backend: fixture
    }

    // Isolated instances for the history cap and the fullscreen wiring.
    readonly property FakeBackend capFixture: FakeBackend {}
    readonly property NotificationsService capService: NotificationsService {
        enabled: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        shellAssetsDirectory: "C:/fixtures/shell/assets"
        backend: capFixture
        maxHistoryCount: 5
    }

    // Isolated instance for the session-long no-save latch after an
    // unreadable history load, with a backend so notifications can arrive.
    readonly property FakeBackend historyFailureFixture: FakeBackend {}
    readonly property NotificationsService historyFailureService: NotificationsService {
        enabled: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        shellAssetsDirectory: "C:/fixtures/shell/assets"
        backend: historyFailureFixture
    }

    property bool fullscreenActive: false
    readonly property FakeBackend fullscreenFixture: FakeBackend {}
    readonly property NotificationsService fullscreenService: NotificationsService {
        enabled: true
        profileRoot: "C:/fixtures/profile"
        stateDirectory: "C:/fixtures/profile/state"
        shellAssetsDirectory: "C:/fixtures/shell/assets"
        backend: fullscreenFixture
        fullscreenProvider: () => test.fullscreenActive
    }

    readonly property FakeAction actionOne: FakeAction {
        identifier: "default"
        text: "Open"
    }
    readonly property FakeAction actionTwo: FakeAction {
        identifier: "reply"
        text: "Reply"
    }

    property int assertions: 0
    property int dismissalsBeforeImages: 0
    property int historySignals: 0
    property var asyncRecord: null
    // The locked record evicted by the cap test: released during the async
    // phase so its deferred destruction can be observed after the event loop.
    property var evictedRecord: null
    property var evictedLockKey: null

    function check(condition, message): void {
        assertions++;
        if (!condition)
            throw new Error(message);
    }

    function noteHistorySignal(): void {
        historySignals++;
    }

    function close(actual, expected, message): void {
        check(Math.abs(actual - expected) < 0.000001, message + ": " + actual + " != " + expected);
    }

    function expectStatus(expected, message): void {
        check(service.status === expected,
            message + ": status " + service.status + " != " + expected + " (" + service.reason + ")");
    }

    function expectStatusFor(target, expected, message): void {
        check(target.status === expected,
            message + ": status " + target.status + " != " + expected + " (" + target.reason + ")");
    }

    function makeNotification(id, summary, hints): FakeNotification {
        return notificationComponent.createObject(test, {
            id: id,
            summary: summary,
            hints: hints ?? ({})
        });
    }

    readonly property Component notificationComponent: Component {
        FakeNotification {}
    }

    readonly property Component actionComponent: Component {
        FakeAction {}
    }

    // Service objects created and destroyed at runtime, to prove observation
    // ownership across teardown and replacement against a process-lifetime host.
    readonly property Component observationHostComponent: Component {
        ObservationHost {}
    }

    readonly property Component observationBackendComponent: Component {
        FakeBackend {}
    }

    readonly property Component observationServiceComponent: Component {
        NotificationsService {
            profileRoot: "C:/fixtures/profile"
            stateDirectory: "C:/fixtures/profile/state"
            shellAssetsDirectory: "C:/fixtures/shell/assets"
        }
    }

    property var observationScenarios: ({})

    function makeObservationService(host, mirrorOptIn): var {
        const fakeBackend = observationBackendComponent.createObject(test, {host: host});
        const created = observationServiceComponent.createObject(test, {
            enabled: true,
            mirrorOptIn: mirrorOptIn,
            backend: fakeBackend
        });
        return {service: created, backend: fakeBackend};
    }

    // Counts the scanner stages a body reaches.
    readonly property Component scanCountingComponent: Component {
        NotificationsService {
            property int scans: 0

            function stripHtmlMediaTags(text): string {
                scans++;
                return String(text);
            }
        }
    }

    function verifyPlainBodies(): void {
        const counting = scanCountingComponent.createObject(test);
        const plain = "Tom & Jerry! (100%) \\ &lt;img src=x&gt; &#60;img&#62; &#91;a&#93;: b\n> done]";
        check(counting.sanitizeBody(plain) === plain && counting.scans === 0,
            "a body without < or [ is returned unscanned");
        check(counting.sanitizeBody("x".repeat(counting.maxBodyLength + 5)).length === counting.maxBodyLength
            && counting.scans === 0, "an unscanned body is still capped");
        counting.sanitizeBody("a < b");
        check(counting.scans > 0, "a body with < is scanned");
        counting.scans = 0;
        counting.sanitizeBody("a [ b");
        check(counting.scans > 0, "a body with [ is scanned");
        counting.destroy();
    }

    function verifyBatchClear(): void {
        const made = makeObservationService(null, false);
        const batch = made.service;
        const source = made.backend;
        let listChanges = 0;
        let saves = 0;
        batch.listChanged.connect(() => listChanges++);
        batch.historyChanged.connect(() => saves++);
        const deliver = (id, hints) => {
            const notification = makeNotification(id, "Batch " + id, hints);
            source.notificationReceived(notification);
            return notification;
        };
        const reset = () => {
            listChanges = 0;
            saves = 0;
        };

        // One list change and one save, whatever the count.
        const plain = [];
        for (let i = 0; i < 40; i++)
            plain.push(deliver(5000 + i));
        reset();
        batch.clearAll();
        check(batch.list.length === 0, "a batch clear empties the list");
        check(listChanges === 1, "a batch clear changes the list once, not " + listChanges);
        check(saves === 1, "a batch clear announces one save, not " + saves);
        check(plain.every(item => item.dismissCalls === 1) && batch.localDismissals === 40,
            "a batch clear dismisses every local notification once");
        reset();
        batch.clearAll();
        check(listChanges === 0 && saves === 0, "clearing an empty list changes nothing");

        // Closing a subset, as the sidebar does.
        const subset = [];
        for (let i = 0; i < 6; i++)
            subset.push(deliver(5100 + i));
        const survivors = batch.list.filter(record => Number(record.notificationId) < 5102);
        reset();
        batch.closeRecords(batch.list.filter(record => !survivors.includes(record)));
        check(listChanges === 1 && saves === 1 && batch.list.length === 2
            && batch.list.every((record, i) => record === survivors[i] && !record.closed),
            "closing a subset is one change and keeps the others in order");
        check(subset.filter(item => item.dismissCalls === 1).length === 4,
            "closing a subset dismisses only that subset");
        batch.clearAll();

        // A lock keeps its record listed, closed and undismissed.
        const held = deliver(5200);
        deliver(5201);
        const heldRecord = batch.recordForNotificationId(5200);
        const key = {};
        heldRecord.lock(key);
        batch.clearAll();
        check(batch.list.length === 1 && batch.list[0] === heldRecord && heldRecord.closed
            && held.dismissCalls === 0, "a locked record survives a batch clear");
        batch.clearAll();
        check(batch.list.length === 1 && held.dismissCalls === 0,
            "a second clear does not release a lock");
        reset();
        heldRecord.unlock(key);
        check(batch.list.length === 0 && held.dismissCalls === 1 && saves === 1,
            "the last unlock removes and dismisses the record");

        // A dismissal handler that delivers, closes, expires and locks others.
        const first = deliver(5300);
        const lateLocked = deliver(5301);
        const expired = deliver(5302);
        const nested = deliver(5303);
        const trigger = deliver(5304);
        const records = {};
        for (const record of batch.list)
            records[record.notificationId] = record;
        let arrival = null;
        trigger.closed.connect(() => {
            records["5303"].close();
            expired.expire();
            records["5301"].lock(key);
            arrival = deliver(5305);
        });
        const localBefore = batch.localDismissals;
        batch.clearAll();
        check(nested.dismissCalls === 1 && first.dismissCalls === 1 && trigger.dismissCalls === 1,
            "a record closed by a handler is dismissed exactly once");
        check(expired.dismissCalls === 0, "a record its owner closed meanwhile is not dismissed");
        check(batch.localDismissals === localBefore + 3, "re-entrant closes are counted once each");
        check(batch.list.length === 2 && arrival.dismissCalls === 0
            && batch.list[0].notification === arrival && !batch.list[0].closed,
            "a notification arriving during the clear is kept");
        check(batch.list[1] === records["5301"] && records["5301"].closed
            && lateLocked.dismissCalls === 0, "a record locked during the clear stays listed");
        records["5301"].unlock(key);
        check(lateLocked.dismissCalls === 1 && batch.list.length === 1,
            "a record locked during the clear is dismissed on its unlock");

        // Relisted records return to their places, below any arrival.
        const olderLocked = deliver(5350);
        const survivor = deliver(5351);
        const newerLocked = deliver(5352);
        const relister = deliver(5353);
        const relisted = [5352, 5350].map(id => batch.recordForNotificationId(id));
        const survivorRecord = batch.recordForNotificationId(5351);
        relister.closed.connect(() => relisted.forEach(record => record.lock(key)));
        batch.closeRecords(batch.list.filter(record => record !== survivorRecord
            && record.notification !== arrival));
        check(batch.list.length === 4 && batch.list[0] === relisted[0]
            && batch.list[1] === survivorRecord && batch.list[2] === relisted[1]
            && batch.list[3].notification === arrival && !survivorRecord.closed,
            "records locked during the clear keep their places");
        relisted.forEach(record => record.unlock(key));
        survivorRecord.close();
        check(batch.list.length === 1 && [olderLocked, survivor, newerLocked]
            .every(item => item.dismissCalls === 1), "relisted records are dismissed on unlock");

        // A nested clear and an unlock before the record's turn.
        const last = deliver(5400);
        const outer = deliver(5401);
        const lastRecord = batch.recordForNotificationId(5400);
        outer.closed.connect(() => {
            lastRecord.lock(key);
            lastRecord.close();
            batch.clearAll();
            lastRecord.unlock(key);
        });
        batch.clearAll();
        check(batch.list.length === 0 && last.dismissCalls === 1 && arrival.dismissCalls === 1,
            "a nested clear dismisses every record once");

        // Mirrored toasts: only the separate opt-in dismisses them.
        batch.mirrorOptIn = true;
        grantMirror(batch, source);
        source.systemMirrorActive = true;
        const localCount = batch.localDismissals;
        const hints = {"x-windows-toast-id": 7};
        const kept = deliver(5500, hints);
        const local = deliver(5501);
        const protectedBefore = batch.protectedDismissals;
        batch.clearAll();
        check(batch.list.length === 0 && kept.dismissCalls === 0 && local.dismissCalls === 1
            && batch.localDismissals === localCount + 1
            && batch.protectedDismissals === protectedBefore + 1 && batch.windowsDismissals === 0,
            "a batch clear leaves the Windows toast without the opt-in");
        batch.windowsDismissOptIn = true;
        const removed = deliver(5502, hints);
        batch.clearAll();
        check(removed.dismissCalls === 1 && batch.windowsDismissals === 1
            && batch.protectedDismissals === protectedBefore + 1,
            "a batch clear removes the Windows toast with the opt-in");
        batch.destroy();
    }

    // Phase one (synchronous): build the instances and start their teardown. A
    // QML destroy() is deferred to the event loop, so the outcome is verified
    // in finishAsync once the loop has run.
    function setupObservationOwnership(): void {
        const scenarios = {};

        // Destroy while observing: the backend outlives the object, so the
        // object must switch its own observation off.
        const hostA = observationHostComponent.createObject(test);
        const a = makeObservationService(hostA, true);
        check(hostA.observing && a.service.observationApplied
            && a.service.observationToken === hostA.generation && hostA.generation === 1,
            "an opted-in service observes under its claimed generation");
        a.service.destroy();
        scenarios.a = {host: hostA};

        // Opted-out replacement: the predecessor is still alive (a reload built
        // the new object first) and observation is on in the backend. The
        // replacement's first reconcile must say "off" explicitly instead of
        // inferring it from its own cleared flag.
        const hostB = observationHostComponent.createObject(test);
        const b1 = makeObservationService(hostB, true);
        check(hostB.observing, "the predecessor observes before the replacement exists");
        const b2 = makeObservationService(hostB, false);
        check(!hostB.observing && !b2.service.observationApplied
            && b2.service.observationToken === 2 && hostB.generation === 2
            && b2.backend.setAccessObservationCalls === 1
            && b2.backend.lastAccessObservation === false,
            "an opted-out replacement explicitly switches observation off");
        b1.service.destroy();
        scenarios.b = {host: hostB, replacement: b2};

        // Old instance destroyed after the new one enabled observation: the
        // outgoing generation's disable is refused.
        const hostC = observationHostComponent.createObject(test);
        const c1 = makeObservationService(hostC, true);
        const c2 = makeObservationService(hostC, true);
        check(hostC.observing && c2.service.observationToken === 2 && hostC.generation === 2,
            "the replacement takes the newer generation and observes");
        c1.service.destroy();
        scenarios.c = {host: hostC, replacement: c2};

        // Facade destroyed first, service afterwards: the service's own release
        // finds no live facade, so only the facade's lease can switch it off.
        const hostD = observationHostComponent.createObject(test);
        const d = makeObservationService(hostD, true);
        check(hostD.observing, "the facade-order fixture starts observing");
        d.backend.destroy();
        scenarios.d = {host: hostD, service: d.service};

        // A stale facade destroyed after a replacement facade claimed.
        const hostE = observationHostComponent.createObject(test);
        const e1 = makeObservationService(hostE, true);
        const e2 = makeObservationService(hostE, true);
        check(hostE.observing && e2.service.observationToken === 2,
            "the replacement facade's service holds the newer generation");
        e1.backend.destroy();
        scenarios.e = {host: hostE, stale: e1, replacement: e2};

        test.observationScenarios = scenarios;
    }

    // Phase two (after the event loop): the destructions have run.
    function verifyObservationOwnership(): void {
        const scenarios = test.observationScenarios;

        // The last write is the object's own release under its live generation.
        check(!scenarios.a.host.observing && scenarios.a.host.refused === 0
            && scenarios.a.host.history[scenarios.a.host.history.length - 1] === "off@1",
            "destroying an observing service switches its observation off: observing="
            + scenarios.a.host.observing + " refused=" + scenarios.a.host.refused
            + " writes=" + scenarios.a.host.writes + " history=" + scenarios.a.host.history.join(","));

        check(!scenarios.b.host.observing && scenarios.b.host.refused === 1,
            "the predecessor's late teardown is refused and the replacement stays off");
        // The opted-out replacement can still opt in later under its generation.
        scenarios.b.replacement.service.mirrorOptIn = true;
        check(scenarios.b.host.observing && scenarios.b.replacement.service.observationApplied,
            "the replacement still controls observation after the predecessor is gone");
        scenarios.b.replacement.service.destroy();

        check(scenarios.c.host.observing && scenarios.c.host.refused === 1,
            "an old instance destroyed after the new one enabled observation cannot disable it");
        scenarios.c.replacement.service.destroy();

        // The facade's lease switched observation off before the service, which
        // is destroyed next and must release against a facade that is gone.
        check(!scenarios.d.host.observing && scenarios.d.host.refused === 0,
            "a destroyed facade's lease switches observation off: history="
            + scenarios.d.host.history.join(","));
        const writesBeforeService = scenarios.d.host.history.length;
        scenarios.d.service.destroy();
        scenarios.d.writesBeforeService = writesBeforeService;

        // The stale facade's lease was refused; the newer holder still observes.
        check(scenarios.e.host.observing && scenarios.e.host.refused === 1,
            "a stale facade destroyed after a replacement cannot disable it: history="
            + scenarios.e.host.history.join(","));
        scenarios.e.stale.service.destroy();
        scenarios.e.replacement.backend.destroy();
        scenarios.e.replacement.service.destroy();
    }

    // Phase three: the replacement objects destroyed above released their
    // generations, so nothing is left observing.
    function verifyObservationReleased(): void {
        const scenarios = test.observationScenarios;
        check(!scenarios.b.host.observing,
            "destroying the current holder switches observation off");
        check(!scenarios.c.host.observing && scenarios.c.host.refused === 1,
            "the current holder's own teardown is honoured");
        check(!scenarios.d.host.observing
            && scenarios.d.host.history.length === scenarios.d.writesBeforeService,
            "a service destroyed after its facade writes nothing to the gone facade");
        check(!scenarios.e.host.observing,
            "the replacement facade's lease switches observation off");
    }

    function makeAction(identifier, text): FakeAction {
        return actionComponent.createObject(test, {
            identifier: identifier,
            text: text
        });
    }

    function stageMirror(service, backend, access): void {
        backend.ready = true;
        backend.ownership = "owner";
        backend.mirrorSystemNotifications = false;
        backend.systemNotificationAccess = access;
        service.refreshAccess();
    }

    // The only supported consent path: an explicit call from Unspecified, then
    // Windows answering Allowed.
    function grantMirror(service, backend): void {
        backend.systemNotificationAccess = 0;
        service.refreshAccess();
        check(service.requestAccess(), "explicit consent request accepted");
        check(service.accessRequestsIssued === 1, "consent is requested exactly once");
        backend.systemNotificationAccess = 2;
        service.refreshAccess();
        check(service.accessState === "Allowed", "consent result is Allowed");
        check(service.mirrorWrites === 1, "mirroring is enabled once after Allowed");
    }

    function run(): void {
        // --- Safe construction and preserved defaults -------------------------
        check(service.enabled === false && service.backend === null
            && service.backendError === "", "safe construction defaults");
        expectStatus("disabled", "explicit disabled state");
        check(service.reason.length > 0, "disabled reason");
        check(!service.ready && !service.backendPresent && service.list.length === 0
            && service.popups.length === 0 && service.notClosed.length === 0,
            "disabled has no records");
        check(service.mirroringOff && !service.mirroringRequested
            && !service.systemMirrorActive, "disabled never mirrors");
        check(service.ownership === "unknown" && !service.ownershipKnown
            && service.ownershipNote.length > 0, "ownership is unknown without a backend");
        check(service.localDismissals === 0 && service.protectedDismissals === 0,
            "dismiss counters start at zero");

        // Startup reads an existing grant without prompting, only after readiness.
        check(existingAccessFixture.refreshAccessStatusCalls === 0,
            "unready backend is not probed");
        existingAccessFixture.refreshHandler = () => {
            existingAccessFixture.systemNotificationAccess = 2;
        };
        existingAccessFixture.ready = true;
        check(existingAccessFixture.refreshAccessStatusCalls === 1
            && existingAccessFixture.requestAccessCalls === 0,
            "startup queries existing consent without requesting it");
        check(existingAccessService.mirroringApplied
            && existingAccessFixture.setMirroringCalls === 1,
            "an existing Allowed grant enables mirroring without a process latch");
        existingAccessFixture.systemNotificationAccess = 3;
        check(!existingAccessService.mirroringApplied,
            "revoked access disables the mirror");
        existingAccessFixture.systemNotificationAccess = 2;
        check(existingAccessService.mirroringApplied
            && existingAccessFixture.requestAccessCalls === 0,
            "a restored grant enables the mirror without a prompt");
        existingAccessService.mirrorOptIn = false;
        check(!existingAccessService.mirroringApplied,
            "removing the opt-in disables the mirror");
        existingAccessFixture.systemNotificationAccess = 1;
        existingAccessService.mirrorOptIn = true;
        check(!existingAccessService.mirroringApplied
            && existingAccessService.canRequestAccess
            && existingAccessFixture.requestAccessCalls === 0,
            "unspecified access waits for the explicit consent action");
        existingAccessFixture.systemNotificationAccess = 4;
        check(!existingAccessService.mirroringApplied
            && existingAccessFixture.requestAccessCalls === 0,
            "unavailable access never prompts or enables the mirror");

        const ignored = makeNotification(900, "Ignored while disabled");
        check(service.handleNotification(ignored) === false, "disabled refuses delivery");
        check(service.list.length === 0, "disabled delivery left no record");
        ignored.destroy();

        // --- Confined history path -------------------------------------------
        check(service.pathConfined, "declared profile paths are confined");
        check(service.pathError === "", "confined paths have no error");
        check(service.historyPath === "C:/fixtures/profile/state/notifs.json",
            "history path is under the isolated state directory: " + service.historyPath);
        check(service.historyPath.toLowerCase().indexOf("home") < 0
            && service.historyPath.toLowerCase().indexOf("xdg") < 0,
            "history path does not use HOME/XDG");

        service.profileRoot = "C:/fixtures/other";
        check(!service.pathConfined, "state outside the profile is rejected");
        check(service.pathError.length > 0, "outside path error names the boundary");
        check(service.historyPath === "", "invalid paths expose no write target");
        check(service.restoreHistory("[]") === false, "restore refuses an unconfined path");
        check(service.historyError.length > 0 && service.historyLoaded,
            "unconfined restore reports an error");
        service.profileRoot = "C:/fixtures/profile";

        service.stateDirectory = "";
        check(!service.pathConfined, "empty state directory is rejected");
        check(service.pathError.length > 0, "missing directory error");
        service.stateDirectory = "C:/fixtures/profile/state";

        service.profileRoot = "C:/fixtures/$HOME/profile";
        service.stateDirectory = "C:/fixtures/$HOME/profile/state";
        check(!service.pathConfined, "HOME fallback is rejected");
        check(service.pathError.length > 0, "HOME fallback error");
        service.profileRoot = "C:/fixtures/profile";
        service.stateDirectory = "C:/fixtures/profile/state";
        check(service.pathConfined, "paths recover after validation");

        // --- Enabled lifecycle ------------------------------------------------
        service.enabled = true;
        expectStatus("initializing", "missing backend is initializing");
        check(service.reason.length > 0, "initializing reason");
        check(service.handleNotification(makeNotification(901, "No backend")) === false,
            "no backend refuses delivery");
        service.list = [];
        service.enabled = true;

        service.backendError = "Fixture backend component failed";
        expectStatus("unavailable", "component failure is unavailable");
        check(service.reason === service.backendError, "component failure reason verbatim");
        check(service.handleNotification(makeNotification(902, "Failed backend")) === false,
            "failed backend refuses delivery");
        service.backendError = "";

        service.backend = fixture;
        fixture.ready = false;
        expectStatus("initializing", "unready backend is initializing");
        check(service.handleNotification(makeNotification(903, "Unready backend")) === false,
            "unready backend refuses delivery");
        fixture.ready = true;
        expectStatus("local", "ready owner backend delivers locally");
        check(service.mirroringOff && service.ownership === "owner"
            && service.ownershipKnown, "owner backend is observable");
        check(service.accessRequestsIssued === 0 && service.mirrorWrites === 0
            && fixture.requestAccessCalls === 0, "local mode never requests access");
        check(service.mirrorStatus === "disabled" && service.accessState === "Unknown",
            "mirroring stays disabled without its opt-in");

        // --- Mirroring refusal -----------------------------------------------
        fixture.mirrorSystemNotifications = true;
        expectStatus("mirroring-blocked", "mirroring must be refused");
        check(service.reason.length > 0, "mirroring refusal reason");
        check(!service.mirroringOff && !service.deliveryAllowed()
            && service.handleNotification(makeNotification(904, "Mirrored")) === false,
            "mirroring backend cannot deliver through the local UI");
        fixture.mirrorSystemNotifications = false;
        expectStatus("local", "mirroring-off recovers");

        // --- Ownership states -------------------------------------------------
        fixture.ownership = "contended";
        expectStatus("contended", "competing owner state");
        check(service.reason.length > 0,
            "competing owner reason is explicit");
        check(service.ownershipKnown && !service.deliveryAllowed()
            && service.handleNotification(makeNotification(905, "Contended")) === false,
            "competing owner refuses local delivery rather than fighting");
        fixture.ownership = "unknown";
        expectStatus("local", "unknown ownership still permits local delivery");
        check(!service.ownershipKnown && service.ownershipNote.length > 0,
            "unknown ownership is stated");
        fixture.ownership = "owner";

        // --- Local arrival and the original NotifData contract ----------------
        const local = makeNotification(101, "Local summary");
        local.appName = "Caelestia Windows";
        local.body = "Local body";
        local.appIcon = "dialog-information-symbolic";
        local.image = "";
        local.expireTimeout = 60000;
        local.urgency = 2;
        local.resident = false;
        local.hasActionIcons = true;
        local.actions = [actionOne, actionTwo];
        local.hints = ({});
        local.desktopEntry = "";

        fixture.notificationReceived(local);
        check(service.list.length === 1 && service.notClosed.length === 1
            && service.popups.length === 1, "local arrival is tracked and popped up");
        const record = service.list[0];
        check(record.notification === local && record.notificationId === "101",
            "record keeps the native notification and id");
        check(record.summary === "Local summary" && record.body === "Local body"
            && record.appName === "Caelestia Windows"
            && record.appIcon === "dialog-information-symbolic",
            "record copies the original notification fields");
        check(record.urgency === 2 && record.resident === false
            && record.hasActionIcons === true, "urgency, resident and action icons");
        check(record.local === true && !record.closed && record.popup,
            "local record is dismissible and popped up");
        check(record.actions.length === 2 && record.actions[0].identifier === "default"
            && record.actions[0].text === "Open" && record.actions[1].text === "Reply",
            "action contract preserves identifier/text");
        record.actions[0].invoke();
        record.actions[1].invoke();
        check(actionOne.invokeCalls === 1 && actionTwo.invokeCalls === 1,
            "actions invoke the native action");
        check(record.time instanceof Date && Number.isFinite(record.time.getTime()),
            "record arrival time");        check(record.timer.interval === 60000, "explicit expiry interval");
        close(record.expireTimeout, 60000, "expire timeout copied");
        check(record.hints && record.hints["x-windows-toast-id"] === undefined,
            "local notification has no Windows toast identity");
        check(record.image === "" && record.imageSourceRejected === false,
            "a local notification without an image keeps the fallback path");

        // --- Notification image source policy ---------------------------------
        // Only image:// provider icons and files already inside the staged
        // shell assets directory are accepted. The service never copies,
        // writes, lists, prunes or deletes a notification image file.
        const provider = service.validateImageSource("image://icon/dialog-information-symbolic");
        check(provider.accepted && provider.kind === "provider"
            && provider.canonical === "image://icon/dialog-information-symbolic"
            && provider.path === "", "provider icons are accepted as-is");
        check(service.validateImageSource("image://").accepted === false,
            "an empty provider URL is rejected");
        check(service.validateImageSource("image:///absolute/picture.png").accepted === false,
            "an absolute provider path is rejected");
        check(service.validateImageSource("image://icon/../escape").accepted === false,
            "provider traversal is rejected");

        // The provider allowlist: QIcon::fromTheme loads an absolute path and
        // honours a fallback name, so anything beyond a bare theme name would
        // bypass the staged-asset confinement.
        const providerName = service.validateImageSource("image://icon/app.icon_2-x+y");
        check(providerName.accepted && providerName.canonical === "image://icon/app.icon_2-x+y",
            "a bare theme name with dots, underscores, dashes and plus is accepted");
        const longProviderName = "a".repeat(128);
        check(service.validateImageSource("image://icon/" + longProviderName).accepted === true,
            "a 128-character provider name is accepted");
        check(service.validateImageSource("image://icon/" + longProviderName + "b").accepted === false,
            "a 129-character provider name is rejected");
        const rejectedProviders = [
            ["image://icon/C:/outside/picture.png", "an absolute path as the provider name"],
            ["image://icon/c:/outside/picture.png", "a lower-case drive as the provider name"],
            ["image://icon/foo?fallback=C:/outside/picture.png", "a provider fallback query"],
            ["image://icon/foo?path=C:/outside", "a provider path query"],
            ["image://icon/foo#fragment", "a provider fragment"],
            ["image://icon/foo/bar", "a provider subpath"],
            ["image://icon//foo", "an empty provider path segment"],
            ["image://icon@outside/foo", "a user-info authority"],
            ["image://icon:8080/foo", "a port authority"],
            ["image://icon/", "an empty provider name"],
            ["image://icon", "a provider without a name"],
            ["image://other/icon", "another image provider"],
            ["image://qsimage/x", "a non-icon provider"],
            ["image://icon/foo bar", "whitespace in the provider name"],
            ["image://icon/foo\\bar", "a backslash in the provider name"],
            ["image://icon/C:\\outside\\picture.png", "a backslash path as the provider name"],
            ["IMAGE://icon/foo", "an upper-case provider scheme"],
            ["image://icon/%2e%2e/x", "a percent-encoded provider traversal"],
            ["image://icon/..", "a provider dot-dot name"],
            ["image://icon/.", "a provider dot name"]
        ];
        for (const entry of rejectedProviders) {
            const result = service.validateImageSource(entry[0]);
            check(result.accepted === false && result.canonical === "" && result.path === ""
                && result.reason.length > 0,
                entry[1] + " is rejected without a canonical URL");
        }

        const asset = service.validateImageSource("C:/fixtures/shell/assets/icon.png");
        check(asset.accepted && asset.kind === "assets"
            && asset.path === "C:/fixtures/shell/assets/icon.png"
            && asset.canonical === "file:///C:/fixtures/shell/assets/icon.png",
            "a staged asset is accepted with a built file URL: " + asset.canonical);
        const assetUrl = service.validateImageSource("file:///C:/fixtures/shell/assets/sub/icon.png");
        check(assetUrl.accepted
            && assetUrl.path === "C:/fixtures/shell/assets/sub/icon.png"
            && assetUrl.canonical === "file:///C:/fixtures/shell/assets/sub/icon.png",
            "a file URL is rebuilt from the validated asset path");
        const assetBackslash = service.validateImageSource("C:\\fixtures\\shell\\assets\\icon.png");
        check(assetBackslash.accepted
            && assetBackslash.canonical === "file:///C:/fixtures/shell/assets/icon.png",
            "a backslash asset path is rebuilt as a file URL");
        const assetCase = service.validateImageSource("c:/FIXTURES/SHELL/ASSETS/Sub/ICON.PNG");
        check(assetCase.accepted
            && assetCase.path === "C:/fixtures/shell/assets/Sub/ICON.PNG"
            && assetCase.canonical === "file:///C:/fixtures/shell/assets/Sub/ICON.PNG",
            "asset containment is case-insensitive and the URL uses the injected root");
        check(service.validateImageSource("C:/fixtures/shell/assets").accepted === false,
            "the assets directory itself is not an image");
        check(service.validateImageSource("C:/fixtures/shell/assetsevil/icon.png").accepted === false,
            "a prefix sibling of the assets directory is rejected");

        // A "#" or "?" in a staged file name must stay part of the name, not
        // become a URL fragment or query.
        const hashAsset = service.validateImageSource("C:/fixtures/shell/assets/banner#v2.png");
        check(hashAsset.accepted
            && hashAsset.path === "C:/fixtures/shell/assets/banner#v2.png"
            && hashAsset.canonical === "file:///C:/fixtures/shell/assets/banner%23v2.png",
            "a hash in a staged file name is percent-encoded in the UI URL: " + hashAsset.canonical);
        const queryAsset = service.validateImageSource("file:///C:/fixtures/shell/assets/banner?v=2.png");
        check(queryAsset.accepted
            && queryAsset.canonical === "file:///C:/fixtures/shell/assets/banner%3Fv%3D2.png",
            "a query delimiter in a staged file name is percent-encoded");
        const spaceAsset = service.validateImageSource("C:\\fixtures\\shell\\assets\\banner v2.png");
        check(spaceAsset.accepted
            && spaceAsset.canonical === "file:///C:/fixtures/shell/assets/banner%20v2.png",
            "a space in a staged file name is percent-encoded");

        // The app icon reaches QIcon::fromTheme through Quickshell.iconPath, so
        // it gets the same theme-name/staged-asset allowlist.
        const themeAppIcon = service.validateAppIcon("dialog-information-symbolic");
        check(themeAppIcon.accepted && themeAppIcon.kind === "theme"
            && themeAppIcon.value === "dialog-information-symbolic",
            "a theme app icon is accepted as-is");
        const emptyAppIcon = service.validateAppIcon("");
        check(emptyAppIcon.accepted && emptyAppIcon.value === "",
            "an empty app icon stays empty");
        const assetAppIcon = service.validateAppIcon("C:\\fixtures\\shell\\assets\\app.png");
        check(assetAppIcon.accepted && assetAppIcon.kind === "assets"
            && assetAppIcon.value === "C:/fixtures/shell/assets/app.png",
            "a staged asset app icon becomes the validated local path");
        const urlAppIcon = service.validateAppIcon("file:///C:/fixtures/shell/assets/app.png");
        check(urlAppIcon.accepted && urlAppIcon.value === "C:/fixtures/shell/assets/app.png",
            "a staged asset file URL app icon becomes the validated local path");
        const rejectedAppIcons = [
            ["C:/outside/app.png", "an external absolute app icon"],
            ["C:/fixtures/shell/assetsevil/app.png", "a prefix sibling app icon"],
            ["C:/fixtures/shell/assets/../app.png", "a dot-dot app icon"],
            ["\\\\server\\share\\app.png", "a UNC app icon"],
            ["../app.png", "a relative parent app icon"],
            ["image://icon/app", "an image provider app icon"],
            ["image://icon/C:/outside/app.png", "a provider path app icon"],
            ["qrc:/icons/app.png", "a qrc app icon"],
            ["%2e%2e/app.png", "a percent-encoded app icon"],
            ["dialog information", "a theme name with whitespace"],
            [".hidden-icon", "a theme name starting with a dot"]
        ];
        for (const entry of rejectedAppIcons) {
            const result = service.validateAppIcon(entry[0]);
            check(result.accepted === false && result.value === "" && result.reason.length > 0,
                entry[1] + " is rejected without a value");
        }

        service.shellAssetsDirectory = "";
        check(service.validateImageSource("C:/fixtures/shell/assets/icon.png").accepted === false,
            "assets are rejected when the staged directory is not injected");
        check(service.validateAppIcon("C:/fixtures/shell/assets/app.png").accepted === false,
            "a staged app icon is rejected when the staged directory is not injected");
        service.shellAssetsDirectory = "C:/fixtures/shell/assets";

        const rejectedSources = [
            ["C:/elsewhere/picture.png", "a local path outside the staged assets"],
            ["C:/fixtures/profile/cache/notifs/a.png", "the removed image-cache directory"],
            ["C:/fixtures/profile/cache/a.png", "the profile cache directory"],
            ["C:/fixtures/profile/state/image.png", "the profile state directory"],
            ["C:/fixtures/profile/data/image.png", "the profile data directory"],
            ["C:/fixtures/shell/assets/%2e%2e/escape.png", "a percent-encoded dot-dot"],
            ["C:/fixtures/shell/assets/escape%5c.png", "a percent-encoded backslash"],
            ["C:/fixtures/shell/assets/100%.png", "a bare percent sign"],
            ["C:/fixtures/shell/assets/IMAGE~1.PNG", "an 8.3 short-name alias"],
            ["C:/fixtures/shell/assets/icon.", "a component ending in a dot"],
            ["C:/fixtures/shell/assets/icon ", "a component ending in a space"],
            ["C:/fixtures/shell/assets/../shell/assets/icon.png", "a dot-dot component"],
            ["C:/fixtures/shell/assets/./icon.png", "a dot component"],
            ["C:/fixtures/shell/assets/icon.png:stream", "an alternate data stream"],
            ["\\\\server\\share\\picture.png", "a backslash UNC share"],
            ["//server/share/picture.png", "a forward-slash UNC share"],
            ["\\\\?\\C:\\fixtures\\shell\\assets\\icon.png", "a \\\\?\\ device path"],
            ["\\\\.\\C:\\fixtures\\shell\\assets\\icon.png", "a \\\\.\\ device path"],
            ["file://server/share/picture.png", "a file URL with a UNC authority"],
            ["file:///fixtures/picture.png", "an external file URL"],
            ["http://example.invalid/picture.png", "an http URL"],
            ["https://example.invalid/picture.png", "an https URL"],
            ["data:image/png;base64,AAAA", "a data URL"],
            ["qrc:/icons/picture.png", "a qrc URL"],
            ["picture.png", "a relative path"],
            ["assets\\icon.png", "a backslash-relative path"],
            ["./picture.png", "a dot-relative path"],
            ["../picture.png", "a parent-relative path"],
            ["assets\\IMAGE~1.PNG", "a relative 8.3 short-name path"],
            ["C:picture.png", "a drive-relative path"],
            ["C:/", "a drive root"]
        ];
        for (const entry of rejectedSources) {
            const result = service.validateImageSource(entry[0]);
            check(result.accepted === false && result.canonical === "" && result.path === ""
                && result.reason.length > 0,
                entry[1] + " is rejected without a canonical path");
        }

        // A rejected source never reaches the record or the UI.
        const rejectedCount = service.rejectedImageSources;
        const rejectedImage = makeNotification(110, "Rejected image");
        rejectedImage.image = "file:///C:/elsewhere/banner.png";
        fixture.notificationReceived(rejectedImage);
        const rejectedRecord = service.list[0];
        check(rejectedRecord.image === "" && rejectedRecord.imageSourceRejected === true
            && rejectedRecord.imageSourceError.length > 0,
            "a rejected image is cleared so the original UI shows its fallback icon");
        check(service.rejectedImageSources === rejectedCount + 1,
            "rejected image sources are counted");
        check(service.lastRejectedImageSource === "file:///C:/elsewhere/banner.png",
            "the rejected source is recorded");
        rejectedRecord.close();

        const uncImage = makeNotification(111, "UNC image");
        uncImage.image = "\\\\server\\share\\picture.png";
        fixture.notificationReceived(uncImage);
        check(service.list[0].image === "" && service.list[0].imageSourceRejected === true,
            "a UNC image is cleared from the record");
        service.list[0].close();

        const cacheImage = makeNotification(112, "Profile cache image");
        cacheImage.image = "file:///C:/fixtures/profile/cache/notifs/picture.png";
        fixture.notificationReceived(cacheImage);
        check(service.list[0].image === "" && service.list[0].imageSourceRejected === true,
            "the removed profile cache is no longer an accepted image location");
        service.list[0].close();

        const stateImage = makeNotification(113, "Profile state image");
        stateImage.image = "file:///C:/fixtures/profile/state/picture.png";
        fixture.notificationReceived(stateImage);
        check(service.list[0].image === "" && service.list[0].imageSourceRejected === true,
            "the profile state directory is not an accepted image location");
        service.list[0].close();

        // An accepted asset is handed to the UI as a URL built from the
        // validated path, and a later image change is re-validated.
        const assetImage = makeNotification(114, "Asset image");
        assetImage.image = "C:\\fixtures\\shell\\assets\\banner.png";
        fixture.notificationReceived(assetImage);
        const assetRecord = service.list[0];
        check(assetRecord.image === "file:///C:/fixtures/shell/assets/banner.png"
            && assetRecord.imageSourceRejected === false,
            "an asset image is exposed as a built file URL");
        assetImage.image = "C:/fixtures/profile/cache/notifs/banner.png";
        check(assetRecord.image === "" && assetRecord.imageSourceRejected === true,
            "a later cache image clears the record again");
        assetImage.image = "image://icon/banner";
        check(assetRecord.image === "image://icon/banner" && !assetRecord.imageSourceRejected,
            "a provider image change is accepted");
        assetImage.image = "C:/fixtures/shell/assets/banner.png";
        check(assetRecord.image === "file:///C:/fixtures/shell/assets/banner.png",
            "the asset image is restored from the validated path, not the raw input");
        assetRecord.close();
        check(service.list.length === 1 && service.list[0] === record,
            "the image policy tests leave only the original local record");

        // --- Body sanitization ------------------------------------------------
        // Bodies render as Markdown in the original popup/sidebar, so
        // image-bearing constructs must be reduced before the UI sees them.
        check(service.sanitizeBody("") === "", "an empty body stays empty");
        check(service.sanitizeBody(null) === "", "a null body stays empty");
        check(service.sanitizeBody("Plain text, [a link](https://example.invalid) and *emphasis*")
            === "Plain text, [a link](https://example.invalid) and *emphasis*",
            "ordinary text and links are kept");
        const bodyCases = [
            ["Look ![x](file:///C:/outside.png) here", "Look x here", "an inline file image"],
            ["![x](https://example.invalid/a.png)", "x", "an inline http image"],
            ["![a [b] c](C:/a(b).png)", "a [b] c", "nested alt brackets and destination parens"],
            ["![a\\]b](file:///C:/x.png)", "a\\]b", "an escaped bracket in the alt"],
            ["![x](<file:///C:/a b.png>)", "x", "an angle-bracket destination"],
            ["![x](<file:///C:/a)b.png>)", "x", "a paren inside an angle-bracket destination"],
            ["![x](<file:///C:/a(b).png>)", "x", "a paren pair inside an angle-bracket destination"],
            ["![a](< ![x](file:///C:/outside.png) >)", "a", "an image nested in a closed angle destination"],
            ["![a ![b](c)](d)", "a b", "nested images"],
            ["![x] plus text", "x plus text", "a shortcut reference image"],
            ["![x][ref]", "x", "a reference-style image"],
            ["![x][ref]\n[ref]: file:///C:/x.png", "x\n", "a reference definition line"],
            ["[ref]: file:///C:/x.png\nText", "Text", "a leading reference definition line"],
            ["<img src=\"file:///C:/outside.png\">text", "text", "an HTML img tag"],
            ["<IMG SRC='x'>text", "text", "a case-insensitive HTML img tag"],
            ["<img\n src=\"file:///C:/outside.png\"\n alt=\"a>b\">text", "text", "a multi-line HTML img tag"],
            ["<img src=\"a>b\">text", "text", "a quoted greater-than inside a tag"],
            ["<img src=x alt='a>b'>text", "text", "a single-quoted greater-than inside a tag"],
            ["<img src=\"file:///C:/outside.png\"", "", "an unterminated HTML img tag"],
            ["<picture><source srcset=\"x\">tail", "tail", "a terminated picture and source pair"],
            ["<picture tail", "", "an unterminated media tag drops the rest"],
            ["<picture><source srcset=\"x\"><img src=\"y\"></picture>text", "text", "picture and source tags"],
            ["<svg><image href=\"file:///C:/x.png\"/></svg>text", "text", "svg and image tags"],
            ["<object data=\"x\"></object><embed src=\"y\"><iframe src=\"z\"></iframe>text", "text", "object, embed and iframe tags"],
            ["2 < 3 and 4 > 1", "2 < 3 and 4 > 1", "comparison text is not a tag"],
            ["\\![x](file:///C:/x.png)", "\\![x](file:///C:/x.png)", "an escaped image marker stays text"],
            ["<a href=\"https://example.invalid\">text</a>", "<a href=\"https://example.invalid\">text</a>", "ordinary HTML links are kept"]
        ];
        for (const entry of bodyCases) {
            const sanitized = service.sanitizeBody(entry[0]);
            check(sanitized === entry[1],
                entry[2] + ": " + JSON.stringify(sanitized) + " != " + JSON.stringify(entry[1]));
        }

        // A body is untrusted and unbounded: it is capped before any
        // scanning, and the cap never leaves a split surrogate pair.
        check(service.sanitizeBody("x".repeat(service.maxBodyLength + 5000)).length
            === service.maxBodyLength, "an oversized body is capped before sanitizing");
        check(service.sanitizeBody("x".repeat(service.maxBodyLength)).length
            === service.maxBodyLength, "a body at the cap passes through");
        const surrogateCap = service.sanitizeBody(
            "x".repeat(service.maxBodyLength - 1) + "😀" + "y".repeat(64));
        check(surrogateCap.length === service.maxBodyLength - 1
            && !/[\uD800-\uDBFF]/.test(surrogateCap.charAt(surrogateCap.length - 1)),
            "the cap does not split a surrogate pair");
        // Unterminated image openers must not degrade into rescanning: they
        // are answered from the precomputed matches and stay plain text.
        check(service.sanitizeBody("![".repeat(4096)) === "![".repeat(4096),
            "an unterminated image storm stays plain text");

        // An unclosed outer "![a](< ... >" must not shield a nested image:
        // the inner parentheses pair normally, the inner image is stripped
        // and no destination survives.
        check(service.sanitizeBody('![x](<file:///C:/a(b.png> "title")') === "x",
            "an angle destination with an unmatched '(' and a title is stripped");
        check(service.sanitizeBody('![x](<file:///C:/a)b.png> (title))') === "x",
            "an angle destination with an unmatched ')' and a paren title is stripped");
        const nestedAngle = service.sanitizeBody("![a](< ![x](file:///C:/outside.png) >");
        check(nestedAngle === "![a](< x >",
            "an image nested in an unclosed angle destination is stripped: "
            + JSON.stringify(nestedAngle));
        check(nestedAngle.indexOf("file:///") < 0,
            "the nested destination is gone from an unclosed angle image");

        // Angle-destination lookups are precomputed tables with no indexOf
        // rescans, so an unterminated "![x](<" storm stays linear and plain.
        const angleStorm = "![x](<".repeat(2730);
        check(service.sanitizeBody(angleStorm) === angleStorm,
            "an unclosed angle-destination storm stays plain text");
        const farAngleStorm = "![x](<".repeat(2730) + ">";
        check(service.sanitizeBody(farAngleStorm) === farAngleStorm,
            "a storm with one distant angle close stays plain text");
        // Above the cap the storm is cut after 2730 full repetitions plus a
        // trailing "![x]", which reduces to its alt text.
        const cappedAngleStorm = "![x](<".repeat(2730) + "x";
        check(service.sanitizeBody("![x](<".repeat(2730) + "![x]") === cappedAngleStorm,
            "a capped angle storm keeps its unterminated openers as text");
        check(service.sanitizeBody("![x](<".repeat(4000)) === cappedAngleStorm,
            "a longer angle storm is capped before scanning");

        // Exercise the pass boundary through every record ingress. Mixed forms
        // include inline, full/collapsed/shortcut references and HTML media,
        // so history and updates cannot retain images beyond the pass budget.
        const nestedBodies = [];
        for (const depth of [1, 8, 9, 50]) {
            let inline = "marker";
            let mixed = "<picture><source srcset='x'><IMG src='x'><svg><image href='x'/></svg>"
                + "<object data='x'></object><embed src='x'><iframe src='x'></iframe>marker</picture>";
            for (let level = 0; level < depth; level++) {
                inline = "![" + inline + "](https://example.invalid/image.png)";
                switch (level % 4) {
                case 0: mixed = "![" + mixed + "](file:///C:/outside.png)"; break;
                case 1: mixed = "![" + mixed + "][ref]"; break;
                case 2: mixed = "![" + mixed + "][]"; break;
                default: mixed = "![" + mixed + "]"; break;
                }
            }
            nestedBodies.push({name: "inline depth " + depth, body: inline});
            nestedBodies.push({name: "mixed depth " + depth,
                body: mixed + "\n[ref]: https://example.invalid/image.png"});
        }
        // Removing a tag can itself expose another tag opener.
        nestedBodies.push({name: "exposed HTML", body: "<im<img src='x'>g src='x'>marker"});
        function checkNestedBody(body, name): void {
            check(body.indexOf("marker") >= 0, name + " retains plain alt text");
            check(!/!\[|<\/?(?:img|image|picture|source|svg|object|embed|iframe)\b/i.test(body),
                name + " contains no image markup: " + body);
            check(service.sanitizeBody(body) === body, name + " is stable after sanitizing");
        }
        for (let index = 0; index < nestedBodies.length; index++) {
            const entry = nestedBodies[index];
            const nested = makeNotification(12000 + index, entry.name);
            nested.body = entry.body;
            fixture.notificationReceived(nested);
            const nestedRecord = service.recordForNotificationId(nested.id);
            checkNestedBody(nestedRecord.body, entry.name + " live");
            nested.body = "Updated " + entry.body;
            checkNestedBody(nestedRecord.body, entry.name + " update");
            check(restoredService.restoreHistory(JSON.stringify([{
                time: 1000, recordId: "nested-" + index, notificationId: String(nested.id),
                summary: entry.name, body: entry.body, local: true
            }])), entry.name + " history restores");
            checkNestedBody(restoredService.list[0].body, entry.name + " history");
            nestedRecord.close();
        }
        restoredService.restoreHistory("[]");

        // Live records apply the app-icon allowlist, the encoded image URL and
        // the body filter, including on later property changes.
        const livePolicy = makeNotification(115, "Live policy");
        livePolicy.appIcon = "C:/outside/app.png";
        livePolicy.image = "C:\\fixtures\\shell\\assets\\banner#v2.png";
        livePolicy.body = "Before ![x](file:///C:/outside.png) after";
        fixture.notificationReceived(livePolicy);
        const livePolicyRecord = service.list[0];
        check(livePolicyRecord.appIcon === "",
            "an external app icon is cleared so the original fallback icon renders");
        check(livePolicyRecord.image === "file:///C:/fixtures/shell/assets/banner%23v2.png",
            "a hash in a live asset image is percent-encoded");
        check(livePolicyRecord.body === "Before x after",
            "a live Markdown body image is replaced with its alt text");

        livePolicy.appIcon = "C:/fixtures/shell/assets/app.png";
        livePolicy.body = "<img src=\"file:///C:/outside.png\">Changed body";
        check(livePolicyRecord.appIcon === "C:/fixtures/shell/assets/app.png",
            "a staged app icon is accepted as a local path");
        check(livePolicyRecord.body === "Changed body",
            "an HTML body image is removed from a live update");
        livePolicy.appIcon = "image://icon/C:/outside.png";
        check(livePolicyRecord.appIcon === "",
            "a provider path app icon is cleared on update");
        livePolicyRecord.close();
        check(service.list.length === 1 && service.list[0] === record,
            "the live policy tests leave only the original local record");

        // Baseline for the dismiss-counter assertions: the image policy tests
        // above closed their own records.
        test.dismissalsBeforeImages = service.localDismissals;
        const dismissalsBeforeImages = test.dismissalsBeforeImages;

        // --- Expiry -----------------------------------------------------------
        record.expireTimeout = 40;
        check(record.timer.interval === 40, "timer follows expireTimeout");
        service.handleExpiry(record);
        check(record.popup === false && service.popups.length === 0
            && service.notClosed.length === 1, "expired popup leaves the list entry");
        record.popup = true;

        // --- Fullscreen policy (upstream NotifsFullscreen wiring) -------------
        check(fullscreenService.fullscreenPolicy === fullscreenService.fullscreenPolicyOn
            && fullscreenService.shouldShowPopup(),
            "the default policy shows popups");
        const fsDefault = makeNotification(800, "Fullscreen default");
        fullscreenFixture.notificationReceived(fsDefault);
        check(fullscreenService.list[0].popup
            && fullscreenService.list[0].hasFullscreen === false,
            "policy On shows the popup and samples the idle state");

        test.fullscreenActive = true;
        check(fullscreenService.shouldShowPopup(),
            "policy On still shows popups over fullscreen");
        const fsOverFullscreen = makeNotification(801, "Shown over fullscreen");
        fullscreenFixture.notificationReceived(fsOverFullscreen);
        const fsRecord = fullscreenService.list[0];
        check(fsRecord.popup && fsRecord.hasFullscreen === true,
            "policy On shows a popup over fullscreen and records the state");

        fullscreenService.fullscreenPolicy = fullscreenService.fullscreenPolicyOff;
        check(!fullscreenService.shouldShowPopup(),
            "policy Off suppresses popups over fullscreen");
        const fsSuppressed = makeNotification(802, "Suppressed in fullscreen");
        fullscreenFixture.notificationReceived(fsSuppressed);
        const fsSuppressedRecord = fullscreenService.list[0];
        check(fsSuppressedRecord.popup === false
            && fsSuppressedRecord.hasFullscreen === true,
            "policy Off admits the record without a popup");
        check(fullscreenService.notClosed.includes(fsSuppressedRecord),
            "a suppressed popup still enters the history list");

        // Upstream always expires a shown popup while fullscreen is focused,
        // regardless of the expire configuration.
        fullscreenService.expirePopups = false;
        fullscreenService.handleExpiry(fsRecord);
        check(fsRecord.popup === false,
            "a fullscreen popup expires regardless of the expire setting");

        // The fullscreen timeout applies when the notification has none of
        // its own, and re-sampling on update returns to the default timeout.
        const fsTimeout = makeNotification(803, "Fullscreen timeout");
        fsTimeout.expireTimeout = 0;
        fullscreenFixture.notificationReceived(fsTimeout);
        const fsTimeoutRecord = fullscreenService.list[0];
        check(fsTimeoutRecord.timer.interval === fullscreenService.fullscreenExpireTimeout,
            "a fullscreen popup without its own timeout uses the fullscreen timeout");
        test.fullscreenActive = false;
        check(fullscreenService.handleNotification(fsTimeout) === true,
            "a repeated delivery refreshes the existing record");
        check(fullscreenService.list[0] === fsTimeoutRecord
            && fsTimeoutRecord.hasFullscreen === false,
            "the fullscreen state is re-sampled on update");
        check(fsTimeoutRecord.timer.interval === fullscreenService.defaultExpireTimeout,
            "the interval follows the re-sampled state");

        fullscreenService.fullscreenPolicy = fullscreenService.fullscreenPolicyOn;
        for (const open of fullscreenService.list.slice())
            open.close();
        check(fullscreenService.list.length === 0, "fullscreen records close cleanly");

        // --- Local dismiss ----------------------------------------------------
        record.close();
        check(service.list.length === 0, "local close removes the record");
        check(local.dismissCalls === 1, "local close dismisses the native notification");
        check(service.localDismissals === dismissalsBeforeImages + 1
            && service.protectedDismissals === 0, "local dismiss counters");

        // --- A system/toast-backed record is never dismissed -------------------
        const system = makeNotification(102, "System toast", {
            "x-windows-toast-id": 7,
            "x-windows-aumid": "Microsoft.WindowsTerminal_8wekyb3d8bbwe!App"
        });
        fixture.notificationReceived(system);
        const systemRecord = service.list[0];
        check(systemRecord.local === false, "toast hints mark a system notification");
        systemRecord.close();
        check(system.dismissCalls === 0, "system notification is never dismissed");
        check(service.protectedDismissals === 1, "protected dismiss counter");
        check(service.list.length === 0, "system record removed only from the local UI");

        // --- A backend close removes the local record without dismissing ------
        const closedElsewhere = makeNotification(103, "Closed elsewhere");
        fixture.notificationReceived(closedElsewhere);
        check(service.list.length === 1, "record before native close");
        closedElsewhere.expire();
        check(service.list.length === 0, "native close removes the record");
        check(closedElsewhere.dismissCalls === 0, "native close does not dismiss again");

        // --- The original lock/unlock hover contract ---------------------------
        const locked = makeNotification(104, "Locked card");
        fixture.notificationReceived(locked);
        const lockedRecord = service.list[0];
        const lockKey = {};
        lockedRecord.lock(lockKey);
        lockedRecord.close();
        check(service.list.length === 1 && lockedRecord.closed,
            "locked card stays while closed");
        check(locked.dismissCalls === 0, "locked card does not dismiss yet");
        lockedRecord.unlock(lockKey);
        check(service.list.length === 0, "unlocked closed card is removed");
        check(locked.dismissCalls === 1, "unlocked card dismisses its local notification");
        check(service.localDismissals === dismissalsBeforeImages + 2,
            "unlock increments the local dismiss count");
        const expiredLocked = makeNotification(106, "Owner closed during hover");
        expiredLocked.actions = [actionOne];
        fixture.notificationReceived(expiredLocked);
        const heldCard = service.list[0];
        const heldAction = heldCard.actions[0];
        heldCard.lock(lockKey);
        heldCard.close();
        check(heldAction.disabled && !heldAction.invoke(), "closed locked cards cannot dispatch");
        expiredLocked.expire();
        heldCard.unlock(lockKey);
        check(expiredLocked.dismissCalls === 0 && !service.list.includes(heldCard),
            "unlock does not dismiss a source that has already closed");

        // --- Progressive property updates -------------------------------------
        const progressive = makeNotification(105, "First summary");
        progressive.actions = [actionOne];
        fixture.notificationReceived(progressive);
        const progressiveRecord = service.list[0];
        check(progressiveRecord.summary === "First summary", "initial summary");
        progressive.summary = "Second summary";
        progressive.body = "Updated body";
        progressive.appName = "Updated app";
        progressive.appIcon = "updated-icon";
        progressive.expireTimeout = 1200;
        progressive.urgency = 0;
        progressive.resident = true;
        progressive.hasActionIcons = true;
        const obsolete = progressiveRecord.actions[0];
        progressive.actions = [null, actionTwo];
        check(obsolete.disabled && !obsolete.invoke() && actionOne.invokeCalls === 1,
            "replaced actions are disabled and cannot dispatch through a retained callback");
        check(progressiveRecord.summary === "Second summary"
            && progressiveRecord.body === "Updated body"
            && progressiveRecord.appName === "Updated app"
            && progressiveRecord.appIcon === "updated-icon",
            "progressive text updates are observed");
        check(progressiveRecord.expireTimeout === 1200 && progressiveRecord.urgency === 0
            && progressiveRecord.resident === true
            && progressiveRecord.hasActionIcons === true,
            "progressive metadata updates are observed");
        check(progressiveRecord.actions.length === 1
            && progressiveRecord.actions[0].identifier === "reply",
            "progressive action replacement is observed");
        progressiveRecord.close();
        check(progressive.dismissCalls === 1, "progressive local dismiss");

        // --- History serialization and round-trip -----------------------------
        const persistOne = makeNotification(201, "Persisted one");
        persistOne.appName = "Caelestia Windows";
        persistOne.body = "Persisted body";
        persistOne.expireTimeout = 60000;
        persistOne.actions = [actionOne];
        fixture.notificationReceived(persistOne);
        const persistRecord = service.recordForNotificationId(201);
        check(persistRecord !== null, "record lookup by id");
        persistRecord.time = new Date(1000);

        const persistTwo = makeNotification(202, "Persisted two");
        fixture.notificationReceived(persistTwo);
        const persistTwoRecord = service.recordForNotificationId(202);
        persistTwoRecord.time = new Date(3000);

        const json = service.serializeHistory();
        let parsed;
        try {
            parsed = JSON.parse(json);
        } catch (error) {
            check(false, "serialized history is valid JSON");
        }
        check(Array.isArray(parsed) && parsed.length === 2, "history contains both open records");
        const entryOne = parsed.find(entry => entry.notificationId === "201");
        check(!!entryOne && entryOne.summary === "Persisted one"
            && entryOne.body === "Persisted body"
            && entryOne.appName === "Caelestia Windows"
            && entryOne.expireTimeout === 60000
            && entryOne.actions.length === 1
            && entryOne.actions[0].identifier === "default"
            && entryOne.local === true,
            "serialized fields preserve the original contract");
        check(entryOne.time === 1000, "serialized time is epoch milliseconds");
        check(Object.keys(entryOne.actions[0]).sort().join(",") === "identifier,text",
            "actions are serialized without function values");

        check(restoredService.restoreHistory(json), "history restore succeeds");
        check(restoredService.historyLoaded && restoredService.historyError === "",
            "restore marks history loaded");
        check(restoredService.list.length === 2, "restore returns both records");
        check(restoredService.list[0].notificationId === "202"
            && restoredService.list[1].notificationId === "201",
            "restore sorts newest first");
        const restored = restoredService.list[1];
        check(restored.notification === null && restored.closed === false
            && restored.popup === false, "restored record has no native notification");
        check(restored.summary === "Persisted one" && restored.actions.length === 1
            && restored.actions[0].text === "Open", "restored action shape");
        check(restored.actions[0].disabled && !restored.actions[0].invoke(),
            "restored actions have no live owner");
        check(Number.isFinite(new Date(restored.time).getTime())
            && new Date(restored.time).getTime() === 1000,
            "restored time is a Date");

        // --- Corrupt and missing history --------------------------------------
        check(restoredService.restoreHistory("{not json") === false,
            "corrupt history is rejected");
        check(restoredService.historyLoaded && restoredService.historyError.length > 0,
            "corrupt history reports a clear error");
        check(restoredService.historyLoadFailed === true
            && restoredService.mayPersistHistory() === false,
            "a corrupt history load latches the no-save state");
        check(restoredService.list.length === 0, "corrupt history leaves no records");

        check(restoredService.restoreHistory("") === true,
            "missing history is an empty success");
        check(restoredService.historyLoaded && restoredService.historyError === ""
            && restoredService.list.length === 0, "missing history leaves a clean state");

        check(restoredService.restoreHistory("{}") === false,
            "non-list history is rejected");
        check(restoredService.historyError.length > 0,
            "non-list history error");

        const mixed = JSON.stringify([
            null,
            {},
            {time: 1000, id: "old-format", summary: "Old", body: "Old body"},
            {time: 2000, notificationId: "new-format", summary: "New", body: "New body", actions: [null, {identifier: "x", text: "X"}]},
            {time: "invalid", notificationId: "invalid-time", summary: "Time"}
        ]);
        check(restoredService.restoreHistory(mixed) === true, "mixed history restore");
        check(restoredService.list.length === 4, "invalid entries are filtered but objects survive");
        const mixedNew = restoredService.recordForNotificationId("new-format");
        const mixedOld = restoredService.recordForNotificationId("old-format");
        check(mixedNew !== null && mixedOld !== null,
            "backwards id field is accepted");
        check(new Date(mixedNew.time).getTime() === 2000
            && new Date(mixedOld.time).getTime() === 1000,
            "restored times are preserved");
        check(mixedOld.actions.length === 0, "missing actions are empty");
        check(mixedNew.actions.length === 1, "invalid actions are filtered");

        // Restored history images are re-validated by the same policy, so a
        // persisted profile path is rejected and a persisted asset is rebuilt
        // as a UI URL.
        const persistedImages = JSON.stringify([
            {time: 5000, recordId: "restored-asset", notificationId: "9001", summary: "Asset", body: "", image: "C:\\fixtures\\shell\\assets\\restored.png"},
            {time: 4000, recordId: "restored-state", notificationId: "9002", summary: "State", body: "", image: "C:/fixtures/profile/state/restored.png"}
        ]);
        check(restoredService.restoreHistory(persistedImages) === true,
            "history with an asset image restores");
        const restoredAsset = restoredService.recordForNotificationId("9001");
        check(restoredAsset !== null
            && restoredAsset.image === "file:///C:/fixtures/shell/assets/restored.png"
            && restoredAsset.imageSourceRejected === false,
            "a restored asset image is re-validated and rebuilt as a UI URL");
        const restoredState = restoredService.recordForNotificationId("9002");
        check(restoredState !== null && restoredState.image === ""
            && restoredState.imageSourceRejected === true,
            "a restored profile state image is rejected");

        // Restored history is re-validated for the provider allowlist, the app
        // icon and the body, exactly like a live notification.
        const persistedPolicy = JSON.stringify([
            {time: 6200, recordId: "restored-provider", notificationId: "9101",
                summary: "Provider", body: "", image: "image://icon/C:/outside/picture.png",
                appIcon: "image://icon/C:/outside/app.png"},
            {time: 6100, recordId: "restored-body", notificationId: "9102",
                summary: "Body", body: "A ![x](file:///C:/outside.png) B",
                image: "", appIcon: "C:/outside/app.png"},
            {time: 6000, recordId: "restored-body-ref", notificationId: "9103",
                summary: "Body ref", body: "A ![x][r]\n[r]: file:///C:/outside.png",
                image: "", appIcon: "dialog-information-symbolic"}
        ]);
        check(restoredService.restoreHistory(persistedPolicy) === true,
            "history with policy-bearing bodies restores");
        const restoredProvider = restoredService.recordForNotificationId("9101");
        check(restoredProvider !== null && restoredProvider.image === ""
            && restoredProvider.imageSourceRejected === true
            && restoredProvider.appIcon === "",
            "a restored provider-path image and app icon are rejected");
        const restoredBody = restoredService.recordForNotificationId("9102");
        check(restoredBody !== null && restoredBody.body === "A x B"
            && restoredBody.appIcon === "",
            "a restored Markdown body image is replaced and an external app icon is cleared");
        const restoredBodyRef = restoredService.recordForNotificationId("9103");
        check(restoredBodyRef !== null && restoredBodyRef.body === "A x\n"
            && restoredBodyRef.appIcon === "dialog-information-symbolic",
            "a restored reference image is reduced and its definition line removed");

        restoredService.failHistory("Fixture read failure");
        check(restoredService.historyError === "Fixture read failure"
            && restoredService.historyLoaded, "explicit history failure is exposed");

        // --- A failed load protects the file on disk for the whole session ---
        // The unreadable file is the only copy of the user's history: a
        // failed read or parse latches a no-save state and announces no save.
        // Notifications that arrive afterwards are held in memory, but the
        // gate stays closed; only a subsequent successful restore re-allows
        // persistence.
        restoredService.historyChanged.connect(test.noteHistorySignal);
        check(restoredService.historyLoadFailed, "a read failure latches the no-save state");
        check(!restoredService.mayPersistHistory(),
            "a latched read failure refuses to persist");

        restoredService.failHistory("Second read failure");
        check(test.historySignals === 0, "a read failure announces no save");
        check(!restoredService.mayPersistHistory(), "a repeated failure stays latched");

        check(restoredService.restoreHistory("{not json") === false,
            "a corrupt history is rejected again");
        check(restoredService.historyLoadFailed && !restoredService.mayPersistHistory(),
            "a parse failure latches the no-save state");
        check(restoredService.historyError.length > 0,
            "a parse failure reports the JSON error");
        check(test.historySignals === 0, "a failed parse announces no save");

        historyFailureService.failHistory("Unreadable history");
        check(historyFailureService.historyLoadFailed === true
            && historyFailureService.mayPersistHistory() === false,
            "an unreadable history latches the no-save state");
        historyFailureFixture.notificationReceived(makeNotification(950, "Arrived after a failed load"));
        check(historyFailureService.list.length === 1
            && historyFailureService.list[0].summary === "Arrived after a failed load",
            "a notification still arrives after a failed history load");
        check(historyFailureService.historyLoadFailed === true
            && historyFailureService.mayPersistHistory() === false,
            "arrivals never re-allow overwriting the unreadable history file");
        check(JSON.parse(historyFailureService.serializeHistory()).length === 1,
            "the arrival is held in memory only");
        historyFailureService.list[0].close();
        check(historyFailureService.list.length === 0
            && !historyFailureService.mayPersistHistory(),
            "the latch outlives the arrival it refused to persist");

        check(restoredService.restoreHistory("[]") === true,
            "a successful restore clears the latch");
        check(!restoredService.historyLoadFailed && restoredService.mayPersistHistory(),
            "a successful restore re-allows persistence");
        check(test.historySignals === 1, "a successful restore announces the merged state once");

        restoredService.failHistory("Relatched");
        check(!restoredService.mayPersistHistory(), "the latch re-engages after another failure");
        check(restoredService.restoreHistory("[]") === true
            && !restoredService.historyLoadFailed
            && restoredService.mayPersistHistory(),
            "only a subsequent successful restore clears the relatched state");
        check(test.historySignals === 2, "the relatch cycle announces exactly its two saves");
        restoredService.historyChanged.disconnect(test.noteHistorySignal);

        // --- Retained records are capped -------------------------------------
        for (let capIndex = 0; capIndex < 7; capIndex++) {
            const capped = makeNotification(400 + capIndex, "Cap " + capIndex);
            capped.body = "Cap body " + capIndex;
            capFixture.notificationReceived(capped);
        }
        check(capService.list.length === 5, "live deliveries respect the cap");
        check(capService.list[0].summary === "Cap 6"
            && capService.list[4].summary === "Cap 2",
            "the cap evicts the oldest records");
        check(capService.recordForNotificationId("400") === null
            && capService.recordForNotificationId("401") === null
            && capService.recordForNotificationId("406") !== null,
            "evicted records are gone and the newest survive");
        check(JSON.parse(capService.serializeHistory()).length === 5,
            "the serialized history is capped");
        capService.clearAll();
        check(capService.list.length === 0, "capped records can still be cleared");

        const overCapEntries = [];
        for (let restoredIndex = 0; restoredIndex < 8; restoredIndex++) {
            overCapEntries.push({
                time: 1000 + restoredIndex,
                recordId: "cap-restored-" + restoredIndex,
                notificationId: String(500 + restoredIndex),
                summary: "Restored " + restoredIndex,
                body: "Restored body " + restoredIndex,
                local: true
            });
        }
        check(capService.restoreHistory(JSON.stringify(overCapEntries)) === true,
            "an over-cap history restores");
        check(capService.list.length === 5, "a restored history is capped");
        check(capService.list[0].summary === "Restored 7"
            && capService.list[4].summary === "Restored 3",
            "the cap keeps the newest restored records");
        capService.clearAll();

        // A record a visible card still holds a lock on is evicted from the
        // list immediately, but its QObject is not destroyed while locked;
        // releasing the last lock destroys it (checked in the async phase).
        const evictedLockKey = {};
        const evictedSource = makeNotification(600, "Locked and evicted");
        capFixture.notificationReceived(evictedSource);
        const evictedLockedRecord = capService.list[0];
        evictedLockedRecord.lock(evictedLockKey);
        for (let evictIndex = 1; evictIndex <= 5; evictIndex++)
            capFixture.notificationReceived(makeNotification(600 + evictIndex, "After " + evictIndex));
        check(capService.list.length === 5,
            "the cap removes a locked record from the list immediately");
        check(capService.list.indexOf(evictedLockedRecord) < 0,
            "the locked evicted record is gone from the list");
        check(evictedLockedRecord.closed === true && evictedLockedRecord.evicted === true,
            "the locked evicted record is marked closed and evicted");
        check(evictedLockedRecord.locks.size === 1
            && evictedLockedRecord.recordId !== undefined,
            "the locked evicted record is not destroyed while locked");
        check(capService.recordForNotificationId("600") === null,
            "the locked evicted record is no longer addressable");
        check(evictedSource.dismissCalls === 0,
            "eviction is not a dismissal");
        test.evictedRecord = evictedLockedRecord;
        test.evictedLockKey = evictedLockKey;

        test.verifyPlainBodies();
        test.verifyBatchClear();

        // --- Replacement sends are refused, never reported unconfirmed --------
        check(service.replacementIdFromArgs(["-r", "42"]) === 42, "short -r takes a value");
        check(service.replacementIdFromArgs(["-r42"]) === 42, "an attached -r value is parsed");
        check(service.replacementIdFromArgs(["-r=42"]) === 42, "an equals -r value is parsed");
        check(service.replacementIdFromArgs(["--replace-id", "42"]) === 42,
            "the long replace-id option is parsed");
        check(service.replacementIdFromArgs(["--replace-id=42"]) === 42,
            "the long equals replace-id option is parsed");
        check(service.replacementIdFromArgs(["-a", "Caelestia", "-t", "100", "-A", "default=Open"]) === 0,
            "ordinary send arguments are not replacements");
        check(service.replacementIdFromArgs(["-r", "0"]) === 0,
            "a zero replace id is not a replacement");
        check(service.replacementIdFromArgs(["-r", "-1"]) === 0,
            "a negative replace id is not a replacement");
        check(service.replacementIdFromArgs(["-r", "not-a-number"]) === 0,
            "an invalid replace id is not a replacement");
        check(service.replacementIdFromArgs(["-r", "42.9"]) === 0,
            "a fractional replace id is not a replacement");

        // QString::toUInt accepts a leading "+", leading zeros and ASCII
        // whitespace; the backend therefore replaces for these values.
        check(service.replacementIdFromArgs(["-r", "+42"]) === 42,
            "a plus-signed replace id is a replacement");
        check(service.replacementIdFromArgs(["--replace-id=+42"]) === 42,
            "a plus-signed long replace id is a replacement");
        check(service.replacementIdFromArgs(["-r", "007"]) === 7,
            "a leading-zero replace id is a replacement");
        check(service.replacementIdFromArgs(["--replace-id", " 42 "]) === 42,
            "surrounding ASCII whitespace is trimmed like toUInt");
        check(service.replacementIdFromArgs(["-r", "\t+0042\n"]) === 42,
            "tabs, a plus sign and leading zeros are all accepted");
        check(service.replacementIdFromArgs(["-r", "4294967295"]) === 4294967295,
            "UINT_MAX is a valid replace id");
        check(service.replacementIdFromArgs(["-r", "4294967296"]) === 0,
            "an id above UINT_MAX is not parsed by toUInt");
        check(service.replacementIdFromArgs(["-r", "\u00a042"]) === 0,
            "non-ASCII whitespace is not trimmed by toUInt");
        check(service.replacementIdFromArgs(["-r", "+ 42"]) === 0,
            "a sign separated from the digits is not parsed");
        check(service.replacementIdFromArgs(["-r", "42", "-r", "43"]) === 43,
            "the last valid replace id wins");
        check(service.replacementIdFromArgs(["-r", "42", "-r", "nope"]) === 42,
            "an invalid later replace id keeps the earlier one");

        // Option consumption mirrors notify_send.cpp: a value-taking option
        // swallows the next argument even when it looks like -r.
        check(service.replacementIdFromArgs(["-a", "-r", "42"]) === 0,
            "-a consumes -r as the app name");
        check(service.replacementIdFromArgs(["-i", "-r", "42"]) === 0,
            "-i consumes -r as the icon");
        check(service.replacementIdFromArgs(["-t", "-r", "42"]) === 0,
            "-t consumes -r as the expire time");
        check(service.replacementIdFromArgs(["--app-name", "-r", "42"]) === 0,
            "--app-name consumes -r as the app name");
        check(service.replacementIdFromArgs(["--replace-id", "-r", "42"]) === 0,
            "--replace-id consumes -r as its value");
        check(service.replacementIdFromArgs(["-e", "-r", "42"]) === 42,
            "-e takes no value and does not consume the next argument");
        check(service.replacementIdFromArgs(["--transient", "-r", "42"]) === 42,
            "--transient takes no value and does not consume the next argument");
        check(service.replacementIdFromArgs(["-x", "-r", "42"]) === 42,
            "an unknown option consumes nothing");
        check(service.replacementIdFromArgs(["--REPLACE-ID=42"]) === 0,
            "long option names are case-sensitive like the backend");
        check(service.replacementIdFromArgs(["-R42"]) === 0,
            "short option names are case-sensitive like the backend");
        check(service.replacementIdFromArgs(["--replace-id"]) === 0,
            "a missing replace value is not a replacement");
        check(service.replacementSendRefusal(["-a", "Caelestia"]) === "",
            "an ordinary send is not refused");
        check(service.replacementSendRefusal(["-a", "-r", "42"]) === "",
            "a send whose app name looks like -r is not refused");
        check(service.replacementSendRefusal(["-r", "+42"]).length > 0,
            "a plus-signed replacement send is refused");
        const replacementRefusal = service.replacementSendRefusal(["-r", "42"]);
        check(replacementRefusal.length > 0,
            "a replacement send has a clear refusal: " + replacementRefusal);
        check(service.deliveryConfirmation === "idle" && !service.deliveryUnconfirmed
            && service.unconfirmedDeliveries === 0,
            "a refused replacement never starts or fails a delivery check");

        // --- Mirroring: every access state -----------------------------------
        stageMirror(mirrorService, mirrorFixture, 0);
        check(mirrorService.mirrorStaged, "the mirror opt-in stages mirroring");
        check(mirrorService.observationApplied
            && mirrorFixture.setAccessObservationCalls === 1
            && mirrorFixture.lastAccessObservation === true,
            "staging starts consent observation independently of mirroring");
        check(!mirrorService.mirroringApplied,
            "observation alone does not enable active mirroring");
        check(mirrorService.accessState === "Unspecified",
            "un-queried access is the undecided consent state");
        check(mirrorService.canRequestAccess, "consent is available from Unspecified");
        check(mirrorService.accessRequestsIssued === 0 && mirrorFixture.requestAccessCalls === 0,
            "staging issued no access request");

        const accessStates = [
            [0, "Unspecified", true],
            [1, "Unspecified", true],
            [2, "Allowed", false],
            [3, "Denied", false],
            [4, "Unavailable", false],
            [9, "Unknown", false],
            [-1, "Unknown", false]
        ];
        for (const entry of accessStates) {
            mirrorFixture.systemNotificationAccess = entry[0];
            mirrorService.refreshAccess();
            check(mirrorService.accessState === entry[1],
                "access " + entry[0] + " maps to " + entry[1] + ": " + mirrorService.accessState);
            check(mirrorService.canRequestAccess === entry[2],
                "consent availability for " + entry[1]);
        }

        // Refusal for every state except Unspecified, without a single request.
        for (const deniedValue of [2, 3, 4, 9]) {
            mirrorFixture.systemNotificationAccess = deniedValue;
            mirrorService.refreshAccess();
            check(!mirrorService.requestAccess(),
                "access " + deniedValue + " refuses the consent call");
        }
        check(mirrorService.accessRequestsIssued === 0
            && mirrorService.accessRequestRefusals === 4
            && mirrorFixture.requestAccessCalls === 0,
            "refused consent never reaches the backend");

        mirrorFixture.systemNotificationAccess = 3;
        mirrorService.refreshAccess();
        check(mirrorService.mirrorStatus === "denied"
            && mirrorService.settingsActionRequired,
            "denied access exposes the settings action");

        // One explicit request from Unspecified, then no retry.
        mirrorFixture.systemNotificationAccess = 0;
        mirrorService.refreshAccess();
        check(mirrorService.requestAccess(), "the explicit consent call is accepted once");
        check(mirrorService.accessRequestsIssued === 1 && mirrorService.consentAttempts === 1
            && mirrorFixture.requestAccessCalls === 1,
            "exactly one access request reaches the backend");
        check(mirrorService.consentPending && !mirrorService.canRequestAccess,
            "a pending request hides the consent button");
        mirrorService.checkConsentTimeout();
        check(!mirrorService.consentPending && mirrorService.consentTimedOut
            && mirrorService.mirrorStatus === "timed-out",
            "an unanswered request times out instead of retrying");
        check(!mirrorService.requestAccess() && mirrorService.accessRequestsIssued === 1
            && mirrorFixture.requestAccessCalls === 1,
            "consent is never requested repeatedly");

        // Allowed enables mirroring exactly once and leaves local delivery on.
        mirrorFixture.systemNotificationAccess = 2;
        mirrorService.refreshAccess();
        check(mirrorService.accessState === "Allowed" && mirrorService.mirrorStatus === "allowed",
            "allowed is exposed");
        check(mirrorService.mirrorWrites === 1 && mirrorFixture.setMirroringCalls === 1
            && mirrorFixture.lastMirroringValue === true,
            "mirroring is enabled once after Allowed");
        check(mirrorService.mirroringApplied && mirrorService.mirroringRequested
            && !mirrorService.mirroringUnexpected,
            "the staged enable is not treated as unexpected mirroring");
        mirrorService.refreshAccess();
        mirrorService.refreshAccess();
        check(mirrorService.mirrorWrites === 1 && mirrorFixture.setMirroringCalls === 1,
            "mirroring is never written repeatedly");
        expectStatusFor(mirrorService, "local", "local delivery continues with mirroring allowed");
        check(!mirrorService.bannerSuppressionAllowed, "allowed consent alone cannot suppress banners");
        mirrorFixture.systemMirrorActive = true;
        check(mirrorService.bannerSuppressionAllowed, "active allowed mirror can suppress banners");
        mirrorService.replaceSystemBanners = false;
        check(!mirrorService.bannerSuppressionAllowed, "replacement option disables suppression");
        mirrorService.replaceSystemBanners = true;
        mirrorFixture.systemMirrorActive = false;
        check(!mirrorService.bannerSuppressionAllowed, "inactive mirror cannot suppress banners");

        // Mirrored record identification uses only the toast hints.
        const mirroredNotification = makeNotification(501, "Windows toast");
        mirroredNotification.appName = "Windows Terminal";
        mirroredNotification.appIcon = "terminal";
        mirroredNotification.hints = {
            "x-windows-toast-id": 7,
            "x-windows-aumid": "Microsoft.WindowsTerminal_8wekyb3d8bbwe!App"
        };
        const mirroredAction = makeAction("default", "Open");
        mirroredNotification.actions = [mirroredAction];
        mirrorFixture.notificationReceived(mirroredNotification);
        const mirroredRecord = mirrorService.list[0];
        check(mirroredRecord.mirrored === true && mirroredRecord.local === false,
            "toast hints identify a mirrored record");
        check(mirroredRecord.popup && mirrorService.popups.includes(mirroredRecord),
            "mirrored notifications enter the same popup list as local notifications");
        check(mirroredRecord.appName === "Windows Terminal"
            && mirroredRecord.appIcon === "terminal",
            "mirrored records use the original app name/icon fields");
        check(mirroredRecord.hints["x-windows-toast-id"] === 7, "toast identity is preserved");
        check(mirrorService.mirroredCount === 1, "mirrored records are counted");
        check(mirroredRecord.actions[0].disabled === true,
            "app-open is disabled without its opt-in");

        const beforeRefusal = mirroredAction.invokeCalls;
        mirroredRecord.actions[0].invoke();
        check(mirroredAction.invokeCalls === beforeRefusal,
            "app-open refusal does not invoke the native action");
        check(mirrorService.appOpenRefusals === 1, "app-open refusal is counted");

        // Dismissing a mirrored record without the opt-in stays local.
        mirroredRecord.close();
        check(mirroredNotification.dismissCalls === 0,
            "mirrored dismissal is local-only without the opt-in");
        check(mirrorService.mirroredLocalDismissals === 1
            && mirrorService.windowsDismissals === 0
            && mirrorService.protectedDismissals === 1,
            "local-only mirrored dismissal counters");
        check(mirrorService.list.length === 0, "local-only dismissal removed the UI record");

        // A replacement is refused by the facade and the corrected backend.
        // Also model the old backend mutating hints anyway, to independently
        // prove the QML lifetime latch and dismissal guard with consent off.
        stageMirror(replacementService, replacementFixture, 0);
        grantMirror(replacementService, replacementFixture);
        check(!replacementService.windowsDismissPermitted, "replacement dismissal consent is off");
        for (const mode of ["hints signal", "full sync", "promoted local"]) {
            const target = makeNotification(15001, "Protected replacement");
            if (mode !== "promoted local")
                target.hints = {"x-windows-toast-id": 77, "x-windows-aumid": "Fixture!App"};
            replacementFixture.notificationReceived(target);
            const targetRecord = replacementService.list[0];
            if (mode === "promoted local") {
                target.hints = {"x-windows-toast-id": 77};
                check(targetRecord.mirrored, "a local record latches later mirrored identity");
            }
            check(replacementService.replacementSendRefusal(["-r", String(target.id)]) !== "",
                mode + " refuses the local -r replacement");
            target.summary = "Local replacement";
            target.hints = {};
            if (mode === "full sync")
                replacementService.handleNotification(target);
            check(targetRecord.mirrored && !targetRecord.local,
                mode + " cannot reclassify the mirrored record after replacement");
            check(JSON.parse(replacementService.serializeHistory()).length === 0,
                mode + " cannot persist the replaced mirrored record");
            // Even an inconsistent local flag must not bypass mirrored consent.
            targetRecord.local = true;
            targetRecord.close();
            check(target.dismissCalls === 0 && replacementService.windowsDismissals === 0,
                mode + " close never dismisses a real toast");
        }
        check(replacementService.protectedDismissals === 3
            && replacementService.mirroredLocalDismissals === 3
            && replacementService.localDismissals === 0,
            "every replaced mirror is hidden locally with zero native dismissals");

        // An aumid-only record is mirrored too, and local delivery is unaffected.
        const aumidOnly = makeNotification(502, "Aumid only");
        aumidOnly.hints = {"x-windows-aumid": "Contoso!App"};
        mirrorFixture.notificationReceived(aumidOnly);
        check(mirrorService.list[0].mirrored === true,
            "the aumid hint alone identifies a mirrored record");
        const localAlongside = makeNotification(503, "Local alongside mirror");
        mirrorFixture.notificationReceived(localAlongside);
        check(mirrorService.list[0].mirrored === false
            && mirrorService.list[0].local === true,
            "a notification without toast hints stays local");

        // Mirrored records are not persisted; local records are.
        const mirrorHistory = mirrorService.serializeHistory();
        const mirrorHistoryEntries = JSON.parse(mirrorHistory);
        check(mirrorHistoryEntries.length === 1
            && mirrorHistoryEntries[0].notificationId === "503",
            "mirrored records are not serialized to history");
        check(mirrorHistory.indexOf("x-windows") < 0,
            "history carries no Windows toast identity");
        check(restoredService.restoreHistory(mirrorHistory)
            && restoredService.list.length === 1
            && restoredService.list[0].mirrored === false,
            "restored history is never marked mirrored");

        // --- Opted-in Windows dismissal ---------------------------------------
        stageMirror(dismissService, dismissFixture, 0);
        grantMirror(dismissService, dismissFixture);
        dismissFixture.systemMirrorActive = true;
        check(dismissService.windowsDismissPermitted, "dismiss opt-in is staged");
        const dismissToast = makeNotification(601, "Dismissible toast");
        dismissToast.hints = {"x-windows-toast-id": 11};
        dismissFixture.notificationReceived(dismissToast);
        check(dismissService.list.length === 1, "dismissal fixture record arrived");
        dismissService.list[0].close();
        check(dismissToast.dismissCalls === 1,
            "opted-in dismissal removes the real Windows toast");
        check(dismissService.windowsDismissals === 1
            && dismissService.protectedDismissals === 0
            && dismissService.mirroredLocalDismissals === 0,
            "opted-in dismissal counters");
        const deniedToast = makeNotification(605, "Consent revoked");
        deniedToast.hints = {"x-windows-toast-id": 15};
        dismissFixture.notificationReceived(deniedToast);
        dismissFixture.systemNotificationAccess = 3;
        dismissService.list[0].close();
        check(deniedToast.dismissCalls === 0 && dismissService.protectedDismissals === 1,
            "revoked consent keeps opted-in dismissal local");

        // --- Opted-in app-open goes through mirrored activation ----------------
        stageMirror(appOpenService, appOpenFixture, 0);
        grantMirror(appOpenService, appOpenFixture);
        appOpenFixture.systemMirrorActive = true;
        check(appOpenService.appOpenPermitted, "app-open opt-in is staged");
        const openToast = makeNotification(602, "Openable toast");
        openToast.hints = {"x-windows-toast-id": 12};
        const openAction = makeAction("default", "Open");
        // The fake action models the native auto-close: invoking it dismisses
        // the non-resident notification, removing the real Windows toast.
        openAction.notification = openToast;
        openToast.actions = [openAction];
        appOpenFixture.notificationReceived(openToast);
        const openRecord = appOpenService.list[0];
        check(openRecord.actions[0].disabled === false,
            "app-open is enabled with its opt-in");
        openRecord.actions[0].invoke();
        check(appOpenFixture.activateMirroredCalls === 1
            && appOpenFixture.activateMirroredIds[0] === "602",
            "opted-in app-open activates through the mirrored-activation path");
        check(openAction.invokeCalls === 0 && openToast.dismissCalls === 0,
            "app-open never reaches the auto-closing native action");
        check(appOpenService.list.length === 1 && !openRecord.closed,
            "activation leaves the mirrored record in place");
        check(appOpenService.appOpenInvocations === 1
            && appOpenService.appOpenRefusals === 0,
            "opted-in app-open counters");
        const retainedOpen = openRecord.actions[0];
        appOpenFixture.systemMirrorActive = false;
        check(retainedOpen.disabled && !retainedOpen.invoke(), "inactive mirror blocks retained Open");
        appOpenFixture.systemMirrorActive = true;
        check(!retainedOpen.disabled, "active mirror restores Open");
        appOpenFixture.systemNotificationAccess = 3;
        check(retainedOpen.disabled && !retainedOpen.invoke()
            && appOpenFixture.activateMirroredCalls === 1 && openAction.invokeCalls === 0,
            "revocation disables Open without falling back to generic invoke");
        // Dismissal consent is enforced separately: hiding the activated
        // record without the dismiss opt-in never touches the real toast.
        openRecord.close();
        check(openToast.dismissCalls === 0
            && appOpenService.mirroredLocalDismissals === 1
            && appOpenService.protectedDismissals === 1,
            "activation does not smuggle in a Windows dismissal");
        const previousSource = makeNotification(602, "Previous backend");
        const previousAction = makeAction("reply", "Reply");
        previousSource.actions = [previousAction];
        appOpenFixture.notificationReceived(previousSource);
        const previousRecord = appOpenService.list[0];
        const previousButton = previousRecord.actions[0];
        check(!previousButton.disabled, "live local action is available");
        appOpenService.backend = nextBackend;
        check(previousButton.disabled && !previousButton.invoke() && !previousAction.invokeCalls,
            "a replacement backend cannot dispatch the previous owner's action");
        previousRecord.close();
        check(!previousSource.dismissCalls, "detached source closes locally");

        // A local action is never gated by the app-open opt-in.
        const localAction = makeAction("default", "Open");
        const localOpen = makeNotification(603, "Local action");
        localOpen.actions = [localAction];
        mirrorFixture.notificationReceived(localOpen);
        const localOpenRecord = mirrorService.recordForNotificationId(603);
        check(localOpenRecord.actions[0].disabled === false,
            "local actions are never disabled");
        localOpenRecord.actions[0].invoke();
        check(localAction.invokeCalls === 1, "local action remains invokable");

        // --- Finding 3: revocation is reconciled in both directions -----------
        // mirrorService is Allowed with mirroring applied once here.
        mirrorFixture.systemNotificationAccess = 3;
        mirrorService.refreshAccess();
        check(mirrorService.accessState === "Denied"
            && mirrorService.mirrorStatus === "denied",
            "revoked access is observed");
        check(mirrorService.mirrorWrites === 1 && mirrorService.mirrorDisables === 1
            && mirrorFixture.setMirroringCalls === 2
            && mirrorFixture.lastMirroringValue === false,
            "lost access withdraws the applied mirror with one disable write");
        check(!mirrorService.mirroringApplied && !mirrorService.systemMirrorActive,
            "the withdrawal is recorded in the service state");
        check(mirrorService.observationApplied
            && mirrorFixture.setAccessObservationCalls === 1,
            "revocation keeps consent observation running for a re-grant");

        // Re-granted access re-enables with exactly one fresh write.
        mirrorFixture.systemNotificationAccess = 2;
        mirrorService.refreshAccess();
        check(mirrorService.mirrorWrites === 2 && mirrorService.mirrorDisables === 1
            && mirrorFixture.setMirroringCalls === 3
            && mirrorFixture.lastMirroringValue === true,
            "re-granted access re-enables mirroring once");
        check(mirrorService.observationApplied
            && mirrorFixture.setAccessObservationCalls === 1,
            "the observer survives the denied interval without a rewrite");
        mirrorService.refreshAccess();
        mirrorService.refreshAccess();
        check(mirrorService.mirrorWrites === 2 && mirrorFixture.setMirroringCalls === 3,
            "the re-enabled mirror is never written repeatedly");

        // Removing the mirror opt-in disables immediately; restoring it
        // re-enables while the cached consent still holds.
        mirrorService.mirrorOptIn = false;
        check(mirrorService.mirrorDisables === 2 && mirrorFixture.setMirroringCalls === 4
            && mirrorFixture.lastMirroringValue === false
            && mirrorService.mirrorStatus === "disabled",
            "removing the mirror opt-in withdraws the mirror: disables="
            + mirrorService.mirrorDisables + " calls=" + mirrorFixture.setMirroringCalls
            + " last=" + mirrorFixture.lastMirroringValue
            + " applied=" + mirrorService.mirroringApplied
            + " status=" + mirrorService.mirrorStatus
            + " writes=" + mirrorService.mirrorWrites);
        check(!mirrorService.observationApplied
            && mirrorFixture.setAccessObservationCalls === 2
            && mirrorFixture.lastAccessObservation === false,
            "removing the opt-in is the only user action that stops observation");
        mirrorService.mirrorOptIn = true;
        check(mirrorService.mirrorWrites === 3 && mirrorFixture.setMirroringCalls === 5
            && mirrorFixture.lastMirroringValue === true,
            "restoring the opt-in re-enables the cached mirror");
        check(mirrorService.observationApplied
            && mirrorFixture.setAccessObservationCalls === 3
            && mirrorFixture.lastAccessObservation === true,
            "restoring the opt-in restarts observation");

        // A backend component failure is service unavailability; the disable
        // write also stops the backend's own access polling.
        mirrorService.backendError = "Fixture component failure";
        check(mirrorService.mirrorDisables === 3 && mirrorFixture.setMirroringCalls === 6
            && mirrorFixture.lastMirroringValue === false,
            "backend unavailability withdraws the mirror");
        check(!mirrorService.observationApplied
            && mirrorFixture.setAccessObservationCalls === 4,
            "backend unavailability stops observation");
        mirrorService.backendError = "";
        check(mirrorService.mirrorWrites === 4 && mirrorFixture.setMirroringCalls === 7
            && mirrorFixture.lastMirroringValue === true,
            "recovered availability re-enables the mirror");
        check(mirrorService.observationApplied
            && mirrorFixture.setAccessObservationCalls === 5,
            "recovered availability restarts observation");
        mirrorService.enabled = false;
        check(mirrorService.mirrorDisables === 4 && mirrorFixture.setMirroringCalls === 8,
            "disabling the service withdraws the mirror once");
        check(!mirrorService.observationApplied
            && mirrorFixture.setAccessObservationCalls === 6
            && mirrorFixture.lastAccessObservation === false,
            "disabling the service stops observation once");

        // --- Revocation with the notification centre closed ------------------
        // The backend observes consent independently of mirroring after the
        // service withdraws the active mirror on Denied. With the centre closed
        // there is no service-owned poll; the backend observer is the only path
        // that can see the re-grant.
        revocationFixture.accessRequested = true;
        stageMirror(revocationService, revocationFixture, 2);
        revocationFixture.systemMirrorActive = true;
        check(revocationService.mirroringApplied
            && revocationService.bannerSuppressionAllowed,
            "the closed-centre fixture starts with an allowed active mirror");
        const revocationObservations = revocationFixture.setAccessObservationCalls;
        check(revocationService.observationApplied && revocationObservations >= 1,
            "the closed-centre fixture is observing consent");

        revocationFixture.systemNotificationAccess = 3;
        revocationService.refreshAccess();
        revocationFixture.systemMirrorActive = false; // the worker stops on denial
        check(revocationService.accessState === "Denied"
            && !revocationService.bannerSuppressionAllowed,
            "revocation withdraws suppression immediately");
        check(!revocationService.mirroringApplied
            && revocationFixture.lastMirroringValue === false,
            "revocation stops active mirroring");
        check(revocationService.observationApplied
            && revocationFixture.setAccessObservationCalls === revocationObservations,
            "revocation does not stop consent observation");
        check(!revocationService.deniedPollingActive,
            "the closed centre contributes no denied polling");

        revocationFixture.systemNotificationAccess = 2;
        revocationService.refreshAccess();
        revocationFixture.systemMirrorActive = true;
        check(revocationService.mirroringApplied
            && revocationFixture.lastMirroringValue === true,
            "a re-grant re-enables mirroring with the centre closed");
        check(revocationService.bannerSuppressionAllowed,
            "a re-grant restores banner suppression");
        check(revocationFixture.setAccessObservationCalls === revocationObservations,
            "recovery used the existing observer, not a new write");
        check(revocationFixture.requestAccessCalls === 0,
            "the closed-centre recovery never prompts");

        // --- Ownership transitions -------------------------------------------
        stageMirror(ownershipService, ownershipFixture, 2);
        ownershipFixture.systemMirrorActive = true;
        check(ownershipService.bannerSuppressionAllowed,
            "the owner baseline suppresses banners");
        const ownerProbes = ownershipFixture.refreshAccessStatusCalls;
        const ownerWrites = ownershipService.mirrorWrites;
        const ownerObservations = ownershipFixture.setAccessObservationCalls;

        ownershipFixture.ownership = "contended";
        ownershipFixture.systemMirrorActive = false;
        check(!ownershipService.observationApplied
            && ownershipFixture.lastAccessObservation === false,
            "losing ownership stops consent observation");
        check(!ownershipService.mirroringApplied
            && ownershipFixture.lastMirroringValue === false,
            "losing ownership stops mirroring");
        check(!ownershipService.bannerSuppressionAllowed,
            "losing ownership withdraws suppression");

        ownershipFixture.ownership = "owner";
        check(ownershipFixture.refreshAccessStatusCalls === ownerProbes + 1,
            "becoming owner probes existing access like a fresh start: "
            + ownershipFixture.refreshAccessStatusCalls + " vs " + (ownerProbes + 1));
        check(ownershipService.observationApplied
            && ownershipFixture.setAccessObservationCalls === ownerObservations + 2,
            "becoming owner restarts consent observation after the contended stop: applied="
            + ownershipService.observationApplied + " calls="
            + ownershipFixture.setAccessObservationCalls + " expected=" + (ownerObservations + 2));
        check(ownershipService.mirroringApplied
            && ownershipService.mirrorWrites === ownerWrites + 1
            && ownershipFixture.lastMirroringValue === true,
            "becoming owner reconciles mirroring from the observed grant: applied="
            + ownershipService.mirroringApplied + " writes=" + ownershipService.mirrorWrites
            + " expected=" + (ownerWrites + 1) + " last=" + ownershipFixture.lastMirroringValue);
        ownershipFixture.systemMirrorActive = true;
        check(ownershipService.bannerSuppressionAllowed,
            "becoming owner restores suppression");

        // #317: a lock-initialisation failure is an explicit error state, never
        // mistaken for another shell owning the bus. It stops observation and
        // mirroring without claiming contention, and it must not forward.
        ownershipFixture.ownership = "error";
        ownershipFixture.systemMirrorActive = false;
        expectStatusFor(ownershipService, "error", "lock-initialisation failure is explicit");
        check(ownershipService.ownership === "error" && ownershipService.ownershipKnown
            && ownershipService.ownershipFailed,
            "lock failure is a known, separate ownership state: " + ownershipService.ownership);
        check(!ownershipService.contended
            && ownershipService.reason.indexOf("session-bus lock") >= 0,
            "lock failure names the lock and is not contention: " + ownershipService.reason);
        check(!ownershipService.deliveryAllowed() && !ownershipService.mirrorStaged
            && ownershipService.handleNotification(makeNotification(906, "Lock error")) === false,
            "lock failure refuses delivery instead of forwarding");
        check(!ownershipService.observationApplied
            && ownershipFixture.lastAccessObservation === false,
            "lock failure stops consent observation");
        check(!ownershipService.mirroringApplied
            && ownershipFixture.lastMirroringValue === false
            && ownershipService.mirrorStatus === "error",
            "lock failure stops mirroring");
        check(ownershipService.mirrorControlVisible && !ownershipService.mirrorStaged,
            "the notification-centre status row stays visible on a lock failure");
        check(String(ownershipService.mirrorStatusText ?? "").indexOf("session-bus lock") >= 0,
            "the visible status row carries the lock error text: "
            + ownershipService.mirrorStatusText);
        check(!ownershipService.canRequestAccess,
            "a lock failure leaves the row without an enable action");
        ownershipFixture.ownership = "owner";
        expectStatusFor(ownershipService, "local", "ownership recovers after a lock failure");
        check(ownershipService.mirroringApplied
            && ownershipFixture.lastMirroringValue === true,
            "owner recovery restarts mirroring after a lock failure");
        ownershipFixture.systemMirrorActive = true;
        check(ownershipService.bannerSuppressionAllowed,
            "owner recovery restores suppression after a lock failure");

        // --- Bounded denied polling -------------------------------------------
        stageMirror(deniedService, deniedFixture, 0);
        check(deniedService.requestAccess(), "denied path starts with one explicit request");
        check(deniedFixture.accessRequested === true,
            "the explicit request latches at process lifetime");
        deniedFixture.systemNotificationAccess = 3;
        deniedService.refreshAccess();
        check(deniedService.accessState === "Denied" && deniedService.mirrorStatus === "denied",
            "denied access state is exposed");
        check(deniedService.mirrorWrites === 0 && deniedFixture.setMirroringCalls === 0,
            "denied access never enables mirroring");
        check(deniedService.observationApplied
            && deniedFixture.setAccessObservationCalls === 1
            && deniedFixture.lastAccessObservation === true,
            "denied access keeps the separate consent observer on");
        check(!deniedService.deniedPollingActive,
            "denied polling stays off while the center is hidden");
        deniedService.centerVisible = true;
        check(deniedService.deniedPollingActive,
            "denied polling starts while the center is visible");
        check(deniedService.pollAccess() && deniedService.pollAccess(),
            "denied polls within the budget succeed");
        check(deniedService.deniedPolls === 2, "denied polls are counted");
        check(deniedFixture.refreshAccessStatusCalls === 2,
            "each bounded poll issues the non-prompting access query");
        deniedService.centerVisible = false;
        check(!deniedService.deniedPollingActive && !deniedService.pollAccess(),
            "hiding the center stops denied polling immediately");
        check(deniedService.deniedPolls === 2
            && deniedFixture.refreshAccessStatusCalls === 2,
            "hidden center issues no poll");
        deniedService.centerVisible = true;
        while (deniedService.pollAccess()) {}
        check(deniedService.deniedPolls === deniedService.accessPollBudget,
            "denied polling is bounded to its budget");
        check(deniedFixture.refreshAccessStatusCalls === deniedService.accessPollBudget,
            "every poll used the query member exactly once");
        check(deniedService.deniedPollExhausted && !deniedService.deniedPollingActive,
            "denied polling stops at the budget");
        deniedService.centerVisible = false;
        deniedService.centerVisible = true;
        check(!deniedService.deniedPollingActive, "visibility does not reset the budget");
        check(deniedService.accessRequestsIssued === 1
            && deniedFixture.requestAccessCalls === 1,
            "denied access never retries the prompt");
        deniedService.noteSettingsOpened();
        check(deniedService.settingsOpenRequests === 1,
            "the settings action is recorded as explicit");

        // --- Finding 4: a bounded poll observes denied-to-allowed recovery ----
        stageMirror(recoveryService, recoveryFixture, 0);
        check(recoveryService.requestAccess(), "recovery path starts with one explicit request");
        recoveryFixture.systemNotificationAccess = 3;
        recoveryService.refreshAccess();
        recoveryService.centerVisible = true;
        check(recoveryService.deniedPollingActive,
            "recovery polling is active while the center is visible");
        // Windows settings changed while the center is open: the next
        // non-prompting query observes the grant.
        recoveryFixture.refreshHandler = () => {
            recoveryFixture.systemNotificationAccess = 2;
        };
        check(recoveryService.pollAccess(), "the recovery poll runs within its budget");
        check(recoveryFixture.refreshAccessStatusCalls === 1,
            "the poll issued exactly one non-prompting query");
        check(recoveryService.accessState === "Allowed"
            && recoveryService.mirrorStatus === "allowed",
            "recovery is observed through the non-prompting query");
        check(recoveryService.mirrorWrites === 1
            && recoveryFixture.lastMirroringValue === true,
            "recovered access re-enables mirroring without a new request");
        check(!recoveryService.deniedPollingActive && recoveryService.deniedPolls === 1,
            "recovery stops denied polling immediately");
        check(recoveryService.accessRequestsIssued === 1
            && recoveryFixture.requestAccessCalls === 1,
            "recovery never issues another prompt");

        // --- Finding 5: a reloaded QML object reconciles with process consent -
        // Cached Allowed: a fresh service object uses it without a new request.
        reloadFixture.accessRequested = true;
        reloadFixture.systemNotificationAccess = 2;
        reloadService.refreshAccess();
        check(reloadService.accessState === "Allowed",
            "the reloaded object observes the cached grant");
        check(reloadService.mirrorWrites === 1 && reloadFixture.setMirroringCalls === 1
            && reloadFixture.lastMirroringValue === true,
            "the cached grant re-enables mirroring without a request");
        check(reloadService.accessRequestsIssued === 0
            && reloadFixture.requestAccessCalls === 0,
            "no request is issued after the reload");
        check(reloadService.consentRequested === false
            && reloadService.backendAccessRequested === true
            && !reloadService.canRequestAccess,
            "the process latch satisfies the consent gate on its own");
        reloadService.mirrorOptIn = false;
        check(reloadService.mirrorDisables === 1
            && reloadFixture.lastMirroringValue === false,
            "the reloaded object still reconciles revocation");
        reloadService.mirrorOptIn = true;

        // An unanswered request is not repeatable in the same process.
        reloadFixture.systemNotificationAccess = 0;
        reloadService.refreshAccess();
        check(reloadService.accessState === "Unspecified"
            && !reloadService.canRequestAccess,
            "the unanswered request keeps consent unavailable");
        check(!reloadService.requestAccess()
            && reloadService.accessRequestsIssued === 0
            && reloadFixture.requestAccessCalls === 0
            && reloadService.accessRequestRefusals === 1,
            "the unanswered request is not repeated in this process");

        // --- The pinned backend revision stays feature-detected and safe -----
        stageMirror(pinnedService, pinnedFixture, 0);
        check(!pinnedService.observationApplied && pinnedService.observationWrites === 0,
            "the pinned backend without observation stays feature-detected");
        check(pinnedService.requestAccess(), "the pinned path still starts explicitly");
        pinnedFixture.systemNotificationAccess = 2;
        pinnedService.refreshAccess();
        check(pinnedService.mirrorWrites === 1
            && pinnedFixture.lastMirroringValue === true,
            "the pinned revision still enables after an explicit Allowed");
        const pinnedToast = makeNotification(604, "Pinned toast");
        pinnedFixture.systemMirrorActive = true;
        pinnedToast.hints = {"x-windows-toast-id": 13};
        const pinnedAction = makeAction("default", "Open");
        pinnedAction.notification = pinnedToast;
        pinnedToast.actions = [pinnedAction];
        pinnedFixture.notificationReceived(pinnedToast);
        const pinnedRecord = pinnedService.list[0];
        check(pinnedRecord.actions[0].disabled === true,
            "missing non-dismissing activation disables Open even with the opt-in");
        pinnedRecord.actions[0].invoke();
        check(pinnedService.appOpenRefusals === 1
            && pinnedService.appOpenInvocations === 0,
            "app-open is refused at the pinned revision instead of dismissing");
        check(pinnedAction.invokeCalls === 0 && pinnedToast.dismissCalls === 0,
            "the auto-closing native action is never reached at the pinned revision");
        check(pinnedService.list.length === 1,
            "the pinned refusal leaves the record and toast untouched");
        // Without the query member a denied poll only re-reads the published
        // value, and revocation still reconciles.
        pinnedFixture.systemNotificationAccess = 3;
        pinnedService.refreshAccess();
        check(pinnedService.mirrorDisables === 1,
            "the pinned revision still reconciles revocation");
        pinnedService.centerVisible = true;
        check(pinnedService.pollAccess() && pinnedService.deniedPolls === 1,
            "denied polling still counts without the query member");
        check(typeof pinnedFixture.refreshAccessStatus !== "function",
            "the pinned backend exposes no query member");

        // --- Clear the open records before the delivery-confirmation tests.
        for (const open of service.list.slice())
            open.close();
        check(service.list.length === 0, "all local records can be closed");

        // --- Finding 4: startup history merges instead of destroying live ------
        mergeService.enabled = true;
        check(mergeService.status === "local", "the merge service is ready: " + mergeService.status);
        const liveBeforeHistory = makeNotification(700, "Live before history");
        liveBeforeHistory.body = "Live body";
        check(mergeService.handleNotification(liveBeforeHistory) === true,
            "a live notification arrives before the history load");
        const liveRecord = mergeService.list[0];
        const liveRecordId = String(liveRecord.recordId);
        check(liveRecord.notification === liveBeforeHistory,
            "the live record keeps its backend notification");

        const mergeHistory = JSON.stringify([
            {time: 5000, recordId: "persisted-700", notificationId: "700", summary: "Persisted 700", body: "Stale", image: ""},
            {time: 4000, recordId: liveRecordId, notificationId: "778", summary: "Colliding record id", body: "", image: ""},
            {time: 3000, recordId: "persisted-701", notificationId: "701", summary: "Persisted 701", body: "History body", image: "file:///C:/elsewhere/persisted.png"},
            {time: 2000, recordId: "persisted-702", notificationId: "702", summary: "Persisted 702", body: "", image: "C:/fixtures/shell/assets/persisted.png"},
            {time: 1500, recordId: "persisted-703", notificationId: "703", summary: "Persisted 703", body: "", image: "C:/fixtures/profile/cache/notifs/persisted.png"}
        ]);
        check(mergeService.restoreHistory(mergeHistory) === true,
            "history restore after a live arrival succeeds");
        check(mergeService.historyLoaded && mergeService.historyError === "",
            "the merged restore is clean");
        check(mergeService.list.length === 4,
            "the live record and the non-colliding history survive: " + mergeService.list.length);
        check(mergeService.list.indexOf(liveRecord) >= 0 && !liveRecord.closed,
            "the live record survives the restore");
        const mergedLive = mergeService.recordForNotificationId("700");
        check(mergedLive === liveRecord && mergedLive.summary === "Live before history",
            "the live record wins the id collision");
        check(mergeService.recordForNotificationId("778") === null,
            "a colliding record id is dropped");
        const mergedPersisted = mergeService.recordForNotificationId("701");
        check(mergedPersisted !== null && mergedPersisted.notification === null
            && mergedPersisted.summary === "Persisted 701", "non-colliding history is merged");
        check(mergedPersisted.imageSourceRejected === true && mergedPersisted.image === "",
            "a persisted unsafe image is revalidated and cleared");
        const mergedAsset = mergeService.recordForNotificationId("702");
        check(mergedAsset !== null
            && mergedAsset.image === "file:///C:/fixtures/shell/assets/persisted.png"
            && mergedAsset.imageSourceRejected === false,
            "a persisted asset image is re-validated and rebuilt as a UI URL");
        const mergedCache = mergeService.recordForNotificationId("703");
        check(mergedCache !== null && mergedCache.image === ""
            && mergedCache.imageSourceRejected === true,
            "a persisted profile cache image is rejected on restore");
        const mergedJson = JSON.parse(mergeService.serializeHistory());
        check(mergedJson.length === 4, "the merged set is what gets persisted");
        check(mergedJson.some(entry => entry.notificationId === "700")
            && mergedJson.some(entry => entry.notificationId === "701")
            && mergedJson.some(entry => entry.notificationId === "702")
            && mergedJson.some(entry => entry.notificationId === "703"),
            "the merged history keeps live and restored entries");
        check(service.list.length === 0, "the merge did not touch the other service");
        mergeService.enabled = false;
        check(mergeService.list.length === 0, "disabling the merge service clears it");

        // --- Finding 5: a send is confirmed only by a fresh delivery -----------
        const stale = makeNotification(999, "Pre-existing");
        fixture.notificationReceived(stale);
        check(service.liveRecordForNotificationId(999) !== null,
            "the pre-existing record is observable before the send");
        service.expectDelivery(999);
        check(service.deliveryConfirmation === "pending" && service.pendingDeliveryId === 999,
            "the send expectation is recorded");
        service.checkPendingDelivery();
        check(service.deliveryUnconfirmed === true && service.deliveryConfirmation === "forwarded",
            "an id that already existed never confirms a send");
        expectStatus("unconfirmed", "forwarded delivery is reported unconfirmed");
        check(service.reason.length > 0, "unconfirmed delivery has an explanation");
        check(service.unconfirmedDeliveries === 1, "unconfirmed counter");

        const unrelated = makeNotification(1000, "Unrelated delivery");
        fixture.notificationReceived(unrelated);
        check(service.deliveryConfirmation === "forwarded" && service.deliveryUnconfirmed === true,
            "an unrelated fresh delivery does not confirm the earlier send");
        expectStatus("unconfirmed", "the unconfirmed state survives an unrelated arrival");

        service.expectDelivery(1001, "Confirmed summary", "Confirmed body");
        check(service.deliveryConfirmation === "pending", "a new send starts pending");
        const confirmed = makeNotification(1001, "Confirmed summary");
        confirmed.body = "Confirmed body";
        fixture.notificationReceived(confirmed);
        check(service.deliveryConfirmation === "confirmed" && !service.deliveryUnconfirmed,
            "a fresh matching delivery confirms the send");
        check(service.confirmedDeliveries === 1, "confirmed deliveries are counted");
        expectStatus("local", "a confirmed delivery returns the service to local");

        service.expectDelivery(1003, "Image body", "Before ![x](file:///C:/outside.png) after");
        const confirmedImage = makeNotification(1003, "Image body");
        confirmedImage.body = "Before ![x](file:///C:/outside.png) after";
        fixture.notificationReceived(confirmedImage);
        check(service.deliveryConfirmation === "confirmed" && service.confirmedDeliveries === 2,
            "a body with an image still confirms because both sides are sanitized");

        service.expectDelivery(1002, "Mismatch summary", "Mismatch body");
        const mismatch = makeNotification(1002, "Other summary");
        mismatch.body = "Other body";
        fixture.notificationReceived(mismatch);
        check(service.deliveryConfirmation === "pending",
            "a fresh id with different content is not a confirmation");
        service.checkPendingDelivery();
        check(service.deliveryConfirmation === "forwarded" && service.deliveryUnconfirmed === true,
            "a content mismatch ends as forwarded/unconfirmed");
        check(service.unconfirmedDeliveries === 2, "second unconfirmed counter");

        for (const open of service.list.slice())
            open.close();
        check(service.list.length === 0, "delivery confirmation records can be closed");
        check(!service.ageClockTimer.running, "the shared age clock stops with no records");

        // --- Disable clears every observation ---------------------------------
        service.enabled = false;
        expectStatus("disabled", "disable returns to disabled");
        check(service.list.length === 0 && service.popups.length === 0
            && !service.ready && !service.backendPresent,
            "disable clears records and readiness");
        check(!service.historyLoaded, "disable clears the loaded flag");

        // --- Real Timer expiry (asynchronous phase) ---------------------------
        service.enabled = true;
        service.backend = fixture;
        fixture.ready = true;
        fixture.ownership = "owner";
        fixture.mirrorSystemNotifications = false;
        expectStatus("local", "re-enabled service settles");

        const asyncNotification = makeNotification(300, "Async expiry");
        asyncNotification.expireTimeout = 40;
        fixture.notificationReceived(asyncNotification);
        test.asyncRecord = service.list[0];
        check(test.asyncRecord.popup === true, "async record starts popped up");
        check(test.asyncRecord.timer.interval === 40, "async timer interval");
        check(test.asyncRecord.timer.running, "async timer is running");
        check(test.asyncRecord.timeStrTimer === undefined, "records own no age timer");
        check(service.ageClockTimer.interval === 5000 && service.ageClockTimer.repeat,
            "the shared clock repeats every five seconds");
        check(service.ageClockTimer.running, "visible popup updates its age through the shared clock");
        test.setupObservationOwnership();
        realExpiry.start();
        guard.start();
    }

    function finishAsync(): void {
        // A staged service that was never asked must not have requested access
        // after the event loop ran: consent cannot come from timers or startup.
        check(test.autoService.accessRequestsIssued === 0
            && test.autoFixture.requestAccessCalls === 0
            && test.autoService.mirrorWrites === 0,
            "staging never triggers an automatic access request");
        check(test.autoService.accessState === "Unspecified"
            && test.autoService.canRequestAccess
            && !test.autoService.consentPending,
            "the un-requested state stays consent-eligible and idle");

        check(test.asyncRecord !== null && !test.asyncRecord.closed,
            "async record remains in the list");
        check(test.asyncRecord.popup === false, "real Timer expired the popup");
        check(service.popups.length === 0 && service.notClosed.length === 1,
            "expired popup remains a list notification");
        check(!service.ageClockTimer.running, "hidden history stops the shared age clock");

        // The locked evicted record survived the event-loop turns since the
        // cap test: destroying it is deferred to its last lock's release.
        check(test.evictedRecord !== null && test.evictedRecord.evicted === true
            && test.evictedRecord.closed === true
            && test.evictedRecord.locks.size === 1,
            "the locked evicted record is still alive after the event loop ran");
        test.verifyObservationOwnership();
        test.evictedRecord.unlock(test.evictedLockKey);
        test.evictedLockKey = null;
        test.asyncRecord.time = new Date(Date.now() - 10 * 60000);
        service.centerVisible = true;
        check(service.ageClockTimer.running, "opening history resumes age updates");
        ageRefresh.start();
    }

    readonly property Timer ageRefresh: Timer {
        interval: 50
        onTriggered: {
            try {
                test.finishAgeRefresh();
            } catch (error) {
                console.error("CAELESTIA_NOTIFICATIONS_FIXTURE_FAIL " + error.message);
                Qt.exit(1);
            }
        }
    }

    function finishAgeRefresh(): void {
        check(test.asyncRecord.ageMins === 10, "opening history refreshes stale age immediately");
        service.centerVisible = false;
        check(!service.ageClockTimer.running, "closing history stops age updates again");
        test.asyncRecord.close();
        check(service.list.length === 0, "async record can be dismissed after expiry");
        check(service.localDismissals >= test.dismissalsBeforeImages + 3, "async dismissal counted");

        // The last lock was released in the async phase: the evicted QObject
        // has been destroyed, so its wrapper is no longer readable.
        let evictedDestroyed = true;
        try {
            evictedDestroyed = test.evictedRecord.recordId === undefined;
        } catch (error) {
            evictedDestroyed = true;
        }
        check(evictedDestroyed,
            "the evicted record is destroyed once its last lock is released");
        test.verifyObservationReleased();
        guard.stop();
        console.log("CAELESTIA_NOTIFICATIONS_FIXTURE_PASS " + JSON.stringify({assertions: assertions}));
        Qt.quit();
    }

    readonly property Timer realExpiry: Timer {
        id: realExpiry
        interval: 150
        onTriggered: {
            try {
                test.finishAsync();
            } catch (error) {
                console.error("CAELESTIA_NOTIFICATIONS_FIXTURE_FAIL " + error.message);
                Qt.exit(1);
            }
        }
    }

    readonly property Timer guard: Timer {
        id: guard
        interval: 5000
        onTriggered: {
            console.error("CAELESTIA_NOTIFICATIONS_FIXTURE_FAIL timeout waiting for Timer expiry");
            Qt.exit(1);
        }
    }

    Component.onCompleted: Qt.callLater(() => {
        try {
            test.run();
        } catch (error) {
            console.error("CAELESTIA_NOTIFICATIONS_FIXTURE_FAIL " + error.message);
            Qt.exit(1);
        }
    })
}
