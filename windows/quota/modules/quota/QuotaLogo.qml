import QtQuick
import QtQuick.Controls
import Caelestia.Config
import qs.components
import qs.services

// A provider mark loaded from user-supplied SVGs (see Content.providerIconSources).
// Untinted by default so brand marks keep their own colours. Tries each candidate
// URL in `sources` (or legacy `source`/`altSource`) in order, falling back to the
// first two letters of `fallback` only when no candidate is available or decodes.
// Purely decorative: never focusable, hidden from accessibility.
Item {
    id: root
    objectName: "quotaLogo"

    property var sources: []
    property url source
    property url altSource
    property string fallback: ""
    property string family: ""
    property bool tinted: false
    // The initials' colour when there is no mark.
    property color textColour: Colours.paletteFor(Config.screen).m3onSurfaceVariant
    property int attempt: 0

    readonly property var effectiveSources: {
        const list = [];
        if (sources && sources.length > 0) {
            for (let i = 0; i < sources.length; i++) {
                const entry = sources[i];
                if (entry && String(entry))
                    list.push(entry);
            }
        } else {
            if (source && source.toString())
                list.push(source);
            if (altSource && altSource.toString())
                list.push(altSource);
        }
        return list;
    }
    readonly property url resolved: attempt >= 0 && attempt < effectiveSources.length ? effectiveSources[attempt] : ""
    readonly property string selectedFile: {
        const s = resolved.toString();
        if (!s)
            return "";
        const idx = s.lastIndexOf("/");
        return idx >= 0 ? s.slice(idx + 1) : s;
    }
    readonly property int imageStatus: probe.status
    readonly property bool hasMark: !!resolved.toString() && probe.status === Image.Ready

    implicitWidth: 20
    implicitHeight: 20
    onSourcesChanged: attempt = 0
    onSourceChanged: attempt = 0
    onAltSourceChanged: attempt = 0

    // Loads the mark, shows it when untinted and reports readiness.
    Image {
        id: probe
        objectName: "quotaLogoImage"
        anchors.fill: parent
        visible: !root.tinted && root.hasMark
        source: root.resolved
        sourceSize.width: Math.max(24, Math.ceil(root.width * 2))
        sourceSize.height: Math.max(24, Math.ceil(root.height * 2))
        fillMode: Image.PreserveAspectFit
        smooth: true
        mipmap: true
        asynchronous: true
        Accessible.ignored: true
        onStatusChanged: {
            if (status === Image.Error && root.attempt + 1 < root.effectiveSources.length)
                root.attempt++;
        }
    }
    Button {
        objectName: "quotaLogoMark"
        anchors.fill: parent
        visible: root.tinted && root.hasMark
        enabled: false
        hoverEnabled: false
        focusPolicy: Qt.NoFocus
        Accessible.ignored: true
        padding: 0
        topInset: 0
        bottomInset: 0
        leftInset: 0
        rightInset: 0
        background: null
        display: AbstractButton.IconOnly
        icon.source: root.hasMark ? root.resolved : ""
        icon.width: root.width
        icon.height: root.height
        icon.color: Colours.paletteFor(Config.screen).m3onSurfaceVariant
    }
    StyledText {
        objectName: "quotaLogoFallback"
        anchors.centerIn: parent
        visible: !root.hasMark
        text: root.fallback.trim().slice(0, 2)
        color: root.textColour
        font.family: root.family
        font.pixelSize: Math.round(root.height * 0.55)
        font.weight: Font.DemiBold
        Accessible.ignored: true
    }
}
