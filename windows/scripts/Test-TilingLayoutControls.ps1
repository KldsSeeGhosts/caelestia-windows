#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [string]$BuildRoot
)

# Isolated offscreen QML integration + UI fixture for tiling layout controls:
# stages the real WindowManagementPage.qml, Tiling.qml, TilingService.qml,
# NativeTilingBackend.qml and ElevatedHelperLogic.js over recording fakes so no
# native desktop window, input hook, process or user profile is reachable.
$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..").Path
$QtPrefix = (Resolve-Path -LiteralPath $QtPrefix).Path
$qmlExe = Join-Path $QtPrefix 'bin\qml.exe'
$qtPaths = Join-Path $QtPrefix 'bin\qtpaths.exe'
if (-not (Test-Path -LiteralPath $qmlExe -PathType Leaf)) { throw "Missing Qt QML runner: $qmlExe" }
if (-not (Test-Path -LiteralPath (Join-Path $QtPrefix 'plugins\platforms\qoffscreen.dll') -PathType Leaf)) {
    throw 'Missing Qt offscreen platform plugin.'
}

$runName = 'tiling-layout-controls-fixture-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff')
$run = Join-Path ([IO.Path]::GetTempPath()) ("caelestia-$runName-" + [guid]::NewGuid().ToString('N'))
$imports = Join-Path $run 'imports'
$qs = Join-Path $imports 'qs'
$profile = Join-Path $run 'profile'
$logRoot = if ($env:CAELESTIA_TEST_OUTPUT_ROOT) { $env:CAELESTIA_TEST_OUTPUT_ROOT }
    else { Join-Path ([IO.Path]::GetTempPath()) ('caelestia-test-results\' + [guid]::NewGuid().ToString('N')) }
$logRoot = [IO.Path]::GetFullPath($logRoot)
if ($logRoot -eq $repoRoot -or $logRoot.StartsWith($repoRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Fixture output must stay outside the source checkout.'
}
New-Item -ItemType Directory -Force -Path $logRoot | Out-Null

function Write-Text([string]$RelativePath, [string]$Content) {
    $full = Join-Path $run $RelativePath
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
    Set-Content -LiteralPath $full -Value $Content -Encoding UTF8
}

try {
    foreach ($dir in @('state', 'cache', 'config', 'runtime', 'data', 'temp')) {
        New-Item -ItemType Directory -Force -Path (Join-Path $profile $dir) | Out-Null
    }

    # Copy unmodified production files under test using the production manifest
    # (test fixtures themselves are never added to sources.json).
    $sourceMap = Get-Content -LiteralPath (Join-Path $repoRoot 'windows\shell\sources.json') -Raw | ConvertFrom-Json
    $productionSources = @(
        'modules/nexus/common/SelectRow.qml',
        'modules/nexus/common/TextFieldRow.qml',
        'components/controls/MenuItem.qml',
        'windows/services/tiling/TilingService.qml',
        'windows/services/tiling/NativeTilingBackend.qml',
        'windows/services/tiling/Tiling.qml',
        'windows/shell/adapters/modules/nexus/pages/WindowManagementPage.qml',
        'windows/shell/adapters/modules/nexus/pages/TilingRuleEditor.qml',
        'windows/shell/adapters/modules/nexus/pages/ElevatedHelperLogic.js'
    )
    $stagedSources = @()
    foreach ($src in $productionSources) {
        $entry = $sourceMap.PSObject.Properties[$src]
        if (-not $entry -or -not $entry.Value) { throw "Missing production staging entry in sources.json: $src" }
        $stagedRel = [string]$entry.Value
        $dst = Join-Path $qs $stagedRel
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
        Copy-Item -LiteralPath (Join-Path $repoRoot $src) -Destination $dst
        $stagedSources += [ordered]@{ source = $src; staged = $stagedRel }
    }
    $fixtureSource = 'windows/tests/TilingLayoutControlsTest.qml'
    $fixtureTarget = Join-Path $run 'TilingLayoutControlsTest.qml'
    Copy-Item -LiteralPath (Join-Path $repoRoot $fixtureSource) -Destination $fixtureTarget
    $stagedSources += [ordered]@{ source = $fixtureSource; staged = 'TilingLayoutControlsTest.qml' }

    # Fake Quickshell, Quickshell.Io, Quickshell.Windows
    Write-Text 'imports/Quickshell/qmldir' @"
module Quickshell
singleton Quickshell 1.0 Quickshell.qml
"@
    Write-Text 'imports/Quickshell/Quickshell.qml' @"
pragma Singleton
import QtQuick
QtObject {
    property var environment: ({})
    function env(name) { return Object.prototype.hasOwnProperty.call(environment, name) ? environment[name] : null; }
}
"@
    Write-Text 'imports/Quickshell/Io/qmldir' @"
module Quickshell.Io
Process 1.0 Process.qml
StdioCollector 1.0 StdioCollector.qml
"@
    Write-Text 'imports/Quickshell/Io/Process.qml' @"
import QtQuick
QtObject {
    property var command: []
    property bool running: false
    property var stdout: null
    property var stderr: null
    signal exited(int code)
}
"@
    Write-Text 'imports/Quickshell/Io/StdioCollector.qml' @"
import QtQuick
QtObject { property string text: "" }
"@
    Write-Text 'imports/Quickshell/Windows/qmldir' @"
module Quickshell.Windows
singleton Tiling 1.0 Tiling.qml
singleton SuperDrag 1.0 SuperDrag.qml
singleton Hotkeys 1.0 Hotkeys.qml
"@
    Write-Text 'imports/Quickshell/Windows/Tiling.qml' @"
pragma Singleton
import QtQuick
QtObject {
    id: root
    property bool _ready: false
    property bool supportsScopedRules: true
    property var writes: []
    property int disableCount: 0
    property bool _enabled: false
    property var _excluded: []
    property var _included: []
    property int _gapsIn: 5
    property int _gapsOut: 10
    property int _singleWindowGapsOut: 20
    property bool _borderColours: true
    property color _activeBorderColour: "#ffffff"
    property color _inactiveBorderColour: "#888888"
    property string _layout: "dwindle"
    property real _masterFactor: 0.55
    property string _masterOrientation: "left"
    property real _scrollingColumnWidth: 0.5
    property string _scrollingCenter: "overflow"

    property string lastError: ""
    property int managedCount: 0
    property int failedCount: 0
    property bool dragActive: false
    property string dragMode: ""
    property string dragScreen: ""
    property rect dragLanding: Qt.rect(0, 0, 0, 0)
    property rect dragDisplaced: Qt.rect(0, 0, 0, 0)
    property int includedRuleCount: _included.filter(p => String(p).indexOf("[") < 0).length

    signal enableRefused(string reason)
    signal windowTilingFailed(string address, string reason)

    function _record(field, value): void {
        if (_ready) writes.push({ field: field, value: value });
    }

    property bool enabled: false
    onEnabledChanged: {
        if (_ready && !enabled && _enabled) disableCount++;
        _enabled = enabled;
        _record("enabled", enabled);
    }
    property var excluded: []
    onExcludedChanged: { _excluded = excluded; _record("excluded", excluded); }
    property var included: []
    onIncludedChanged: { _included = included; _record("included", included); }
    property int gapsIn: 5
    onGapsInChanged: { _gapsIn = gapsIn; _record("gapsIn", gapsIn); }
    property int gapsOut: 10
    onGapsOutChanged: { _gapsOut = gapsOut; _record("gapsOut", gapsOut); }
    property int singleWindowGapsOut: 20
    onSingleWindowGapsOutChanged: { _singleWindowGapsOut = singleWindowGapsOut; _record("singleWindowGapsOut", singleWindowGapsOut); }
    property bool borderColours: true
    onBorderColoursChanged: { _borderColours = borderColours; _record("borderColours", borderColours); }
    property color activeBorderColour: "#ffffff"
    property color inactiveBorderColour: "#888888"
    property string layout: "dwindle"
    onLayoutChanged: { _layout = layout; _record("layout", layout); }
    property real masterFactor: 0.55
    onMasterFactorChanged: { _masterFactor = masterFactor; _record("masterFactor", masterFactor); }
    property string masterOrientation: "left"
    onMasterOrientationChanged: { _masterOrientation = masterOrientation; _record("masterOrientation", masterOrientation); }
    property real scrollingColumnWidth: 0.5
    onScrollingColumnWidthChanged: { _scrollingColumnWidth = scrollingColumnWidth; _record("scrollingColumnWidth", scrollingColumnWidth); }
    property string scrollingCenter: "overflow"
    onScrollingCenterChanged: { _scrollingCenter = scrollingCenter; _record("scrollingCenter", scrollingCenter); }

    function seedSaved(values): void {
        const wasReady = _ready;
        _ready = false;
        if (values.layout !== undefined) layout = values.layout;
        if (values.masterFactor !== undefined) masterFactor = values.masterFactor;
        if (values.masterOrientation !== undefined) masterOrientation = values.masterOrientation;
        if (values.scrollingColumnWidth !== undefined) scrollingColumnWidth = values.scrollingColumnWidth;
        if (values.scrollingCenter !== undefined) scrollingCenter = values.scrollingCenter;
        _ready = wasReady;
    }
    function clearWrites(): void {
        writes = [];
        disableCount = 0;
    }
    Component.onCompleted: {
        _ready = true;
        Hotkeys.tilingSingletonConstructed = true;
    }
}
"@
    Write-Text 'imports/Quickshell/Windows/SuperDrag.qml' @"
pragma Singleton
import QtQuick
QtObject {
    property var writes: []
    property bool enabled: false
    onEnabledChanged: writes.push(enabled)
}
"@
    Write-Text 'imports/Quickshell/Windows/Hotkeys.qml' @"
pragma Singleton
import QtQuick
QtObject {
    property bool elevatedHelperSupported: false
    property bool elevatedHelperConnected: false
    property bool tilingSingletonConstructed: false
}
"@

    # Fake Caelestia, Caelestia.Config, Caelestia.I18n
    Write-Text 'imports/Caelestia/qmldir' @"
module Caelestia
singleton Toaster 1.0 Toaster.qml
singleton Toast 1.0 Toast.qml
"@
    Write-Text 'imports/Caelestia/Toast.qml' @"
pragma Singleton
import QtQuick
QtObject {
    enum Type {
        Info = 0,
        Success = 1,
        Warning = 2,
        Error = 3
    }
}
"@
    Write-Text 'imports/Caelestia/Toaster.qml' @"
pragma Singleton
import QtQuick
QtObject {
    property var records: []
    function toast(title, message, icon, type): void {
        records.push({ title: title, message: message, icon: icon, type: type });
    }
}
"@
    Write-Text 'imports/Caelestia/Config/qmldir' @"
module Caelestia.Config
singleton Config 1.0 Config.qml
singleton GlobalConfig 1.0 GlobalConfig.qml
singleton Tokens 1.0 Tokens.qml
"@
    # The real Config is an attached type; the pages only read its display name.
    Write-Text 'imports/Caelestia/Config/Config.qml' @"
pragma Singleton
import QtQuick
QtObject {
    readonly property string screen: ""
}
"@
    Write-Text 'imports/Caelestia/Config/GlobalConfig.qml' @"
pragma Singleton
import QtQuick
QtObject {
    property var windows: ({ tiling: { enabled: false, mode: "observe", gapsIn: 5, gapsOut: 10, singleWindowGapsOut: 20, borderColours: true } })
}
"@
    Write-Text 'imports/Caelestia/Config/Tokens.qml' @"
pragma Singleton
import QtQuick
QtObject {
    readonly property var spacing: ({ extraSmall: 4, small: 8, medium: 12, large: 16 })
    readonly property var padding: ({ extraSmall: 4, small: 8, medium: 12, large: 16, largeIncreased: 20 })
    readonly property var rounding: ({ extraSmall: 4, small: 8, medium: 12, large: 16, extraLarge: 24, full: 999 })
    readonly property var sizes: ({ nexus: { smallTextFieldWidth: 140, textFieldWidth: 220 } })
    readonly property var font: ({
        body: { small: Qt.font({ pixelSize: 13 }), medium: Qt.font({ pixelSize: 14 }) },
        label: { small: Qt.font({ pixelSize: 11 }) }
    })
}
"@
    Write-Text 'imports/Caelestia/I18n/qmldir' @"
module Caelestia.I18n
singleton Tr 1.0 Tr.qml
"@
    Write-Text 'imports/Caelestia/I18n/Tr.qml' @"
pragma Singleton
import QtQuick
QtObject { function tr(text) { return text; } }
"@

    # qs.services (real Tiling, TilingService, NativeTilingBackend + lightweight Colours, Hypr, WindowsSurfaces)
    Write-Text 'imports/qs/services/qmldir' @"
module qs.services
singleton Tiling 1.0 Tiling.qml
TilingService 1.0 TilingService.qml
NativeTilingBackend 1.0 NativeTilingBackend.qml
singleton Colours 1.0 Colours.qml
singleton Hypr 1.0 Hypr.qml
singleton FileManager 1.0 FileManager.qml
singleton WindowsSurfaces 1.0 WindowsSurfaces.qml
singleton WindowsTilingShortcuts 1.0 WindowsTilingShortcuts.qml
"@
    Write-Text 'imports/qs/services/Colours.qml' @"
pragma Singleton
import QtQuick
QtObject {
    readonly property var current: ({ m3primary: "#b8c3ff", m3surface: "#1b1b24", m3onSurfaceVariant: "#c4c5d0" })
    readonly property var palette: ({ m3primary: "#b8c3ff", m3surface: "#1b1b24", m3onSurfaceVariant: "#c4c5d0", m3surfaceContainerHigh: "#23232f", m3onSurface: "#ffffff", m3tertiaryContainer: "#433444", m3onTertiaryContainer: "#ffffff", m3onSecondaryContainer: "#ffffff", m3secondaryContainer: "#313147", m3error: "#ffb4ab", m3outline: "#8e9099" })
    readonly property var tPalette: ({ m3surfaceContainer: "#23232f" })
    function paletteFor(screenName): var { return palette; }
    function tPaletteFor(screenName): var { return tPalette; }
}
"@
    Write-Text 'imports/qs/services/Hypr.qml' @"
pragma Singleton
import QtQuick
QtObject { readonly property var toplevels: ({ values: [] }) }
"@
    Write-Text 'imports/qs/services/FileManager.qml' @"
pragma Singleton
import QtQuick
QtObject {
    readonly property string detectionState: "not-found"
    readonly property string detectionSource: "detected"
    readonly property bool permitted: false
    readonly property bool arkeExecutableReady: false
    function validExecutableInput(value) {
        let path = String(value ?? "").trim().replace(/\\/g, "/");
        if (path.length > 1 && path.startsWith('"') && path.endsWith('"')) path = path.slice(1, -1).trim();
        return path === "" || (/^[A-Za-z]:\//.test(path) && path.slice(path.lastIndexOf("/") + 1) === "arke.exe");
    }
    function openArkeSettings() { return false; }
}
"@
    Write-Text 'imports/qs/services/WindowsSurfaces.qml' @"
pragma Singleton
import QtQuick
QtObject {
    readonly property bool supported: true
    readonly property string status: "active"
    readonly property var surfaceDefinitions: []
    readonly property string elevatedNote: "Elevated fallback note."
    readonly property bool tilingActivation: false
    function surface(id) { return null; }
    function setMode(id, mode) {}
    function setTilingActivate(value) {}
}
"@
    Write-Text 'imports/qs/services/WindowsTilingShortcuts.qml' @"
pragma Singleton
import QtQuick
QtObject {
    readonly property bool supported: true
    readonly property string status: "ready"
    readonly property var entries: []
    readonly property string summaryText: ""
}
"@

    # qs.components, qs.components.controls, qs.modules.nexus.common, qs.modules.nexus.pages
    Write-Text 'imports/qs/components/qmldir' @"
module qs.components
StyledText 1.0 StyledText.qml
MaterialIcon 1.0 StyledText.qml
FocusRing 1.0 FocusRing.qml
"@
    Write-Text 'imports/qs/components/StyledText.qml' @"
import QtQuick
Text {
    property bool animate: false
    color: "#e8e8f4"
}
"@
    Write-Text 'imports/qs/components/FocusRing.qml' @"
import QtQuick
Rectangle {
    property bool showing: false
    anchors.fill: parent
    visible: showing
    color: "transparent"
    border.width: 2
    border.color: "#b8c3ff"
}
"@
    Write-Text 'imports/qs/components/controls/qmldir' @"
module qs.components.controls
MenuItem 1.0 MenuItem.qml
StyledTextField 1.0 StyledTextField.qml
"@
    Write-Text 'imports/qs/components/controls/StyledTextField.qml' @"
import QtQuick
TextInput {
    property string placeholderText
    property int verticalPadding: 0
    property var validate
    readonly property bool valid: !validate || !text || !!validate(text)
    property bool isError: false
    color: "#e8e8f4"
}
"@
    Write-Text 'imports/qs/modules/nexus/common/qmldir' @"
module qs.modules.nexus.common
PageBase 1.0 PageBase.qml
SectionHeader 1.0 SectionHeader.qml
ToggleRow 1.0 ToggleRow.qml
SelectRow 1.0 SelectRow.qml
TextFieldRow 1.0 TextFieldRow.qml
StepperRow 1.0 StepperRow.qml
InfoRow 1.0 InfoRow.qml
ConnectedRect 1.0 ConnectedRect.qml
RowButton 1.0 RowButton.qml
"@
    Write-Text 'imports/qs/modules/nexus/common/PageBase.qml' @"
import QtQuick
Item {
    property string title: ""
    readonly property real cappedWidth: Math.min(width - 24, 680)
}
"@
    Write-Text 'imports/qs/modules/nexus/common/ConnectedRect.qml' @"
import QtQuick
import QtQuick.Layouts
Rectangle {
    property bool first: false
    property bool last: false
    property string searchKeywords
    topLeftRadius: first ? 24 : 4
    topRightRadius: first ? 24 : 4
    bottomLeftRadius: last ? 24 : 4
    bottomRightRadius: last ? 24 : 4
    Layout.fillWidth: true
    color: "#23232f"
}
"@
    Write-Text 'imports/qs/modules/nexus/common/SectionHeader.qml' @"
import QtQuick
import QtQuick.Layouts
Text {
    property bool first: false
    Layout.fillWidth: true
}
"@
    Write-Text 'imports/qs/modules/nexus/common/ToggleRow.qml' @"
import QtQuick
import QtQuick.Layouts
Rectangle {
    property bool first: false
    property bool last: false
    property bool disabled: false
    property string text: ""
    property string subtext: ""
    property string searchKeywords
    property bool checked: false
    signal toggled()
    Layout.fillWidth: true
    implicitHeight: 48
    color: "#23232f"
}
"@
    Write-Text 'imports/qs/modules/nexus/common/StepperRow.qml' @"
import QtQuick
import QtQuick.Layouts
ConnectedRect {
    property string label: ""
    property string subtext: ""
    property real value: 0
    property real from: 0
    property real to: 100
    property real stepSize: 1
    signal moved(real value)
    implicitHeight: 48
}
"@
    Write-Text 'imports/qs/modules/nexus/common/InfoRow.qml' @"
import QtQuick
import QtQuick.Layouts
ConnectedRect {
    property string label: ""
    property string subtext: ""
    property var value: ""
    implicitHeight: 48
}
"@
    Write-Text 'imports/qs/modules/nexus/common/RowButton.qml' @"
import QtQuick
import QtQuick.Layouts
ConnectedRect {
    property string icon: ""
    property string text: ""
    property string subtext: ""
    property bool disabled: false
    signal clicked()
    implicitHeight: 44
}
"@
    Write-Text 'imports/qs/modules/nexus/pages/qmldir' @"
module qs.modules.nexus.pages
WindowManagementPage 1.0 WindowManagementPage.qml
TilingRuleEditor 1.0 TilingRuleEditor.qml
"@

    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $qmlExe
    $info.Arguments = '"' + (Join-Path $run 'TilingLayoutControlsTest.qml') + '"'
    $info.WorkingDirectory = $run
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($key in @($info.EnvironmentVariables.Keys)) {
        if ($key -like 'CAELESTIA_*' -or $key -like 'QS_*' -or $key -like 'QML*' -or $key -like 'QT_*' -or $key -like 'XDG_*') {
            $info.EnvironmentVariables.Remove($key)
        }
    }
    $envMap = @{
        CAELESTIA_CONFIG_DIR = "$profile\config"
        CAELESTIA_STATE_DIR = "$profile\state"
        CAELESTIA_RUNTIME_DIR = "$profile\runtime"
        CAELESTIA_CACHE_DIR = "$profile\cache"
        QS_RUNTIME_DIR = "$profile\runtime"
        QS_DISABLE_CRASH_HANDLER = '1'
        QS_WINDOWS_TRAY_HOOK = '0'
        QS_WINDOWS_BLUR = '0'
        XDG_CONFIG_HOME = "$profile\config"
        XDG_STATE_HOME = "$profile\state"
        XDG_DATA_HOME = "$profile\data"
        XDG_CACHE_HOME = "$profile\cache"
        QT_QPA_PLATFORM = 'offscreen'
        QT_QUICK_BACKEND = 'software'
        QT_FORCE_STDERR_LOGGING = '1'
        QT_PLUGIN_PATH = "$QtPrefix\plugins"
        QT_QPA_PLATFORM_PLUGIN_PATH = "$QtPrefix\plugins\platforms"
        QML_IMPORT_PATH = "$imports;$QtPrefix\qml"
        QML2_IMPORT_PATH = "$imports;$QtPrefix\qml"
        QML_DISK_CACHE_PATH = "$profile\cache"
        HOME = $profile
        USERPROFILE = $profile
        APPDATA = "$profile\config"
        LOCALAPPDATA = "$profile\data"
        TEMP = "$profile\temp"
        TMP = "$profile\temp"
    }
    foreach ($key in $envMap.Keys) { $info.EnvironmentVariables[$key] = [string]$envMap[$key] }

    $process = [Diagnostics.Process]::Start($info)
    try {
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        $timedOut = -not $process.WaitForExit(20000)
        if ($timedOut) { $process.Kill(); $process.WaitForExit() }
        $stdout = $outTask.GetAwaiter().GetResult()
        $stderr = $errTask.GetAwaiter().GetResult()
        $exitCode = $process.ExitCode
    } finally { $process.Dispose() }

    $stdoutPath = Join-Path $logRoot "$runName.stdout.log"
    $stderrPath = Join-Path $logRoot "$runName.stderr.log"
    $stdout | Set-Content -LiteralPath $stdoutPath -Encoding UTF8
    $stderr | Set-Content -LiteralPath $stderrPath -Encoding UTF8
    $text = "$stdout`n$stderr"

    $diagnostics = @([regex]::Matches($text,
        '(?im)^.*(?:CAELESTIA_TILING_LAYOUT_CONTROLS_FAIL|ReferenceError|TypeError|SyntaxError|binding loop|Unable to assign|Cannot assign|Cannot read property|is not a type|is not installed|is not a function|is not defined|Cannot call method|failed to load component|Cannot use same item on different windows|Invalid write to global property|exception occurred during delayed function evaluation).*$') |
        ForEach-Object Value)
    $match = [regex]::Match($text, 'CAELESTIA_TILING_LAYOUT_CONTROLS_PASS (\{[^\r\n]+\})(?=\s|$)')
    $payload = $null
    if ($match.Success) {
        try {
            $payload = $match.Groups[1].Value | ConvertFrom-Json
        } catch {
            $diagnostics += "Invalid fixture result JSON: $($_.Exception.Message)"
        }
    }
    $passed = -not $timedOut -and $exitCode -eq 0 -and $diagnostics.Count -eq 0 -and
        $null -ne $payload -and [int]$payload.assertions -ge 105
    $qtVersion = if (Test-Path -LiteralPath $qtPaths -PathType Leaf) { (& $qtPaths --qt-version).Trim() } else { $null }
    $result = [ordered]@{
        passed = $passed
        timedOut = $timedOut
        exitCode = $exitCode
        fixture = $payload
        diagnostics = @($diagnostics)
        sourceRevision = (& git -C $repoRoot rev-parse HEAD).Trim()
        sourceDirty = [bool](& git -C $repoRoot status --porcelain)
        qtVersion = $qtVersion
        runnerSha256 = (Get-FileHash -LiteralPath $qmlExe).Hash
        command = $qmlExe
        arguments = $info.Arguments
        sources = @($stagedSources)
        fakeDirectories = @()
        stage = $null
        stdout = $stdoutPath
        stderr = $stderrPath
    }
    $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath ($stdoutPath -replace '\.stdout\.log$', '.json') -Encoding UTF8
    $result | ConvertTo-Json -Depth 8
    if (-not $result.passed) { throw "Tiling layout controls offscreen fixture failed. See $stdoutPath and $stderrPath." }
} finally {
    $resolved = [IO.Path]::GetFullPath($run)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if ($resolved.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -and
        (Split-Path -Leaf $resolved) -like 'caelestia-tiling-layout-controls-fixture-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue
    }
}
