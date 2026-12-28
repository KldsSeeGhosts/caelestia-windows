import QtQuick
import Quickshell
import Quickshell.Widgets
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.services
import qs.modules.launcher.services
import "../../utils/FileUrls.js" as FileUrls
import "SearchLogic.js" as Logic

// Details of the selected unified search row. File details arrive from a
// worker; a file that is only in the cloud is never downloaded for a preview.
StyledRect {
    id: root

    required property var row

    // The inspected path and its details, so late replies show nothing.
    property string detailsPath: ""
    property var details: ({})
    readonly property bool isFile: row?.kind === "file"
    readonly property string path: isFile ? row.path : ""
    readonly property var fileDetails: isFile && detailsPath === path ? details : ({})

    readonly property string imageSource: {
        if (row?.kind === "clip")
            return row.clip.previewImage ?? "";
        return isFile && fileDetails.local === true && Logic.isPreviewImage(row.name) && fileDetails.size < 80 * 1024 * 1024
            ? FileUrls.fromLocalPath(path.replace(/\\/g, "/")) : "";
    }
    readonly property string excerpt: row?.kind === "clip" ? (row.clip.fullText ?? "").slice(0, 2000) : fileDetails.text ?? ""

    function formatDate(ms: real): string {
        return ms > 0 ? new Date(ms).toLocaleString(Qt.locale(), Locale.ShortFormat) : "";
    }

    function kindText(): string {
        switch (row?.kind) {
        case "app":
            return Tr.tr("App");
        case "window":
            return Tr.tr("Window");
        case "command":
            return Tr.tr("Command");
        case "answer":
            return Tr.tr("Calculation");
        case "clip":
            return Tr.tr("Clipboard");
        case "file":
            if (row.isDir)
                return Tr.tr("Folder");
            return Logic.extension(row.name) ? Tr.tr("%1 file").arg(Logic.extension(row.name).toUpperCase()) : Tr.tr("File");
        default:
            return "";
        }
    }

    readonly property var facts: {
        if (!row)
            return [];
        const size = Logic.formatSize(fileDetails.size ?? row.size ?? -1);
        return [
            [Tr.tr("Kind"), kindText()],
            [Tr.tr("Size"), isFile && !row.isDir ? size : ""],
            [Tr.tr("Modified"), isFile ? formatDate(fileDetails.modified ?? row.modified ?? 0) : ""],
            [Tr.tr("Created"), isFile ? formatDate(fileDetails.created ?? 0) : ""],
            [Tr.tr("Copied"), row.kind === "clip" ? row.clip.timestampLabel : ""],
            [Tr.tr("Where"), isFile ? row.folder : ""],
            [Tr.tr("Status"), isFile && fileDetails.local === false ? Tr.tr("Online only") : ""]
        ].filter(fact => fact[1]);
    }

    onPathChanged: {
        if (path)
            inspectTimer.restart();
    }

    color: Colours.tPaletteFor(Config.screen).m3surfaceContainer
    radius: Tokens.rounding.largeIncreased
    clip: true

    // Moving through the list quickly should not read every file on the way.
    Timer {
        id: inspectTimer

        interval: 60
        onTriggered: LauncherSearch.inspect(root.path)
    }

    Connections {
        target: LauncherSearch

        function onInspected(path, details): void {
            root.details = details;
            root.detailsPath = path;
        }
    }

    StyledRect {
        id: stage

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Tokens.padding.medium
        implicitHeight: Math.round(root.height * 0.42)
        color: Colours.tPaletteFor(Config.screen).m3surfaceContainerHighest
        radius: Tokens.rounding.large
        clip: true

        Image {
            id: image

            anchors.fill: parent
            anchors.margins: Tokens.padding.small
            visible: status === Image.Ready
            source: root.imageSource
            asynchronous: true
            cache: false
            fillMode: Image.PreserveAspectFit
            sourceSize.width: 640
            sourceSize.height: 640
        }

        StyledText {
            anchors.fill: parent
            anchors.margins: Tokens.padding.medium
            visible: !image.visible && root.excerpt.length > 0
            text: root.excerpt
            textFormat: Text.PlainText
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            font: Tokens.font.mono.small
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
        }

        IconImage {
            anchors.centerIn: parent
            visible: root.row?.kind === "app"
            asynchronous: true
            source: visible ? Quickshell.iconPath(root.row.entry?.icon, "image-missing") : ""
            // Fixed, so the icon is not loaded again at every size while the view grows.
            implicitSize: Tokens.sizes.launcher.itemHeight * 1.6
        }

        MaterialIcon {
            anchors.centerIn: parent
            visible: root.row !== null && root.row.kind !== "app" && !image.visible && root.excerpt.length === 0
            text: root.row?.icon ?? ""
            color: Colours.paletteFor(Config.screen).m3primary
            fontStyle: Tokens.font.icon.builders.extraLarge.scale(1.8).build()
        }
    }

    StyledText {
        id: title

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: stage.bottom
        anchors.margins: Tokens.padding.large
        text: root.row?.name ?? ""
        textFormat: Text.PlainText
        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        maximumLineCount: 2
        elide: Text.ElideRight
        font: Tokens.font.body.large
    }

    Column {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: title.bottom
        anchors.margins: Tokens.padding.large
        anchors.topMargin: Tokens.spacing.medium
        spacing: Tokens.spacing.small

        Repeater {
            model: root.facts

            Item {
                id: fact

                required property var modelData

                width: parent?.width ?? 0
                implicitHeight: label.implicitHeight

                StyledText {
                    id: label

                    text: fact.modelData[0]
                    font: Tokens.font.body.small
                    color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
                }

                StyledText {
                    anchors.left: label.right
                    anchors.leftMargin: Tokens.spacing.large
                    anchors.right: parent.right
                    horizontalAlignment: Text.AlignRight
                    text: fact.modelData[1]
                    textFormat: Text.PlainText
                    font: Tokens.font.body.small
                    elide: Text.ElideMiddle
                }
            }
        }
    }
}
