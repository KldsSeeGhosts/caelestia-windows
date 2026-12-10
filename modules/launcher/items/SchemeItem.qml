import QtQuick
import Caelestia.Config
import qs.components
import qs.services
import qs.modules.launcher.services

Item {
    id: root

    required property Schemes.Scheme modelData
    required property int index
    required property var list

    implicitHeight: Tokens.sizes.launcher.itemHeight

    anchors.left: parent?.left
    anchors.right: parent?.right

    // Windows port: expose the scheme row to screen readers.
    Accessible.role: Accessible.ListItem
    Accessible.selectable: true
    Accessible.selected: root.ListView.isCurrentItem
    Accessible.name: [root.modelData?.name ?? "", root.modelData?.flavour ?? ""].filter(part => part.length > 0).join(" ")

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

        StyledRect {
            id: preview

            anchors.verticalCenter: parent.verticalCenter

            border.width: 1
            border.color: Qt.alpha(`#${root.modelData?.colours?.outline}`, 0.5)

            color: `#${root.modelData?.colours?.surface}`
            radius: Tokens.rounding.full
            implicitWidth: parent.height * 0.8
            implicitHeight: parent.height * 0.8

            Item {
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.right: parent.right

                implicitWidth: parent.implicitWidth / 2
                clip: true

                StyledRect {
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right

                    implicitWidth: preview.implicitWidth
                    color: `#${root.modelData?.colours?.primary}`
                    radius: Tokens.rounding.full
                }
            }
        }

        Column {
            anchors.left: preview.right
            anchors.leftMargin: Tokens.spacing.medium
            anchors.verticalCenter: parent.verticalCenter

            width: parent.width - preview.width - anchors.leftMargin - (current.active ? current.width + Tokens.spacing.medium : 0)
            spacing: 0

            StyledText {
                text: root.modelData?.flavour ?? ""
                font: Tokens.font.body.medium
            }

            StyledText {
                text: root.modelData?.name ?? ""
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

            active: `${root.modelData?.name} ${root.modelData?.flavour}` === Schemes.currentScheme

            sourceComponent: MaterialIcon {
                text: "check"
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                fontStyle: Tokens.font.icon.large
            }
        }
    }
}
