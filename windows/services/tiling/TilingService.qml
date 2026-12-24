import QtQuick

// Windows tiling state for M3-2 stages 4/5 groundwork. This object imports no
// Quickshell or native module and constructs no `Tiling` singleton: it holds
// the opt-in policy, projects an injected tiling backend and decides the
// original-surface toasts that explain fitting failures. Backends are injected
// in tests; NativeTilingBackend.qml supplies the pinned backend's
// `Quickshell.Windows` Tiling data in a real run.
//
// The backend contract (a wrapper around the `Tiling` singleton or a fake):
//   initialized          bool, true once construction has settled
//   enabled              bool, current tiler state; never written directly
//   supportsIncluded     bool, feature-detected `Tiling.included` allowlist
//   includedRuleCount    int, allowlist entries that passed the backend's
//                        validation (-1 when the backend cannot say); 0 with a
//                        non-empty list refuses interactive enabling
//   lastError            string, guarded read ("" when unsupported)
//   managedCount         int, guarded read (0 when unsupported)
//   failedCount          int, guarded read (0 when unsupported)
//   dragActive, dragMode, dragScreen, dragLanding, dragDisplaced
//                        optional drop plan of a dragged tiled window, for the
//                        drop preview; inactive and empty when unsupported
//   supportsLayoutOptions
//                        bool, feature-detected layout/master/scrolling options
//   layout, masterFactor, masterOrientation, scrollingColumnWidth, scrollingCenter
//                        optional projected layout options from the backend
//   applyOptions(excluded, included, gapsIn, gapsOut, singleWindowGapsOut, borderColours, layoutOptions)
//                        applies pattern lists, integer DIP gaps, and any
//                        explicitly configured layout options
//   setExcluded(list), setIncluded(list), setGapsIn(int), setGapsOut(int),
//   setSingleWindowGapsOut(int), setBorderColours(bool),
//   setLayout(string), setMasterFactor(real), setMasterOrientation(string),
//   setScrollingColumnWidth(real), setScrollingCenter(string)
//                        optional per-field setters; a running session applies
//                        only the fields that changed instead of being stopped
//                        and rebuilt
//   requestEnable()      the only path that may set the backend tiler enabled
//   requestDisable()     stops the session on a real off/observe transition
//   enableRefused(reason)              signal (tiler-mutex-held, no-screen)
//   windowTilingFailed(address, reason)
//                        signal; address is lowercase hex without 0x, matching
//                        HyprlandToplevel addresses. Reasons: min-size,
//                        off-target, correction-limit, unresponsive,
//                        placement-denied, placement-failed, target-vanished.
//
// Policy. CAELESTIA_WINDOWS_TILING maps to mode off/observe/interactive
// (validated here; anything else is `off` with a warning). `off` never
// requests the native wrapper (`nativeRequested` stays false and the facade
// keeps its Loader inactive). `observe` constructs and applies options but
// `enabled` stays false. `interactive` may request enabling ONLY when the
// parsed inclusion list is non-empty, the backend supports `included` and at
// least one entry passed the backend's own validation;
// otherwise the mode refuses with a clear status reason and never enables.
// Smoke runs force interactive down to observe. Older backends are
// feature-detected; missing inclusion or typed-selector support refuses
// interactive rather than broadening its scope.
//
// Toasts. Fitting failures are explained on Caelestia's original toast
// surface: the service decides title/message/icon/type and emits
// `toastDecision`; the facade forwards it to `Toaster.toast`. Copy strings go
// through `tr` so the facade can localize them like upstream daemons. Rate
// limits: at most one toast per window address per failure reason per enabled
// session and at most three failure toasts per ten seconds. When a third
// failure arrives inside the window it is shown as a summary toast instead,
// which counts toward the three; later failures in that window stay in the
// failure list only. Each refused enable attempt emits exactly one error
// toast.
QtObject {
    id: root

    property var backend: null

    // Load failure of the native wrapper component, reported by the facade.
    property string backendError: ""

    // Localization hook. The identity default keeps the object testable
    // without Caelestia.I18n; the facade injects Tr.tr.
    property var tr: text => text

    // Resolves a failure address to {appClass, title} through the Hypr
    // toplevels when observation is available. The null default leaves the
    // generic "a window" wording.
    property var resolveToplevel: null

    // Deterministic clock for the rate-limit window. Real runs keep
    // Date.now().
    property var clock: () => Date.now()

    // Effective mode after the smoke policy. off|observe|interactive.
    readonly property string mode: root._mode

    // Requested mode before the smoke downgrade, for honest status output.
    readonly property string requestedMode: root._requestedMode

    readonly property bool smoke: root._smoke
    readonly property var includedPatterns: root._includedPatterns
    readonly property var excludedPatterns: root._excludedPatterns
    readonly property int gapsIn: root._gapsIn
    readonly property int gapsOut: root._gapsOut
    readonly property int singleWindowGapsOut: root._singleWindowGapsOut
    readonly property bool borderColours: root._borderColours
    readonly property bool backendLayoutSupported: root.backend !== null
        && root.backend.supportsLayoutOptions === true
    readonly property string layout: root._layout !== undefined
        ? root._layout
        : (root.backendLayoutSupported && typeof root.backend.layout === "string"
            ? root.normalizedLayout(root.backend.layout, "dwindle", true) : "dwindle")
    readonly property real masterFactor: root._masterFactor !== undefined
        ? root._masterFactor
        : (root.backendLayoutSupported && typeof root.backend.masterFactor === "number"
            ? root.normalizedMasterFactor(root.backend.masterFactor, 0.55) : 0.55)
    readonly property string masterOrientation: root._masterOrientation !== undefined
        ? root._masterOrientation
        : (root.backendLayoutSupported && typeof root.backend.masterOrientation === "string"
            ? root.normalizedMasterOrientation(root.backend.masterOrientation, "left", true) : "left")
    readonly property real scrollingColumnWidth: root._scrollingColumnWidth !== undefined
        ? root._scrollingColumnWidth
        : (root.backendLayoutSupported && typeof root.backend.scrollingColumnWidth === "number"
            ? root.normalizedScrollingColumnWidth(root.backend.scrollingColumnWidth, 0.5) : 0.5)
    readonly property string scrollingCenter: root._scrollingCenter !== undefined
        ? root._scrollingCenter
        : (root.backendLayoutSupported && typeof root.backend.scrollingCenter === "string"
            ? root.normalizedScrollingCenter(root.backend.scrollingCenter, "overflow", true) : "overflow")

    // The facade binds its native Loader to this flag: `off` never loads the
    // wrapper file, so the Tiling singleton is never imported or constructed.
    readonly property bool nativeRequested: root._mode !== "off"

    readonly property bool backendLoaded: root.backend !== null

    // --- Projected backend state (guarded feature detection) ----------------

    readonly property bool backendEnabled: root.backend !== null
        && root.backend.enabled === true
    readonly property bool backendIncludedSupported: root.backend !== null
        && root.backend.supportsIncluded === true
    readonly property int managedCount: root.backend !== null
        && typeof root.backend.managedCount === "number" ? root.backend.managedCount : 0
    readonly property int failedCount: root.backend !== null
        && typeof root.backend.failedCount === "number" ? root.backend.failedCount : 0
    readonly property string lastError: root.backend !== null
        && typeof root.backend.lastError === "string" ? root.backend.lastError : ""

    // Drop plan of a dragged tiled window (DragPreview.qml). Rectangles are
    // logical and local to the screen named by dragScreen.
    readonly property bool dragActive: root.backend !== null && root.backend.dragActive === true
    readonly property string dragMode: root.dragActive
        && typeof root.backend.dragMode === "string" ? root.backend.dragMode : ""
    readonly property string dragScreen: root.dragActive
        && typeof root.backend.dragScreen === "string" ? root.backend.dragScreen : ""
    readonly property rect dragLanding: root.dragActive && root.backend.dragLanding !== undefined
        ? root.backend.dragLanding : Qt.rect(0, 0, 0, 0)
    readonly property rect dragDisplaced: root.dragActive && root.backend.dragDisplaced !== undefined
        ? root.backend.dragDisplaced : Qt.rect(0, 0, 0, 0)

    // Option field a live reconfigure could not apply because the attached
    // backend has no incremental setter for it ("" when the last apply
    // succeeded). Reported instead of stopping the session.
    readonly property string lastIncrementalError: root._incrementalError

    // Bounded recent-failure list (address, appClass, title, reason, time),
    // newest last, capped at 20 entries.
    readonly property var recentFailures: root._recentFailures
    readonly property int recentFailureCount: root._recentFailures.length
    readonly property int toastCount: root._toastCount

    // --- Status --------------------------------------------------------------

    // disabled | observing | refused | tiling
    readonly property string status: {
        if (root._mode === "off")
            return "disabled";
        if (root.backendError !== "")
            return "refused";
        if (root._mode !== "interactive")
            return "observing";
        if (root._policyRefusal !== "")
            return "refused";
        if (root._backendRefusal !== "")
            return "refused";
        if (root.backendEnabled)
            return "tiling";
        return "observing";
    }

    readonly property string reason: {
        if (root.status === "disabled")
            return "Window tiling is off.";
        if (root.backendError !== "")
            return root.backendError;
        if (root.status === "tiling")
            return "The tiler is managing the included windows.";
        if (root.status === "refused") {
            if (root._policyRefusal === "included-empty")
                return "Interactive tiling requires an include list in windows.tiling or CAELESTIA_WINDOWS_TILING_INCLUDED.";
            if (root._policyRefusal === "included-unsupported")
                return "The pinned Windows backend does not support an inclusion allowlist; interactive tiling stays off.";
            if (root._policyRefusal === "included-invalid")
                return "No entry in the tiling list is a valid selector; interactive tiling stays off.";
            if (root._policyRefusal === "scoped-rules-unsupported")
                return "This Windows backend cannot enforce exe, class or monitor selectors; interactive tiling stays off.";
            return root._enableRefusalText(root._backendRefusal);
        }
        if (root._requestedMode === "interactive" && root._smoke)
            return "Interactive tiling is never allowed during smoke; observation only.";
        return "The tiler is constructed with its options applied and stays disabled.";
    }

    // --- Signals --------------------------------------------------------------

    // Emitted when the original toast surface should show a decision. type
    // mirrors the Toast enum: 0 Info, 1 Success, 2 Warning, 3 Error.
    signal toastDecision(string title, string message, string icon, int type)

    // --- Internal state --------------------------------------------------------

    property string _mode: "off"
    property string _requestedMode: "off"
    property bool _smoke: false
    property var _includedPatterns: []
    property var _excludedPatterns: []
    property int _gapsIn: 5
    property int _gapsOut: 10
    property int _singleWindowGapsOut: 20
    property bool _borderColours: true
    // Layout options stay undefined when unspecified in profile config so an
    // existing profile never overwrites saved layout choices in tiling-layout.json.
    property var _layout: undefined
    property var _masterFactor: undefined
    property var _masterOrientation: undefined
    property var _scrollingColumnWidth: undefined
    property var _scrollingCenter: undefined
    property bool _configuring: false
    property string _backendRefusal: ""
    // Options the attached backend last accepted, so a live reconfigure can
    // write only the fields that changed. null until a backend applies them.
    property var _appliedOptions: null
    property string _incrementalError: ""
    property var _recentFailures: []
    property var _notifiedKeys: new Set()
    property var _toastTimes: []
    property int _toastCount: 0

    // Interactive enable permission. An empty inclusion list or a backend
    // without `included` support refuses before requestEnable().
    readonly property string _policyRefusal: root._policyRefusalForOptions(
        root.backend, root._mode, root._includedPatterns, root._excludedPatterns)

    // Evaluated for an explicit mode and option set too, so a live reconfigure
    // can tell whether its new lists could still keep the session enabled.
    function _policyRefusalForOptions(backend, mode, included, excluded): string {
        if (mode !== "interactive")
            return "";
        if (included.length === 0)
            return "included-empty";
        if (backend !== null && backend.supportsIncluded !== true)
            return "included-unsupported";
        // The raw list length is not enough: the backend drops entries that do
        // not compile, and a list left with none matches nothing. Trust the
        // backend's validated count (-1 or absent means it cannot say).
        if (backend !== null && backend.includedRuleCount === 0)
            return "included-invalid";
        if (backend !== null && backend.supportsScopedRules !== true
                && included.concat(excluded)
                    .some(pattern => /^(exe|class|screen):/i.test(pattern)))
            return "scoped-rules-unsupported";
        return "";
    }

    function _policyRefusalFor(backend): string {
        return root._policyRefusalForOptions(backend, root._mode,
            root._includedPatterns, root._excludedPatterns);
    }

    // --- Configuration ----------------------------------------------------------

    // Semicolon-separated wildcard patterns: entries are trimmed and entries
    // the backend would drop are dropped here too, so an empty list means the
    // backend also sees no rule. That matters because the backend treats an
    // empty compiled allowlist as unrestricted: a lone `title:` must not count
    // as an inclusion rule (tiling_scope.cpp ScopeRules::compile). The backend
    // compiles the wildcards itself. Non-string input yields an empty list.
    function parsePatternList(text): var {
        if (Array.isArray(text))
            return text.filter(entry => typeof entry === "string")
                .map(entry => entry.trim()).filter(entry =>
                    entry.replace(/^(title|exe|class|screen):/i, "").trim().length > 0);
        if (typeof text !== "string")
            return [];
        return root.parsePatternList(text.split(";"));
    }

    function normalizedGap(value, fallback): int {
        return typeof value === "number" && Number.isFinite(value)
            ? Math.round(Math.max(0, Math.min(100, value))) : fallback;
    }

    function normalizedLayout(value, fallback, silent): string {
        if (typeof value === "string") {
            const normalized = value.trim().toLowerCase();
            if (normalized === "dwindle" || normalized === "master" || normalized === "scrolling")
                return normalized;
        }
        if (!silent && value !== undefined)
            console.warn("Caelestia: unknown tiling layout; falling back to " + fallback + ".");
        return fallback;
    }

    function normalizedMasterFactor(value, fallback): real {
        return typeof value === "number" && Number.isFinite(value)
            ? Math.max(0.05, Math.min(0.95, value)) : fallback;
    }

    function normalizedMasterOrientation(value, fallback, silent): string {
        if (typeof value === "string") {
            const normalized = value.trim().toLowerCase();
            if (normalized === "left" || normalized === "right" || normalized === "top"
                    || normalized === "bottom" || normalized === "center")
                return normalized;
        }
        if (!silent && value !== undefined)
            console.warn("Caelestia: unknown master orientation; falling back to " + fallback + ".");
        return fallback;
    }

    function normalizedScrollingColumnWidth(value, fallback): real {
        return typeof value === "number" && Number.isFinite(value)
            ? Math.max(0.1, Math.min(1.0, value)) : fallback;
    }

    function normalizedScrollingCenter(value, fallback, silent): string {
        if (typeof value === "string") {
            const normalized = value.trim().toLowerCase();
            if (normalized === "overflow" || normalized === "on-overflow")
                return "overflow";
            if (normalized === "always" || normalized === "never")
                return normalized;
        }
        if (!silent && value !== undefined)
            console.warn("Caelestia: unknown scrolling center mode; falling back to " + fallback + ".");
        return fallback;
    }

    // Profile config is read by the facade so the existing portable Config
    // plugin can be reused. Environment entries that are present override
    // their corresponding profile fields, including deliberately empty lists.
    function configureProfile(config, overrides, smoke): void {
        const settings = config && typeof config === "object" && !Array.isArray(config) ? config : {};
        let mode = settings.enabled === true ? (settings.mode ?? "observe") : "off";
        if (overrides.mode !== undefined)
            mode = overrides.mode;
        const included = overrides.included !== undefined ? overrides.included : (settings.include ?? []);
        let excluded = root.parsePatternList(overrides.excluded !== undefined ? overrides.excluded : (settings.exclude ?? []));
        // Float rules leave matching windows unmanaged, just like exclusions.
        excluded = excluded.concat(root.parsePatternList(settings.float ?? []));
        const monitors = settings.monitors;
        if (monitors && typeof monitors === "object" && !Array.isArray(monitors)) {
            for (const name of Object.keys(monitors)) {
                if (name.trim() !== "" && monitors[name] === false)
                    excluded.push("screen:" + name);
            }
        }
        const layoutConfig = {};
        for (const field of root._layoutFields) {
            if (Object.prototype.hasOwnProperty.call(settings, field) && settings[field] !== undefined)
                layoutConfig[field] = settings[field];
        }
        root.configure(mode, included, excluded, smoke,
            settings.gapsIn, settings.gapsOut, settings.singleWindowGapsOut, settings.borderColours,
            layoutConfig);
    }

    // Also used for live reload. A running session keeps tiling: the effective
    // option set is diffed against what the attached backend last accepted and
    // only the changed fields are written through its incremental setters. That
    // preserves explicit float/tile choices, split ratios and the window tree,
    // which a stop/enable cycle would discard. The session stops only for a real
    // transition to off or observe, or when the new config can no longer keep it
    // enabled; every enable still goes through the native mutex gate.
    function configure(modeText, includedText, excludedText, smoke, innerGap, outerGap, singleOuterGap, borderColours, layoutConfig): void {
        let requested = "off";
        if (modeText === "observe" || modeText === "interactive") {
            requested = modeText;
        } else if (typeof modeText === "string" && modeText.length > 0 && modeText !== "off") {
            console.warn("Caelestia: unknown tiling mode '"
                + modeText + "'; tiling stays off.");
        }
        const smokePolicy = smoke === true;
        const effective = requested === "interactive" && smokePolicy ? "observe" : requested;
        const rawLayout = layoutConfig && typeof layoutConfig === "object" && !Array.isArray(layoutConfig)
            ? layoutConfig : ({});
        const hasLayoutField = field => Object.prototype.hasOwnProperty.call(rawLayout, field)
            && rawLayout[field] !== undefined;
        const options = {
            excluded: root.parsePatternList(excludedText),
            included: root.parsePatternList(includedText),
            gapsIn: root.normalizedGap(innerGap, 5),
            gapsOut: root.normalizedGap(outerGap, 10),
            singleWindowGapsOut: root.normalizedGap(singleOuterGap, 20),
            borderColours: typeof borderColours === "boolean" ? borderColours : true,
            layout: hasLayoutField("layout") ? root.normalizedLayout(rawLayout.layout, "dwindle", false) : undefined,
            masterFactor: hasLayoutField("masterFactor")
                ? root.normalizedMasterFactor(rawLayout.masterFactor, 0.55) : undefined,
            masterOrientation: hasLayoutField("masterOrientation")
                ? root.normalizedMasterOrientation(rawLayout.masterOrientation, "left", false) : undefined,
            scrollingColumnWidth: hasLayoutField("scrollingColumnWidth")
                ? root.normalizedScrollingColumnWidth(rawLayout.scrollingColumnWidth, 0.5) : undefined,
            scrollingCenter: hasLayoutField("scrollingCenter")
                ? root.normalizedScrollingCenter(rawLayout.scrollingCenter, "overflow", false) : undefined
        };
        const backend = root.backend;
        // The new config must still be admissible before an option update may
        // keep the session: otherwise the running tiler would be widened, for
        // example by an allowlist that no longer matches anything.
        const refusal = root._policyRefusalForOptions(backend, effective,
            options.included, options.excluded);
        const live = root._mode === "interactive" && effective === "interactive"
            && backend !== null && root.backendEnabled
            && root._appliedOptions !== null && refusal === "";

        if (live) {
            if (root._sameOptions(root._appliedOptions, options)
                    && root._requestedMode === requested && root._smoke === smokePolicy)
                return;   // Identical config: no backend call at all.
            root._backendRefusal = "";
            if (!root._applyIncremental(options))
                return;
            root._commitOptions(requested, smokePolicy, options);
            // The backend validated the new allowlist and kept no entry: an
            // empty compiled list matches every window, so this config cannot
            // keep the session. That is an enable failure, not a live update.
            const validated = root._policyRefusalFor(backend);
            if (validated !== "") {
                root._explainPolicyRefusal(validated);
                if (typeof backend.requestDisable === "function")
                    backend.requestDisable();
            }
            return;
        }

        root._configuring = true;
        // Real transitions only: a running session the new mode or config no
        // longer allows. Leaving the tiler enabled would ignore the new policy,
        // so this stop is not the session-losing reload path.
        const stops = backend !== null
            && (root.backendEnabled
                || (root._mode === "interactive"
                    && (effective !== "interactive" || refusal !== "")));
        if (stops && typeof backend.requestDisable === "function")
            backend.requestDisable();
        root._commitOptions(requested, smokePolicy, options);
        root._backendRefusal = "";
        root._resetToastSession();
        // The mode is assigned last: it activates the facade's native Loader
        // synchronously, and the attached backend must see the final lists.
        root._mode = effective;
        root._configuring = false;
        root._applyBackend();
    }

    // --- Backend lifecycle -------------------------------------------------------

    readonly property var _layoutFields: ["layout", "masterFactor", "masterOrientation",
        "scrollingColumnWidth", "scrollingCenter"]

    readonly property var _layoutDefaults: ({
        layout: "dwindle",
        masterFactor: 0.55,
        masterOrientation: "left",
        scrollingColumnWidth: 0.5,
        scrollingCenter: "overflow"
    })

    // Field names of the option set, in the order an apply writes them:
    // admission rules first, then geometry, border presentation, and layout.
    readonly property var _optionFields: ["excluded", "included", "gapsIn", "gapsOut",
        "singleWindowGapsOut", "borderColours", "layout", "masterFactor",
        "masterOrientation", "scrollingColumnWidth", "scrollingCenter"]

    // Service field -> the backend method that writes exactly that field. The
    // pinned `Tiling` object already exposes each of these as a settable
    // property; the wrapper maps them one to one.
    readonly property var _incrementalSetters: ({
        excluded: "setExcluded",
        included: "setIncluded",
        gapsIn: "setGapsIn",
        gapsOut: "setGapsOut",
        singleWindowGapsOut: "setSingleWindowGapsOut",
        borderColours: "setBorderColours",
        layout: "setLayout",
        masterFactor: "setMasterFactor",
        masterOrientation: "setMasterOrientation",
        scrollingColumnWidth: "setScrollingColumnWidth",
        scrollingCenter: "setScrollingCenter"
    })

    function _effectiveOptions(): var {
        return {
            excluded: root._excludedPatterns,
            included: root._includedPatterns,
            gapsIn: root._gapsIn,
            gapsOut: root._gapsOut,
            singleWindowGapsOut: root._singleWindowGapsOut,
            borderColours: root._borderColours,
            layout: root._layout,
            masterFactor: root._masterFactor,
            masterOrientation: root._masterOrientation,
            scrollingColumnWidth: root._scrollingColumnWidth,
            scrollingCenter: root._scrollingCenter
        };
    }

    function _commitOptions(requested, smokePolicy, options): void {
        root._requestedMode = requested;
        root._smoke = smokePolicy;
        root._includedPatterns = options.included;
        root._excludedPatterns = options.excluded;
        root._gapsIn = options.gapsIn;
        root._gapsOut = options.gapsOut;
        root._singleWindowGapsOut = options.singleWindowGapsOut;
        root._borderColours = options.borderColours;
        root._layout = options.layout;
        root._masterFactor = options.masterFactor;
        root._masterOrientation = options.masterOrientation;
        root._scrollingColumnWidth = options.scrollingColumnWidth;
        root._scrollingCenter = options.scrollingCenter;
    }

    function _isLayoutField(field): bool {
        return root._layoutFields.indexOf(field) >= 0;
    }

    function _sameOptionValue(field, a, b): bool {
        if (field === "excluded" || field === "included")
            return JSON.stringify(a ?? []) === JSON.stringify(b ?? []);
        if (typeof a === "number" && typeof b === "number")
            return Math.abs(a - b) < 1e-9;
        return a === b;
    }

    function _sameOptions(a, b): bool {
        if (a === null || b === null)
            return false;
        return !root._optionFields.some(field =>
            !root._sameOptionValue(field, a[field], b[field]));
    }

    function _layoutPayload(options, previous): var {
        const payload = {};
        let hasAny = false;
        for (const field of root._layoutFields) {
            if (options[field] !== undefined) {
                payload[field] = options[field];
                hasAny = true;
            } else if (previous !== null && previous !== undefined && previous[field] !== undefined) {
                payload[field] = root._layoutDefaults[field];
                hasAny = true;
            }
        }
        return hasAny ? payload : undefined;
    }

    // Writes only the fields that differ from the last applied configuration.
    // The backend's setters each mark their windows dirty and arm one shared
    // sync timer, so a batch of related rule writes still syncs once. A changed
    // field without an incremental setter stops the update before anything is
    // written and reports it: falling back to a stop/enable cycle would discard
    // the session this path exists to preserve.
    function _applyIncremental(options): bool {
        const backend = root.backend;
        const applied = root._appliedOptions;
        const changed = root._optionFields.filter(field =>
            !root._sameOptionValue(field, applied[field], options[field]));
        for (const field of changed) {
            const setter = root._incrementalSetters[field];
            if (typeof backend[setter] !== "function"
                    || (root._isLayoutField(field) && backend.supportsLayoutOptions !== true)) {
                root._incrementalError = field;
                console.warn("CAELESTIA_TILING_INCREMENTAL_UNSUPPORTED field=" + field
                    + "; the running session was left unchanged.");
                return false;
            }
        }
        root._incrementalError = "";
        for (const field of changed) {
            const value = options[field] !== undefined ? options[field] : root._layoutDefaults[field];
            backend[root._incrementalSetters[field]](value);
        }
        root._appliedOptions = options;
        return true;
    }

    onBackendChanged: {
        // A swapped or removed backend starts a fresh refusal bookkeeping and
        // must receive the full option set before it can be diffed against.
        root._backendRefusal = "";
        root._appliedOptions = null;
        root._incrementalError = "";
        if (!root._configuring)
            root._applyBackend();
    }

    function _applyBackend(): void {
        const backend = root.backend;
        if (backend === null || root._mode === "off")
            return;
        const options = root._effectiveOptions();
        const layoutPayload = root._layoutPayload(options, root._appliedOptions);
        if (typeof backend.applyOptions === "function") {
            if (layoutPayload !== undefined) {
                backend.applyOptions(options.excluded, options.included, options.gapsIn,
                    options.gapsOut, options.singleWindowGapsOut, options.borderColours, layoutPayload);
            } else {
                backend.applyOptions(options.excluded, options.included, options.gapsIn,
                    options.gapsOut, options.singleWindowGapsOut, options.borderColours);
            }
            root._appliedOptions = options;
            root._incrementalError = "";
        }
        // Interactive enabling is requested only when the policy allows it;
        // the backend then either reports enabled or refuses through its
        // enableRefused signal. A policy refusal is explained here, once per
        // refused attempt.
        if (root._mode !== "interactive")
            return;
        const refusal = root._policyRefusalFor(backend);
        if (refusal !== "") {
            root._explainPolicyRefusal(refusal);
        } else if (typeof backend.requestEnable === "function") {
            backend.requestEnable();
        }
    }

    function _explainPolicyRefusal(refusal): void {
        root._toastCount++;
        root.toastDecision(root.tr("Tiling is off"),
            root.tr(root._policyRefusalText(refusal)), "view_quilt", 3);
    }

    onBackendEnabledChanged: {
        if (root.backendEnabled)
            root._resetToastSession();
    }

    function _resetToastSession(): void {
        root._notifiedKeys = new Set();
        root._toastTimes = [];
        root._toastCount = 0;
    }

    // --- Backend signals ----------------------------------------------------------

    // Sink for the backend's enableRefused(reason): tiler-mutex-held,
    // no-screen. Only an interactive mode that actually requested enabling
    // records the refusal and explains it with one error toast.
    function handleEnableRefused(reason): void {
        if (root._mode !== "interactive" || root._policyRefusal !== "")
            return;
        if (root._backendRefusal !== "")
            return;
        root._backendRefusal = typeof reason === "string" ? reason : String(reason ?? "");
        root._toastCount++;
        root.toastDecision(root.tr("Tiling is off"),
            root.tr(root._enableRefusalText(root._backendRefusal)), "view_quilt", 3);
    }

    function _policyRefusalText(refusal): string {
        if (refusal === "included-empty")
            return "Add apps to the tiling list to turn it on.";
        if (refusal === "included-invalid")
            return "None of the entries in the tiling list is valid.";
        if (refusal === "scoped-rules-unsupported")
            return "This version can't enforce the configured app or monitor rules.";
        return "This version can't limit tiling to chosen apps.";
    }

    function _enableRefusalText(reason): string {
        switch (reason) {
        case "tiler-mutex-held":
            return "Another tiling manager is already running.";
        case "no-screen":
            return "No screen is available to tile on.";
        default:
            return "Tiling could not be enabled.";
        }
    }

    // Sink for the backend's windowTilingFailed(address, reason). Records the
    // bounded failure list entry and decides the explanation toast.
    function handleWindowTilingFailed(address, reason): void {
        const addr = typeof address === "string" ? address : String(address ?? "");
        const why = typeof reason === "string" ? reason : String(reason ?? "");
        let appClass = "";
        let title = "";
        if (typeof root.resolveToplevel === "function") {
            const info = root.resolveToplevel(addr);
            if (info !== null && info !== undefined) {
                appClass = typeof info.appClass === "string" ? info.appClass : "";
                title = typeof info.title === "string" ? info.title : "";
            }
        }
        root._recentFailures = root._recentFailures.concat([{
            address: addr,
            appClass: appClass,
            title: title,
            reason: why,
            time: root.clock()
        }]).slice(-20);

        // The placement target went away. Keep the diagnostic without using
        // a slot in the toast budget.
        if (why === "target-vanished")
            return;

        // At most one toast per window address per reason per enabled session.
        const key = addr + "|" + why;
        if (root._notifiedKeys.has(key))
            return;
        root._notifiedKeys.add(key);
        const name = appClass !== "" ? appClass : (title !== "" ? title : "a window");
        root._emitFailureToast(root._failureTitle(why, name),
            root.tr(root._failureText(why)));
    }

    // A min-size conflict stays tiled at its larger size and a slow app keeps
    // its tile. Only off-target and refused automatic placements float.
    function _failureTitle(reason, name): string {
        switch (reason) {
        case "min-size":
            return root.tr("%1 doesn't fit its tile").replace("%1", name);
        case "unresponsive":
            return root.tr("%1 is slow to respond").replace("%1", name);
        default:
            return root.tr("Couldn't tile %1").replace("%1", name);
        }
    }

    function _failureText(reason): string {
        switch (reason) {
        case "min-size":
            return "It can't shrink enough, so it overlaps its neighbour until there's room.";
        case "off-target":
            return "It kept moving away from its tile; it was left floating.";
        case "correction-limit":
            return "It didn't fit its tile exactly, so it may leave a gap.";
        case "unresponsive":
            return "It keeps its tile and moves there when it catches up.";
        default:
            return "It could not be placed in its tile.";
        }
    }

    function _emitFailureToast(title, message): void {
        const now = root.clock();
        root._toastTimes = root._toastTimes.filter(t => now - t < 10000);
        if (root._toastTimes.length >= 3)
            return;
        root._toastTimes.push(now);
        root._toastCount++;
        // The third slot of a burst becomes the summary, so the summary stays
        // inside the three-toast budget.
        if (root._toastTimes.length === 3)
            root.toastDecision(root.tr("Some windows couldn't be tiled"), "", "view_quilt", 2);
        else
            root.toastDecision(title, message, "view_quilt", 2);
    }
}
