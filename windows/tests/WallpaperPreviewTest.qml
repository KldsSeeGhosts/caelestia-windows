import QtQuick
import Quickshell.Windows as Native
import Caelestia.Config
import qs.services

QtObject {
    id: root

    property int assertions: 0
    property int previousWrites: 0
    property int previousApplies: 0
    readonly property var savedPalette: ({
        name: "dynamic", mode: "dark", colours: {primary: "95d3c0", surface: "121312"},
        windowsSurfaceTint: {surface: "041b14"},
        windowsFaithful: {primary: "81e2c4", surface: "092820"}
    })
    readonly property var highlightedPalette: ({
        name: "dynamic", mode: "light", colours: {primary: "ae5a81", surface: "f8edf2"},
        windowsSurfaceTint: {surface: "fae0ed"},
        windowsFaithful: {primary: "bd4580", surface: "fce4ed"}
    })
    property Connections previewRequests: Connections {
        target: SchemeGenerator
        function onPreviewCallsChanged(): void {
            Qt.callLater(root.answerPreview);
        }
    }
    function check(value, message): void {
        assertions++;
        if (!value) throw new Error(message);
    }
    function savePalette(palette): void {
        SchemeGenerator.schemeChanged(Object.assign({source: Wallpapers.paletteImage}, palette));
    }
    Component.onCompleted: Qt.callLater(run)
    function run(): void {
        try {
            WallpaperEngine.options = {enabled: false};
            Wallpapers.files = [
                {path: "C:/walls/local.jpg", onDisk: true},
                {path: "C:/walls/cloud.jpg", onDisk: false}
            ];
            Wallpapers.previewEntry(Wallpapers.list[0]);
            check(Wallpapers.showPreview && Wallpapers.current === "C:/walls/local.jpg", "local preview");
            Wallpapers.previewEntry(Wallpapers.list[1]);
            check(!Wallpapers.showPreview, "placeholder stops previous preview");
            check(Wallpapers.current === Wallpapers.currentImage, "placeholder leaves desktop unchanged");
            check(Wallpapers.previewPath !== "C:/walls/cloud.jpg", "placeholder not stored");
            Wallpapers.preview("C:/walls/cloud.jpg");
            check(!Wallpapers.showPreview && Wallpapers.current !== "C:/walls/cloud.jpg", "direct preview cannot hydrate");
            Native.FsUtils.existingFiles.push("C:/walls/cloud.jpg");
            check(Wallpapers.setWallpaper("C:/walls/cloud.jpg"), "explicit open accepted");
            check(Native.Wallpaper.calls.length === 1 && Native.Wallpaper.calls[0] === "C:/walls/cloud.jpg", "native apply recorded");
            check(Wallpapers.list[1].onDisk, "successful open marks placeholder local");
            Wallpapers.previewEntry(Wallpapers.list[1]);
            check(Wallpapers.showPreview && Wallpapers.current === "C:/walls/cloud.jpg", "opened placeholder previews");

            Native.FsUtils.existingFiles.push("C:/walls/local.jpg");
            check(Colours.current.m3surface.toString() !== "#121312", "fixture starts with the fixed palette");
            savePalette(savedPalette);
            previousWrites = SchemeGenerator.runs;
            check(!Colours.tintWallpaperSurfaces && Colours.palette.m3surface.toString() === "#092820",
                "saved dynamic palette defaults to Faithful");
            Wallpapers.previewEntry(Wallpapers.list[0]);
        } catch (error) {
            console.error("CAELESTIA_WALLPAPER_PREVIEW_FAIL " + error);
            Qt.exit(1);
        }
    }

    function answerPreview(): void {
        try {
            const calls = SchemeGenerator.previewCalls;
            if (calls.length === 5) {
                answerEnginePreview(calls[4]);
                return;
            }
            if (calls.length === 1) {
                check(calls[0].path === "C:/walls/local.jpg" && calls[0].smart,
                    "only the latest eligible highlight requests a preview");
                Wallpapers.previewEntry(Wallpapers.list[1]);
                SchemeGenerator.previewReady(calls[0].request, highlightedPalette);
                check(!Colours.showPreview && Colours.palette === Colours.current,
                    "a superseded preview reply cannot paint");
                return;
            }
            if (calls.length === 3) {
                check(calls[2].path === calls[1].path && calls[2].mode === "dark",
                    "forcing Dark reissues the active preview for the same image");
                check(SchemeGenerator.forcedMode === "dark" && SchemeGenerator.modeCalls.length === 1
                    && SchemeGenerator.modeCalls[0].mode === "dark"
                    && SchemeGenerator.modeCalls[0].image === Wallpapers.paletteImage,
                    "ThemeMode binds and requests Dark for the unchanged wallpaper");
                SchemeGenerator.previewReady(calls[1].request, highlightedPalette);
                check(!Colours.showPreview, "a preview reply for the old mode cannot paint");
                savePalette(savedPalette);
                SchemeGenerator.previewReady(calls[2].request, savedPalette);
                check(Colours.showPreview && !Colours.light && !Colours.currentLight,
                    "both the saved and preview palettes accept the forced dark results");
                Colours.setThemeSetting("mode", "auto");
                return;
            }
            if (calls.length === 4) {
                check(calls[3].path === calls[2].path && calls[3].mode === "" && calls[3].smart
                    && SchemeGenerator.forcedMode === "", "wallpaper Auto refreshes the active preview without a mode");
                const applies = SchemeGenerator.calls;
                check(applies.length === previousApplies + 1
                    && applies[previousApplies].path === Wallpapers.paletteImage
                    && applies[previousApplies].smart && applies[previousApplies].mode === "",
                    "returning to wallpaper Auto resyncs the unchanged saved wallpaper exactly once");
                savePalette(highlightedPalette);
                SchemeGenerator.previewReady(calls[3].request, highlightedPalette);
                check(Colours.showPreview && Colours.light && Colours.currentLight,
                    "the simulated bright wallpaper restores Light while previewing");
                Wallpapers.stopPreview();
                SchemeGenerator.previewReady(calls[3].request, savedPalette);
                check(!Colours.showPreview && Colours.light && Colours.palette === Colours.current,
                    "closing the picker restores the saved palette and ignores a late reply");
                SchemeGenerator.schemeChanged(Object.assign({}, savedPalette, {name: "named", source: ""}));
                GlobalConfig.windows = {colours: {mode: "auto", source: "schedule", light: "07:00", dark: "07:00"}};
                Qt.callLater(checkNamedScheme);
                return;
            }
            check(calls.length === 2 && calls[1].path === "C:/walls/cloud.jpg" && calls[1].mode === "",
                "the worker receives the new highlight");
            SchemeGenerator.previewReady(calls[1].request, highlightedPalette);
            check(Colours.showPreview && Colours.light && !Colours.currentLight,
                "the shell uses the preview mode without changing the saved mode");
            check(Colours.palette.m3primary.toString() === "#bd4580"
                && Colours.current.m3primary.toString() === "#81e2c4", "Faithful preview accents stay separate");
            check(Colours.palette.m3surface.toString() === "#fce4ed", "preview defaults to the Faithful surface");
            GlobalConfig.windows = {keep: true};
            Colours.setWallpaperSurfaceTint(true);
            check(Colours.tintWallpaperSurfaces && GlobalConfig.windows.keep, "setting keeps other Windows options");
            check(Colours.palette.m3surface.toString() === "#fce4ed"
                && Colours.current.m3surface.toString() === "#092820", "Faithful overrides opt-in tint");
            Colours.setColourStyle("material");
            check(Colours.palette.m3surface.toString() === "#fae0ed"
                && Colours.current.m3surface.toString() === "#041b14", "opting into Material enables tint on both palettes");
            check(Colours.palette.m3primary.toString() === "#ae5a81"
                && Colours.current.m3primary.toString() === "#95d3c0", "Material uses the upstream accents");
            Colours.setWallpaperSurfaceTint(false);
            check(Colours.palette.m3surface.toString() === "#f8edf2"
                && Colours.current.m3surface.toString() === "#121312", "Material without tint uses both upstream surfaces");
            Colours.setColourStyle("faithful");
            check(Colours.palette.m3surface.toString() === "#fce4ed"
                && Colours.current.m3surface.toString() === "#092820", "both palettes switch back to Faithful live");
            check(Native.Wallpaper.calls.length === 1 && SchemeGenerator.runs === previousWrites,
                "browsing and switching styles did not apply a wallpaper or save a scheme");

            // The same bright wallpaper is already saved, so this mode change
            // cannot rely on a different image to request a palette.
            savePalette(highlightedPalette);
            check(Wallpapers.paletteImage !== "" && Colours.currentLight, "start with a bright wallpaper in Auto");
            previousApplies = SchemeGenerator.calls.length;
            ThemeMode.active = true;
            Colours.setThemeSetting("mode", "dark");
        } catch (error) {
            console.error("CAELESTIA_WALLPAPER_PREVIEW_FAIL " + error);
            Qt.exit(1);
        }
    }

    function checkNamedScheme(): void {
        try {
            check(ThemeMode.desired === "light" && SchemeGenerator.forcedMode === "light"
                && Colours.scheme === "named" && !Colours.currentLight,
                "the named palette keeps its mode despite the Auto schedule");
            check(SchemeGenerator.modeCalls.length === 1 && SchemeGenerator.calls.length === previousApplies + 1,
                "Auto does not request a named scheme change");

            // A highlighted Wallpaper Engine scene previews colours from its
            // project preview image, as a local image does.
            GlobalConfig.windows = {};
            savePalette(savedPalette);
            Native.FsUtils.existingFiles.push("C:/we/omori/preview.jpg");
            Wallpapers.previewEntry({path: "C:/we/omori/project.json", preview: "C:/we/omori/preview.jpg",
                engine: true, type: "scene"});
        } catch (error) {
            console.error("CAELESTIA_WALLPAPER_PREVIEW_FAIL " + error);
            Qt.exit(1);
        }
    }

    function answerEnginePreview(call): void {
        try {
            check(call.path === "C:/we/omori/preview.jpg" && Wallpapers.showPreview,
                "a Wallpaper Engine highlight asks for colours from its preview image");
            check(!Colours.showPreview && Colours.palette.m3primary.toString() === "#81e2c4",
                "the shell keeps its saved colours until the engine preview is ready");
            SchemeGenerator.previewReady(call.request, highlightedPalette);
            check(Colours.showPreview && Colours.palette.m3primary.toString() === "#bd4580"
                && Colours.current.m3primary.toString() === "#81e2c4",
                "the engine preview recolours the shell without saving");
            Wallpapers.stopPreview();
            check(!Colours.showPreview && Colours.palette.m3primary.toString() === "#81e2c4",
                "ending the engine preview restores the saved colours");
            console.log("CAELESTIA_WALLPAPER_PREVIEW_PASS " + assertions);
            Qt.quit();
        } catch (error) {
            console.error("CAELESTIA_WALLPAPER_PREVIEW_FAIL " + error);
            Qt.exit(1);
        }
    }
}
