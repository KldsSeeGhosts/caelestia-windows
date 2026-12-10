import QtQuick
import Caelestia.Config
import qs.components
import qs.services

ButtonBase {
    id: root

    property alias text: label.text
    readonly property alias label: label

    horizontalPadding: Tokens.padding.medium
    verticalPadding: Tokens.padding.small

    activeColour: type === TextButton.Filled ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3secondary
    inactiveColour: {
        if (!isToggle && type === TextButton.Filled)
            return Colours.paletteFor(Config.screen).m3primary;
        return type === TextButton.Filled ? Colours.tPaletteFor(Config.screen).m3surfaceContainer : Colours.paletteFor(Config.screen).m3secondaryContainer;
    }
    activeOnColour: {
        if (type === TextButton.Text)
            return Colours.paletteFor(Config.screen).m3primary;
        return type === TextButton.Filled ? Colours.paletteFor(Config.screen).m3onPrimary : Colours.paletteFor(Config.screen).m3onSecondary;
    }
    inactiveOnColour: {
        if (!isToggle && type === TextButton.Filled)
            return Colours.paletteFor(Config.screen).m3onPrimary;
        if (type === TextButton.Text)
            return Colours.paletteFor(Config.screen).m3primary;
        return type === TextButton.Filled ? Colours.paletteFor(Config.screen).m3onSurface : Colours.paletteFor(Config.screen).m3onSecondaryContainer;
    }

    implicitWidth: label.implicitWidth + horizontalPadding * 2
    implicitHeight: label.implicitHeight + verticalPadding * 2

    StyledText {
        id: label

        anchors.centerIn: parent
        color: root.onColour
        font: root.font
    }
}
