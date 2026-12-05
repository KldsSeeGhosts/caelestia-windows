pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Caelestia.Config
import qs.components
import qs.services
import qs.modules.nexus as Nexus

// Quota / Agents Usage Dropdown Panel.
// Lives inside the drawers ContentWindow in the top-right corner.
Item {
    id: root

    required property ScreenState screenState
    required property var focusWindow
    readonly property bool usesFocusWindow: focusWindow?.surface === "quota"
    readonly property matrix4x4 identityFocusTransform: Qt.matrix4x4(1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1)
    property matrix4x4 focusTransformMatrix: identityFocusTransform

    readonly property bool shouldBeActive: screenState.quota && QuotaConfig.enabled
    // The relative-time tick only runs while this drawer is open.
    property bool clockHeld: false

    // Close the drawer and open Nexus on its Services page, found by its icon
    // rather than a fixed index so a reordered registry still lands there.
    function openServices(): void {
        root.screenState.quota = false;
        const idx = Nexus.PageRegistry.pages.findIndex(p => p.icon === "build");
        Nexus.WindowFactory.openPage(Math.max(0, idx));
    }

    function syncClock(): void {
        if (root.shouldBeActive && !root.clockHeld) {
            root.clockHeld = true;
            Quota.holdClock();
        } else if (!root.shouldBeActive && root.clockHeld) {
            root.clockHeld = false;
            Quota.releaseClock();
        }
    }

    onShouldBeActiveChanged: root.syncClock()
    Component.onCompleted: root.syncClock()
    Component.onDestruction: {
        if (root.clockHeld)
            Quota.releaseClock();
    }

    property real offsetScale: shouldBeActive && content.status === Loader.Ready ? 0 : 1

    visible: offsetScale < 1
    width: implicitWidth
    anchors.topMargin: (-implicitHeight - 5) * offsetScale
    implicitWidth: QuotaConfig.panelWidth
    implicitHeight: Math.min(
        QuotaConfig.panelHeight,
        (content.item?.implicitHeight ?? 0) + Tokens.padding.medium * 2
    )
    opacity: 1 - offsetScale

    onOffsetScaleChanged: {
        // Show cached rows first. A fast refresh can otherwise rebuild
        // the rows and change the drawer's height while it is sliding.
        if (offsetScale === 0 && shouldBeActive && Date.now() - Quota.lastUpdatedAt > 30000) {
            Quota.refresh();
        } else if (offsetScale >= 1) {
            Quota.resetToDefault();
            content.item?.resetScroll();
        }
    }

    Behavior on offsetScale {
        Anim {}
    }

    FocusCardProxy {
        id: focusProxy

        focusWindow: root.focusWindow
        sourceItem: root
        focusSurface: "quota"
        inputTransformMatrix: root.focusTransformMatrix
        active: root.usesFocusWindow
        contentItem: card

        FocusScope {
            id: card

            anchors.fill: parent
            focus: root.usesFocusWindow
            opacity: root.usesFocusWindow ? root.opacity : 1
            transform: Matrix4x4 {
                matrix: root.usesFocusWindow ? root.focusTransformMatrix : root.identityFocusTransform
            }

            Loader {
                id: content

                anchors.fill: parent
                // OpenUsage's 12 dp panel margin (Support/PanelMetrics.swift).
                anchors.margins: Tokens.padding.medium
                focus: true

                active: root.shouldBeActive || root.visible
                // Start the slide only when the async loader has a complete item.
                asynchronous: true
                Component.onCompleted: content.setSource(Qt.resolvedUrl("Content.qml"), {
                    focus: true,
                    loading: Qt.binding(() => Quota.loading),
                    hasError: Qt.binding(() => Quota.hasError),
                    error: Qt.binding(() => Quota.error),
                    revealed: Qt.binding(() => root.shouldBeActive)
                })
            }

            // Observe before the controls below can accept the press, then
            // change the window's focus flags after they handle the release.
            Item {
                anchors.fill: parent

                PointHandler {
                    enabled: root.shouldBeActive && !root.screenState.quotaInteractive
                    acceptedButtons: Qt.LeftButton
                    onGrabChanged: (transition, eventPoint) => {
                        if (transition !== PointerDevice.UngrabPassive || eventPoint.state !== EventPoint.Released)
                            return;
                        const dx = eventPoint.scenePosition.x - eventPoint.scenePressPosition.x;
                        const dy = eventPoint.scenePosition.y - eventPoint.scenePressPosition.y;
                        if (Math.hypot(dx, dy) > dragThreshold)
                            return;
                        Qt.callLater(() => {
                            if (root.shouldBeActive)
                                root.screenState.openQuotaInteractively();
                        });
                    }
                }
            }
        }
    }

    Connections {
        target: content.item
        // Quota sources and the panel switch live on Nexus > Services
        // (the "Agent usage" section), which answers both of OpenUsage's
        // Accounts and Settings until a page of its own exists.
        function onAccountsRequested(): void { root.openServices(); }
        function onSettingsRequested(): void { root.openServices(); }
    }
}
