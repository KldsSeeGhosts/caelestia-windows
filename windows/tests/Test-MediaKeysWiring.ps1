#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$QtPrefix,
    [string]$OutputRoot
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..").Path
$qmlExe = Join-Path $QtPrefix 'bin\qml.exe'
if (-not (Test-Path -LiteralPath $qmlExe)) {
    throw "Missing Qt QML runner: $qmlExe"
}

if (-not $OutputRoot) {
    $OutputRoot = if ($env:CAELESTIA_TEST_OUTPUT_ROOT) {
        $env:CAELESTIA_TEST_OUTPUT_ROOT
    } else {
        Join-Path ([IO.Path]::GetTempPath()) ('caelestia-media-keys-wiring-' + [guid]::NewGuid().ToString('N'))
    }
}
$OutputRoot = [IO.Path]::GetFullPath($OutputRoot)
if ($OutputRoot -eq $repoRoot -or $OutputRoot.StartsWith($repoRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Fixture output must stay outside the checkout.'
}
New-Item -ItemType Directory -Force -Path $OutputRoot | Out-Null

$shippedPath = Join-Path $repoRoot 'defaults\windows\keybinds.json'
$shippedBinds = (Get-Content -LiteralPath $shippedPath -Raw | ConvertFrom-Json).binds
$shippedJson = $shippedBinds | ConvertTo-Json -Depth 10 -Compress

$fakeRoot = Join-Path $repoRoot 'windows\tests\fakes\media-keys-wiring'
$cases = @(
    @{
        name = 'disabled-no-construction'
        useProbeServices = $true
        legacyHotkeys = $false
        env = @{
            CAELESTIA_TEST_CASE = 'disabled-no-construction'
            CAELESTIA_WINDOWS_AUDIO = '0'
            CAELESTIA_WINDOWS_AUDIO_CONTROLS = '0'
            CAELESTIA_WINDOWS_MEDIA = '0'
            CAELESTIA_WINDOWS_MEDIA_CONTROLS = '0'
        }
    },
    @{
        name = 'observation-only-no-construction'
        useProbeServices = $true
        legacyHotkeys = $false
        env = @{
            CAELESTIA_TEST_CASE = 'observation-only-no-construction'
            CAELESTIA_WINDOWS_AUDIO = '1'
            CAELESTIA_WINDOWS_AUDIO_CONTROLS = '0'
            CAELESTIA_WINDOWS_MEDIA = '1'
            CAELESTIA_WINDOWS_MEDIA_CONTROLS = '0'
        }
    },
    @{
        name = 'unsupported-legacy-backend'
        useProbeServices = $true
        legacyHotkeys = $true
        env = @{
            CAELESTIA_TEST_CASE = 'unsupported-legacy-backend'
            CAELESTIA_WINDOWS_AUDIO = '1'
            CAELESTIA_WINDOWS_AUDIO_CONTROLS = '1'
            CAELESTIA_WINDOWS_MEDIA = '1'
            CAELESTIA_WINDOWS_MEDIA_CONTROLS = '1'
        }
    },
    @{
        name = 'live-wired-services'
        useProbeServices = $false
        legacyHotkeys = $false
        env = @{
            CAELESTIA_TEST_CASE = 'live-wired-services'
            CAELESTIA_WINDOWS_AUDIO = '1'
            CAELESTIA_WINDOWS_AUDIO_CONTROLS = '1'
            CAELESTIA_WINDOWS_MEDIA = '1'
            CAELESTIA_WINDOWS_MEDIA_CONTROLS = '1'
        }
    }
)

$results = New-Object 'System.Collections.Generic.List[object]'
$failed = $false

foreach ($case in $cases) {
    $run = Join-Path ([IO.Path]::GetTempPath()) ('caelestia-mkw-' + $case.name + '-' + [guid]::NewGuid().ToString('N'))
    $imports = Join-Path $run 'imports'
    $qsRoot = Join-Path $imports 'qs'
    $servicesDir = Join-Path $qsRoot 'services'
    try {
        New-Item -ItemType Directory -Force -Path $servicesDir | Out-Null
        Copy-Item -Path (Join-Path $fakeRoot 'imports\*') -Destination $imports -Recurse -Force
        Copy-Item -Path (Join-Path $fakeRoot 'services\*') -Destination $servicesDir -Recurse -Force

        # Real unmodified production policy & facade files.
        foreach ($file in @('SurfacePolicy.js', 'SurfacePolicyController.js', 'TilingShortcutPreset.js', 'WindowsSurfaces.qml')) {
            Copy-Item -LiteralPath (Join-Path $repoRoot "windows\services\keybinds\$file") -Destination (Join-Path $servicesDir $file) -Force
        }
        Copy-Item -LiteralPath (Join-Path $repoRoot 'windows\services\audio\AudioService.qml') -Destination (Join-Path $servicesDir 'AudioService.qml') -Force
        Copy-Item -LiteralPath (Join-Path $repoRoot 'windows\services\media\PlayersService.qml') -Destination (Join-Path $servicesDir 'PlayersService.qml') -Force

        if ($case.useProbeServices) {
            Copy-Item -LiteralPath (Join-Path $fakeRoot 'probe-services\Audio.qml') -Destination (Join-Path $servicesDir 'Audio.qml') -Force
            Copy-Item -LiteralPath (Join-Path $fakeRoot 'probe-services\Players.qml') -Destination (Join-Path $servicesDir 'Players.qml') -Force
        } else {
            Copy-Item -LiteralPath (Join-Path $repoRoot 'windows\services\audio\Audio.qml') -Destination (Join-Path $servicesDir 'Audio.qml') -Force
            Copy-Item -LiteralPath (Join-Path $repoRoot 'windows\services\media\Players.qml') -Destination (Join-Path $servicesDir 'Players.qml') -Force
        }

        if ($case.legacyHotkeys) {
            Copy-Item -LiteralPath (Join-Path $imports 'Quickshell\Windows\HotkeysLegacy.qml') -Destination (Join-Path $imports 'Quickshell\Windows\Hotkeys.qml') -Force
        }

        $envJson = $case.env | ConvertTo-Json -Compress
        $configJs = ".pragma library`nconst ENV = $envJson;`nconst SHIPPED_BINDS = $shippedJson;`n"
        [IO.File]::WriteAllText((Join-Path $imports 'Quickshell\TestConfig.js'), $configJs, (New-Object Text.UTF8Encoding($false)))

        $testQml = Join-Path $qsRoot 'WindowsSurfacesMediaKeysTest.qml'
        Copy-Item -LiteralPath (Join-Path $repoRoot 'windows\tests\WindowsSurfacesMediaKeysTest.qml') -Destination $testQml -Force

        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = $qmlExe
        $info.Arguments = "`"$testQml`""
        $info.WorkingDirectory = $qsRoot
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        foreach ($key in @($info.EnvironmentVariables.Keys)) {
            if ($key -like 'CAELESTIA_*' -or $key -like 'QS_*' -or $key -like 'QML*' -or $key -like 'QT_*') {
                $info.EnvironmentVariables.Remove($key)
            }
        }
        $info.EnvironmentVariables['PATH'] = "$QtPrefix\bin;$env:PATH"
        $info.EnvironmentVariables['QT_QPA_PLATFORM'] = 'offscreen'
        $info.EnvironmentVariables['QT_PLUGIN_PATH'] = Join-Path $QtPrefix 'plugins'
        $info.EnvironmentVariables['QT_QPA_PLATFORM_PLUGIN_PATH'] = Join-Path $QtPrefix 'plugins\platforms'
        $info.EnvironmentVariables['QT_QUICK_BACKEND'] = 'software'
        $info.EnvironmentVariables['QT_FORCE_STDERR_LOGGING'] = '1'
        $info.EnvironmentVariables['QML_IMPORT_PATH'] = "$imports;$QtPrefix\qml"
        $info.EnvironmentVariables['QML2_IMPORT_PATH'] = "$imports;$QtPrefix\qml"
        $info.EnvironmentVariables['QML_DISK_CACHE_PATH'] = Join-Path $run 'cache'
        $info.EnvironmentVariables['QT_LOGGING_RULES'] = 'qt.qml.connections=true'

        $proc = [Diagnostics.Process]::Start($info)
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        $timedOut = -not $proc.WaitForExit(15000)
        if ($timedOut) { $proc.Kill(); $proc.WaitForExit() }
        $stdout = $stdoutTask.GetAwaiter().GetResult()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        $stdout | Set-Content -LiteralPath (Join-Path $OutputRoot "$($case.name).stdout.log") -Encoding UTF8
        $stderr | Set-Content -LiteralPath (Join-Path $OutputRoot "$($case.name).stderr.log") -Encoding UTF8

        $combined = "$stdout`n$stderr"
        $passMatch = [regex]::Match($combined, 'CAELESTIA_MEDIA_KEYS_WIRING_PASS (\{.*\})')
        $failLines = @($combined -split "`r?`n" | Where-Object { $_ -match 'CAELESTIA_MEDIA_KEYS_WIRING_FAIL|ReferenceError|TypeError|qml: .*Error|file:///.*:\d+:' })
        $payload = if ($passMatch.Success) { $passMatch.Groups[1].Value | ConvertFrom-Json } else { $null }
        $passed = (-not $timedOut) -and ($proc.ExitCode -eq 0) -and ($failLines.Count -eq 0) -and
            ($payload.caseName -eq $case.name) -and ($payload.assertions -gt 0)
        if (-not $passed) { $failed = $true }
        $results.Add([ordered]@{
            case = $case.name
            passed = $passed
            exitCode = $proc.ExitCode
            timedOut = $timedOut
            fixture = $payload
            diagnostics = $failLines
        })
    } finally {
        Remove-Item -LiteralPath $run -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$summary = [ordered]@{
    passed = -not $failed
    cases = $results
    # Pair receipts count the last assertion marker in each command log.
    assertions = [int]($results | ForEach-Object { $_.fixture.assertions } | Measure-Object -Sum).Sum
}
$summary | ConvertTo-Json -Depth 10
if ($failed) { exit 1 }
exit 0
