import QtQuick
import Quickshell.Windows
import qs.services as Services

// Loaded by URL only after CAELESTIA_WINDOWS_TILING=observe|interactive.
// Referencing the Quickshell.Windows `Tiling` singleton constructs
// TilingManager::instance(), which starts its timers, registers the
// aboutToQuit unpark hook and runs rescueParked() immediately
// (tiling.cpp:237-257). Construction leaves `enabled` false, but the rescue
// can move windows a previous run parked off-screen, so this file must only
// resolve behind the explicit opt-in. `off` never loads it.
//
// Older builds lack the M3 allowlist/telemetry or typed-selector capability.
// Each capability is feature-detected: on old builds the allowlist reports
// unsupported, telemetry reports defaults, and the signal forwarding stays
// disconnected. The service layer never writes `Tiling.enabled` directly;
// requestEnable() is the only path.
QtObject {
    id: root

    readonly property bool initialized: true

    // `included` arrives as a QStringList (typeof "object") on the fork;
    // the pinned build has no such property (typeof "undefined").
    readonly property bool supportsIncluded: typeof Tiling.included === "object"
    readonly property bool supportsScopedRules: typeof Tiling.supportsScopedRules === "boolean"
        && Tiling.supportsScopedRules

    // Allowlist entries the backend accepted after validation; -1 on a build
    // that cannot report it. The service refuses to enable an allowlist that
    // is configured but left empty by validation.
    readonly property int includedRuleCount: root.supportsIncluded
        && typeof Tiling.includedRuleCount === "number" ? Tiling.includedRuleCount : -1

    // The telemetry surface is only trusted when both signals and the error
    // string exist; a partial backend reports unsupported.
    readonly property bool supportsTelemetry: typeof Tiling.lastError === "string"
        && typeof Tiling.enableRefused === "function"
        && typeof Tiling.windowTilingFailed === "function"

    readonly property bool enabled: Tiling.enabled
    onEnabledChanged: root.syncSuperDrag()
    readonly property string lastError: root.supportsTelemetry ? Tiling.lastError : ""
    readonly property int managedCount: root.supportsTelemetry
        && typeof Tiling.managedCount === "number" ? Tiling.managedCount : 0
    readonly property int failedCount: root.supportsTelemetry
        && typeof Tiling.failedCount === "number" ? Tiling.failedCount : 0

    // Layout and algorithm controls exposed on the pinned backend.
    readonly property bool supportsLayoutOptions: typeof Tiling.layout === "string"
        && typeof Tiling.masterFactor === "number"
        && typeof Tiling.masterOrientation === "string"
        && typeof Tiling.scrollingColumnWidth === "number"
        && typeof Tiling.scrollingCenter === "string"
    readonly property string layout: root.supportsLayoutOptions ? Tiling.layout : "dwindle"
    readonly property real masterFactor: root.supportsLayoutOptions ? Tiling.masterFactor : 0.55
    readonly property string masterOrientation: root.supportsLayoutOptions ? Tiling.masterOrientation : "left"
    readonly property real scrollingColumnWidth: root.supportsLayoutOptions ? Tiling.scrollingColumnWidth : 0.5
    readonly property string scrollingCenter: root.supportsLayoutOptions ? Tiling.scrollingCenter : "overflow"

    // The drop a dragged tiled window would make now, for DragPreview.qml.
    // Rectangles are logical and local to the screen named by dragScreen.
    readonly property bool supportsDragPreview: typeof Tiling.dragActive === "boolean"
    readonly property bool dragActive: root.supportsDragPreview && Tiling.dragActive
    readonly property string dragMode: root.supportsDragPreview ? Tiling.dragMode : ""
    readonly property string dragScreen: root.supportsDragPreview ? Tiling.dragScreen : ""
    readonly property rect dragLanding: root.supportsDragPreview ? Tiling.dragLanding : Qt.rect(0, 0, 0, 0)
    readonly property rect dragDisplaced: root.supportsDragPreview ? Tiling.dragDisplaced : Qt.rect(0, 0, 0, 0)

    signal enableRefused(string reason)
    signal windowTilingFailed(string address, string reason)

    // QtObject has no default property, so the forwarding lives in a property.
    readonly property Connections _telemetry: Connections {
        target: root.supportsTelemetry ? Tiling : null

        function onEnableRefused(reason): void {
            root.enableRefused(reason);
        }
        function onWindowTilingFailed(address, reason): void {
            root.windowTilingFailed(address, reason);
        }
    }

    // The service owns the policy; the wrapper applies what the pinned
    // backend accepts. An unsupported `included` list is dropped here, which
    // the service has already refused interactive enabling for. Layout options
    // are written only when explicitly provided so saved runtime layouts in
    // tiling-layout.json are never clobbered by unspecified defaults.
    function applyOptions(excluded, included, gapsIn, gapsOut, singleWindowGapsOut, borderColours, layoutOptions): void {
        Tiling.excluded = excluded;
        if (root.supportsIncluded)
            Tiling.included = included;
        Tiling.gapsIn = gapsIn;
        Tiling.gapsOut = gapsOut;
        Tiling.singleWindowGapsOut = singleWindowGapsOut;
        Tiling.borderColours = borderColours;
        if (root.supportsLayoutOptions && layoutOptions && typeof layoutOptions === "object") {
            if (layoutOptions.layout !== undefined)
                Tiling.layout = layoutOptions.layout;
            if (layoutOptions.masterFactor !== undefined)
                Tiling.masterFactor = layoutOptions.masterFactor;
            if (layoutOptions.masterOrientation !== undefined)
                Tiling.masterOrientation = layoutOptions.masterOrientation;
            if (layoutOptions.scrollingColumnWidth !== undefined)
                Tiling.scrollingColumnWidth = layoutOptions.scrollingColumnWidth;
            if (layoutOptions.scrollingCenter !== undefined)
                Tiling.scrollingCenter = layoutOptions.scrollingCenter;
        }
        console.info("CAELESTIA_TILING_OPTIONS gapsIn=" + Tiling.gapsIn
            + " gapsOut=" + Tiling.gapsOut
            + " singleWindowGapsOut=" + Tiling.singleWindowGapsOut
            + " borderColours=" + Tiling.borderColours
            + (root.supportsLayoutOptions ? " layout=" + Tiling.layout : ""));
    }

    // Incremental per-field setters. A live option change writes only the field
    // that changed instead of stopping the session, so the wrapper maps each
    // service option onto the pinned `Tiling` property it already exposes. The
    // manager's setters mark their windows dirty and arm one shared sync timer,
    // so a batch of related rule writes still syncs once.
    function setExcluded(excluded): void {
        Tiling.excluded = excluded;
    }
    function setIncluded(included): void {
        if (root.supportsIncluded)
            Tiling.included = included;
    }
    function setGapsIn(gaps): void {
        Tiling.gapsIn = gaps;
    }
    function setGapsOut(gaps): void {
        Tiling.gapsOut = gaps;
    }
    function setSingleWindowGapsOut(gaps): void {
        Tiling.singleWindowGapsOut = gaps;
    }
    function setBorderColours(enabled): void {
        Tiling.borderColours = enabled;
    }
    function setLayout(layout): void {
        if (root.supportsLayoutOptions)
            Tiling.layout = layout;
    }
    function setMasterFactor(factor): void {
        if (root.supportsLayoutOptions)
            Tiling.masterFactor = factor;
    }
    function setMasterOrientation(orientation): void {
        if (root.supportsLayoutOptions)
            Tiling.masterOrientation = orientation;
    }
    function setScrollingColumnWidth(width): void {
        if (root.supportsLayoutOptions)
            Tiling.scrollingColumnWidth = width;
    }
    function setScrollingCenter(center): void {
        if (root.supportsLayoutOptions)
            Tiling.scrollingCenter = center;
    }

    // DWM accepts opaque COLORREFs. Match Hyprland's 0xe6 / 0x11
    // scheme borders by compositing against the scheme surface.
    function blend(foreground, surface, alpha): color {
        return Qt.rgba(foreground.r * alpha + surface.r * (1 - alpha),
            foreground.g * alpha + surface.g * (1 - alpha),
            foreground.b * alpha + surface.b * (1 - alpha), 1);
    }

    readonly property Binding _activeBorder: Binding {
        target: Tiling
        property: "activeBorderColour"
        value: root.blend(Services.Colours.current.m3primary, Services.Colours.current.m3surface, 230 / 255)
    }
    readonly property Binding _inactiveBorder: Binding {
        target: Tiling
        property: "inactiveBorderColour"
        value: root.blend(Services.Colours.current.m3onSurfaceVariant, Services.Colours.current.m3surface, 17 / 255)
    }

    // Use accepted native state, including after a stale lease rejects a write.
    // A Binding could restore an old false value when its wrapper is destroyed.
    function syncSuperDrag(): void {
        SuperDrag.enabled = Tiling.enabled;
    }

    function requestEnable(): void {
        Tiling.enabled = true;
        root.syncSuperDrag();
    }

    function requestDisable(): void {
        Tiling.enabled = false;
        root.syncSuperDrag();
    }

    // Safe under a reload: the shared manager accepts this write only from the
    // newest engine's lease, so a retiring wrapper cannot stop the session its
    // replacement claimed (tiling.cpp, TilingLease).
    Component.onDestruction: root.requestDisable()

    Component.onCompleted: {
        root.syncSuperDrag();
        console.info("CAELESTIA_TILING_BACKEND_READY supportsIncluded="
            + (root.supportsIncluded ? 1 : 0) + " supportsTelemetry="
            + (root.supportsTelemetry ? 1 : 0));
    }
}
