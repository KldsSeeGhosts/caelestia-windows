pragma ComponentBehavior: Bound

import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import qs.modules.nexus.common

PageBase {
    id: root

    title: Tr.tr("Active window")
    isSubPage: true

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.extraSmall / 2

        ToggleRow {
            first: true
            last: true
            text: Tr.tr("Show app previews on hover")
            subtext: Tr.tr("Right-click an app to pin its preview")
            checked: Config.bar.popouts.activeWindow && Config.bar.activeWindow.showOnHover
            onToggled: {
                // Bar.handleHover requires both keys. Right-click is independent.
                const show = checked;
                GlobalConfig.bar.activeWindow.showOnHover = show;
                if (show)
                    GlobalConfig.bar.popouts.activeWindow = true;
            }
        }
    }
}
