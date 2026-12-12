import QtQuick
import Quickshell
import Caelestia.Config
import qs.components
import qs.modules.nexus as Nexus
import qs.modules.nexus.pages.services as ServicePages
import qs.services

// Real staged Nexus Notifications page, offscreen only. Notifs is the fixture
// stand-in from fakes/notification-banner-note: the page reads one derived
// flag and nothing here can reach a backend, helper or access request.
ShellRoot {
    id: root
    settings.watchFiles: false
    Config.screen: screenState.modelData?.name ?? ""
    Tokens.screen: screenState.modelData?.name ?? ""
    WindowsFonts {}
    FontLoader {
        source: Quickshell.shellPath("assets/google-sans-flex/GoogleSansFlex-VariableFont_GRAD,ROND,opsz,slnt,wdth,wght.ttf")
    }
    FontLoader { source: Quickshell.shellPath("assets/material-symbols-rounded/MaterialSymbolsRounded.ttf") }
    ScreenState {
        id: screenState
        modelData: Quickshell.screens[0] ?? null
        session: false
    }
    property int assertions: 0
    readonly property string captureDir: Quickshell.env("CAELESTIA_BANNER_NOTE_CAPTURE")
    readonly property string expectedText: "Windows may also show banners because Caelestia couldn't replace them."
    Nexus.NexusState { id: navigation }
    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 380
        implicitHeight: 1100
        color: Colours.palette.m3background
        contentItem.Config.screen: screenState.modelData?.name ?? ""
        Rectangle {
            id: frame
            anchors.fill: parent
            color: Colours.palette.m3background
            ServicePages.NotificationsPage {
                id: page
                anchors.fill: parent
                anchors.margins: Tokens.padding.large
                nState: navigation
            }
        }
    }
    function check(value, message): void {
        if (!value) throw new Error(message);
        assertions++;
    }
    function find(item, name): var {
        if (item.objectName === name) return item;
        for (const child of item.children ?? []) {
            const found = find(child, name);
            if (found) return found;
        }
        return null;
    }
    function fail(error): void {
        console.log("CAELESTIA_BANNER_NOTE_PAGE_FAIL " + error);
        Qt.exit(1);
    }
    function grab(name, next): void {
        if (!captureDir) {
            next();
            return;
        }
        const grabbed = frame.grabToImage(result => {
            try {
                check(result.saveToFile(captureDir + "/" + name), "capture save failed: " + name);
                next();
            } catch (error) {
                root.fail(error);
            }
        });
        check(grabbed, "offscreen page grab was refused");
    }
    property var pending: null
    Timer {
        id: delay
        onTriggered: {
            const next = root.pending;
            root.pending = null;
            try { next(); } catch (error) { root.fail(error); }
        }
    }
    function after(ms, next): void {
        pending = next;
        delay.interval = ms;
        delay.start();
    }
    function run(): void {
        try {
            const note = find(page, "notificationBannerFailureNote");
            check(note !== null, "banner failure note is missing from the staged page");
            check(!Notifs.bannerReplacementFailed && !note.visible, "normal state shows the note");
            check(note.height === 0 || !note.visible, "hidden note still takes visible space");
            Notifs.bannerReplacementFailed = true;
            check(note.visible, "failure state hides the note");
            check(note.text === expectedText, "unexpected note text: " + note.text);
            // Layout geometry settles on the next polish, not synchronously.
            after(150, () => {
                check(note.wrapMode === Text.WordWrap && note.width > 0 && note.width <= page.cappedWidth,
                    "note does not wrap within the page: " + JSON.stringify({width: note.width, capped: page.cappedWidth}));
                check(note.Accessible.role === Accessible.StaticText && note.Accessible.name === expectedText,
                    "note is not exposed as accessible static text");
                check(note.font.pointSize === Tokens.font.body.small.pointSize
                    && note.color === Colours.palette.m3onSurfaceVariant, "note does not use the body/variant theme");
                check(note.lineCount >= 2, "narrow page should wrap the note: " + note.lineCount);
                grab("banner-note-visible-narrow.png", () => {
                    Notifs.bannerReplacementFailed = false;
                    check(!note.visible, "note did not clear with the condition");
                    Notifs.bannerReplacementFailed = true;
                    check(note.visible, "note did not return with the condition");
                    Notifs.bannerReplacementFailed = false;
                    check(!note.visible, "opt-out/normal state left the note visible");
                    grab("banner-note-hidden-narrow.png", () => {
                        console.log("CAELESTIA_BANNER_NOTE_PAGE_PASS " + root.assertions);
                        Qt.quit();
                    });
                });
            });
        } catch (error) {
            fail(error);
        }
    }
    Timer { interval: 800; running: true; onTriggered: root.run() }
}
