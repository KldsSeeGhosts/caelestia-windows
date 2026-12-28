import QtQuick
import Caelestia.Config
import qs.components
import qs.services
import "../SearchLogic.js" as Logic

// One unified search row for everything except applications, which keep
// AppItem and its Windows actions.
Item {
    id: root

    required property var row
    required property string query
    required property bool current

    signal activated
    signal menuRequested

    anchors.left: parent?.left
    anchors.right: parent?.right
    implicitHeight: Tokens.sizes.launcher.itemHeight

    Accessible.role: Accessible.ListItem
    Accessible.selectable: true
    Accessible.selected: root.current
    Accessible.name: [root.row?.name, root.row?.detail, root.row?.trailing].filter(Boolean).join(", ")

    StateLayer {
        radius: Tokens.rounding.large
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: event => {
            if (event.button === Qt.RightButton)
                root.menuRequested();
            else
                root.activated();
        }
    }

    StyledRect {
        id: tile

        anchors.left: parent.left
        anchors.leftMargin: Tokens.padding.medium
        anchors.verticalCenter: parent.verticalCenter
        implicitWidth: implicitHeight
        implicitHeight: root.height * 0.66
        radius: Tokens.rounding.medium
        color: Colours.paletteFor(Config.screen).m3secondaryContainer

        MaterialIcon {
            anchors.centerIn: parent
            text: root.row?.icon ?? ""
            color: Colours.paletteFor(Config.screen).m3onSecondaryContainer
            fontStyle: Tokens.font.icon.medium
        }
    }

    Column {
        anchors.left: tile.right
        anchors.leftMargin: Tokens.spacing.medium
        anchors.right: trailing.left
        anchors.rightMargin: trailing.text ? Tokens.spacing.medium : 0
        anchors.verticalCenter: parent.verticalCenter

        StyledText {
            width: parent.width
            textFormat: Text.StyledText
            text: Logic.highlight(root.row?.name ?? "", root.query, String(Colours.paletteFor(Config.screen).m3primary))
            font: Tokens.font.body.medium
            elide: Text.ElideRight
            maximumLineCount: 1
        }

        StyledText {
            width: parent.width
            visible: text.length > 0
            textFormat: Text.PlainText
            text: root.row?.detail ?? ""
            font: Tokens.font.body.small
            color: Colours.paletteFor(Config.screen).m3outline
            // The end of a folder path says more than its drive.
            elide: root.row?.kind === "file" ? Text.ElideMiddle : Text.ElideRight
            maximumLineCount: 1
        }
    }

    StyledText {
        id: trailing

        anchors.right: parent.right
        anchors.rightMargin: Tokens.padding.medium
        anchors.verticalCenter: parent.verticalCenter
        text: root.row?.trailing ?? ""
        font: Tokens.font.body.small
        color: Colours.paletteFor(Config.screen).m3outline
    }
}
