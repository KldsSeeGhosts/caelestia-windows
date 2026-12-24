pragma Singleton

import QtQuick

QtObject {
    id: root

    property int audioCreated: 0
    property int playersCreated: 0
    property int nativeAudioCreated: 0
    property int nativeMediaCreated: 0
    property var shortcuts: []

    function recordShortcut(name) {
        root.shortcuts = root.shortcuts.concat([name]);
    }

    component FakeAudioControl: QtObject {
        property bool controlAvailable: true
        property bool stateAvailable: true
        property string controlError: ""
        property real volume: 0.4
        property bool muted: false
    }

    component FakeAudioNode: QtObject {
        property bool ready: true
        property bool isSink: true
        property bool isStream: false
        property string name: "speaker"
        property string description: "Speakers"
        property var properties: ({})
        property QtObject audio: FakeAudioControl {}
    }

    component FakeAudioBackend: QtObject {
        property bool ready: false
        property string lastError: ""
        property string defaultSelectionError: ""
        property QtObject nodes: QtObject {
            property var values: []
        }
        property var defaultAudioSink: null
        property var defaultAudioSource: null
        property var preferredDefaultAudioSink: null
        property var preferredDefaultAudioSource: null
    }

    component FakePlayer: QtObject {
        property bool canControl: true
        property bool canPlay: true
        property bool canPause: true
        property bool canTogglePlaying: true
        property bool canSeek: false
        property bool canGoNext: false
        property bool canGoPrevious: false
        property bool positionSupported: true
        property bool lengthSupported: true
        property bool shuffleSupported: false
        property bool loopSupported: false
        property bool isPlaying: true
        property string identity: "Spotify"
        property string dbusName: "gsmtc:Spotify.exe#1"
        property string trackTitle: "Track 1"
        property string trackArtist: "Artist"
        property string trackAlbum: "Album"
        property string trackArtUrl: ""
        property var metadata: ({})
        property real position: 10
        property real length: 180
        property int toggleCalls: 0
        property int nextCalls: 0
        property int prevCalls: 0
        property int stopCalls: 0
        function togglePlaying() { toggleCalls++; }
        function next() { nextCalls++; }
        function previous() { prevCalls++; }
        function stop() { stopCalls++; }
    }

    component FakeMediaBackend: QtObject {
        property bool ready: false
        property string lastError: ""
        property QtObject players: QtObject {
            property var values: []
        }
    }

    readonly property FakeAudioBackend audioBackend: FakeAudioBackend {}
    readonly property FakeAudioNode speaker: FakeAudioNode {}
    readonly property FakeMediaBackend mediaBackend: FakeMediaBackend {}
    readonly property FakePlayer player: FakePlayer {}
}
