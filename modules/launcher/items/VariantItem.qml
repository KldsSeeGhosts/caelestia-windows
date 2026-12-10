import QtQuick
import Caelestia.Config
import qs.components
import qs.services
import qs.modules.launcher.services

Item {
    id: root

    required property M3Variants.Variant modelData
    required property int index
    required property var list

    implicitHeight: Tokens.sizes.launcher.itemHeight

    anchors.left: parent?.left
    anchors.right: parent?.right

    // Windows port: expose the variant row to screen readers.
    Accessible.role: Accessible.ListItem
    Accessible.selectable: true
    Accessible.selected: root.ListView.isCurrentItem
    Accessible.name: {
        const name = root.modelData?.name ?? "";
        const description = root.modelData?.description ?? "";
        return description ? name + ", " + description : name;
    }

    StateLayer {
        radius: Tokens.rounding.large
        // Route through the list so a row left over from the previous mode
        // during a transition cannot run its handler (#198).
        onClicked: {
            if (typeof root.list?.activateIndex === "function")
                root.list.activateIndex(root.index, "normal");
            else
                root.modelData?.onClicked(root.list);
        }
    }

    Item {
        anchors.fill: parent
        anchors.leftMargin: Tokens.padding.medium
        anchors.rightMargin: Tokens.padding.medium
        anchors.margins: Tokens.padding.small

        MaterialIcon {
            id: icon

            text: root.modelData?.icon ?? ""
            fontStyle: Tokens.font.icon.extraLarge

            anchors.verticalCenter: parent.verticalCenter
        }

        Column {
            anchors.left: icon.right
            anchors.leftMargin: Tokens.spacing.large
            anchors.verticalCenter: icon.verticalCenter

            width: parent.width - icon.width - anchors.leftMargin - (current.active ? current.width + Tokens.spacing.medium : 0)
            spacing: 0

            StyledText {
                text: root.modelData?.name ?? ""
                font: Tokens.font.body.medium
            }

            StyledText {
                text: root.modelData?.description ?? ""
                font: Tokens.font.body.small
                color: Colours.paletteFor(Config.screen).m3outline

                elide: Text.ElideRight
                anchors.left: parent.left
                anchors.right: parent.right
            }
        }

        Loader {
            id: current

            asynchronous: true
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter

            active: root.modelData?.variant === Schemes.currentVariant

            sourceComponent: MaterialIcon {
                text: "check"
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                fontStyle: Tokens.font.icon.large
            }
        }
    }
}
