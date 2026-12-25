pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.filedialog

Item {
    id: root

    required property ScreenState screenState
    required property FileDialog facePicker
    // Set once an asynchronous load is complete. TabBar orders its tabs by
    // creation, so they must not be created out of order during the load.
    property bool built

    readonly property var dashboardTabs: {
        const allTabs = [
            {
                component: dashComponent,
                iconName: "dashboard",
                text: Tr.tr("Dashboard"),
                enabled: Config.dashboard.showDashboard
            },
            {
                component: mediaComponent,
                iconName: "queue_music",
                text: Tr.tr("Media"),
                enabled: Config.dashboard.showMedia
            },
            {
                component: performanceComponent,
                iconName: "speed",
                text: Tr.tr("Performance"),
                enabled: Config.dashboard.showPerformance
            },
            {
                component: weatherComponent,
                iconName: "cloud",
                text: Tr.tr("Weather"),
                enabled: Config.dashboard.showWeather
            }
        ];
        return allTabs.filter(tab => tab.enabled);
    }

    readonly property real nonAnimWidth: dashboardTabs.length > 0 ? view.implicitWidth + viewWrapper.anchors.margins * 2 : 0
    readonly property real nonAnimHeight: dashboardTabs.length > 0 ? tabs.implicitHeight + tabs.anchors.topMargin + view.implicitHeight + viewWrapper.anchors.margins * 2 : 0

    implicitWidth: nonAnimWidth
    implicitHeight: nonAnimHeight

    Tabs {
        id: tabs

        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: CUtils.clamp(anchors.margins - Config.border.thickness, 0, anchors.margins)
        anchors.margins: Tokens.padding.large

        nonAnimWidth: root.nonAnimWidth - anchors.margins * 2
        screenState: root.screenState
        tabs: root.built ? root.dashboardTabs : []
    }

    ClipRect {
        id: viewWrapper

        anchors.top: tabs.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Tokens.padding.large

        radius: Tokens.rounding.large
        color: "transparent"

        Flickable {
            id: view

            readonly property int currentIndex: Math.min(root.screenState.dashboardTab, repeater.count - 1)
            readonly property Item currentItem: {
                CUtils.dependency(repeater.count); // Trigger update on count change
                CUtils.dependency(repeater.added); // Loaded asynchronously, items arrive after the count
                return repeater.itemAt(currentIndex);
            }

            anchors.fill: parent

            flickableDirection: Flickable.HorizontalFlick

            implicitWidth: currentItem?.implicitWidth ?? 0
            implicitHeight: currentItem?.implicitHeight ?? 0

            contentX: currentItem?.x ?? 0
            // The next pane may have no size until a swipe loads it. Without room for
            // it the swipe would be damped as if this were the last tab.
            contentWidth: currentIndex < repeater.count - 1 ? Math.max(row.implicitWidth, (currentItem?.x ?? 0) + width * 2) : row.implicitWidth
            contentHeight: row.implicitHeight

            // Which neighbour a swipe is uncovering: -1 left, 1 right, 0 none. Set by
            // movement alone, so a pane that loads for it cannot change it.
            property int uncovering
            // The tab a longer slide started from, or -1 at rest.
            property int slideFrom: -1
            property int lastIndex: -1

            onCurrentIndexChanged: {
                if (root.visible && lastIndex >= 0 && Math.abs(currentIndex - lastIndex) > 1)
                    slideFrom = lastIndex;
                lastIndex = currentIndex;
            }

            // A pane loading or unloading changes the content width, and Flickable
            // then clamps contentX past its binding.
            function realign(): void {
                if (!moving && currentItem && contentX !== currentItem.x)
                    contentX = Qt.binding(() => currentItem?.x ?? 0);
            }

            onContentWidthChanged: {
                if (!root.visible)
                    Qt.callLater(realign);
            }

            onContentXChanged: {
                if (!moving || !currentItem)
                    return;

                const x = contentX - currentItem.x;
                if (x > currentItem.implicitWidth / 2)
                    root.screenState.dashboardTab = Math.min(root.screenState.dashboardTab + 1, tabs.count - 1);
                else if (x < -currentItem.implicitWidth / 2)
                    root.screenState.dashboardTab = Math.max(root.screenState.dashboardTab - 1, 0);

                uncovering = Math.sign(contentX - currentItem.x);
            }

            onMovementEnded: uncovering = 0

            onDragEnded: {
                if (!currentItem)
                    return;

                const x = contentX - currentItem.x;
                if (x > currentItem.implicitWidth / 10)
                    root.screenState.dashboardTab = Math.min(root.screenState.dashboardTab + 1, tabs.count - 1);
                else if (x < -currentItem.implicitWidth / 10)
                    root.screenState.dashboardTab = Math.max(root.screenState.dashboardTab - 1, 0);
                else
                    contentX = Qt.binding(() => currentItem?.x ?? 0);
            }

            RowLayout {
                id: row

                Repeater {
                    id: repeater

                    property int added

                    onItemAdded: added++

                    model: ScriptModel {
                        values: root.dashboardTabs
                    }

                    onCountChanged: {
                        if (root.screenState.dashboardTab >= count)
                            root.screenState.dashboardTab = Math.max(0, count - 1);
                    }

                    delegate: Loader {
                        id: paneLoader

                        required property int index
                        required property var modelData

                        Layout.alignment: Qt.AlignTop

                        readonly property bool selected: index === view.currentIndex
                        // Shown by a swipe or a slide past it, whether or not its size is known.
                        readonly property bool summoned: {
                            if (!root.visible)
                                return false;
                            if (view.uncovering !== 0 && index === view.currentIndex + view.uncovering)
                                return true;
                            return view.slideFrom >= 0 && index > Math.min(view.slideFrom, view.currentIndex) && index < Math.max(view.slideFrom, view.currentIndex);
                        }
                        // The pane's last size. It keeps this while unloaded, and when the
                        // geometry below loads it, so that moves nothing.
                        property size known: Qt.size(0, 0)

                        function remember(): void {
                            if ((selected || summoned) && item && implicitWidth > 0)
                                known = Qt.size(implicitWidth, implicitHeight);
                        }

                        onSelectedChanged: remember()
                        onSummonedChanged: remember()
                        onImplicitWidthChanged: remember()
                        onImplicitHeightChanged: remember()

                        Layout.preferredWidth: selected || summoned || known.width <= 0 ? -1 : known.width
                        Layout.preferredHeight: selected || summoned || known.width <= 0 ? -1 : known.height

                        active: false
                        sourceComponent: modelData.component

                        Component.onCompleted: active = Qt.binding(() => {
                            // Nothing read here may change when this pane loads: that is a
                            // binding loop. So no implicitWidth, contentWidth or visibleArea.
                            if (selected || summoned)
                                return true;
                            // Whatever else is in view, such as the tab a slide leaves.
                            return root.visible && known.width > 0 && x < view.contentX + view.width && x + known.width > view.contentX;
                        })
                    }
                }
            }

            Component {
                id: dashComponent

                Dash {
                    screenState: root.screenState
                    facePicker: root.facePicker
                }
            }

            Component {
                id: mediaComponent

                Media {
                    screenState: root.screenState
                }
            }

            Component {
                id: performanceComponent

                Performance {}
            }

            Component {
                id: weatherComponent

                WeatherTab {}
            }

            Behavior on contentX {
                enabled: root.visible

                Anim {
                    onRunningChanged: {
                        if (!running)
                            view.slideFrom = -1;
                    }
                }
            }
        }
    }

    // Size changes while hidden must not play out on the next open.
    Behavior on implicitWidth {
        enabled: root.visible

        Anim {}
    }

    Behavior on implicitHeight {
        enabled: root.visible

        Anim {}
    }
}
