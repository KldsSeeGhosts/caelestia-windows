import QtQuick
import QtTest
import Quickshell
import Quickshell.Services.Mpris
import Caelestia.Config
import qs.components
import qs.modules.dashboard as Dashboard
import qs.modules.dashboard.media as MediaParts
import qs.services

// Real staged dashboard Media tab and its Windows LyricsAndSelector, offscreen
// only. Players is the staged singleton over the dashboard-media fake backend;
// every player is a synthetic QtObject. Nothing touches GSMTC, artwork or
// transport commands: controls stay at their read-only default unless a case
// enables the service flag, and no case presses a transport button.
ShellRoot {
    id: root

    settings.watchFiles: false
    Config.screen: screenState.modelData?.name ?? ""
    Tokens.screen: screenState.modelData?.name ?? ""

    WindowsFonts {}
    FontLoader {
        source: Quickshell.shellPath("assets/google-sans-flex/GoogleSansFlex-VariableFont_GRAD,ROND,opsz,slnt,wdth,wght.ttf")
    }
    FontLoader {
        source: Quickshell.shellPath("assets/material-symbols-rounded/MaterialSymbolsRounded.ttf")
    }

    ScreenState {
        id: screenState

        modelData: Quickshell.screens[0] ?? null
        session: false
    }

    property int assertions: 0
    property var input
    property Component inputComponent: Component {
        TestCase {
            when: false
        }
    }
    readonly property string shotDir: Quickshell.env("CAELESTIA_DASHBOARD_MEDIA_SCREENSHOTS")
    property var shots: []

    property Component playerComponent: Component {
        QtObject {
            property string identity: "Player"
            property string trackTitle: "Track"
            property string trackArtist: "Artist"
            property string trackAlbum: "Album"
            property string trackArtUrl: ""
            property var metadata: ({})
            property real position: 42
            property real length: 215
            property bool isPlaying: false
            property int playbackState: MprisPlaybackState.Paused
            property bool canControl: false
            property bool canSeek: false
            property bool positionSupported: true
            property bool canPlay: false
            property bool canPause: false
            property bool canTogglePlaying: false
            property bool canGoNext: false
            property bool canGoPrevious: false
            property bool shuffle: false
            property bool shuffleSupported: false
            property int loopState: MprisLoopState.None
            property bool loopSupported: false
        }
    }

    FloatingWindow {
        id: win

        visible: true
        implicitWidth: Tokens.sizes.dashboard.mediaTabWidth + 40
        implicitHeight: Tokens.sizes.dashboard.mediaTabHeight + 40
        color: Colours.palette.m3surface
        contentItem.Config.screen: screenState.modelData?.name ?? ""

        // grabToImage cannot capture a window content item, so the frame is
        // the captured root. Menu cases reparent the selector menu into it.
        Rectangle {
            id: frame

            anchors.fill: parent
            color: Colours.palette.m3surface

            Dashboard.Media {
                id: media

                x: 20
                y: 20
                screenState: screenState
            }
        }
    }

    FloatingWindow {
        id: standaloneWin

        visible: true
        implicitWidth: Tokens.sizes.dashboard.mediaSectionWidth
        implicitHeight: Tokens.sizes.dashboard.mediaTabHeight
        color: Colours.palette.m3surface

        MediaParts.LyricsAndSelector {
            id: standalone

            anchors.fill: parent
        }
    }

    function check(value, message): void {
        if (!value)
            throw new Error(message);
        assertions++;
    }

    function find(item, name): var {
        if (!item)
            return null;
        if (item.objectName === name)
            return item;
        for (const child of item.children ?? []) {
            const found = find(child, name);
            if (found)
                return found;
        }
        return null;
    }

    function makePlayer(props): var {
        return playerComponent.createObject(root, props);
    }

    function setPlayers(list): void {
        Players.backend.players = {
            values: list
        };
    }

    function waitFor(predicate, message): void {
        for (let i = 0; i < 100 && !predicate(); i++)
            input.wait(20);
        check(predicate(), message);
    }

    function mediaSelector(): var {
        const focus = find(media, "mediaPlayerSelector");
        return focus ? focus.parent.parent : null;
    }

    function within(inner, outer, message): void {
        const p = inner.mapToItem(outer, 0, 0);
        check(p.x >= -0.5 && p.y >= -0.5 && p.x + inner.width <= outer.width + 0.5 && p.y + inner.height <= outer.height + 0.5,
            `${message} (${Math.round(p.x)},${Math.round(p.y)} ${Math.round(inner.width)}x${Math.round(inner.height)} in ${Math.round(outer.width)}x${Math.round(outer.height)})`);
    }

    function useLight(): void {
        Colours.usePalette({
            name: "fixture-light",
            mode: "light",
            colours: {
                primary: "6750a4",
                onPrimary: "ffffff",
                primaryContainer: "eaddff",
                onPrimaryContainer: "21005d",
                secondary: "625b71",
                onSecondary: "ffffff",
                secondaryContainer: "e8def8",
                onSecondaryContainer: "1d192b",
                tertiaryContainer: "ffd8e4",
                onTertiaryContainer: "31111d",
                background: "fef7ff",
                onBackground: "1d1b20",
                surface: "fef7ff",
                onSurface: "1d1b20",
                onSurfaceVariant: "49454f",
                surfaceContainerLow: "f7f2fa",
                surfaceContainer: "f3edf7",
                surfaceContainerHigh: "ece6f0",
                surfaceContainerHighest: "e6e0e9",
                outline: "79747e",
                outlineVariant: "cac4d0"
            }
        }, false);
    }

    function shot(name): void {
        if (!shotDir)
            return;
        shots.push(name);
        input.wait(900); // Let the content/no-media transitions settle.
        let done = false;
        const path = `${shotDir}/${name}.png`;
        check(frame.grabToImage(result => {
            if (!result.saveToFile(path))
                console.log("CAELESTIA_DASHBOARD_MEDIA_FAIL screenshot save failed " + path);
            done = true;
        }), "offscreen grab was refused");
        waitFor(() => done, "screenshot did not complete: " + name);
        console.log("CAELESTIA_DASHBOARD_MEDIA_SHOT " + path);
    }

    function run(): void {
        try {
            input = inputComponent.createObject(win.contentItem);

            // Zero sessions: a healthy empty scan is the no-media state.
            check(Players.enabled && Players.backend && Players.backend.ready === true, "fixture backend not installed");
            setPlayers([]);
            check(Players.status === "no-sessions" && Players.active === null, "empty scan is not no-sessions");
            check(standalone.selector.disabled && !standalone.selectorFocus.activeFocusOnTab, "empty selector is enabled or tabbable");
            check(standalone.selector.label.text === "No players", "empty selector lost its fallback text");
            check(!find(standalone, "mediaSessionCount").visible && !find(standalone, "mediaSessionNext").visible, "empty selector shows steppers");
            check(!find(standalone, "mediaSessionSource").visible, "empty session data shows a source");
            waitFor(() => media.width > 0 && find(media, "mediaPlayerSelector") === null, "media content shown with no sessions");
            shot("zero-dark");

            // One session.
            const one = makePlayer({
                identity: "Spotify",
                trackTitle: "Midnight City",
                trackArtist: "M83",
                trackAlbum: "Hurry Up, We're Dreaming",
                isPlaying: true,
                playbackState: MprisPlaybackState.Playing
            });
            setPlayers([one]);
            check(Players.active === one && Players.status === "observed", "single session not active");
            waitFor(() => mediaSelector() !== null, "media content did not load for one session");
            const sel = mediaSelector();
            sel.selector.menu.parent = frame;
            waitFor(() => sel.selector.label.text === "Spotify", "selector does not show the active player");
            check(!sel.selector.disabled && sel.selectorFocus.activeFocusOnTab, "single session selector disabled");
            check(sel.selector.menuItems.length === 1 && sel.selector.active?.modelData === one, "single menu item missing or inactive");
            check(sel.selector.active.icon === "check", "active menu item not marked");
            check(!find(sel, "mediaSessionCount").visible && !find(sel, "mediaSessionPrevious").visible, "single session shows steppers");
            check(find(sel, "mediaSessionSource").value === "Spotify", "source row missing");
            check(find(sel, "mediaSessionState").value === "Playing", "playing state missing");
            check(find(sel, "mediaSessionControls").value === "Read only", "read-only controls not reported");
            Players.controlsEnabled = true;
            one.canControl = true;
            check(find(sel, "mediaSessionControls").value === "Available", "available controls not reported");
            Players.controlsEnabled = false;
            one.isPlaying = false;
            one.playbackState = MprisPlaybackState.Stopped;
            check(find(sel, "mediaSessionState").value === "Stopped", "stopped state missing");
            one.playbackState = MprisPlaybackState.Paused;
            check(find(sel, "mediaSessionState").value === "Paused", "paused state missing");
            one.isPlaying = true;
            within(sel.selectorFocus, sel, "selector escapes its column");
            within(sel, media, "selector column escapes the media tab");
            check(find(media, "combinedMediaDetails") !== null, "surrounding media details lost");
            shot("one-dark");

            const add = find(sel, "mediaLyricsToggle");
            check(add.visible, "timed player missing lyrics action");
            add.clicked();
            waitFor(() => find(sel, "mediaLyricsDraft") !== null, "lyrics editor did not load");
            const draft = find(sel, "mediaLyricsDraft");
            const apply = find(sel, "mediaLyricsApply");
            draft.text = "untimed";
            apply.clicked();
            check(sel.editing && !sel.hasLyrics, "malformed input displaced editor");
            draft.text = "[00:01]Mint rain on the rail\n[00:04]A tin roof hums";
            apply.clicked();
            const lyrics = find(sel, "mediaLyrics");
            waitFor(() => lyrics.visible && lyrics.currentIndex === 1, "lyrics did not follow playback");
            one.isPlaying = false;
            one.position = 1;
            check(lyrics.currentIndex === 0, "paused seek did not move highlight");
            one.position = 0;
            check(lyrics.currentIndex === -1, "early highlight before first cue");
            one.trackTitle = "Another track";
            check(!lyrics.visible && find(sel, "mediaSessionInfo").visible, "track change kept old lyrics");
            one.isPlaying = true;
            one.position = 42;
            one.trackTitle = "Midnight City";

            // Many sessions: bounded menu, header steppers, keyboard and wrap.
            const many = [one];
            for (let i = 2; i <= 8; i++)
                many.push(makePlayer({
                    identity: `Session ${i}`,
                    trackTitle: `Track ${i}`
                }));
            setPlayers(many);
            check(Players.active === one, "default selection is not the first session");
            check(sel.menuPlayers.length === sel.maxMenuItems && sel.selector.menuItems.length === sel.maxMenuItems, "menu is not bounded");
            check(find(sel, "mediaSessionCount").visible && find(sel, "mediaSessionCount").text === "1 / 8", "session counter wrong");
            check(sel.selector.menuItems[sel.maxMenuItems - 1].trailingIcon === "keyboard_arrow_down", "hidden later sessions not hinted");
            find(sel, "mediaSessionNext").clicked();
            check(Players.active === many[1], "next stepper did not select");
            find(sel, "mediaSessionPrevious").clicked();
            find(sel, "mediaSessionPrevious").clicked();
            check(Players.active === many[7], "previous stepper did not wrap");
            check(sel.menuStart === 3 && sel.selector.active?.modelData === many[7], "menu window does not follow the active session");
            check(sel.selector.menuItems[0].trailingIcon === "keyboard_arrow_up", "hidden earlier sessions not hinted");
            check(find(sel, "mediaSessionCount").text === "8 / 8", "counter did not follow selection");
            waitFor(() => sel.selector.label.text === "Session 8", "selector label did not follow selection");

            // Keyboard: arrows step, Enter opens, Escape closes, Tab focus ring.
            // The standalone window was shown last; give the dashboard window
            // the application focus before testing keyboard focus.
            standaloneWin.visible = false;
            win.contentItem.Window.window?.requestActivate();
            waitFor(() => win.contentItem.Window.active, "dashboard window did not activate");
            sel.selectorFocus.forceActiveFocus(Qt.TabFocusReason);
            waitFor(() => sel.selectorFocus.activeFocus, "selector did not take focus");
            check(sel.selectorFocus.Accessible.role === Accessible.ComboBox && sel.selectorFocus.Accessible.name === "Media player", "selector accessibility");
            input.keyClick(Qt.Key_Right);
            check(Players.active === many[0], "Right did not wrap to the first session");
            input.keyClick(Qt.Key_Down);
            check(Players.active === many[1], "Down did not select the next session");
            input.keyClick(Qt.Key_Up);
            check(Players.active === many[0], "Up did not select the previous session");
            input.keyClick(Qt.Key_Return);
            check(sel.selector.expanded, "Enter did not open the menu");
            shot("many-menu-dark");
            input.keyClick(Qt.Key_Escape);
            check(!sel.selector.expanded, "Escape did not close the menu");
            check(sel.selectorFocus.activeFocus, "Escape moved focus");
            within(sel.selectorFocus, sel, "selector escapes its column with many sessions");

            // Menu selection follows Menu's own order, then must stay bound.
            sel.selector.expanded = true;
            const pick = sel.selector.menuItems[2];
            check(pick.modelData === many[2], "menu window order wrong");
            sel.selector.menu.itemSelected(pick);
            sel.selector.menu.active = pick;
            pick.clicked();
            sel.selector.expanded = false;
            check(Players.manualActive === many[2] && Players.active === many[2], "menu selection did not select the session");
            check(sel.selector.active === sel.activeMenuItem(), "menu selection left the button unbound");

            // Disappearing player: the selected session closes.
            setPlayers(many.filter(p => p !== many[2]));
            check(Players.active === many[0], "closed session did not fall back to the first player");
            check(sel.selector.active?.modelData === many[0], "button kept the closed session");
            waitFor(() => sel.selector.label.text === "Spotify", "button label kept the closed session");
            check(find(sel, "mediaSessionCount").text === "1 / 7", "counter kept the closed session");

            // Long names: no reflow beyond the column, elided text.
            const long = makePlayer({
                identity: "An Extremely Long Media Application Identity That Never Ends Anywhere Soon",
                trackTitle: "A remarkably long track title that keeps going well past any reasonable width for a dashboard",
                trackArtist: "An equally long artist name for the purpose of the layout check",
                isPlaying: true,
                playbackState: MprisPlaybackState.Playing
            });
            const widthBefore = sel.width;
            setPlayers([long].concat(many.slice(0, 4)));
            Players.manualActive = long;
            input.wait(600);
            check(sel.width === widthBefore, "long names reflowed the selector column");
            within(sel.selectorFocus, sel, "long name widened the selector past its column");
            check(sel.selector.label.truncated, "long selector label not elided");
            const sourceValue = find(sel, "mediaSessionSource").children[2];
            check(sourceValue.truncated && sourceValue.width <= sel.width, "long source value not elided");
            within(find(sel, "mediaSessionInfo"), sel, "session data escapes its column");
            sel.selectorFocus.forceActiveFocus(Qt.TabFocusReason);
            shot("long-dark");

            useLight();
            check(Colours.light, "light palette did not apply");
            check(sel.selector.colour === Colours.palette.m3secondaryContainer, "selector ignores the tonal role in light mode");
            shot("long-light");
            // The menu item that rebound the button was removed above; the
            // button must still follow selection.
            Players.manualActive = many[1];
            check(sel.selector.active?.modelData === many[1], "button stopped following selection after its menu item closed");
            const longItem = sel.selector.menuItems.find(item => item.modelData === long);
            check(longItem.text.length < longItem.activeText.length && longItem.activeText === long.identity, "long menu row name not elided");
            check(sel.selector.menuItems.find(item => item.modelData === one).text === "Spotify", "short menu row name changed");
            sel.selector.expanded = true;
            shot("many-menu-light");
            sel.selector.expanded = false;

            // Back to zero: no-media state returns and the selector unloads.
            setPlayers([]);
            check(Players.active === null, "active survived the last session closing");
            waitFor(() => find(media, "mediaPlayerSelector") === null, "media content stayed after the last session closed");
            shot("zero-light");

            console.log("CAELESTIA_DASHBOARD_MEDIA_PASS " + JSON.stringify({
                assertions: assertions,
                screenshots: shots
            }));
            Qt.quit();
        } catch (error) {
            console.log("CAELESTIA_DASHBOARD_MEDIA_FAIL " + error);
            Qt.exit(1);
        }
    }

    Timer {
        interval: 500
        running: true
        onTriggered: root.run()
    }
}
