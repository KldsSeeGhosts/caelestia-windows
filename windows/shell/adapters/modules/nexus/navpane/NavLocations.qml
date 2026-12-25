pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.containers
import qs.services
import qs.modules.nexus
import "../SearchLogic.js" as SearchLogic
import "../SearchIndex.js" as SearchIndex

VerticalFadeFlickable {
    id: root

    required property NexusState nState
    property string query
    objectName: "nexusSearchResults"

    // Windows: upstream's search field only sets searchOpen. Search covers the
    // registry pages and every settings row in SearchIndex.js (generated from
    // the page sources), ranked by SearchLogic and grouped by page. An empty
    // query lists the pages as before.
    property bool keyboardActive
    property int selectedIndex
    readonly property bool searching: root.query.trim().length > 0
    readonly property var entries: SearchLogic.buildEntries(PageRegistry.pages, SearchIndex.rows, Tr)
    // Follows entries, so a language or registry change replaces the index.
    readonly property var searchIndex: SearchLogic.createIndex(root.entries)
    readonly property var results: {
        if (!root.searching)
            return root.entries.filter(entry => entry.kind === "page" && entry.path.length === 0 && !entry.breadcrumb);
        return SearchLogic.group(SearchLogic.search(root.searchIndex, root.query));
    }

    onQueryChanged: selectedIndex = 0
    // Prepare when the search field takes focus, before the first key. Opening
    // Nexus without searching never pays for it.
    onKeyboardActiveChanged: {
        if (keyboardActive)
            SearchLogic.prepareIndex(root.searchIndex);
    }

    function openResult(result): void {
        if (!result)
            return;
        root.nState.searchNavigate(result.page, result.path, result.target);
    }

    function openSelected(): void {
        if (root.searching && root.results.length)
            root.openResult(root.results[Math.min(root.selectedIndex, root.results.length - 1)]);
    }

    function moveSelection(delta: int): void {
        if (!root.searching || !root.results.length)
            return;
        root.selectedIndex = Math.max(0, Math.min(root.results.length - 1, root.selectedIndex + delta));
    }

    function ensureVisible(y: real, h: real): void {
        const min = -root.topMargin;
        const max = Math.max(min, root.contentHeight + root.bottomMargin - root.height);
        let to = root.contentY;
        if (y - root.topMargin < to)
            to = y - root.topMargin;
        else if (y + h + root.bottomMargin > to + root.height)
            to = y + h + root.bottomMargin - root.height;
        root.contentY = Math.max(min, Math.min(max, to));
    }

    topMargin: Tokens.padding.large
    bottomMargin: Tokens.padding.large
    contentHeight: content.implicitHeight

    TapHandler {
        onTapped: root.focus = true
    }

    ColumnLayout {
        id: content

        anchors.left: parent.left
        anchors.right: parent.right
        spacing: Tokens.spacing.extraSmall

        Repeater {
            id: list

            model: root.results

            ColumnLayout {
                id: entry

                required property var modelData
                required property int index

                readonly property bool isCategoryStart: root.searching ? modelData.groupStart
                    : index === 0 || list.model[index - 1]?.category !== modelData.category
                readonly property bool isCategoryEnd: root.searching ? modelData.groupEnd
                    : index >= list.model.length - 1 || list.model[index + 1]?.category !== modelData.category

                Layout.fillWidth: true
                Layout.topMargin: index !== 0 && isCategoryStart ? Tokens.spacing.medium : 0
                spacing: 0

                // Page name above each group of search results, styled like
                // a Nexus section header.
                StyledText {
                    Layout.fillWidth: true
                    Layout.leftMargin: Tokens.padding.small
                    Layout.bottomMargin: Tokens.spacing.extraSmall
                    visible: root.searching && entry.modelData.groupStart
                    text: PageRegistry.pages[entry.modelData.page]?.label ?? ""
                    color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                    font: Tokens.font.label.medium
                    elide: Text.ElideRight
                }

                StyledRect {
                    id: item

                    readonly property var modelData: entry.modelData
                    readonly property int index: entry.index
                    readonly property bool isCurrentPage: !root.searching && modelData.page === root.nState.currentPageIdx
                    readonly property bool isCategoryStart: entry.isCategoryStart
                    readonly property bool isCategoryEnd: entry.isCategoryEnd
                    // Up/Down in the search field move this; Enter opens it.
                    readonly property bool keyboardSelected: root.searching && root.keyboardActive && index === root.selectedIndex

                    Layout.fillWidth: true
                    implicitHeight: {
                        const h = layout.implicitHeight + layout.anchors.margins * 2;
                        return h % 2 === 0 ? h : h + 1;
                    }

                    color: isCurrentPage ? Colours.paletteFor(Config.screen).m3secondaryContainer : Colours.layer(Colours.paletteFor(Config.screen).m3surfaceContainerHigh, 2)

                    topLeftRadius: stateLayer.pressed ? Tokens.rounding.medium : isCurrentPage ? Tokens.rounding.extraLargeIncreased : isCategoryStart ? Tokens.rounding.extraLarge : Tokens.rounding.extraSmall
                    topRightRadius: stateLayer.pressed ? Tokens.rounding.medium : isCurrentPage ? Tokens.rounding.extraLargeIncreased : isCategoryStart ? Tokens.rounding.extraLarge : Tokens.rounding.extraSmall
                    bottomLeftRadius: stateLayer.pressed ? Tokens.rounding.medium : isCurrentPage ? Tokens.rounding.extraLargeIncreased : isCategoryEnd ? Tokens.rounding.extraLarge : Tokens.rounding.extraSmall
                    bottomRightRadius: stateLayer.pressed ? Tokens.rounding.medium : isCurrentPage ? Tokens.rounding.extraLargeIncreased : isCategoryEnd ? Tokens.rounding.extraLarge : Tokens.rounding.extraSmall

                    RadiusBehavior on topLeftRadius {}
                    RadiusBehavior on topRightRadius {}
                    RadiusBehavior on bottomLeftRadius {}
                    RadiusBehavior on bottomRightRadius {}

                    function activate(): void {
                        if (root.searching || root.nState.pendingSearchRoute)
                            root.openResult(item.modelData);
                        else
                            root.nState.currentPageIdx = item.modelData.page;
                    }

                    // Windows: nav entries take Tab focus like Nexus rows.
                    // Enter/Space play the press ripple and open the page. The
                    // indicator marks keyboard focus only, as on RowButton.
                    property bool pointerUsed
                    readonly property bool focusVisible: (activeFocus && !pointerUsed) || keyboardSelected
                    activeFocusOnTab: true
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                            event.accepted = true;
                            if (!event.isAutoRepeat) {
                                stateLayer.press(width / 2, height / 2);
                                item.activate();
                            }
                        }
                    }
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.breadcrumb ? SearchLogic.breadcrumb([modelData.breadcrumb, modelData.label]) : modelData.label
                    Accessible.onPressAction: activate()
                    onActiveFocusChanged: {
                        pointerUsed = false;
                        // Keep the focused entry inside the scrolled list.
                        if (activeFocus)
                            root.ensureVisible(entry.y, entry.height);
                    }
                    onKeyboardSelectedChanged: {
                        if (keyboardSelected)
                            root.ensureVisible(entry.y, entry.height);
                    }

                    StateLayer {
                        id: stateLayer

                        anchors.fill: parent
                        topLeftRadius: parent.topLeftRadius
                        topRightRadius: parent.topRightRadius
                        bottomLeftRadius: parent.bottomLeftRadius
                        bottomRightRadius: parent.bottomRightRadius
                        stateOpacity: item.focusVisible ? 0.1 : containsMouse ? 0.08 : 0

                        onPressed: focusRing.pointerPressed()
                        onClicked: item.activate()
                    }

                    FocusRing {
                        id: focusRing

                        showing: item.focusVisible
                        topLeftRadius: item.topLeftRadius
                        topRightRadius: item.topRightRadius
                        bottomLeftRadius: item.bottomLeftRadius
                        bottomRightRadius: item.bottomRightRadius
                    }

                    RowLayout {
                        id: layout

                        anchors.fill: parent
                        anchors.margins: Tokens.padding.large
                        spacing: Tokens.spacing.medium

                        StyledRect {
                            Layout.fillHeight: true
                            Layout.topMargin: -1
                            Layout.bottomMargin: -1
                            implicitWidth: height

                            radius: Tokens.rounding.full
                            color: item.isCurrentPage ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3secondaryContainer

                            MaterialIcon {
                                anchors.centerIn: parent
                                anchors.verticalCenterOffset: 1

                                text: item.modelData.icon
                                color: item.isCurrentPage ? Colours.paletteFor(Config.screen).m3onPrimary : Colours.paletteFor(Config.screen).m3onSecondaryContainer
                                fontStyle: Tokens.font.icon.builders.medium.weight(Font.Medium).build()
                                grade: 25
                                fill: item.modelData.noFill ? 0 : 1
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            StyledText {
                                Layout.fillWidth: true
                                text: item.modelData.label
                                font: Tokens.font.body.medium
                                elide: Text.ElideRight
                            }

                            StyledText {
                                Layout.fillWidth: true
                                // Search results name their place: page › sub-page › section.
                                text: root.searching && item.modelData.breadcrumb ? item.modelData.breadcrumb : item.modelData.description
                                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                                font: Tokens.font.label.small
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }
        }

        StyledText {
            Layout.fillWidth: true
            visible: root.searching && root.results.length === 0
            text: Tr.tr("No matching settings")
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            font: Tokens.font.body.medium
            wrapMode: Text.Wrap
        }
    }

    component RadiusBehavior: Behavior {
        Anim {
            type: Anim.DefaultEffects
        }
    }
}
