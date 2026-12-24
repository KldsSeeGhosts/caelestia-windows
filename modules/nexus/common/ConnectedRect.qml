import QtQuick
import Caelestia.Config
import qs.components
import qs.services

StyledRect {
    property bool first
    property bool last
    // Windows port: extra words for Nexus settings search, read from the
    // source by windows/scripts/nexus-search-index.js. Its presence also
    // marks a settings row when search reveals one.
    property string searchKeywords

    color: Colours.tPaletteFor(Config.screen).m3surfaceContainer
    topLeftRadius: first ? Tokens.rounding.extraLarge : Tokens.rounding.extraSmall
    topRightRadius: first ? Tokens.rounding.extraLarge : Tokens.rounding.extraSmall
    bottomLeftRadius: last ? Tokens.rounding.extraLarge : Tokens.rounding.extraSmall
    bottomRightRadius: last ? Tokens.rounding.extraLarge : Tokens.rounding.extraSmall
}
