pragma ComponentBehavior: Bound

import QtQuick
import Caelestia.Config
import qs.components
import qs.services

// A small popover list: a heading over rows of a name, a figure and an
// optional note. Shows a pooled limit account by account, and total spend.
//
// detail: { title, rows: [{ name, value, note, severity }] }
Item {
    id: root
    objectName: "quotaFigures"

    property var detail: null
    property string family: Tokens.font.body.small.family
    readonly property var rows: detail?.rows ?? []
    readonly property bool hasNotes: rows.some(r => r.note)

    implicitWidth: 230
    implicitHeight: 12 + 18 + rows.length * 24 + 8

    StyledText {
        objectName: "quotaFiguresTitle"
        x: 14
        y: 10
        width: root.width - 28
        text: root.detail?.title ?? ""
        elide: Text.ElideRight
        color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
        font.family: root.family
        font.pixelSize: 11
        font.weight: Font.Medium
    }
    Repeater {
        model: root.rows.length
        delegate: Item {
            id: row
            required property int index
            readonly property var entry: root.rows[index] ?? ({})
            objectName: "quotaFiguresRow"
            x: 14
            y: 30 + index * 24
            width: root.width - 28
            height: 24
            Accessible.role: Accessible.StaticText
            Accessible.name: [entry.name, entry.value, entry.note].filter(s => s).join(", ")

            StyledText {
                anchors.left: parent.left
                anchors.right: value.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: row.entry.name ?? ""
                elide: Text.ElideMiddle
                color: Colours.paletteFor(Config.screen).m3onSurface
                font.family: root.family
                font.pixelSize: 13
            }
            StyledText {
                id: value
                anchors.right: note.left
                anchors.verticalCenter: parent.verticalCenter
                text: row.entry.value ?? ""
                color: row.entry.severity === "critical" ? Colours.paletteFor(Config.screen).m3error
                    : row.entry.severity === "warning" ? Colours.paletteFor(Config.screen).m3tertiary
                    : Colours.paletteFor(Config.screen).m3onSurface
                font.family: root.family
                font.pixelSize: 13
                font.weight: Font.DemiBold
                font.features: ({"tnum": 1})
            }
            StyledText {
                id: note
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: root.hasNotes ? 58 : 0
                horizontalAlignment: Text.AlignRight
                text: row.entry.note ?? ""
                elide: Text.ElideRight
                color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                font.family: root.family
                font.pixelSize: 12
                font.features: ({"tnum": 1})
            }
        }
    }
}
