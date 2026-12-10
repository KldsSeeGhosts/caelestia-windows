import QtQuick
import Caelestia.Config
import qs.components
import qs.services

ButtonBase {
    id: root

    property alias icon: label.text
    readonly property alias label: label

    font: Tokens.font.icon.medium
    padding: type === IconButton.Text ? Tokens.padding.extraSmall / 2 : Tokens.padding.small

    activeColour: type === IconButton.Filled ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3secondary
    inactiveColour: {
        if (!isToggle && type === IconButton.Filled)
            return Colours.paletteFor(Config.screen).m3primary;
        return type === IconButton.Filled ? Colours.tPaletteFor(Config.screen).m3surfaceContainer : Colours.paletteFor(Config.screen).m3secondaryContainer;
    }
    activeOnColour: type === IconButton.Filled ? Colours.paletteFor(Config.screen).m3onPrimary : type === IconButton.Tonal ? Colours.paletteFor(Config.screen).m3onSecondary : Colours.paletteFor(Config.screen).m3primary
    inactiveOnColour: {
        if (!isToggle && type === IconButton.Filled)
            return Colours.paletteFor(Config.screen).m3onPrimary;
        return type === IconButton.Tonal ? Colours.paletteFor(Config.screen).m3onSecondaryContainer : Colours.paletteFor(Config.screen).m3onSurfaceVariant;
    }

    implicitWidth: implicitHeight
    implicitHeight: {
        // Ensure even size so icon is centered properly
        const h = label.implicitHeight + padding * 2;
        if (h % 2 !== 0)
            return h + 1;
        return h;
    }

    MaterialIcon {
        id: label

        anchors.centerIn: parent
        anchors.verticalCenterOffset: 1 // AHHHHHHH material symbols whyyyy
        color: root.onColour
        fontStyle: root.font
        fill: !root.isToggle || root.internalChecked ? 1 : 0

        Behavior on fill {
            Anim {
                type: Anim.DefaultEffects
            }
        }
    }
}
