pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Windows as Native
import "../../../components" as Components
import "AppStoragePath.js" as StoragePath
import "ElevationLogic.js" as ElevationLogic
import "ShellActionSchema.js" as ShellActions
import "../../shell/adapters/modules/launcher/services/LauncherActionMigration.js" as ActionMigration

// Standalone fixture for the Windows app catalog/search state object.
// Quickshell.DesktopEntries is the small fake module under
// windows/tests/fakes/apps, so the production NativeAppCatalog wrapper runs
// against it too. Imports no Caelestia.Models. The runner stages this file,
// AppsService.qml, NativeAppCatalog.qml, AppFrequencyStore.qml,
// AppStoragePath.js and the upstream fzf/fuzzysort libraries, then runs Qt
// qml.exe offscreen.
// Intended runner: windows/scripts/Test-AppsService.ps1 -QtPrefix <Qt prefix>
QtObject {
    id: test

    readonly property Components.ScreenState launcherState: Components.ScreenState {
        modelData: ShellScreen {}
    }
    readonly property Window launchWindow: Window {
        Item { id: launcherItem }
    }
    readonly property QtObject ownerProbe: QtObject {
        property Item received
        function launchShellAction(spec, parentWindow: Item): var {
            test.check(test.launcherState.launcher, "the launcher is still open at native dispatch");
            received = parentWindow;
            return {status: "started"};
        }
    }

    component FakeEntry: QtObject {
        property string id: ""
        property string name: ""
        property string comment: ""
        property string execString: ""
        property string startupClass: ""
        property string genericName: ""
        property var categories: []
        property var keywords: []
        property string icon: ""
        property bool runInTerminal: false
        property var command: []
        property string workingDirectory: ""
        property var executeResult: true
        property int executions: 0

        function execute(): var {
            executions++;
            return executeResult;
        }
    }

    component FakeModel: QtObject {
        property var values: []
    }

    component FakeCatalog: QtObject {
        signal launchFinished(string requestId, string status, string error)

        property var applications: null
        property bool scanCompleted: false
        property string scanError: ""
        property int executions: 0
        property string lastExecutedId: ""
        // The catalog's own id matching. The fixture records the lookup and
        // returns the entry configured for that running app id/AUMID.
        property var lookupResults: ({})
        property int lookups: 0
        property string lastLookupId: ""

        function lookup(appId): var {
            lookups++;
            lastLookupId = appId;
            return lookupResults[appId] ?? null;
        }

        function execute(entry): var {
            if (!entry || typeof entry.execute !== "function")
                return { state: "refused", requestId: "", error: "Unknown application entry." };
            executions++;
            lastExecutedId = entry.id;
            const result = entry.execute();
            if (result === true)
                return { state: "confirmed", requestId: "", error: "" };
            if (result === false)
                return { state: "refused", requestId: "", error: "fixture refusal" };
            if (typeof result === "string" && result.length > 0)
                return { state: "pending", requestId: result, error: "" };
            return { state: "unconfirmed", requestId: "", error: "" };
        }
    }

    component FakeStore: QtObject {
        property var frequencies: ({})
        property int increments: 0

        function frequencyFor(id): int {
            const value = frequencies[id];
            return typeof value === "number" && value > 0 ? Math.floor(value) : 0;
        }

        function increment(id): int {
            increments++;
            const next = Object.assign({}, frequencies);
            next[id] = frequencyFor(id) + 1;
            frequencies = next;
            return next[id];
        }

        function set(id, value): void {
            const next = Object.assign({}, frequencies);
            next[id] = value;
            frequencies = next;
        }

        function reset(): void {
            frequencies = {};
            increments = 0;
        }
    }

    component FakeStorage: QtObject {
        property bool available: true
        property string text: ""
        property int writes: 0
        property bool failWrites: false

        function write(value): bool {
            writes++;
            if (failWrites)
                return false;
            text = value;
            return true;
        }
    }

    readonly property AppsService service: AppsService {}
    readonly property FakeModel model: FakeModel {}
    readonly property FakeModel nativeModel: FakeModel {}
    readonly property FakeCatalog catalog: FakeCatalog {
        applications: test.model
    }
    readonly property FakeStore store: FakeStore {}
    readonly property FakeStorage storage: FakeStorage {}
    // Mirrors FileAppFrequencyStore: setText() returns before completion.
    readonly property FakeStorage asyncStorage: FakeStorage {
        readonly property bool asynchronous: true
    }

    // The frequency store under test is the real AppFrequencyStore driven by
    // the fixture storage above.
    readonly property Component storeComponent: Component {
        AppFrequencyStore {}
    }

    // The production native wrapper, instantiated on demand against the fake
    // Quickshell.DesktopEntries singleton. A QML reload builds a replacement
    // catalog while the backend model still holds the previous scan's apps.
    readonly property Component nativeCatalogComponent: Component {
        NativeAppCatalog {}
    }
    readonly property Component nativeServiceComponent: Component {
        AppsService {
            enabled: true
            catalog: NativeAppCatalog {}
        }
    }

    // The property name `id` is reserved by the QML object syntax, so entries
    // are created from initial property maps instead of object declarations.
    readonly property Component entryComponent: Component {
        FakeEntry {}
    }

    property FakeEntry firefox: null
    property FakeEntry files: null
    property FakeEntry calculator: null
    property FakeEntry settings: null
    property FakeEntry terminal: null
    property FakeEntry duplicateA: null
    property FakeEntry duplicateB: null

    property int assertions: 0
    property var terminalCalls: []
    property int terminalLauncherCalls: 0
    property var terminalLaunchResult: true
    property string terminalLaunchFailure: ""

    function fakeTerminalLauncher(entry, terminal): bool {
        terminalLauncherCalls++;
        terminalCalls.push({
            id: entry?.id ?? "",
            command: entry?.command ?? [],
            terminal: terminal
        });
        service.terminalLauncherError = terminalLaunchResult ? "" : terminalLaunchFailure;
        if (typeof terminalLaunchResult === "string" && terminalLaunchResult.length > 0)
            return { state: "pending", requestId: terminalLaunchResult, error: "" };
        return terminalLaunchResult;
    }

    function buildFixture(): void {
        firefox = entryComponent.createObject(test, {
            id: "firefox", name: "Firefox", comment: "Web Browser",
            execString: "/usr/bin/firefox", genericName: "Web Browser",
            categories: ["Network", "WebBrowser"], keywords: ["browser", "internet"],
            icon: "firefox"
        });
        files = entryComponent.createObject(test, {
            id: "org.gnome.Nautilus", name: "Files", comment: "File manager",
            execString: "/usr/bin/nautilus", categories: ["Utility"],
            // No icon: the original AppItem falls back to "image-missing".
            icon: ""
        });
        calculator = entryComponent.createObject(test, {
            id: "calc", name: "Calculator", comment: "Do simple maths",
            genericName: "Calculator", categories: ["Utility"], keywords: ["maths"],
            icon: "accessories-calculator"
        });
        settings = entryComponent.createObject(test, {
            id: "settings", name: "Settings", startupClass: "ms-settings",
            icon: "preferences-system"
        });
        terminal = entryComponent.createObject(test, {
            id: "terminal", name: "Terminal", comment: "Command line",
            execString: "C:/Tools/terminal-app.exe", command: ["C:/Tools/terminal-app.exe", "--echo"],
            workingDirectory: "C:/Tools", runInTerminal: true, icon: "utilities-terminal"
        });
        duplicateA = entryComponent.createObject(test, {
            id: "dup-a", name: "Duplicate", icon: "appicon:dup-a"
        });
        duplicateB = entryComponent.createObject(test, {
            id: "dup-b", name: "Duplicate", icon: "appicon:dup-b"
        });
    }

    function check(condition, message): void {
        assertions++;
        if (!condition)
            throw new Error(message);
    }

    function expectStatus(expected, message): void {
        check(service.status === expected,
            message + ": status " + service.status + " != " + expected + " (" + service.reason + ")");
    }

    function run(): void {
        // --- Safe construction ------------------------------------------------
        check(service.enabled === false && service.launchEnabled === false,
            "safe construction defaults");
        check(service.catalog === null && service.catalogError === ""
            && service.frequencyStore === null, "no backend is constructed while disabled");
        expectStatus("disabled", "explicit disabled state");
        check(service.reason.length > 0, "disabled reason");
        check(service.statusTitle.length > 0
            && service.statusDescription.length > 0, "disabled status copy");
        check(!service.ready && !service.scanning && !service.empty && !service.failed
            && service.disabled, "disabled state flags");
        check(service.count === 0 && service.list.length === 0 && service.entries.length === 0,
            "disabled has no applications");
        check(service.lastError === "", "disabled has no error");
        check(service.search("fire").length === 0 && service.query("fire").length === 0,
            "disabled search returns nothing");
        check(service.search("").length === 0, "disabled empty search returns nothing");
        check(service.terminalLaunchSupported === false, "terminal launch is unsupported");
        check(service.canLaunch(firefox) === false, "disabled cannot launch");
        check(service.iconName(firefox) === "firefox" && service.iconName(files) === "image-missing"
            && service.iconName(null) === "image-missing",
            "icon resolution and the original image-missing fallback");
        check(service.nameFor(firefox) === "Firefox" && service.nameFor(null) === "",
            "name resolution");

        // Qt on Windows sets KeypadModifier for numeric keypad Enter. The
        // helper accepts both main Return and keypad Enter for Ctrl+Shift.
        const keyConstants = {
            returnKey: Qt.Key_Return,
            enterKey: Qt.Key_Enter,
            controlModifier: Qt.ControlModifier,
            shiftModifier: Qt.ShiftModifier,
            keypadModifier: Qt.KeypadModifier
        };
        const ctrlShift = Qt.ControlModifier | Qt.ShiftModifier;
        check(ElevationLogic.isCtrlShiftEnter(Qt.Key_Return, ctrlShift, keyConstants),
            "Ctrl+Shift+Return is the elevation chord");
        check(ElevationLogic.isCtrlShiftEnter(Qt.Key_Enter, ctrlShift | Qt.KeypadModifier, keyConstants),
            "Ctrl+Shift+numeric keypad Enter is the elevation chord");
        check(ElevationLogic.isCtrlShiftEnter(Qt.Key_Enter, ctrlShift, keyConstants),
            "Ctrl+Shift+Enter without the keypad bit is accepted");
        check(!ElevationLogic.isCtrlShiftEnter(Qt.Key_Return, Qt.ControlModifier, keyConstants),
            "Ctrl+Return without Shift is not elevation");
        check(!ElevationLogic.isCtrlShiftEnter(Qt.Key_A, ctrlShift, keyConstants),
            "Ctrl+Shift+A is not elevation");

        // The pure native-action helpers fail closed for a browse-only catalog:
        // neither elevation nor inline sudo reaches the backend. When launch is
        // enabled, inline sudo still rechecks the Microsoft Sudo mode at click time.
        let elevationDispatches = 0;
        let shellDispatches = 0;
        let inlineSudoEnabled = true;
        let lastInlineSpec = null;
        const nativeActionFake = {
            runAsAdminDetailed: function() {
                elevationDispatches++;
                return {status: "started"};
            },
            isInlineSudoEnabled: function() {
                return inlineSudoEnabled;
            },
            launchShellAction: function(spec) {
                shellDispatches++;
                lastInlineSpec = spec;
                return {status: "started"};
            }
        };
        const blockedElevation = ElevationLogic.runAsAdminDetailed(nativeActionFake, "terminal", null, false);
        check(blockedElevation.status === "refused" && elevationDispatches === 0,
            "browse-only elevation never dispatches");
        // Inline sudo needs an entry that names a supported shell. The generic
        // terminal fake launches terminal-app.exe, which is not one.
        const pwshShell = {
            id: "pwsh", name: "PowerShell 7",
            execString: "C:/Program Files/PowerShell/7/pwsh.exe",
            command: ["C:/Program Files/PowerShell/7/pwsh.exe", "-NoLogo"],
            workingDirectory: "C:/Tools"
        };
        const blockedInline = ElevationLogic.launchInlineSudo(nativeActionFake, pwshShell, null, false);
        check(blockedInline.status === "refused" && shellDispatches === 0,
            "browse-only inline sudo never dispatches");
        const genericInline = ElevationLogic.launchInlineSudo(nativeActionFake, terminal, null, true);
        check(genericInline.status === "notSupported" && shellDispatches === 0,
            "a non-shell terminal entry is refused for inline sudo instead of falling back to powershell.exe");
        const allowedInline = ElevationLogic.launchInlineSudo(nativeActionFake, pwshShell, null, true);
        check(allowedInline.status === "started" && shellDispatches === 1,
            "enabled inline sudo dispatches once");
        check(lastInlineSpec.target === "wt.exe"
            && JSON.stringify(lastInlineSpec.args) === JSON.stringify(["new-tab", "--", "sudo.exe", "--inline",
                "C:/Program Files/PowerShell/7/pwsh.exe", "-NoLogo"])
            && lastInlineSpec.workingDir === "C:/Tools",
            "inline sudo runs the selected shell with its arguments and working directory");
        inlineSudoEnabled = false;
        const staleInline = ElevationLogic.launchInlineSudo(nativeActionFake, pwshShell, null, true);
        check(staleInline.status === "refused" && staleInline.inlineSudoEnabled === false
            && shellDispatches === 1,
            "click-time inline sudo recheck blocks dispatch");

        // The adapter must expose the preserved launcher members and no
        // Database/AppDb surface.
        for (const name of ["search", "query", "selector", "transformSearch", "launch",
            "canLaunch", "entryForAppId", "launchForAppId", "iconName", "nameFor",
            "matchesFilterList", "isFavourite",
            "frequencyFor", "makeWrapper", "listText", "compareNames", "compareWrappers"]) {
            check(typeof service[name] === "function", "missing preserved member " + name);
        }
        for (const name of ["incrementFrequency", "favouriteAppsRegex", "setPath",
            "setEntries", "path", "uuid"]) {
            check(service[name] === undefined, "adapter exposes excluded AppDb member " + name);
        }

        // --- Failure before a backend exists ---------------------------------
        service.enabled = true;
        expectStatus("scanning", "enabled without a catalog is scanning");
        check(service.reason.length > 0, "scanning reason");
        check(service.list.length === 0 && service.count === 0, "scanning has no list");
        check(service.search("fire").length === 0, "scanning search returns nothing");
        check(service.launch(firefox) === false && catalog.executions === 0,
            "scanning refuses launch without executing");
        check(service.lastLaunchError.length > 0,
            "read-only refusal is explicit");

        service.catalogError = "Fixture catalog component failed to load";
        expectStatus("failed", "known component failure");
        check(service.lastError === service.catalogError, "component failure is reported verbatim");
        check(service.statusTitle.length > 0, "failed status title");
        check(service.list.length === 0, "failed has no list");

        service.catalogError = "";
        service.catalog = catalog;
        model.values = [firefox, files, calculator, settings, terminal];
        expectStatus("scanning", "uncompleted scan hides catalog values");
        check(service.list.length === 0 && service.entries.length === 0,
            "values are hidden until a scan completes");

        catalog.scanError = "AppsFolder enumeration failed (HRESULT 0x80070005)";
        expectStatus("failed", "reported native scan failure");
        check(service.lastError.indexOf("0x80070005") >= 0, "native error is exposed");
        catalog.scanError = "";

        // --- Empty scan -------------------------------------------------------
        model.values = [];
        catalog.scanCompleted = true;
        expectStatus("empty", "completed scan with no applications");
        check(service.empty && !service.ready && !service.failed && service.count === 0,
            "empty scan flags");
        check(service.reason.length > 0, "empty reason is distinct");
        check(service.statusTitle.length > 0, "empty status title");
        check(service.search("fire").length === 0 && catalog.executions === 0,
            "empty scan search never launches");

        // --- Ready scan -------------------------------------------------------
        model.values = [firefox, files, calculator, settings, terminal];
        expectStatus("ready", "completed scan with applications");
        check(service.ready && !service.empty && service.count === 5,
            "ready count");
        check(service.reason.length > 0, "ready state has an explanation");
        check(service.statusTitle === "" && service.statusDescription === "",
            "ready has no empty-state copy");
        check(service.list.length === 5 && service.list[0].entry !== undefined,
            "list projects AppEntry-shaped wrappers");
        check(service.list.every(item => typeof item.frequency === "number"
            && typeof item.id === "string" && typeof item.name === "string"
            && typeof item.comment === "string" && typeof item.execString === "string"
            && typeof item.startupClass === "string" && typeof item.genericName === "string"
            && typeof item.categories === "string" && typeof item.keywords === "string"),
            "wrapper fields match the AppDb contract");
        check(service.list[0].name === "Calculator" && service.list[1].name === "Files"
            && service.list[2].name === "Firefox" && service.list[3].name === "Settings"
            && service.list[4].name === "Terminal",
            "zero-frequency list sorts by name: " + service.list.map(item => item.name).join(","));
        check(service.list.find(item => item.id === "calc").categories === "Utility",
            "categories are a space-joined string like AppEntry");
        check(service.iconName(service.list.find(item => item.id === "org.gnome.Nautilus").entry)
            === "image-missing", "missing icon falls back through the service");

        // Hidden-app and invalid-entry filters.
        service.hiddenApps = ["terminal", "^org\\.gnome\\..*$"];
        check(service.count === 3, "hidden filters remove exact and regex matches");
        check(service.list.every(item => item.id !== "terminal"
            && item.id !== "org.gnome.Nautilus"), "hidden entries are not projected");
        service.hiddenApps = [];
        check(service.count === 5, "clearing hidden filters restores the catalog");

        const validValues = model.values;
        model.values = [null, undefined, {id: ""}, {name: "No id"}, {id: "no-name"},
            firefox, {id: 7, name: "Wrong id type"}];
        expectStatus("ready", "invalid model entries are filtered");
        check(service.count === 1 && service.list[0].entry === firefox,
            "non-object, empty-id and empty-name entries are rejected");
        model.values = validValues;

        // --- Frequency ordering ----------------------------------------------
        service.frequencyStore = store;
        check(service.list[0].frequency === 0, "a fresh store records no frequencies");
        store.set("firefox", 3);
        store.set("org.gnome.Nautilus", 1);
        check(service.list[0].name === "Firefox" && service.list[1].name === "Files",
            "frequency orders the unsearched list");
        store.set("settings", 9);
        check(service.list[0].name === "Settings", "frequency change reorders reactively");
        store.reset();
        service.favouriteApps = ["terminal"];
        check(service.list[0].name === "Terminal", "favourites sort first");
        service.favouriteApps = ["^dup.*$"];
        model.values = [duplicateA, duplicateB, firefox];
        check(service.list[0].id === "dup-a" && service.list[1].id === "dup-b",
            "favourite regex matches and falls back to name for equal entries");
        service.favouriteApps = [];
        model.values = validValues;

        // --- Search -----------------------------------------------------------
        check(service.search("").length === 5, "empty search returns the whole list");
        check(service.search("fire").length === 1 && service.search("fire")[0] === firefox,
            "default name search");
        check(service.search("Fire").length === 1 && service.search("Fire")[0] === firefox,
            "mixed-case query uses smart-case matching");
        check(service.search("  fire  ").length === 1, "query whitespace is normalized");
        check(service.search("fire fox").length === 0,
            "the basic finder treats spaces literally, unlike fzf extended terms");
        check(service.search("zzzz").length === 0, "no match returns an empty list");

        check(service.search("@i fire").length === 1
            && service.search("@i fire")[0] === firefox, "id prefix search");
        check(service.search("@i nautilus").length === 1
            && service.search("@i nautilus")[0] === files, "id prefix matches the full id");
        check(service.search("@c web").length === 1
            && service.search("@c web")[0] === firefox, "category prefix search");
        check(service.search("@d maths").length === 1
            && service.search("@d maths")[0] === calculator, "comment prefix search");
        check(service.search("@e nautilus").length === 1
            && service.search("@e nautilus")[0] === files, "exec prefix search");
        check(service.search("@w ms-settings").length === 1
            && service.search("@w ms-settings")[0] === settings, "startup class prefix search");
        check(service.search("@g calculator").length === 1
            && service.search("@g calculator")[0] === calculator, "generic name prefix search");
        check(service.search("@k internet").length === 1
            && service.search("@k internet")[0] === firefox, "keywords prefix search");
        check(service.search("@t ").length === 1 && service.search("@t ")[0] === terminal,
            "terminal prefix filters terminal entries");
        check(service.search("@t fire").length === 0, "terminal prefix keeps the filter");

        // A cached finder must not outlive the names it was built from.
        const calculatorName = calculator.name;
        calculator.name = "Fire \u00c9dition";
        check(service.search("fire").length === 2 && service.search("fire")[0] === firefox
            && service.search("fire")[1] === calculator, "a renamed app is searched by its new name, shorter names first");
        check(service.search("ed").length === 1 && service.search("ed")[0] === calculator,
            "accented names match plain letters");
        calculator.name = calculatorName;
        check(service.search("fire").length === 1, "a restored name leaves the results");

        // --- Ranking with frequency ------------------------------------------
        model.values = [duplicateA, duplicateB];
        store.set("dup-b", 4);
        check(service.search("").length === 2 && service.search("")[0] === duplicateB,
            "frequency orders the empty search");
        check(service.search("dup").length === 2 && service.search("dup")[0] === duplicateB,
            "equal relevance keeps the frequency-sorted list order");
        store.set("dup-a", 4);
        check(service.search("dup")[0] === duplicateA,
            "equal relevance and frequency falls back to name/stable order");
        store.reset();
        model.values = validValues;

        service.useFuzzy = true;
        check(service.search("fire").length === 1 && service.search("fire")[0] === firefox,
            "fuzzysort configuration is preserved");
        check(service.search("@c web").length === 1, "fuzzy prefix search");
        check(service.search("@t ").length === 1 && service.search("@t ")[0] === terminal,
            "fuzzy terminal prefix filter");
        service.useFuzzy = false;

        // Enumeration and search must never issue a launch.
        check(catalog.executions === 0, "enumeration/search never call catalog.execute");
        for (const entry of [firefox, files, calculator, settings, terminal])
            check(entry.executions === 0, "enumeration/search never call DesktopEntry.execute");

        // --- Frequency store --------------------------------------------------
        check(storage.available === true && storage.text === "" && storage.writes === 0,
            "fixture storage starts empty");

        const storeA = storeComponent.createObject(test, {storage: storage});
        check(storeA.persistent === true && storeA.loaded === true,
            "missing file loads as an empty persistent store");
        check(storeA.frequencies !== null && Object.keys(storeA.frequencies).length === 0,
            "missing file has no frequencies");
        check(storeA.corrupt === false && storeA.lastError === "",
            "a missing file is not an error");

        storeA.increment("firefox");
        storeA.increment("firefox");
        check(storeA.frequencyFor("firefox") === 2, "increment updates the frequency");
        check(storeA.writes === 2 && storage.writes === 2, "each increment writes once");
        check(JSON.parse(storage.text).frequencies.firefox === 2,
            "the written document carries the increment");
        check(storeA.frequencyFor("") === 0 && storeA.frequencyFor(null) === 0,
            "invalid ids have no frequency");
        check(storeA.increment("") === 0 && storeA.lastError.length > 0,
            "increment without an id is refused");

        storage.text = storeA.savedText;
        const storeB = storeComponent.createObject(test, {storage: storage});
        check(storeB.frequencyFor("firefox") === 2, "persistence round trip reloads the count");
        check(storeB.writes === 0 && storage.writes === 2, "loading does not write");

        // Corrupt document.
        storage.text = "{ not json";
        const storeC = storeComponent.createObject(test, {storage: storage});
        check(storeC.loaded && storeC.corrupt === true, "corrupt JSON is tolerated");
        check(Object.keys(storeC.frequencies).length === 0, "corrupt JSON starts empty");
        check(storeC.lastError.length > 0, "corrupt JSON is reported");
        storeC.increment("calc");
        check(JSON.parse(storage.text).frequencies.calc === 1,
            "the next increment replaces a corrupt document");

        // Wrong-shaped and invalid values.
        storage.text = JSON.stringify({version: 1, frequencies: []});
        const storeD = storeComponent.createObject(test, {storage: storage});
        check(storeD.corrupt === true && Object.keys(storeD.frequencies).length === 0,
            "a non-object frequencies document is rejected");
        storage.text = JSON.stringify({frequencies: {
            good: 3, negative: -2, text: "4", nope: null, fractional: 2.9, zero: 0
        }});
        const storeE = storeComponent.createObject(test, {storage: storage});
        check(storeE.frequencyFor("good") === 3 && storeE.frequencyFor("fractional") === 2,
            "valid counts are kept and floored");
        check(storeE.frequencyFor("negative") === 0 && storeE.frequencyFor("text") === 0
            && storeE.frequencyFor("nope") === 0 && storeE.frequencyFor("zero") === 0,
            "invalid counts are dropped");
        check(storeE.corrupt === false, "partially invalid values are not corrupt");

        // Memory-only and failed writes.
        const memoryStore = storeComponent.createObject(test);
        check(memoryStore.persistent === false, "no storage keeps the store memory-only");
        memoryStore.increment("firefox");
        check(memoryStore.frequencyFor("firefox") === 1, "memory-only increments still work");
        check(memoryStore.lastError.length > 0,
            "memory-only limitation is reported");
        storage.failWrites = true;
        const beforeWrites = storage.writes;
        const failedStore = storeComponent.createObject(test, {storage: storage});
        failedStore.increment("terminal");
        check(storage.writes === beforeWrites + 1, "a failed write is attempted");
        check(failedStore.lastError.length > 0,
            "a failed write is reported");
        check(failedStore.frequencyFor("terminal") === 1, "state is kept after a failed write");
        storage.failWrites = false;

        // Asynchronous storage counts a write only after it reports completion.
        const asyncStore = storeComponent.createObject(test, {storage: asyncStorage});
        asyncStore.increment("editor");
        check(asyncStore.writes === 0 && asyncStore.writesPending === 1,
            "an asynchronous write is pending, not confirmed");
        asyncStore.writeFinished(false, "access denied");
        check(asyncStore.writes === 0 && asyncStore.writesPending === 0,
            "a failed asynchronous write is not counted");
        check(asyncStore.lastError.indexOf("access denied") >= 0,
            "an asynchronous write failure is reported");
        asyncStore.increment("editor");
        asyncStore.writeFinished(true, "");
        check(asyncStore.writes === 1 && asyncStore.writesPending === 0,
            "a confirmed asynchronous write is counted");

        // --- Path confinement -------------------------------------------------
        check(StoragePath.frequenciesPath("") === "", "empty state dir yields no path");
        check(StoragePath.frequenciesPath(null) === "", "null state dir yields no path");
        check(StoragePath.frequenciesPath("relative/state") === "",
            "relative state dir is rejected");
        check(StoragePath.frequenciesPath("\\\\server\\share") === "",
            "UNC state dir is rejected");
        check(StoragePath.frequenciesPath("C:\\profile\\..\\escape") === "",
            "traversing state dir is rejected");
        check(StoragePath.frequenciesPath("C:\\profile\\state") === "C:\\profile\\state\\apps-frequencies.json",
            "drive path gets the profile-local file");
        check(StoragePath.frequenciesPath("C:\\profile\\state\\") === "C:\\profile\\state\\apps-frequencies.json",
            "trailing separators are normalized");
        check(StoragePath.frequenciesPath("C:/profile/state") === "C:\\profile\\state\\apps-frequencies.json",
            "forward slashes are normalized");
        check(StoragePath.isInside("C:\\profile\\state\\apps-frequencies.json", "C:\\profile\\state") === true,
            "the frequency file stays inside the state dir");
        check(StoragePath.isInside("C:\\profile\\state\\..\\apps-frequencies.json", "C:\\profile\\state") === false,
            "a traversing target is outside the state dir");
        check(StoragePath.isInside("D:\\profile\\state\\apps-frequencies.json", "C:\\profile\\state") === false,
            "another drive is outside the state dir");

        // --- Launch refusal without the launch opt-in -------------------------
        resetStoreAndCatalogSupport();
        service.enabled = true;
        service.launchEnabled = false;
        service.catalog = catalog;
        service.frequencyStore = store;
        model.values = [firefox, files, calculator, settings, terminal];
        catalog.scanCompleted = true;
        expectStatus("ready", "bring-up for launch policy");
        const requestsBefore = service.launchRequests;
        check(service.canLaunch(firefox) === false, "read-only cannot launch");
        check(service.launch(firefox) === false, "read-only launch is refused");
        check(service.launchRequests === requestsBefore + 1, "refused launch is counted as a request");
        check(service.launchesIssued === 0 && catalog.executions === 0 && firefox.executions === 0,
            "read-only launch executes nothing");
        check(service.lastLaunchError.length > 0, "read-only launch reason");
        check(store.increments === 0, "refused launch does not record a frequency");
        check(service.search("").map(entry => entry.id).join(",")
            === service.query("").map(item => item.id).join(","),
            "search and query agree on the empty query order");

        // --- Interactive launch policy ---------------------------------------
        service.launchEnabled = true;
        check(service.canLaunch(firefox) === true, "launch opt-in permits a listed entry");
        check(service.canLaunch(terminal) === false, "terminal entries need a terminal launcher");
        service.terminalCommand = ["wt.exe"];
        service.terminalLauncher = fakeTerminalLauncher;
        const argv = terminal.command;
        terminal.command = [];
        check(!service.canLaunch(terminal) && !service.launch(terminal),
            "a marked entry without argv is refused rather than launched unshelled");
        terminal.command = argv;
        check(service.terminalLaunchSupported === true, "configured terminal support is exposed");
        check(service.canLaunch(terminal) === true, "terminal entries are launchable through the terminal");
        check(service.canLaunch({id: "foreign", name: "Foreign"}) === false,
            "foreign entries are not launchable");
        check(service.canLaunch(null) === false, "null entries are not launchable");

        check(service.launch(firefox) === true, "explicit launch is permitted");
        check(catalog.executions === 1 && catalog.lastExecutedId === "firefox"
            && firefox.executions === 1, "launch dispatches exactly one native execute");
        check(service.launchesIssued === 1, "issued launch is counted");
        check(store.increments === 1 && store.frequencyFor("firefox") === 1,
            "permitted launch records the frequency");
        check(service.launch(firefox) === true && store.frequencyFor("firefox") === 2,
            "the next launch increments again");
        check(service.list[0].entry === firefox,
            "the launched application moves to the front of the unsearched list");

        check(service.launch({id: "foreign", name: "Foreign"}) === false,
            "foreign launch is refused");
        check(catalog.executions === 2, "foreign launch did not execute");
        check(service.lastLaunchError.length > 0,
            "foreign launch reason");

        check(service.launch(terminal) === true, "terminal launch uses the configured terminal");
        check(terminalLauncherCalls === 1 && terminalCalls.length === 1 && terminalCalls[0].id === "terminal"
            && terminalCalls[0].terminal[0] === "wt.exe", "terminal launcher receives entry and configuration");
        check(terminal.executions === 0 && catalog.executions === 2,
            "terminal launch bypasses the non-terminal catalog execute path");
        check(store.frequencyFor("terminal") === 1, "successful terminal launch records its frequency");

        terminalLaunchResult = false;
        terminalLaunchFailure = "fixture terminal refusal";
        check(service.launch(terminal) === false, "a refused terminal launch fails explicitly");
        check(service.lastLaunchError === "fixture terminal refusal", "terminal refusal reason is preserved");
        check(store.frequencyFor("terminal") === 1, "failed terminal launch does not record frequency");
        terminalLaunchResult = true;
        terminalLaunchFailure = "";

        calculator.executeResult = false;
        const frequencyBeforeFailedCatalogLaunch = store.increments;
        check(service.launch(calculator) === false, "a failed catalog launch returns false");
        check(service.lastLaunchError.length > 0, "failed catalog launch has a reason");
        check(store.increments === frequencyBeforeFailedCatalogLaunch,
            "failed catalog launch does not record frequency");
        calculator.executeResult = true;

        // A void pinned-backend dispatch is accepted as unconfirmed work, but
        // it never increments frequency without an explicit outcome.
        calculator.executeResult = undefined;
        const beforeUnconfirmed = store.increments;
        check(service.launch(calculator) === true, "a void backend dispatch is unconfirmed rather than refused");
        check(service.lastLaunchState === "unconfirmed", "the launcher can distinguish dispatch from confirmation");
        check(store.increments === beforeUnconfirmed, "a void backend dispatch does not record frequency");

        calculator.executeResult = "req-calculator";
        check(service.launch(calculator) === true, "an asynchronous backend dispatch is accepted as pending");
        check(service.lastLaunchState === "pending", "the launcher can distinguish pending from confirmation");
        check(store.increments === beforeUnconfirmed, "a pending dispatch does not record frequency early");
        catalog.launchFinished("req-calculator", "succeeded", "");
        check(store.frequencyFor("calc") === 1 && store.increments === beforeUnconfirmed + 1,
            "a successful asynchronous completion records frequency once");
        calculator.executeResult = "req-calculator-failure";
        check(service.launch(calculator) === true, "a second asynchronous dispatch is accepted as pending");
        catalog.launchFinished("req-calculator-failure", "failed", "fixture launch failure");
        check(store.frequencyFor("calc") === 1 && store.increments === beforeUnconfirmed + 1,
            "a failed asynchronous completion does not record frequency");
        check(service.lastLaunchError === "fixture launch failure", "asynchronous failure is surfaced");
        service.lastLaunchError = "";
        calculator.executeResult = true;

        terminalLaunchResult = "req-terminal";
        check(service.launch(terminal) === true, "a terminal launch can be pending");
        check(store.frequencyFor("terminal") === 1, "a pending terminal launch does not record frequency early");
        catalog.launchFinished("req-terminal", "succeeded", "");
        check(store.frequencyFor("terminal") === 2, "terminal asynchronous completion records frequency");
        terminalLaunchResult = true;

        check(service.launch(null) === false && service.launch("firefox") === false,
            "invalid entries are refused");
        check(service.lastLaunchError.length > 0, "invalid launch has a reason");

        // A stale entry removed by a rescan is refused.
        model.values = [files];
        check(service.canLaunch(firefox) === false, "removed entry is no longer launchable");
        check(service.launch(firefox) === false && catalog.executions === 6,
            "removed entry launch is refused without executing");

        // --- Running-application middle-click launch -------------------------
        // The running-app strip passes the window's app id/AUMID; the catalog
        // resolves it and the normal launch policy still applies.
        model.values = [firefox, files, calculator, settings, terminal];
        catalog.lookupResults = {"running-firefox": firefox};
        const middleRequests = service.launchRequests;
        check(service.launchForAppId("running-firefox") === true,
            "an app id matched by the catalog starts a new instance");
        check(catalog.lookups === 1 && catalog.lastLookupId === "running-firefox",
            "the running app id goes through the catalog's own lookup");
        check(catalog.executions === 7 && firefox.executions === 3,
            "middle-click dispatches exactly one catalog execute");
        check(service.launchRequests === middleRequests + 1
            && service.launchesIssued === 8, "middle-click is one launch request");
        check(service.lastLaunchId === "firefox", "the matched entry is the launch target");

        // An unmatched app is inert and never reaches launch().
        catalog.lookupResults = {};
        const missRequests = service.launchRequests;
        const missLookups = catalog.lookups;
        check(service.launchForAppId("no-such-running-app") === false,
            "an app the catalog cannot match is inert");
        check(catalog.lookups === missLookups + 1, "the catalog was consulted");
        check(service.launchRequests === missRequests,
            "an unmatched app never makes a launch request");
        check(catalog.executions === 7, "an unmatched app executes nothing");

        // A matched entry that the launch policy refuses stays inert.
        catalog.lookupResults = {"running-terminal": terminal};
        check(service.launchForAppId("running-terminal") === true,
            "a matched terminal entry launches through the configured terminal");
        check(terminalLauncherCalls === 4 && terminal.executions === 0 && catalog.executions === 7,
            "a terminal match uses the terminal launcher without catalog execute");

        // Without the launch opt-in nothing is matched and nothing is called.
        service.launchEnabled = false;
        catalog.lookupResults = {"running-firefox": firefox};
        const disabledLookups = catalog.lookups;
        const disabledRequests = service.launchRequests;
        check(service.launchForAppId("running-firefox") === false,
            "a read-only middle-click is inert");
        check(catalog.lookups === disabledLookups,
            "a disabled launch does not consult the catalog");
        check(service.launchRequests === disabledRequests,
            "a disabled launch makes no launch request");
        check(catalog.executions === 7 && firefox.executions === 3,
            "a disabled middle-click executes nothing");
        service.launchEnabled = true;
        catalog.lookupResults = {};

        // --- Disable clears every projection ---------------------------------
        model.values = [firefox, files];
        service.enabled = false;
        expectStatus("disabled", "disable returns to disabled");
        check(service.count === 0 && service.list.length === 0 && service.search("fire").length === 0,
            "disable clears the catalog and search");
        check(!service.ready && !service.scanning && !service.empty && !service.failed,
            "disable clears every state flag");
        check(service.lastError === "" && service.lastLaunchError === "",
            "disable clears error strings");
        check(service.canLaunch(firefox) === false, "disable clears launch capability");

        // --- Native catalog over and across scans ----------------------------
        checkNativeCatalogSnapshot();

        // Final native/no-op invariant across the whole fixture.
        check(catalog.executions === 7, "the permitted launches and the failed attempt reached the catalog");
        check(firefox.executions === 3, "only explicit and middle-click launches reached DesktopEntry.execute");

        console.log("CAELESTIA_APPS_FIXTURE_PASS " + JSON.stringify({assertions: assertions}));
        Qt.quit();
    }

    // DesktopEntryManager and its model outlive a QML engine, so a replacement
    // generation constructs NativeAppCatalog while the model already holds the
    // previous scan's applications: no applicationsChanged will arrive until
    // the next scan. The adapter must see that snapshot immediately.
    function checkNativeCatalogSnapshot(): void {
        const migrated = ActionMigration.migrateActions([{name: "Settings", command: ["caelestia", "shell", "nexus", "open"]}]);
        check(migrated[0].command[0] === "settings", "QJSEngine loads and runs the staged launcher migration");
        launcherState.launcher = true;
        const ownerResult = ShellActions.dispatchLauncherAction(ownerProbe, {verb: "runas"}, launcherItem);
        check(ownerResult.status === "started" && ownerProbe.received === launcherItem
            && launcherItem.Window.window === launchWindow,
            "the native owner is the actual QQuickItem attached to its QQuickWindow");
        launcherState.launcher = false;

        DesktopEntries.completeScan([firefox, files, calculator, settings, terminal]);

        const readyService = nativeServiceComponent.createObject(test);
        check(readyService !== null, "the native catalog service constructs");
        check(readyService.ready === true && readyService.status === "ready",
            "an existing snapshot is ready without another scan: " + readyService.status
            + " (" + readyService.reason + ")");
        check(readyService.count === 5, "an existing snapshot exposes every application");
        check(readyService.search("fire").length === 1 && readyService.search("fire")[0] === firefox,
            "search reads the existing snapshot");
        check(readyService.search("@t ").length === 1 && readyService.search("@t ")[0] === terminal,
            "the terminal filter matches explicit flags only, not ordinary Windows entries");
        const lateCatalog = nativeCatalogComponent.createObject(test);
        check(lateCatalog !== null && lateCatalog.scanCompleted === true,
            "a catalog built over an existing snapshot records the completed scan");
        // A running app's id/AUMID resolves only by exact id or the backend's
        // published alias; there is no startup-class or display-name guessing.
        DesktopEntries.aliases = {"running-firefox": "firefox"};
        const callsBefore = DesktopEntries.byIdCalls;
        check(lateCatalog.lookup("firefox") === firefox,
            "the exact catalog id resolves");
        check(lateCatalog.lookup("running-firefox") === firefox,
            "the backend alias resolves the running app id");
        check(DesktopEntries.byIdCalls === callsBefore + 2
            && DesktopEntries.lastById === "running-firefox",
            "the running app id reaches DesktopEntries.byId unchanged");
        check(lateCatalog.lookup("missing-app") === null,
            "the native catalog reports an unmatched app id");
        check(lateCatalog.lookup("Calculator") === null,
            "a display name is not a launch target");
        check(lateCatalog.lookup("") === null && lateCatalog.lookup(null) === null,
            "an empty app id is not looked up");
        check(DesktopEntries.byIdCalls === callsBefore + 4,
            "only non-empty app ids reach DesktopEntries.byId");
        DesktopEntries.aliases = {};

        settings.executeResult = undefined;
        const voidOutcome = lateCatalog.execute(settings);
        check(voidOutcome.state === "unconfirmed", "the production catalog keeps void execute unconfirmed");
        settings.executeResult = false;
        check(lateCatalog.execute(settings).state === "refused", "the production catalog preserves explicit refusal");
        settings.executeResult = "req-native";
        const pendingOutcome = lateCatalog.execute(settings);
        check(pendingOutcome.state === "pending" && pendingOutcome.requestId === "req-native",
            "the production catalog preserves asynchronous request correlation");
        let nativeCompletion = null;
        lateCatalog.launchFinished.connect((id, status, error) => nativeCompletion = [id, status, error]);
        Native.AppActions.emitFinished("req-native", "failed", "fixture asynchronous refusal");
        check(nativeCompletion?.join("|") === "req-native|failed|fixture asynchronous refusal",
            "the production catalog forwards the backend completion signal");
        settings.executeResult = true;
        check(lateCatalog.execute(settings).state === "confirmed", "the production catalog preserves explicit confirmation");

        readyService.launchEnabled = true;
        const nativeStore = Qt.createQmlObject("import QtQuick; QtObject { property int increments: 0; function increment(id) { increments++; } }", test);
        readyService.frequencyStore = nativeStore;
        const entry = entryComponent.createObject(test, {
            id: "native", name: "Native fixture", command: ["Vendor.App!Main"],
            execString: "ignored fallback", workingDirectory: "C:/Fixture", executeResult: undefined
        });
        DesktopEntries.completeScan([entry]);
        check(readyService.search("@t ").length === 0, "an AppsFolder-only catalog has no terminal filter results");
        launcherState.launcher = true;
        Native.AppActions.reply = {status: "queued", requestId: 51, errorCode: 0, error: ""};
        check(readyService.launch(entry, launcherState) && readyService.lastLaunchState === "pending"
            && nativeStore.increments === 0 && launcherState.launcher,
            "the production catalog queues an ordinary launch without ranking early");
        const spec = Native.AppActions.lastSpec;
        check(spec.verb === "open" && spec.aumid === entry.command[0] && spec.workingDir === entry.workingDirectory
            && entry.executions === 0, "the native request preserves the AppsFolder token and working directory");
        Native.AppActions.emitFinished("51", "started", "");
        check(nativeStore.increments === 1 && !launcherState.launcher,
            "a started native completion raises rank and dismisses its launcher session");

        launcherState.launcher = true;
        Native.AppActions.reply = {status: "queued", requestId: 53};
        check(readyService.launch(entry, launcherState), "launch queues before the user reopens the drawer");
        launcherState.launcher = false;
        launcherState.launcher = true;
        Native.AppActions.emitFinished("53", "started", "");
        check(nativeStore.increments === 2 && launcherState.launcher,
            "a stale success raises rank but keeps the newly opened session");

        let nativeError = "";
        readyService.asynchronousLaunchFailed.connect(message => nativeError = message);
        Native.AppActions.reply = {status: "queued", requestId: 52};
        check(readyService.launch(entry, launcherState), "another native launch queues");
        Native.AppActions.emitFinished("52", "refused", "fixture OS refusal");
        check(nativeError === "fixture OS refusal" && nativeStore.increments === 2 && launcherState.launcher,
            "a refused native completion keeps the drawer open and reaches launcher feedback without ranking");
        const appFolderToken = entry.command[0];
        entry.command = [];
        entry.execString = "shell:AppsFolder\\" + appFolderToken;
        Native.AppActions.reply = {status: "notSupported", error: "fixture unsupported route"};
        check(!readyService.launch(entry) && readyService.lastLaunchError === "fixture unsupported route"
            && Native.AppActions.lastSpec.aumid === appFolderToken && entry.executions === 0,
            "execString drops the legacy prefix and a native refusal never falls through to DesktopEntry.execute");
        readyService.catalog.appActions = null;
        check(readyService.launch(entry) && readyService.lastLaunchState === "unconfirmed"
            && entry.executions === 1 && nativeStore.increments === 2,
            "an old backend falls back to the unconfirmed, unranked void dispatch");

        // The same wrapper, created before any scan, still completes from the
        // backend signal: empty first, then populated.
        DesktopEntries.completeScan([]);
        const waitingService = nativeServiceComponent.createObject(test);
        check(waitingService.status === "scanning" && waitingService.count === 0,
            "a catalog built before the first scan is scanning");
        DesktopEntries.completeScan([firefox, files]);
        check(waitingService.ready === true && waitingService.count === 2,
            "applicationsChanged populates an empty catalog: " + waitingService.status);
        DesktopEntries.completeScan([]);
        check(waitingService.status === "empty" && waitingService.count === 0,
            "a completed empty scan is empty, not scanning: " + waitingService.status);

        checkNativeCatalogInsertions();
    }

    // The backend inserts a scan's applications into its model one by one and
    // emits applicationsChanged only after the last one.
    function checkNativeCatalogInsertions(): void {
        const apps = [firefox, files, calculator, settings, terminal];
        const insert = entries => {
            for (const entry of entries)
                nativeModel.values = [...nativeModel.values, entry];
        };
        let rebuilds = 0;

        DesktopEntries.applications = nativeModel;
        const firstScan = nativeServiceComponent.createObject(test);
        firstScan.listChanged.connect(() => rebuilds++);
        insert(apps.slice(0, 3));
        check(firstScan.status === "scanning" && firstScan.count === 0 && rebuilds === 0,
            "a partly inserted first scan is not published: " + firstScan.status + ", " + rebuilds + " rebuilds");
        // A generation created now sees a partial model and must still catch up.
        const midScan = nativeServiceComponent.createObject(test);
        insert(apps.slice(3));
        DesktopEntries.applicationsChanged();
        check(firstScan.ready && firstScan.count === apps.length && rebuilds === 1,
            "the completed first scan builds the launcher list once: " + rebuilds);
        check(midScan.ready && midScan.count === apps.length, "a reload during the first scan ends complete");

        nativeModel.values = apps.slice(1);
        DesktopEntries.applicationsChanged();
        check(firstScan.count === apps.length - 1 && !firstScan.canLaunch(firefox),
            "a later uninstall leaves the launcher list");
        insert([firefox]);
        DesktopEntries.applicationsChanged();
        check(firstScan.count === apps.length && firstScan.search("fire")[0] === firefox,
            "a later install joins the launcher list");

        DesktopEntries.applications = null;
        const lateModel = nativeServiceComponent.createObject(test);
        check(lateModel.status === "scanning" && lateModel.count === 0, "a missing model is still scanning");
        DesktopEntries.completeScan(apps);
        check(lateModel.ready && lateModel.count === apps.length, "a model that arrives late is complete");
    }

    // Fresh launch counters without disturbing the catalog used above.
    function resetStoreAndCatalogSupport(): void {
        store.reset();
        catalog.executions = 0;
        catalog.lastExecutedId = "";
        catalog.lookupResults = {};
        catalog.lookups = 0;
        catalog.lastLookupId = "";
        for (const entry of [firefox, files, calculator, settings, terminal])
            entry.executions = 0;
        service.launchRequests = 0;
        service.launchesIssued = 0;
        service.lastLaunchError = "";
        service.lastLaunchId = "";
    }

    Component.onCompleted: {
        test.buildFixture();
        Qt.callLater(() => {
            try {
                test.run();
            } catch (error) {
                console.error("CAELESTIA_APPS_FIXTURE_FAIL " + error.message);
                Qt.exit(1);
            }
        });
    }
}
