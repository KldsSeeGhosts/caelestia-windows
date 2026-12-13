import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import Caelestia.Config
import qs.modules.nexus.pages

ShellRoot {
    id: root

    property int assertions: 0
    FontLoader { source: "assets/rubik/Rubik.ttf" }
    FontLoader { source: "assets/material-symbols-rounded/MaterialSymbolsRounded.ttf" }
    TestCase { id: input; when: false }
    FileView { id: disk; blockLoading: true }

    Window {
        id: win
        width: 800
        height: 800
        visible: true
        color: "#181820"

        WindowManagementPage {
            id: page
            title: "Window management"
            nState: null
            anchors.fill: parent
            anchors.margins: 12
            // The software renderer cannot draw the fade shader.
            Component.onCompleted: {
                flickable.layer.enabled = false;
                flickable.clip = true;
            }
        }
    }

    function check(ok, message) {
        assertions++;
        if (!ok)
            throw new Error(message);
    }

    function control(name) {
        const item = input.findChild(page, name);
        check(item && item.visible, name + " visible");
        return item;
    }

    function click(name) {
        const item = control(name);
        input.mouseClick(item, item.width / 2, item.height / 2);
        input.wait(60);
    }

    function showRules(width) {
        win.width = width;
        input.wait(100);
        const editor = control("includeRules");
        page.flickable.contentY = editor.y - 38;
        input.wait(150);
        for (const name of ["includeInput", "includeSubmit", "excludeInput", "excludeSubmit", "includeRemove1"]) {
            const item = control(name);
            const pos = item.mapToItem(win.contentItem, 0, 0);
            check(item.width > 0 && pos.x >= 0 && pos.x + item.width <= win.width
                && pos.y >= 0 && pos.y + item.height <= win.height, name + " fits at " + width + ": " + pos);
        }
        const dir = Quickshell.env("CAELESTIA_RULE_CAPTURE");
        if (dir)
            input.grabImage(win.contentItem).save(dir + "/rules-" + width + ".png");
    }

    function run() {
        check(Quickshell.env("QT_QPA_PLATFORM") === "offscreen", "offscreen only");
        showRules(800);
        const field = control("includeInput");
        const original = JSON.stringify(GlobalConfig.windows);
        for (const bad of [" ", "exe:", "a;b", "*", "exe:bad?", "class:test", "C:\\test.exe", "EXE:NotePad"]) {
            field.text = bad;
            click("includeSubmit");
            check(field.activeFocus && JSON.stringify(GlobalConfig.windows) === original, "invalid or duplicate rejected");
        }
        field.text = "  exe:Code.exe  ";
        input.keyClick(Qt.Key_Return);
        input.wait(100);
        check(GlobalConfig.windows.tiling.include[4] === "exe:Code.exe", "Enter adds a trimmed rule");
        click("includeEdit1");
        check(field.activeFocus && field.selectedText === "exe:notepad.exe", "edit selects the existing rule");
        input.keyClick(Qt.Key_Escape);
        check(field.text === "", "Escape cancels editing");
        click("includeEdit1");
        field.text = "exe:CODE";
        click("includeSubmit");
        check(GlobalConfig.windows.tiling.include[1] === "exe:notepad.exe" && field.activeFocus,
            "duplicate edit leaves the original rule intact");
        field.text = "exe:WindowsTerminal.exe";
        click("includeSubmit");
        check(GlobalConfig.windows.tiling.include[1] === "exe:WindowsTerminal.exe" && field.text === "", "edit saved and draft cleared");
        showRules(380);
        click("includeRemove4");
        click("excludeEdit3");
        const excluded = control("excludeInput");
        excluded.text = "org.example.Editor";
        click("excludeSubmit");
        excluded.text = "exe:temp.exe";
        click("excludeSubmit");
        click("excludeRemove4");
        input.wait(1000);
        disk.path = Quickshell.env("CAELESTIA_CONFIG_DIR") + "/shell.json";
        const saved = JSON.parse(disk.text()).windows;
        const tiling = saved.tiling;
        check(JSON.stringify(tiling.include) === JSON.stringify(["title:*Private*", "exe:WindowsTerminal.exe",
            {future: 1}, "class:Editor*"]), "custom entries and ordering round trip");
        check(tiling.exclude === "exe:KeePassXC.exe; title:*Secret*;;org.example.Editor", "legacy exclusions preserved");
        check(tiling.enabled === false && tiling.mode === "interactive", "no automatic enable or mode change");
        check(tiling.gapsIn === 0 && saved.restartFrozenShell === false && tiling.layout === undefined, "explicit and absent keys preserved");
        check(tiling.float[0] === "exe:Vault.exe" && tiling.monitors["HDMI*"] === false, "float and monitor exclusions preserved");
        click("includeEdit1");
        GlobalConfig.windows = {tiling: {include: ["org.example.New"]}};
        check(field.text === "" && control("includeSubmit").text === "Add", "external reload cancels stale edit");
        click("includeRemove0");
        check(JSON.stringify(GlobalConfig.windows.tiling.include) === "[]" && GlobalConfig.windows.tiling.enabled === undefined,
            "removing the last rule does not set enabled");
        GlobalConfig.windows = {tiling: {include: {unsupported: true}, exclude: 42}};
        check(!field.visible && !excluded.visible, "invalid lists cannot be overwritten");
    }

    Timer {
        interval: 500
        running: true
        onTriggered: {
            try {
                root.run();
                console.log("CAELESTIA_TILING_RULES_PASS " + root.assertions);
                Qt.quit();
            } catch (error) {
                console.error("CAELESTIA_TILING_RULES_FAIL " + error + " " + error.stack);
                Qt.exit(1);
            }
        }
    }
}
