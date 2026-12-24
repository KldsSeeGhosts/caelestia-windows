import "navpane"
import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.services
import qs.modules.nexus

ColumnLayout {
    id: root

    required property NexusState nState
    objectName: "nexusNavPane"

    spacing: Tokens.spacing.large

    SearchBar {
        id: searchField
        objectName: "nexusSearch"

        Layout.fillWidth: true

        placeholderText: Tr.tr("Search settings")
        font: Tokens.font.body.large

        bg.color: Colours.tPaletteFor(Config.screen).m3surfaceContainerLowest
        bg.border.color: Colours.paletteFor(Config.screen).m3outlineVariant
        searchIcon.fontStyle: Tokens.font.icon.medium
        searchIcon.anchors.leftMargin: Tokens.padding.largeIncreased
        clearIcon.font: Tokens.font.icon.medium
        clearIcon.padding: Tokens.padding.extraSmall
        // Windows: Up/Down pick a result, Enter opens it, Escape clears the
        // query first and only closes Nexus once the field is empty.
        onAccepted: locations.openSelected()
        Keys.onUpPressed: locations.moveSelection(-1)
        Keys.onDownPressed: locations.moveSelection(1)
        Keys.onEscapePressed: event => {
            event.accepted = searchField.text.length > 0;
            if (event.accepted)
                searchField.clear();
        }

        Behavior on bg.border.color {
            CAnim {}
        }

        Binding {
            target: root.nState
            property: "searchOpen"
            value: searchField.text.length > 0
        }
    }

    NavLocations {
        id: locations
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.topMargin: -topMargin
        Layout.bottomMargin: -bottomMargin
        nState: root.nState
        query: searchField.text
        keyboardActive: searchField.activeFocus
    }
}
