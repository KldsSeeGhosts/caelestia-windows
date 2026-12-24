pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services
import qs.modules.launcher.items
import qs.modules.launcher.services
import "LauncherActivation.js" as LauncherActivation

StyledListView {
    id: root

    required property SearchBar search
    required property ScreenState screenState

    property string displayText
    objectName: "launcherAppList"

    // While rows are displaced by a filter change, follow the animated row
    // position directly. A Behavior does not retarget every frame of that row
    // animation, so it leaves the pill behind in empty space.
    property bool trackDisplacedItems: false

    function resetCurrentIndex(): void {
        currentIndex = 0;
        trackDisplacedItems = true;
        displacedItemsTimer.restart();
    }

    // Windows-localized hook. The bounded Windows host has no launcher action,
    // calculator, scheme or variant providers, so it keeps this list on
    // applications only. Upstream Linux leaves it false and keeps every state.
    property bool appsOnly

    readonly property string requestedState: stateForText(search.text)
    readonly property string displayState: stateForText(displayText)

    // Activation follows the presented rows, not the raw search text (#198).
    // Every search/launcher change requests a new generation; the list stamps
    // the generation and mode whose delegate it actually shows.
    property int requestedGeneration: 0
    property int presentedGeneration: 0
    property string presentedState: ""
    property bool presenting: false
    property int committingGeneration: 0
    readonly property bool presentationCurrent: LauncherActivation.isPresentationCurrent({
        presenting: presenting && modeTransition.running,
        requestedGeneration: requestedGeneration,
        presentedGeneration: presentedGeneration,
        presentedState: presentedState,
        state: state
    })

    function stampPresented(generation: int): void {
        presentedGeneration = generation;
        presentedState = stateForText(displayText);
        presenting = false;
    }

    function syncDisplayText(): void {
        if (screenState.launcher && requestedState === displayState) {
            displayText = search.text;
            if (!presenting || !modeTransition.running)
                stampPresented(requestedGeneration);
        }
    }

    function requestGeneration(): void {
        requestedGeneration++;
        syncDisplayText();
    }

    // Typed activation contract. kind is "normal" or "elevated". Returns true
    // only when a handler ran for a row of the current generation.
    function activateIndex(index: int, kind: string): bool {
        if (!presentationCurrent)
            return false;
        const entries = model?.values ?? [];
        const plan = LauncherActivation.resolve(state, kind, entries, index, itemAtIndex(index));
        switch (plan.handler) {
        case "appElevated":
            return plan.item.launchElevated() !== false;
        case "appItem":
            plan.item.launchNormal();
            return true;
        case "app":
            if (typeof Apps.launchWithFeedback !== "function")
                return false;
            Apps.launchWithFeedback(plan.entry, screenState);
            return true;
        case "action":
            plan.entry.onClicked(root);
            return true;
        case "calc":
            plan.item.onClicked();
            return true;
        default:
            return false;
        }
    }

    function activateCurrent(kind: string): bool {
        return activateIndex(currentIndex, kind);
    }

    function stateForText(text: string): string {
        if (appsOnly)
            return "apps";

        const prefix = GlobalConfig.launcher.actionPrefix;
        if (text.startsWith(prefix)) {
            for (const action of ["calc", "scheme", "variant"])
                if (text.startsWith(`${prefix}${action} `))
                    return action;

            return "actions";
        }

        return "apps";
    }

    function resultsForText(text: string): var {
        if (appsOnly)
            return Apps.search(text);

        switch (stateForText(text)) {
        case "actions":
            return Actions.query(text);
        case "calc":
            return [0];
        case "scheme":
            return Schemes.query(text);
        case "variant":
            return M3Variants.query(text);
        default:
            return Apps.search(text);
        }
    }

    model: ScriptModel {
        values: root.resultsForText(root.displayText)
        onValuesChanged: root.resetCurrentIndex()
    }

    Timer {
        id: displacedItemsTimer

        interval: Tokens.anim.durations.expressiveDefaultSpatial + 50
        onTriggered: root.trackDisplacedItems = false
    }

    spacing: Tokens.spacing.small
    orientation: Qt.Vertical
    implicitHeight: (Tokens.sizes.launcher.itemHeight + spacing) * Math.min(Config.launcher.maxShown, count) - spacing

    preferredHighlightBegin: 0
    preferredHighlightEnd: height
    highlightRangeMode: ListView.ApplyRange

    highlightFollowsCurrentItem: false
    highlight: StyledRect {
        radius: Tokens.rounding.large
        color: Colours.paletteFor(Config.screen).m3onSurface
        opacity: 0.08

        y: root.currentItem?.y ?? 0
        implicitWidth: root.width
        implicitHeight: root.currentItem?.implicitHeight ?? 0

        Behavior on y {
            enabled: !root.trackDisplacedItems

            Anim {}
        }
    }

    state: screenState.launcher ? requestedState : displayState

    onStateChanged: {
        if (state === "scheme" || state === "variant")
            Schemes.reload();
    }

    Component.onCompleted: {
        displayText = search.text;
        stampPresented(requestedGeneration);
    }

    states: [
        State {
            name: "apps"

            PropertyChanges {
                root.delegate: appItem
            }
        },
        State {
            name: "actions"

            PropertyChanges {
                root.delegate: actionItem
            }
        },
        State {
            name: "calc"

            PropertyChanges {
                root.delegate: calcItem
            }
        },
        State {
            name: "scheme"

            PropertyChanges {
                root.delegate: schemeItem
            }
        },
        State {
            name: "variant"

            PropertyChanges {
                root.delegate: variantItem
            }
        }
    ]

    transitions: Transition {
        id: modeTransition

        SequentialAnimation {
            ScriptAction {
                script: root.presenting = true
            }
            ParallelAnimation {
                Anim {
                    target: root
                    property: "opacity"
                    from: 1
                    to: 0
                    duration: Tokens.anim.durations.small
                    easing: Tokens.anim.standardAccel
                }
                Anim {
                    target: root
                    property: "scale"
                    from: 1
                    to: 0.9
                    duration: Tokens.anim.durations.small
                    easing: Tokens.anim.standardAccel
                }
            }
            PropertyAction {
                target: root
                property: "delegate"
                value: null
            }
            ScriptAction {
                script: {
                    root.committingGeneration = root.requestedGeneration;
                    root.displayText = root.search.text;
                }
            }
            PropertyAction {
                target: root
                property: "delegate"
            }
            ScriptAction {
                script: root.stampPresented(root.committingGeneration)
            }
            ParallelAnimation {
                Anim {
                    target: root
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: Tokens.anim.durations.small
                    easing: Tokens.anim.standardDecel
                }
                Anim {
                    target: root
                    property: "scale"
                    from: 0.9
                    to: 1
                    duration: Tokens.anim.durations.small
                    easing: Tokens.anim.standardDecel
                }
            }
            PropertyAction {
                targets: [root.add, root.remove]
                property: "enabled"
                value: true
            }
        }
    }

    StyledScrollBar.vertical: StyledScrollBar {
        flickable: root
    }

    add: Transition {
        enabled: !root.state

        Anim {
            type: Anim.DefaultEffects
            property: "opacity"
            from: 0
            to: 1
        }
    }

    remove: Transition {
        enabled: !root.state

        Anim {
            type: Anim.DefaultEffects
            property: "opacity"
            from: 1
            to: 0
        }
    }

    move: Transition {
        Anim {
            property: "y"
        }
        Anim {
            type: Anim.DefaultEffects
            property: "opacity"
            to: 1
        }
    }

    addDisplaced: Transition {
        Anim {
            property: "y"
            type: Anim.StandardSmall
        }
        Anim {
            type: Anim.DefaultEffects
            property: "opacity"
            to: 1
        }
    }

    displaced: Transition {
        Anim {
            property: "y"
        }
        Anim {
            type: Anim.DefaultEffects
            property: "opacity"
            to: 1
        }
    }

    Component {
        id: appItem

        AppItem {
            screenState: root.screenState
        }
    }

    Component {
        id: actionItem

        ActionItem {
            list: root
        }
    }

    Component {
        id: calcItem

        CalcItem {
            list: root
        }
    }

    Component {
        id: schemeItem

        SchemeItem {
            list: root
        }
    }

    Component {
        id: variantItem

        VariantItem {
            list: root
        }
    }

    Connections {
        function onTextChanged() {
            root.requestGeneration();
        }

        target: root.search
    }

    Connections {
        function onLauncherChanged() {
            root.requestGeneration();
        }

        target: root.screenState
    }
}
