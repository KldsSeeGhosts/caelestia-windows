pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.modules.nexus.common
import qs.services

ConnectedRect {
    id: root

    required property string ruleKey
    required property var settings
    signal saved(value: var)

    readonly property bool including: ruleKey === "include"
    readonly property string label: including ? Tr.tr("Include") : Tr.tr("Exclude")
    // Materialize QVariantList before testing its type. Never replace a malformed list.
    readonly property var profile: settings === undefined ? {} : JSON.parse(JSON.stringify(settings))
    readonly property var raw: profile?.[ruleKey]
    readonly property bool writable: profile !== null && typeof profile === "object" && !Array.isArray(profile)
        && (raw === undefined || typeof raw === "string" || Array.isArray(raw))
    readonly property var entries: typeof raw === "string" ? (raw ? raw.split(";") : []) : Array.isArray(raw) ? raw : []
    readonly property var apps: entries.map((value, index) => ({ index, name: literal(value) })).filter(row => row.name)
    readonly property int customCount: entries.filter(value => !literal(value)
        && (typeof value !== "string" || value.trim())).length
    property int editing: -1
    property bool attempted: false
    readonly property string candidate: literal(field.text)
    readonly property bool duplicate: candidate !== "" && apps.some(row =>
        row.index !== editing && identity(row.name) === identity(candidate))

    objectName: ruleKey + "Rules"
    Layout.fillWidth: true
    implicitHeight: content.implicitHeight + Tokens.padding.medium * 2
    // An unrelated option write also replaces the containing QVariantMap.
    readonly property string revision: JSON.stringify(raw) ?? ""
    onRevisionChanged: if (editing >= 0) resetDraft()

    // Plain names also match app IDs and classes. Only exe: narrows the match
    // to the owning executable. Leave wildcard and other selector syntax alone.
    function literal(value): string {
        if (typeof value !== "string" || /[\x00-\x1f;*?[\]<>|"/\\]/.test(value))
            return "";
        const text = value.trim();
        const exe = /^exe:/i.test(text);
        const name = exe ? text.slice(4).trim() : text;
        if (!name || name.includes(":") || /^\.+$/.test(name))
            return "";
        return exe ? "exe:" + name : name;
    }

    function identity(name): string {
        const key = name.toLowerCase();
        return key.startsWith("exe:") ? key.replace(/\.exe$/, "") : key;
    }

    function resetDraft(): void {
        editing = -1;
        attempted = false;
        field.clear();
    }

    function commit(removeIndex = -1): void {
        if (!writable)
            return;
        const next = entries.slice();
        if (removeIndex >= 0) {
            if (!literal(next[removeIndex]))
                return;
            next.splice(removeIndex, 1);
        } else {
            attempted = true;
            if (!candidate || duplicate) {
                field.forceActiveFocus();
                return;
            }
            next[editing < 0 ? next.length : editing] = candidate;
        }
        resetDraft();
        saved(typeof raw === "string" ? next.join(";") : next);
        field.forceActiveFocus();
    }

    component ActionButton: Controls.Button {
        id: button

        font: Tokens.font.body.small
        implicitHeight: 34
        horizontalPadding: Tokens.padding.small
        contentItem: StyledText {
            text: button.text
            font: button.font
            color: button.down ? Colours.paletteFor(Config.screen).m3onSurface : Colours.paletteFor(Config.screen).m3primary
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
        background: Rectangle {
            radius: Tokens.rounding.medium
            color: button.hovered || button.down ? Colours.paletteFor(Config.screen).m3secondaryContainer : Colours.paletteFor(Config.screen).m3surface
            border.color: Colours.paletteFor(Config.screen).m3primary
            border.width: button.visualFocus ? 2 : 0
        }
    }

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Tokens.padding.medium
        spacing: Tokens.spacing.small

        StyledText {
            Layout.fillWidth: true
            text: root.label
            font: Tokens.font.body.medium
            color: Colours.paletteFor(Config.screen).m3onSurface
        }
        StyledText {
            Layout.fillWidth: true
            font: Tokens.font.body.small
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            wrapMode: Text.WordWrap
            text: root.including ? Tr.tr("Interactive tiling needs at least one included app.")
                                 : Tr.tr("Exclusions and floating rules override inclusions.")
        }
        Repeater {
            model: root.apps

            RowLayout {
                id: row

                required property var modelData
                Layout.fillWidth: true
                spacing: Tokens.spacing.small

                StyledText {
                    Layout.fillWidth: true
                    text: row.modelData.name
                    textFormat: Text.PlainText
                    font: Tokens.font.body.small
                    wrapMode: Text.WrapAnywhere
                }
                ActionButton {
                    objectName: root.ruleKey + "Edit" + row.modelData.index
                    text: Tr.tr("Edit")
                    Accessible.name: text + " " + root.label + " " + row.modelData.name
                    onClicked: {
                        root.editing = row.modelData.index;
                        root.attempted = false;
                        field.text = row.modelData.name;
                        field.forceActiveFocus();
                        field.selectAll();
                    }
                }
                ActionButton {
                    objectName: root.ruleKey + "Remove" + row.modelData.index
                    text: Tr.tr("Remove")
                    Accessible.name: text + " " + root.label + " " + row.modelData.name
                    onClicked: root.commit(row.modelData.index)
                }
            }
        }
        StyledText {
            Layout.fillWidth: true
            visible: !root.writable || root.customCount > 0
            text: root.writable ? Tr.tr("Custom entries in shell.json: %1").arg(root.customCount)
                                : Tr.tr("Repair this rule list in shell.json before editing.")
            wrapMode: Text.WordWrap
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            font: Tokens.font.body.small
        }
        RowLayout {
            Layout.fillWidth: true
            visible: root.writable
            spacing: Tokens.spacing.small

            Controls.TextField {
                id: field

                objectName: root.ruleKey + "Input"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: 36
                padding: Tokens.padding.small
                font: Tokens.font.body.small
                color: Colours.paletteFor(Config.screen).m3onSurface
                placeholderTextColor: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                placeholderText: Tr.tr("App ID or exe:notepad.exe")
                Accessible.name: root.label + " " + placeholderText
                Accessible.description: error.visible ? error.text : ""
                onAccepted: root.commit()
                Keys.onEscapePressed: root.resetDraft()
                background: Rectangle {
                    radius: Tokens.rounding.small
                    color: Colours.paletteFor(Config.screen).m3surface
                    border.color: field.activeFocus ? Colours.paletteFor(Config.screen).m3primary : Colours.paletteFor(Config.screen).m3outline
                    border.width: field.activeFocus ? 2 : 1
                }
            }
            ActionButton {
                objectName: root.ruleKey + "Submit"
                text: root.editing < 0 ? Tr.tr("Add") : Tr.tr("Save")
                Accessible.name: text + " " + root.label
                onClicked: root.commit()
            }
            ActionButton {
                visible: root.editing >= 0
                text: Tr.tr("Cancel")
                onClicked: {
                    root.resetDraft();
                    field.forceActiveFocus();
                }
            }
        }
        StyledText {
            id: error

            Layout.fillWidth: true
            visible: root.writable && root.attempted && (!root.candidate || root.duplicate)
            text: root.duplicate ? Tr.tr("This rule already exists.")
                                 : Tr.tr("Enter one app ID or exe:filename without paths or wildcards.")
            wrapMode: Text.WordWrap
            color: Colours.paletteFor(Config.screen).m3error
            font: Tokens.font.body.small
        }
    }
}
