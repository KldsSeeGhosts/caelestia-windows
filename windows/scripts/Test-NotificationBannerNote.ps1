#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [Parameter(Mandatory)][string]$BuildRoot,
    # Optional directory outside the checkout for visible/hidden page captures.
    [string]$CaptureDirectory
)

# Two offscreen fixtures for the Nexus banner-failure note:
# 1. the real Notifs facade, NotificationsService and wrapper over the
#    staged-models recording fakes (no process, file write, prompt or toast);
# 2. the real staged NotificationsPage over a one-flag Notifs stand-in.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"
$repoRoot = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..").Path
if ($CaptureDirectory) {
    $CaptureDirectory = [IO.Path]::GetFullPath($CaptureDirectory)
    if ($CaptureDirectory.StartsWith($repoRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Captures must stay outside the checkout.'
    }
    New-Item -ItemType Directory -Force -Path $CaptureDirectory | Out-Null
}

$map = Get-Content -LiteralPath (Join-Path $repoRoot 'windows\shell\sources.json') -Raw | ConvertFrom-Json
$production = @('windows/services/notifications/NotificationsService.qml',
    'windows/services/notifications/NotifData.qml',
    'windows/services/notifications/NativeNotificationBackend.qml',
    'windows/services/notifications/Notifs.qml')
$run = Join-Path ([IO.Path]::GetTempPath()) ('caelestia-banner-note-' + [guid]::NewGuid().ToString('N'))
$stage = Join-Path $run 'imports\qs'
$profile = Join-Path $stage 'profile'
$facade = $null
try {
    foreach ($directory in @('state', 'cache', 'config', 'runtime', 'data', 'temp')) {
        New-Item -ItemType Directory -Force -Path (Join-Path $profile $directory) | Out-Null
    }
    foreach ($source in $production) {
        $target = Join-Path $stage $map.PSObject.Properties[$source].Value
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
        Copy-Item -LiteralPath (Join-Path $repoRoot $source) -Destination $target
    }
    $fakes = Join-Path $repoRoot 'windows\tests\fakes\staged-models'
    Copy-Item -Path "$fakes\imports\*" -Destination (Join-Path $run 'imports') -Recurse -Force
    Copy-Item -LiteralPath "$repoRoot\windows\tests\fakes\apps\imports\Quickshell\DesktopEntries.qml" -Destination "$run\imports\Quickshell\DesktopEntries.qml"
    Copy-Item -LiteralPath "$fakes\services\Hypr.qml" -Destination "$stage\services"
    @('module qs.services', 'singleton Notifs 1.0 Notifs.qml', 'NotificationsService 1.0 NotificationsService.qml',
        'NativeNotificationBackend 1.0 NativeNotificationBackend.qml', 'NotifData 1.0 NotifData.qml',
        'singleton Hypr 1.0 Hypr.qml') | Set-Content -LiteralPath "$stage\services\qmldir" -Encoding ASCII
    New-Item -ItemType Directory -Force -Path "$stage\components\misc" | Out-Null
    Copy-Item -Path "$fakes\components\misc\*" -Destination "$stage\components\misc"
    Copy-Item -LiteralPath "$repoRoot\windows\tests\NotificationBannerNoteFacadeTest.qml" -Destination $stage

    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = "$QtPrefix\bin\qml.exe"
    $info.Arguments = '"' + "$stage\NotificationBannerNoteFacadeTest.qml" + '"'
    $info.WorkingDirectory = $stage
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($key in @($info.EnvironmentVariables.Keys)) {
        if ($key -like 'CAELESTIA_*' -or $key -like 'QS_*' -or $key -like 'QML*' -or $key -like 'QT_*') {
            $info.EnvironmentVariables.Remove($key)
        }
    }
    $environment = @{
        QT_QPA_PLATFORM = 'offscreen'; QT_QUICK_BACKEND = 'software'; QT_FORCE_STDERR_LOGGING = '1'
        QT_PLUGIN_PATH = "$QtPrefix\plugins"; QT_QPA_PLATFORM_PLUGIN_PATH = "$QtPrefix\plugins\platforms"
        QML_IMPORT_PATH = "$run\imports;$QtPrefix\qml"; QML2_IMPORT_PATH = "$run\imports;$QtPrefix\qml"
        QML_DISK_CACHE_PATH = "$profile\cache"; HOME = $profile; USERPROFILE = $profile
        APPDATA = "$profile\config"; LOCALAPPDATA = "$profile\data"; TEMP = "$profile\temp"; TMP = "$profile\temp"
    }
    foreach ($key in $environment.Keys) { $info.EnvironmentVariables[$key] = [string]$environment[$key] }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        $timedOut = -not $process.WaitForExit(20000)
        if ($timedOut) { $process.Kill(); $process.WaitForExit() }
        $text = $outTask.GetAwaiter().GetResult() + "`n" + $errTask.GetAwaiter().GetResult()
        $exitCode = $process.ExitCode
    } finally { $process.Dispose() }
    $diagnostics = @([regex]::Matches($text, '(?im)^.*(?:CAELESTIA_BANNER_NOTE_FACADE_FAIL|ReferenceError|TypeError|SyntaxError|binding loop|Unable to assign|Cannot assign|Cannot read property|is not a type|is not installed|is not a function|is not defined|failed to load component).*$') | ForEach-Object Value)
    $match = [regex]::Match($text, 'CAELESTIA_BANNER_NOTE_FACADE_PASS (\{[^\r\n]+\})')
    $payload = if ($match.Success) { $match.Groups[1].Value | ConvertFrom-Json } else { $null }
    $facade = [ordered]@{
        passed = -not $timedOut -and $exitCode -eq 0 -and $diagnostics.Count -eq 0 -and $null -ne $payload -and $payload.assertions -ge 25
        exitCode = $exitCode; timedOut = $timedOut; fixture = $payload; diagnostics = $diagnostics
    }
    if (-not $facade.passed) { $facade.output = $text }
} finally {
    $resolved = [IO.Path]::GetFullPath($run)
    if ((Split-Path -Leaf $resolved) -like 'caelestia-banner-note-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Shell runs all 12 page checks without the optional image grab and save checks.
$minimumPageAssertions = if ($CaptureDirectory) { 14 } else { 12 }
$page = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name banner-note-page -ShellFixture -UseQuickshell `
    -Sources @('windows/tests/NotificationBannerNotePageTest.qml') -FixtureFile 'windows/tests/NotificationBannerNotePageTest.qml' `
    -FakeDirectories @('windows/tests/fakes/notification-banner-note') `
    -Marker CAELESTIA_BANNER_NOTE_PAGE -MinimumAssertions $minimumPageAssertions -TimeoutMs 30000 `
    -Environment @{ CAELESTIA_BANNER_NOTE_CAPTURE = $(if ($CaptureDirectory) { $CaptureDirectory.Replace('\', '/') } else { '' }) } `
    -Render:([bool]$CaptureDirectory)
$result = [ordered]@{ passed = $facade.passed -and $page.passed; facade = $facade; page = $page }
$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw 'Notification banner note fixtures failed.' }
