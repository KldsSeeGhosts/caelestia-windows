import QtQuick
import QtQuick.Controls
import Caelestia.Config
import qs.components
import qs.services

// One range of a provider's spend as a tile: the range over its figure. The
// tile fills with primary while its breakdown is open, and reports hover and
// activation, by pointer or keyboard, so the drawer can open the breakdown.
AbstractButton {
    id: root
    objectName: "quotaSpendTile"

    property string label: ""
    property string value: ""
    property string family: ""
    property bool hasDetail: true
    // True while this tile's breakdown is open.
    property bool lit: false
    readonly property Item figure: root

    signal detailHover(Item anchor, bool active)
    signal detailClicked(Item anchor)

    implicitHeight: 64
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    padding: 12
    Accessible.role: Accessible.Button
    Accessible.name: [label, value].filter(s => s).join(", ")
    onHoveredChanged: if (hasDetail) root.detailHover(root, hovered)
    onClicked: if (hasDetail) root.detailClicked(root)
    Keys.onReturnPressed: root.click()
    Keys.onEnterPressed: root.click()

    background: Rectangle {
        radius: Tokens.rounding.large
        color: root.lit ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3surface
        border.width: root.visualFocus ? 2 : 0
        border.color: root.lit ? Colours.paletteFor(Config.screen).m3onPrimary : Colours.paletteFor(Config.screen).m3primary
        Behavior on color {
            CAnim {}
        }
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: root.lit ? Colours.paletteFor(Config.screen).m3onPrimary : Colours.paletteFor(Config.screen).m3onSurface
            opacity: root.down ? 0.1 : root.hovered && !root.lit ? 0.08 : 0
            Behavior on opacity {
                Anim {}
            }
        }
    }

    contentItem: Column {
        spacing: 2
        StyledText {
            objectName: "quotaSpendLabel"
            width: parent.width
            text: root.label
            elide: Text.ElideRight
            color: root.lit ? Colours.paletteFor(Config.screen).m3onPrimary : Colours.paletteFor(Config.screen).m3onSurfaceVariant
            font.family: root.family
            font.pixelSize: 12
        }
        StyledText {
            objectName: "quotaSpendValue"
            width: parent.width
            text: root.value
            elide: Text.ElideRight
            color: root.lit ? Colours.paletteFor(Config.screen).m3onPrimary : Colours.paletteFor(Config.screen).m3onSurface
            font.family: root.family
            font.pixelSize: 16
            font.weight: Font.Medium
            font.features: ({"tnum": 1})
        }
    }
}
