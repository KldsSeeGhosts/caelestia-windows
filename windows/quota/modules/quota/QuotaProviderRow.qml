pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Caelestia.Config
import qs.components
import qs.services
import "QuotaLogic.js" as Logic

// A provider group's compact ~32 dp header in Accounts view: an untinted 20 dp
// brand mark directly on the group surface and 15 dp semibold provider name on
// the left, with hover/focus access to the best-per-window provider summary, and
// a small "Spend ›" toggle on the right only when spend details exist. Toggling
// spend never hides accounts.
Item {
    id: root
    objectName: "quotaProviderRow"

    // QuotaLogic.providerSummary
    required property var summary
    required property double nowMs
    property string label: ""
    property string provider: ""
    property int accountCount: 1
    property var logoSources: []
    property url logo
    property url logoAlt
    property bool hasSpend: false
    property bool spendOpen: false
    property string family: ""
    property Item boundsItem: root

    signal spendToggled()
    signal controlFocused(Item control)

    readonly property color muted: Colours.paletteFor(Config.screen).m3onSurfaceVariant
    readonly property string summaryTooltip: {
        const cols = summary?.columns ?? [];
        if (cols.length === 0)
            return "";
        const prefix = accountCount > 1 ? qsTr("Best across %1 accounts").arg(accountCount) : qsTr("Best available");
        const shorts = cols.map(c => Logic.shortTitle(c));
        const parts = cols.map((c, idx) => {
            const shortName = shorts[idx];
            const collides = shorts.indexOf(shortName) !== shorts.lastIndexOf(shortName);
            const name = collides ? c.title : shortName;
            if (c.remaining === null)
                return qsTr("%1: not reported").arg(name);
            const pct = Math.round(c.remaining * 100);
            const reset = Logic.resetShort(c.resetsAt, root.nowMs);
            return reset ? qsTr("%1: %2% (%3)").arg(name).arg(pct).arg(reset) : qsTr("%1: %2%").arg(name).arg(pct);
        });
        return prefix + " · " + parts.join(" · ");
    }
    readonly property string summarySpoken: {
        const cols = summary?.columns ?? [];
        if (cols.length === 0)
            return qsTr("no reported limits");
        const prefix = accountCount > 1 ? qsTr("best across %1 accounts").arg(accountCount) : qsTr("best available");
        const parts = cols.map(c => {
            if (c.remaining === null)
                return qsTr("%1 not reported").arg(c.title);
            const reset = Logic.resetShort(c.resetsAt, root.nowMs);
            return qsTr("%1 %2 percent left").arg(c.title).arg(Math.round(c.remaining * 100))
                + (reset ? ", " + qsTr("resets in %1").arg(Logic.resetSpoken(c.resetsAt, root.nowMs)) : "");
        });
        return prefix + ", " + parts.join(", ");
    }

    implicitHeight: 34
    height: implicitHeight

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 8

        // Non-obstructive provider heading: focusable and hoverable to expose
        // the best-per-window provider summary without duplicating an account row.
        Item {
            id: heading
            objectName: "quotaProviderHeading"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredHeight: 28
            Layout.alignment: Qt.AlignVCenter
            activeFocusOnTab: true
            focus: false
            Accessible.role: Accessible.Heading
            Accessible.name: [root.label, root.summarySpoken].filter(s => s).join(", ")
            onActiveFocusChanged: if (activeFocus) root.controlFocused(heading)

            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: -4
                anchors.rightMargin: -4
                radius: Tokens.rounding.small
                color: "transparent"
                border.width: heading.activeFocus ? 2 : 0
                border.color: Colours.paletteFor(Config.screen).m3primary
            }

            RowLayout {
                anchors.fill: parent
                spacing: 8

                QuotaLogo {
                    objectName: "quotaProviderLogo"
                    Layout.preferredWidth: 20
                    Layout.preferredHeight: 20
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: 20
                    implicitHeight: 20
                    tinted: false
                    sources: root.logoSources
                    source: root.logo
                    altSource: root.logoAlt
                    fallback: root.label
                    family: root.family
                    textColour: Colours.paletteFor(Config.screen).m3onSurface
                }

                StyledText {
                    id: providerNameText
                    objectName: "quotaProviderName"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignVCenter
                    text: root.label
                    elide: Text.ElideRight
                    color: Colours.paletteFor(Config.screen).m3onSurface
                    font.family: root.family
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                }
            }

            HoverHandler { id: headingHover }
            QuotaToolTip {
                objectName: "quotaProviderSummaryTip"
                visible: (headingHover.hovered || heading.activeFocus) && root.summaryTooltip !== ""
                text: root.summaryTooltip
                boundsItem: root.boundsItem
                family: root.family
            }
        }

        AbstractButton {
            id: spendButton
            objectName: "quotaSpendToggle"
            visible: root.hasSpend
            Layout.alignment: Qt.AlignVCenter
            implicitHeight: 26
            implicitWidth: spendContent.implicitWidth + 12
            hoverEnabled: true
            focusPolicy: Qt.StrongFocus
            activeFocusOnTab: root.hasSpend
            padding: 0
            leftPadding: 6
            rightPadding: 4
            Accessible.role: Accessible.Button
            Accessible.name: qsTr("%1 spend, %2").arg(root.label).arg(root.spendOpen ? qsTr("expanded") : qsTr("collapsed"))
            onClicked: root.spendToggled()
            onActiveFocusChanged: if (activeFocus) root.controlFocused(spendButton)
            Keys.onReturnPressed: spendButton.click()
            Keys.onEnterPressed: spendButton.click()

            background: Rectangle {
                radius: height / 2
                color: root.spendOpen
                    ? Qt.alpha(Colours.paletteFor(Config.screen).m3primary, Colours.light ? 0.12 : 0.16)
                    : Qt.alpha(Colours.paletteFor(Config.screen).m3onSurface, spendButton.down ? 0.10 : spendButton.hovered ? 0.07 : 0)
                border.width: spendButton.visualFocus ? 2 : 0
                border.color: Colours.paletteFor(Config.screen).m3primary
            }

            contentItem: Row {
                id: spendContent
                spacing: 2
                StyledText {
                    objectName: "quotaSpendToggleLabel"
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Spend")
                    color: root.spendOpen ? Colours.paletteFor(Config.screen).m3primary : root.muted
                    font.family: root.family
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }
                MaterialIcon {
                    objectName: "quotaSpendChevron"
                    anchors.verticalCenter: parent.verticalCenter
                    text: "chevron_right"
                    rotation: root.spendOpen ? 90 : 0
                    color: root.spendOpen ? Colours.paletteFor(Config.screen).m3primary : root.muted
                    fontStyle: Tokens.font.icon.builders.small.scale(0.8).build()
                    Accessible.ignored: true
                    Behavior on rotation {
                        Anim {
                            type: Anim.DefaultSpatial
                        }
                    }
                }
            }
        }
    }
}
