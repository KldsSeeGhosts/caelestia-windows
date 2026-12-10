import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Caelestia.Config
import qs.components
import qs.services

// A labelled figure as a 40 dp tonal pill: the label on the left, the figure
// in a chip on the right (its severity colour when it warns) and a chevron
// when it has a detail. A row with a detail reports hover and activation, by
// pointer or keyboard, so the drawer can open the detail at the chip.
AbstractButton {
    id: root
    objectName: "quotaValueRow"

    property string label: ""
    property string value: ""
    property string detail: ""
    property string family: ""
    // A Material symbol before the label, or "".
    property string glyph: ""
    property string severity: "normal"
    property bool hasDetail: false
    // True while this row's detail is open.
    property bool lit: false
    readonly property Item figure: chip

    signal detailHover(Item anchor, bool active)
    signal detailClicked(Item anchor)

    implicitHeight: 40
    height: 40
    hoverEnabled: true
    focusPolicy: hasDetail ? Qt.StrongFocus : Qt.NoFocus
    activeFocusOnTab: hasDetail
    padding: 0
    leftPadding: 14
    rightPadding: hasDetail ? 8 : 6
    Accessible.role: hasDetail ? Accessible.Button : Accessible.StaticText
    Accessible.name: [label, value, detail].filter(s => s).join(", ")
    onHoveredChanged: if (hasDetail) root.detailHover(chip, hovered)
    onClicked: if (hasDetail) root.detailClicked(chip)
    Keys.onReturnPressed: root.click()
    Keys.onEnterPressed: root.click()

    background: Rectangle {
        radius: height / 2
        color: Colours.paletteFor(Config.screen).m3surfaceContainerHighest
        border.width: root.visualFocus ? 2 : 0
        border.color: Colours.paletteFor(Config.screen).m3primary
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: Colours.paletteFor(Config.screen).m3onSurface
            opacity: root.hasDetail ? (root.down ? 0.1 : root.hovered || root.lit ? 0.08 : 0) : 0
            Behavior on opacity {
                Anim {}
            }
        }
    }

    contentItem: RowLayout {
        spacing: 8
        MaterialIcon {
            visible: root.glyph !== ""
            text: root.glyph
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            fontStyle: Tokens.font.icon.builders.small.scale(0.85).build()
            Accessible.ignored: true
        }
        StyledText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.label
            elide: Text.ElideRight
            color: Colours.paletteFor(Config.screen).m3onSurface
            font.family: root.family
            font.pixelSize: 13
            font.weight: Font.Medium
        }
        Rectangle {
            id: chip
            objectName: "quotaValueChip"
            readonly property color ink: root.severity === "critical" ? Colours.paletteFor(Config.screen).m3error
                : root.severity === "warning" ? Colours.paletteFor(Config.screen).m3tertiary : Colours.paletteFor(Config.screen).m3onPrimaryContainer
            Layout.maximumWidth: root.width * 0.6
            implicitWidth: figureText.implicitWidth + 20
            implicitHeight: 26
            radius: height / 2
            color: root.severity === "normal" ? Colours.paletteFor(Config.screen).m3primaryContainer : Qt.alpha(ink, 0.16)
            StyledText {
                id: figureText
                objectName: "quotaValue"
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: root.detail ? root.value + " · " + root.detail : root.value
                elide: Text.ElideLeft
                color: chip.ink
                font.family: root.family
                font.pixelSize: 12
                font.weight: Font.Medium
                font.features: ({"tnum": 1})
            }
        }
        MaterialIcon {
            visible: root.hasDetail
            text: "chevron_right"
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            fontStyle: Tokens.font.icon.builders.small.build()
            Accessible.ignored: true
        }
    }
}
