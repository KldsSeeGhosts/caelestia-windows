pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia
import Caelestia.Components
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.components.filedialog
import qs.components.wallpaper
import qs.services
import qs.utils
import qs.modules.nexus.common

// Windows adaptation of modules/nexus/pages/wallandstyle/WallpaperSelect.qml.
//
// Upstream imports Caelestia.Models for the FileSystemEntry type and walks
// `Wallpapers.list` sub-directories into category pages. The portable Windows
// build excludes the Models module (AppDb/FileSystemModel need SQL and the
// excluded app store), and the staged Windows Wallpapers facade scans one flat
// directory plus Wallpaper Engine projects. The layout, cards, motion and the
// featured wallpaper are upstream; the entries are plain objects normalized by
// the facade, so the type annotation is dropped and categories are only shown
// when the facade reports one. "Random" calls the facade's own picker instead
// of the Linux `caelestia wallpaper -r` process.
PageBase {
    id: root
    readonly property var previewDisplay: nState?.wallpaperTarget ?? (QsWindow.window as QsWindow)?.screen

    readonly property var localWalls: Wallpapers.list.filter(w => Wallpapers.getCategoryFor(w) === "")
    readonly property var categories: {
        const seen = ({});
        for (const w of Wallpapers.list) {
            const category = Wallpapers.getCategoryFor(w);
            if (category && !seen[category])
                seen[category] = w;
        }
        return Object.values(seen);
    }

    title: Tr.tr("Wallpapers")
    isSubPage: true

    ColumnLayout {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        width: root.cappedWidth
        spacing: Tokens.spacing.small

        ButtonRow {
            Layout.bottomMargin: Tokens.spacing.medium
            Layout.alignment: Qt.AlignHCenter
            spacing: Tokens.spacing.small

            IconTextButton {
                icon: "photo_library"
                text: Tr.tr("Browse")
                font: Tokens.font.body.large
                isRound: true
                shapeMorph: true
                horizontalPadding: Tokens.padding.extraLarge
                verticalPadding: Tokens.padding.medium
                onClicked: {
                    browseDialog.targetScreen = root.nState.wallpaperTarget;
                    browseDialog.open();
                }

                FileDialog {
                    id: browseDialog
                    // Capture before opening the asynchronous native dialog.
                    property var targetScreen: undefined

                    title: Tr.tr("Select an image")
                    filterLabel: Tr.tr("Image files")
                    filters: Images.validImageExtensions
                    nameFilters: [Tr.tr("Image files") + " (*." + Images.validImageExtensions.join(" *.") + ")"]
                    onAccepted: {
                        // The native dialog's accepted() has no path argument.
                        // Convert its QUrl to a native path (UNC included) and
                        // ignore a cancel/empty selection instead of passing
                        // undefined to the facade.
                        if (!selectedFile || String(selectedFile).length === 0)
                            return;
                        const path = CUtils.toLocalFile(selectedFile);
                        if (path.length === 0)
                            return;
                        Wallpapers.setWallpaper(path, targetScreen);
                        root.nState.closeSubPage();
                    }
                }
            }

            IconTextButton {
                icon: "shuffle"
                text: Tr.tr("Random")
                font: Tokens.font.body.large
                isRound: true
                shapeMorph: true
                horizontalPadding: Tokens.padding.extraLarge
                verticalPadding: Tokens.padding.medium
                type: IconTextButton.Tonal
                onClicked: {
                    Wallpapers.setRandom(root.nState.wallpaperTarget);
                    root.nState.closeSubPage();
                }
            }
        }

        WallpaperDisplays {
            Layout.fillWidth: true
            targetScreen: root.nState?.wallpaperTarget
            onTargetSelected: screen => root.nState.wallpaperTarget = screen
        }

        // Windows port: name the folder this page scans and offer the same
        // two actions as the launcher picker. The facade does not watch the
        // directory, so Add wallpaper… refreshes it after a successful copy.
        StyledRect {
            Layout.fillWidth: true
            Layout.bottomMargin: Tokens.spacing.medium
            color: Colours.tPaletteFor(Config.screen).m3surfaceContainer
            radius: Tokens.rounding.extraLarge
            implicitHeight: folderColumn.implicitHeight + Tokens.padding.large * 2

            ColumnLayout {
                id: folderColumn

                anchors.fill: parent
                anchors.margins: Tokens.padding.large
                spacing: Tokens.spacing.medium

                StyledText {
                    text: Tr.tr("Wallpaper folder")
                    font: Tokens.font.title.small
                }

                WallpaperFolder {
                    id: folderActions

                    objectName: "nexusWallpaperFolder"
                    Layout.fillWidth: true
                }
            }
        }

        WallItem {
            id: featured
            objectName: "wallpaperFeatured"
            imgHeight: Math.round(width * 0.3)
            radius: Tokens.rounding.extraLarge
            source: Quickshell.shellPath("assets/wallpaper.webp")
            text: Tr.tr("Featured wallpaper")
            fillLabel: false
            interactivePreview: true
            onPreviewRequested: Wallpapers.requestPreview({path: source}, root.previewDisplay, featured)
            onPreviewEnded: Wallpapers.stopPreview(featured)
            Component.onDestruction: Wallpapers.stopPreview(featured)
            onClicked: {
                if (Wallpapers.setWallpaper(source, root.nState.wallpaperTarget))
                    root.nState.closeSubPage();
            }
        }

        StyledText {
            Layout.topMargin: Tokens.spacing.large
            text: Tr.tr("Local wallpapers")
            font: Tokens.font.title.small
        }

        StyledText {
            visible: root.localWalls.length > 0
            Layout.fillWidth: true
            text: Wallpapers.externalWallpaperActive
                ? Tr.tr("Wallpaper Engine controls the desktop. Select a wallpaper to apply it.")
                : Tr.tr("Hover or focus a wallpaper to preview it. Select it to apply.")
            font: Tokens.font.label.medium
            color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
            wrapMode: Text.WordWrap
        }

        GridLayout {
            id: localGrid

            Layout.fillWidth: true
            visible: grid.count > 0

            columns: Config.nexus.wallpapersPerRow
            rowSpacing: Tokens.spacing.medium
            columnSpacing: Tokens.spacing.large

            Repeater {
                id: grid

                model: {
                    const list = [...root.localWalls];
                    list.sort((a, b) => a.name.localeCompare(b.name));
                    while (list.length < Config.nexus.wallpapersPerRow)
                        list.push(null);
                    return list;
                }

                WallItem {
                    id: card
                    required property var modelData

                    // Empty placeholders for sizing
                    opacity: modelData ? 1 : 0
                    enabled: modelData
                    thumbnailActive: root.visible && !!modelData && modelData.onDisk !== false
                        && localGrid.y + y + height > root.flickable.contentY - height
                        && localGrid.y + y < root.flickable.contentY + root.flickable.height + height

                    // Wallpaper Engine entries carry a project.json `path` for
                    // selection and a real image in `preview`. Feed the preview
                    // to the tile, as the launcher adapter does, so Qt never
                    // tries to decode project.json as an image.
                    source: !modelData ? "" : modelData.preview ? Paths.absolutePath(String(modelData.preview)) : modelData.engine ? "" : String(modelData.path ?? "")
                    text: modelData?.name ?? ""
                    interactivePreview: !!modelData
                    onPreviewRequested: Wallpapers.requestPreview(modelData, root.previewDisplay, card)
                    onPreviewEnded: Wallpapers.stopPreview(card)
                    Component.onDestruction: Wallpapers.stopPreview(card)
                    onClicked: {
                        if (Wallpapers.setWallpaper(modelData.path, root.nState.wallpaperTarget))
                            root.nState.closeSubPage();
                    }
                }
            }
        }

        // Category rows only exist when the facade reports a sub-directory,
        // which the flat Windows scan never does. Kept so an engine provider
        // that later reports categories still renders upstream's behaviour.
        ColumnLayout {
            Layout.fillWidth: true
            visible: root.categories.length > 0
            spacing: Tokens.spacing.extraSmall / 2

            Repeater {
                model: root.categories

                NavRow {
                    id: categoryRow

                    required property var modelData
                    required property int index

                    Layout.fillWidth: true
                    first: categoryRow.index === 0
                    last: categoryRow.index === root.categories.length - 1
                    icon: "folder"
                    text: Wallpapers.getCategoryFor(categoryRow.modelData)
                    trailingIcon: "chevron_right"
                    onClicked: {
                        root.nState.selectedWallpaperCategory = Wallpapers.getCategoryFor(categoryRow.modelData);
                        root.nState.openSubPage(2); // Category page
                    }
                }
            }
        }

        Loader {
            Layout.fillWidth: true

            asynchronous: true
            // The grid model pads itself with null placeholders up to
            // wallpapersPerRow, so grid.count is never zero. The real list
            // length decides whether there is anything to show. Only a truly
            // empty scanned folder gets the add-wallpaper explanation; an
            // engine-only picker with local files present is not an empty
            // folder.
            active: root.localWalls.length === 0 && Wallpapers.files.length === 0
            visible: active

            sourceComponent: StyledRect {
                color: Colours.tPaletteFor(Config.screen).m3surfaceContainer
                radius: Tokens.rounding.extraLarge
                implicitHeight: noWallsLayout.implicitHeight + Tokens.padding.extraExtraLarge * 2

                ColumnLayout {
                    id: noWallsLayout

                    anchors.centerIn: parent
                    spacing: Tokens.spacing.extraSmall

                    MaterialIcon {
                        Layout.alignment: Qt.AlignHCenter
                        text: "hide_image"
                        color: Colours.paletteFor(Config.screen).m3outline
                        fontStyle: Tokens.font.icon.extraLarge
                    }

                    WallpaperEmptyState {
                        objectName: "nexusWallpaperEmpty"
                        Layout.fillWidth: true
                        Layout.maximumWidth: 420
                        Layout.alignment: Qt.AlignHCenter
                    }
                }
            }
        }
    }
}
