import QtQuick
import "ShellActionSchema.js" as ShellActionSchema
import "../../../utils/scripts/fzf.js" as Fzf
import "../../../utils/scripts/fuzzysort.js" as Fuzzy

// Windows adaptation of the bounded parts of modules/launcher/services/Apps.qml.
//
// This object imports no Quickshell and no Caelestia.Models/AppDb. It owns the
// read-only catalog projection (states, names, icons, filtering), the original
// launcher search contract (`search`/`query`, `list`, `keys`, `weights`,
// `useFuzzy`) and the launch policy. A native catalog facade and a frequency
// store are injected; backends may be fakes in tests.
//
// Upstream `Apps` sorts its list through AppDb (favourites first, then launch
// frequency, then name) and delegates filtering to utils/Searcher (fzf by
// default, fuzzysort when configured). fuzzysort is imported unchanged and fzf
// gains only findScores(), which ranks exactly as its find() does; the frequency
// store is a profile-local JSON replacement. Enumeration and search never launch:
// `catalog.execute` is only reachable through `launch` after the separate
// launch opt-in and the membership/terminal checks.
QtObject {
    id: root

    // Injected native facade (NativeAppCatalog or a test fake) exposing:
    //   applications (model with .values of DesktopEntry-like objects),
    //   scanCompleted (bool), scanError (string), execute(entry) -> bool and
    //   lookup(appId) -> entry or null through the catalog's own id matching.
    property var catalog: null
    property bool enabled: false
    property bool launchEnabled: false

    // A known component failure. The native wrapper reports shape/scan errors
    // through scanError; this property covers a failed QML component load.
    property string catalogError: ""

    // Injected frequency store (AppFrequencyStore or a test fake) exposing
    // frequencies (map), frequencyFor(id) -> int, increment(id) -> int.
    property var frequencyStore: null

    // Injected from GlobalConfig by the singleton facade.
    property var favouriteApps: []
    property var hiddenApps: []
    property string specialPrefix: "@"
    property bool useFuzzy: false
    property var terminalCommand: []
    property var terminalLauncher: null
    property string terminalLauncherError: ""

    // Upstream Searcher state. search() derives a local prefix spec, so these
    // remain the public query() spec and keep their upstream defaults.
    property string key: "name"
    property var keys: [root.key]
    property var weights: [1]
    property var extraOpts: ({})

    property var _regexCache: ({})
    // Non-reactive search caches. Finder construction and fuzzy preparation
    // both walk the whole list; redoing them per keystroke made the launcher
    // stutter, so they are rebuilt only when the ordered list or the key spec
    // changes. A plain JS map keeps them out of the binding graph entirely.
    property var _fzfCache: ({})
    property var _fuzzyCache: ({})

    // --- Native lifecycle -------------------------------------------------
    // The Windows backend has no per-scan result. `scanCompleted` becomes true
    // on DesktopEntries.applicationsChanged, which the backend emits after the
    // AppsFolder enumeration returns; it emits it for an empty scan too. A scan
    // that fails internally therefore reaches this adapter as "empty" rather
    // than "failed" (see windows/audits/M2-APPS-BACKEND-GAPS.md). `failed` is
    // reserved for a reported component/shape error.
    readonly property string nativeError: {
        if (!enabled || !catalog)
            return "";
        const reported = catalog.scanError;
        if (typeof reported === "string" && reported.length > 0)
            return reported;
        if (catalog.scanCompleted === true) {
            const model = catalog.applications;
            if (!model || !model.values)
                return "The Windows app catalog reported no application model.";
        }
        return "";
    }

    // lastError is the one error string consumers may display.
    readonly property string lastError: {
        if (!enabled)
            return "";
        if (catalogError)
            return catalogError;
        return nativeError;
    }

    readonly property bool scanCompleted: enabled && !catalogError
        && catalog !== null && catalog.scanCompleted === true

    // --- Catalog ----------------------------------------------------------
    // Hidden-app filters keep upstream semantics (exact id or ^...$ regex).
    // Non-object entries and entries without an id and name are rejected
    // instead of being projected as applications; DesktopEntry.isValid() uses
    // the same non-empty name rule.
    readonly property var entries: {
        if (!scanCompleted)
            return [];
        const values = catalog?.applications?.values;
        if (!values)
            return [];
        const filtered = [];
        for (const entry of values) {
            if (!entry || typeof entry !== "object")
                continue;
            const id = typeof entry.id === "string" ? entry.id : "";
            const name = typeof entry.name === "string" ? entry.name : "";
            if (id.length === 0 || name.length === 0)
                continue;
            if (matchesFilterList(hiddenApps, id))
                continue;
            filtered.push(entry);
        }
        return filtered;
    }
    readonly property int count: entries.length

    // Five explicit states.
    readonly property string status: {
        if (!enabled)
            return "disabled";
        if (catalogError)
            return "failed";
        if (!catalog)
            return "scanning";
        if (nativeError.length > 0)
            return "failed";
        if (catalog.scanCompleted !== true)
            return "scanning";
        return entries.length > 0 ? "ready" : "empty";
    }
    readonly property bool ready: status === "ready"
    readonly property bool scanning: status === "scanning"
    readonly property bool empty: status === "empty"
    readonly property bool failed: status === "failed"
    readonly property bool disabled: status === "disabled"

    readonly property string reason: {
        if (status === "disabled")
            return "Windows app search is disabled.";
        if (status === "failed")
            return "The Windows app catalog is unavailable: " + lastError;
        if (status === "scanning")
            return "Scanning Windows applications from the Start menu and Apps folder.";
        if (status === "empty")
            return "The Windows app catalog scan completed with no applications.";
        return count + " application(s) observed. "
            + (launchEnabled
            ? "Explicit launch is enabled."
            : "Read-only observation: launching is disabled.");
    }

    // Short, plain copy for the bounded host's existing empty-state layout.
    readonly property string statusTitle: {
        switch (status) {
        case "disabled": return "Windows app search is disabled";
        case "scanning": return "Scanning applications";
        case "failed": return "App catalog unavailable";
        case "empty": return "No applications found";
        default: return "";
        }
    }
    readonly property string statusDescription: {
        switch (status) {
        case "disabled": return "App enumeration stays off until the Windows app catalog opt-in is enabled.";
        case "scanning": return "Reading the Start menu and installed application list.";
        case "failed": return lastError;
        case "empty": return "The Windows app catalog scan found no applications.";
        default: return "";
        }
    }

    // Original AppItem fallback name. The entry's own icon is passed to
    // Quickshell.iconPath(..., "image-missing") unchanged.
    function iconName(entry): string {
        if (!entry)
            return "image-missing";
        const icon = typeof entry.icon === "string" ? entry.icon : "";
        return icon.length > 0 ? icon : "image-missing";
    }

    function nameFor(entry): string {
        return entry && typeof entry.name === "string" ? entry.name : "";
    }

    // Upstream Strings.testRegexList semantics: only ^...$ filters are regular
    // expressions; anything else must match the id exactly. Invalid patterns
    // are ignored instead of throwing during a binding.
    function matchesFilterList(filters, target): bool {
        if (!filters || typeof target !== "string" || target.length === 0)
            return false;
        for (const filter of filters) {
            if (typeof filter !== "string")
                continue;
            if (/^\^.*\$$/.test(filter)) {
                let re = _regexCache[filter];
                if (!re) {
                    try {
                        re = new RegExp(filter);
                    } catch (error) {
                        continue;
                    }
                    _regexCache[filter] = re;
                }
                if (re.test(target))
                    return true;
            } else if (filter === target) {
                return true;
            }
        }
        return false;
    }

    function isFavourite(id): bool {
        return matchesFilterList(favouriteApps, id);
    }

    // --- Frequency-sorted list -------------------------------------------
    // Mirrors AppDb.getSortedApps(): favourites first, then launch frequency
    // descending, then name. The wrappers preserve the AppEntry-shaped fields
    // upstream Searcher reads through `keys`.
    readonly property var list: {
        const source = entries;
        // Explicit read so a store change rebuilds the ordered list.
        const frequencySnapshot = frequencyStore ? frequencyStore.frequencies : null;
        const wrappers = source.map(entry => makeWrapper(entry));
        wrappers.sort(compareWrappers);
        return wrappers;
    }

    function makeWrapper(entry): var {
        return {
            entry: entry,
            id: entry.id,
            name: entry.name,
            comment: typeof entry.comment === "string" ? entry.comment : "",
            execString: typeof entry.execString === "string" ? entry.execString : "",
            startupClass: typeof entry.startupClass === "string" ? entry.startupClass : "",
            genericName: typeof entry.genericName === "string" ? entry.genericName : "",
            categories: listText(entry.categories),
            keywords: listText(entry.keywords),
            runInTerminal: entry.runInTerminal === true,
            icon: typeof entry.icon === "string" ? entry.icon : "",
            favourite: isFavourite(entry.id),
            frequency: frequencyFor(entry.id)
        };
    }

    function listText(value): string {
        if (typeof value === "string")
            return value;
        if (value && typeof value.length === "number")
            return Array.prototype.join.call(value, " ");
        return "";
    }

    function frequencyFor(id): int {
        if (!frequencyStore || typeof frequencyStore.frequencyFor !== "function")
            return 0;
        const value = frequencyStore.frequencyFor(id);
        return typeof value === "number" && isFinite(value) && value > 0 ? Math.floor(value) : 0;
    }

    function compareNames(a, b): int {
        if (typeof a.localeCompare === "function")
            return a.localeCompare(b);
        return a < b ? -1 : a > b ? 1 : 0;
    }

    function compareWrappers(a, b): int {
        if (a.favourite !== b.favourite)
            return a.favourite ? -1 : 1;
        if (a.frequency !== b.frequency)
            return b.frequency - a.frequency;
        return compareNames(a.name, b.name);
    }

    // --- Upstream Searcher contract --------------------------------------
    // The original Searcher keeps a cached fzf Finder and rewrites `keys` in
    // search(). Both are QML properties; doing either inside the original
    // launcher list's model binding produced binding-loop diagnostics because
    // the binding then depends on a property search() writes. The finder and
    // the prefix key spec are therefore local values here: the same upstream
    // search libraries and ordering, without mutating reactive state from a
    // binding. `keys`/`weights` remain the public spec for query().
    function selectorText(spec, item): string {
        return spec.keys.map(property => item[property]).join(" ");
    }

    function fuzzyPrepare(spec): var {
        return list.map(entry => {
            const prepared = {
                _item: entry
            };
            for (const property of spec.keys)
                prepared[property] = Fuzzy.prepare(entry[property]);
            return prepared;
        });
    }

    function queryWith(spec, search): var {
        search = transformSearch(String(search ?? "").trim().replace(/\s+/g, " "));
        if (!search)
            return [...list];

        const currentList = list;
        const cacheKey = spec.keys.join("") + "" + JSON.stringify(extraOpts ?? {});

        if (useFuzzy) {
            let fuzzyCache = _fuzzyCache[cacheKey];
            if (!fuzzyCache || fuzzyCache.source !== currentList) {
                fuzzyCache = { source: currentList, prepared: fuzzyPrepare(spec) };
                _fuzzyCache[cacheKey] = fuzzyCache;
            }
            const prepared = fuzzyCache.prepared;
            if (prepared.length === 0)
                return [];
            return Fuzzy.go(search, prepared, Object.assign({
                all: true,
                keys: spec.keys,
                scoreFn: result => spec.weights.reduce((total, weight, index) => total + result[index].score * weight, 0)
            }, extraOpts)).map(result => result.obj._item);
        }

        let finderCache = _fzfCache[cacheKey];
        if (!finderCache || finderCache.source !== currentList) {
            finderCache = {
                source: currentList,
                lengths: currentList.map(item => selectorText(spec, item).trim().length),
                finder: new Fzf.Finder(currentList, Object.assign({
                    selector: item => root.selectorText(spec, item)
                }, extraOpts))
            };
            _fzfCache[cacheKey] = finderCache;
        }
        const { finder, lengths } = finderCache;
        const results = finder.findScores(search);
        // Results that came through find() carry no index.
        for (const result of results)
            result.length = lengths[result.index] ?? selectorText(spec, result.item).trim().length;
        return results.sort((a, b) => a.score === b.score ? a.length - b.length : b.score - a.score)
            .map(result => result.item);
    }

    function transformSearch(search: string): string {
        return search;
    }

    function selector(item: var): string {
        return selectorText({
            keys: keys
        }, item);
    }

    function query(search): var {
        return queryWith({
            keys: keys,
            weights: weights
        }, search);
    }

    // Preserved upstream special prefixes (@i/@c/@d/@e/@w/@g/@k/@t).
    // The default query matches names. @t only sees explicitly marked entries
    // from an injected catalog; Windows AppsFolder does not publish the flag.
    function search(search): var {
        const prefix = specialPrefix;
        const text = String(search ?? "");
        let spec = {
            keys: ["name"],
            weights: [1]
        };
        let fieldPrefix = false;

        if (text.startsWith(`${prefix}i `)) {
            spec = {keys: ["id", "name"], weights: [0.9, 0.1]};
            fieldPrefix = true;
        } else if (text.startsWith(`${prefix}c `)) {
            spec = {keys: ["categories", "name"], weights: [0.9, 0.1]};
            fieldPrefix = true;
        } else if (text.startsWith(`${prefix}d `)) {
            spec = {keys: ["comment", "name"], weights: [0.9, 0.1]};
            fieldPrefix = true;
        } else if (text.startsWith(`${prefix}e `)) {
            spec = {keys: ["execString", "name"], weights: [0.9, 0.1]};
            fieldPrefix = true;
        } else if (text.startsWith(`${prefix}w `)) {
            spec = {keys: ["startupClass", "name"], weights: [0.9, 0.1]};
            fieldPrefix = true;
        } else if (text.startsWith(`${prefix}g `)) {
            spec = {keys: ["genericName", "name"], weights: [0.9, 0.1]};
            fieldPrefix = true;
        } else if (text.startsWith(`${prefix}k `)) {
            spec = {keys: ["keywords", "name"], weights: [0.9, 0.1]};
            fieldPrefix = true;
        }

        if (!fieldPrefix && !text.startsWith(`${prefix}t `))
            return queryWith(spec, text).map(entry => entry.entry);

        const results = queryWith(spec, text.slice(prefix.length + 2)).map(entry => entry.entry);
        if (text.startsWith(`${prefix}t `))
            return results.filter(entry => entry && entry.runInTerminal === true);
        return results;
    }

    // --- Launch policy ----------------------------------------------------
    // Terminal launches are deferred for AppsFolder. An injected catalog can
    // opt in with both an explicit flag and structured executable/argv.
    readonly property bool terminalLaunchSupported: terminalCommand !== null
        && terminalCommand !== undefined && terminalCommand.length > 0
        && typeof terminalLauncher === "function"
    property int launchRequests: 0
    property int launchesIssued: 0
    property string lastLaunchError: ""
    property string lastLaunchId: ""

    // Disabling the catalog also clears launch bookkeeping, like every other
    // projection in this object.
    onEnabledChanged: {
        if (!enabled) {
            launchRequests = 0;
            launchesIssued = 0;
            lastLaunchError = "";
            lastLaunchId = "";
        }
    }

    function canLaunch(entry): bool {
        if (!launchEnabled || !ready || !entry || typeof entry !== "object")
            return false;
        if (entry.runInTerminal === true && (!terminalLaunchSupported
            || !ShellActionSchema.terminalAction(terminalCommand, entry).ok))
            return false;
        return list.some(wrapper => wrapper.entry === entry);
    }

    // Resolve the installed catalog entry for a running application's
    // id/AUMID through the catalog's own id matching. The Windows backend
    // reports a window's AUMID, or its executable stem when it has none, while
    // the catalog may key the same application by its shortcut or an alias;
    // the lookup owns that mapping. This adapter keeps no process table.
    function entryForAppId(appId): var {
        if (!launchEnabled || !ready || typeof appId !== "string" || appId.length === 0)
            return null;
        if (!catalog || typeof catalog.lookup !== "function")
            return null;
        const entry = catalog.lookup(appId);
        return entry && canLaunch(entry) ? entry : null;
    }

    // Middle-click on a running application: start a new instance. A disabled
    // launch opt-in or an unmatched/non-launchable application is inert and
    // never reaches `launch`.

    property var pendingLaunches: ({})
    property string lastLaunchState: "refused"
    signal asynchronousLaunchFailed(string message)

    readonly property Connections catalogEvents: Connections {
        target: root.catalog
        ignoreUnknownSignals: true
        function onLaunchFinished(requestId, status, error): void {
            root.completeLaunch(requestId, status, error);
        }
    }

    function recordConfirmedLaunch(id): void {
        if (frequencyStore && typeof frequencyStore.increment === "function" && id.length > 0)
            frequencyStore.increment(id);
    }


    function normalizeLaunchOutcome(result, fallbackError) {
        if (result === true)
            return { state: "confirmed", requestId: "", error: "" };
        if (result && typeof result === "object"
            && (["refused", "confirmed", "unconfirmed"].includes(result.state)
                || (result.state === "pending" && typeof result.requestId === "string" && result.requestId)))
            return result;
        return { state: "refused", requestId: "", error: fallbackError };
    }

    function launchStatusSucceeded(status): bool {
        const value = String(status ?? "").toLowerCase();
        return ["success", "succeeded", "started", "launched", "ok", "true"].includes(value);
    }

    function completeLaunch(requestId, status, error): void {
        const key = String(requestId ?? "");
        if (!key || !Object.prototype.hasOwnProperty.call(pendingLaunches, key))
            return;
        const request = pendingLaunches[key];
        const pending = Object.assign({}, pendingLaunches);
        delete pending[key];
        pendingLaunches = pending;
        if (launchStatusSucceeded(status)) {
            recordConfirmedLaunch(request.id);
            ShellActionSchema.dismissLauncherSession(request.session);
        } else {
            lastLaunchError = String(error || "Windows could not start the application.");
            asynchronousLaunchFailed(lastLaunchError);
        }
    }

    function launchForAppId(appId): bool {
        const entry = entryForAppId(appId);
        return entry !== null ? launch(entry) : false;
    }

    // Returns whether a native execute was requested. Only an explicitly
    // confirmed result or a later successful asynchronous completion increments
    // frequency. A void backend dispatch is unconfirmed and stays unranked.
    function launch(entry, screenState): bool {
        launchRequests++;
        lastLaunchError = "";
        lastLaunchState = "refused";
        lastLaunchId = entry && typeof entry.id === "string" ? entry.id : "";

        if (!enabled) {
            lastLaunchError = "Windows app search is disabled.";
            return false;
        }
        if (!launchEnabled) {
            lastLaunchError = "Application launching is disabled; this session is read-only.";
            return false;
        }
        if (!ready) {
            lastLaunchError = "The Windows app catalog is not ready.";
            return false;
        }
        if (!entry || typeof entry !== "object") {
            lastLaunchError = "Unknown application entry.";
            return false;
        }
        if (!list.some(wrapper => wrapper.entry === entry)) {
            lastLaunchError = "The application is not in the current catalog.";
            return false;
        }
        const id = typeof entry.id === "string" ? entry.id : "";
        const session = ShellActionSchema.captureLauncherSession(screenState);
        let outcome;
        if (entry.runInTerminal === true) {
            if (!terminalLaunchSupported) {
                lastLaunchError = "No Windows terminal launcher is configured or available.";
                return false;
            }
            const validated = ShellActionSchema.terminalAction(terminalCommand, entry);
            if (!validated.ok) {
                lastLaunchError = validated.error;
                return false;
            }
            terminalLauncherError = "";
            try {
                outcome = normalizeLaunchOutcome(terminalLauncher(entry, terminalCommand),
                    "Windows could not start the terminal application.");
            } catch (error) {
                terminalLauncherError = String(error);
                outcome = { state: "refused", error: terminalLauncherError };
            }
        } else {
            try {
                outcome = normalizeLaunchOutcome(catalog && typeof catalog.execute === "function"
                    ? catalog.execute(entry) : null, "The Windows app catalog could not start the application.");
            } catch (error) {
                outcome = { state: "refused", error: String(error) };
            }
        }

        if (outcome.state === "refused") {
            lastLaunchError = (entry.runInTerminal === true ? terminalLauncherError : "")
                || outcome.error || "Windows could not start the application.";
            return false;
        }
        lastLaunchState = outcome.state;
        if (outcome.state === "pending") {
            const pending = Object.assign({}, pendingLaunches);
            Object.defineProperty(pending, outcome.requestId, {
                value: {id, session}, enumerable: true, configurable: true
            });
            pendingLaunches = pending;
        }
        if (outcome.state === "confirmed") {
            recordConfirmedLaunch(id);
            ShellActionSchema.dismissLauncherSession(session);
        }
        launchesIssued++;
        return true;
    }
}
