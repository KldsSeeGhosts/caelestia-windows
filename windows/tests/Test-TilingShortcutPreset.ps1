#requires -Version 5.1
<#
.SYNOPSIS
  Offscreen QML wiring test for tiling shortcut preset activation.
  Stages the real SurfacePolicy.js, SurfacePolicyController.js,
  TilingShortcutPreset.js, WindowsSurfaces.qml and
  WindowsTilingShortcuts.qml against a fake Hotkeys implementing the new
  native contract in a temp profile.
  Runs: pwsh -File windows\tests\Test-TilingShortcutPreset.ps1 -QtPrefix <Qt 6.12.1 msvc2022_64>
#>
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
        Join-Path ([IO.Path]::GetTempPath()) ('caelestia-tiling-preset-' + [guid]::NewGuid().ToString('N'))
    }
}
$OutputRoot = [IO.Path]::GetFullPath($OutputRoot)
if ($OutputRoot -eq $repoRoot -or $OutputRoot.StartsWith($repoRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Fixture output must stay outside the checkout.'
}
New-Item -ItemType Directory -Force -Path $OutputRoot | Out-Null

# Loaded binds as the backend describes the shipped table: inherited defaults
# carry a deduplicated identity ("global:app:name", "@keys" when shared);
# case extras stay explicit (no identity) unless they model a shipped default.
function ConvertTo-LoadedBinds($table) {
    $ids = foreach ($bind in $table) {
        if ($bind.action -eq 'global') {
            $parts = $bind.name -split ':', 2
            "global:$($parts[0]):$($parts[1])"
        } elseif ($bind.action -eq 'exec') {
            "exec:$($bind.command)"
        } else {
            $bind.action
        }
    }
    $result = @()
    for ($i = 0; $i -lt $table.Count; $i++) {
        $copy = [ordered]@{}
        foreach ($property in $table[$i].PSObject.Properties) {
            $copy[$property.Name] = $property.Value
        }
        if (@($ids | Where-Object { $_ -eq $ids[$i] }).Count -gt 1) {
            $copy['identity'] = "$($ids[$i])@$($table[$i].keys)"
        } else {
            $copy['identity'] = $ids[$i]
        }
        $result += [pscustomobject]$copy
    }
    return $result
}

$shippedBinds = (Get-Content -LiteralPath (Join-Path $repoRoot 'defaults\windows\keybinds.json') -Raw | ConvertFrom-Json).binds
$shippedLoaded = ConvertTo-LoadedBinds $shippedBinds

$conflictLoaded = @($shippedLoaded) + @(
    [pscustomobject][ordered]@{ keys = 'Win+BracketRight'; action = 'exec'; command = 'everything.exe'; description = 'Open Everything' }
    [pscustomobject][ordered]@{ keys = 'Super+Backslash'; action = 'global'; name = 'caelestia:dashboard'; identity = 'global:caelestia:dashboard@Super+Backslash' }
)

$cases = @(
    @{
        name = 'preview-and-activate'; legacyHotkeys = $false
        windows = [pscustomobject][ordered]@{ tiling = [pscustomobject][ordered]@{ enabled = $false } }
        loaded = $shippedLoaded; tilingSupported = $true; refuseTiling = $false; loadedThrows = $false
    }
    @{
        name = 'restart-activation'; legacyHotkeys = $false
        windows = [pscustomobject][ordered]@{ tilingShortcuts = [pscustomobject][ordered]@{ activate = $true } }
        loaded = $shippedLoaded; tilingSupported = $true; refuseTiling = $false; loadedThrows = $false
    }
    @{
        name = 'legacy-choice-no-activate'; legacyHotkeys = $false
        windows = [pscustomobject][ordered]@{ tilingShortcuts = [pscustomobject][ordered]@{ enabled = $true } }
        loaded = $shippedLoaded; tilingSupported = $true; refuseTiling = $false; loadedThrows = $false
    }
    @{
        name = 'user-conflict'; legacyHotkeys = $false
        windows = [pscustomobject][ordered]@{ tiling = [pscustomobject][ordered]@{ enabled = $true; mode = 'interactive'; layout = 'scrolling' } }
        loaded = $conflictLoaded; tilingSupported = $true; refuseTiling = $false; loadedThrows = $false
    }
    @{
        name = 'refusal-fallback'; legacyHotkeys = $false
        windows = [pscustomobject]@{}
        loaded = $shippedLoaded; tilingSupported = $true; refuseTiling = $true; loadedThrows = $false
    }
    @{
        name = 'hook-unavailable'; legacyHotkeys = $false
        windows = [pscustomobject]@{}
        loaded = $shippedLoaded; tilingSupported = $true; refuseTiling = $false; loadedThrows = $true
    }
    @{
        name = 'unsupported-legacy-backend'; legacyHotkeys = $true
        windows = [pscustomobject]@{}
        loaded = $shippedLoaded; tilingSupported = $false; refuseTiling = $false; loadedThrows = $false
    }
    @{
        name = 'hook-inactive-then-recover'; legacyHotkeys = $false
        windows = [pscustomobject]@{}
        loaded = $shippedLoaded; tilingSupported = $true; refuseTiling = $false; loadedThrows = $false
    }
    @{
        name = 'read-failure-releases-and-recovers'; legacyHotkeys = $false
        windows = [pscustomobject]@{}
        loaded = $shippedLoaded; tilingSupported = $true; refuseTiling = $false; loadedThrows = $false
    }
    @{
        name = 'mixed-malformed-loaded-binds'; legacyHotkeys = $false
        windows = [pscustomobject]@{}
        loaded = $shippedLoaded; tilingSupported = $true; refuseTiling = $false; loadedThrows = $false; loadedMixedMalformed = $false
    }
)

$fakeRoot = Join-Path $repoRoot 'windows\tests\fakes\tiling-shortcuts-wiring'
$results = New-Object 'System.Collections.Generic.List[object]'
$failed = $false

foreach ($case in $cases) {
    $run = Join-Path ([IO.Path]::GetTempPath()) ('caelestia-tsp-' + $case.name + '-' + [guid]::NewGuid().ToString('N'))
    $imports = Join-Path $run 'imports'
    $qsRoot = Join-Path $imports 'qs'
    $servicesDir = Join-Path $qsRoot 'services'
    try {
        New-Item -ItemType Directory -Force -Path $servicesDir | Out-Null
        Copy-Item -Path (Join-Path $fakeRoot 'imports\*') -Destination $imports -Recurse -Force
        Copy-Item -Path (Join-Path $fakeRoot 'services\*') -Destination $servicesDir -Recurse -Force

        foreach ($file in @('SurfacePolicy.js', 'SurfacePolicyController.js', 'TilingShortcutPreset.js', 'WindowsSurfaces.qml', 'WindowsTilingShortcuts.qml')) {
            Copy-Item -LiteralPath (Join-Path $repoRoot "windows\services\keybinds\$file") -Destination (Join-Path $servicesDir $file) -Force
        }
        if ($case.legacyHotkeys) {
            Copy-Item -LiteralPath (Join-Path $imports 'Quickshell\Windows\HotkeysLegacy.qml') -Destination (Join-Path $imports 'Quickshell\Windows\Hotkeys.qml') -Force
        }

        $config = [ordered]@{
            ENV = @{ CAELESTIA_TEST_CASE = $case.name }
            LOADED_BINDS = @($case.loaded)
            WINDOWS = $case.windows
        }
        $hookActive = if ($null -eq $case.hookActive) { $true } else { $case.hookActive }
        $loadedMalformed = if ($null -eq $case.loadedMalformed) { $false } else { $case.loadedMalformed }
        $loadedMixedMalformed = if ($null -eq $case.loadedMixedMalformed) { $false } else { $case.loadedMixedMalformed }
        $configJs = ".pragma library`nconst ENV = $($config.ENV | ConvertTo-Json -Compress);`nconst LOADED_BINDS = $($config.LOADED_BINDS | ConvertTo-Json -Depth 10 -Compress);`nconst WINDOWS = $($config.WINDOWS | ConvertTo-Json -Depth 10 -Compress);`nconst TILING_SUPPORTED = $($case.tilingSupported.ToString().ToLower());`nconst REFUSE_TILING = $($case.refuseTiling.ToString().ToLower());`nconst LOADED_THROWS = $($case.loadedThrows.ToString().ToLower());`nconst HOOK_ACTIVE = $($hookActive.ToString().ToLower());`nconst LOADED_MALFORMED = $($loadedMalformed.ToString().ToLower());`nconst LOADED_MIXED_MALFORMED = $($loadedMixedMalformed.ToString().ToLower());`n"
        [IO.File]::WriteAllText((Join-Path $imports 'Quickshell\TestConfig.js'), $configJs, (New-Object Text.UTF8Encoding($false)))
        Copy-Item -LiteralPath (Join-Path $imports 'Quickshell\TestConfig.js') -Destination (Join-Path $imports 'Caelestia\Config\TestConfig.js') -Force

        $testQml = Join-Path $qsRoot 'WindowsTilingShortcutsTest.qml'
        Copy-Item -LiteralPath (Join-Path $repoRoot 'windows\tests\WindowsTilingShortcutsTest.qml') -Destination $testQml -Force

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
        $passMatch = [regex]::Match($combined, 'CAELESTIA_TILING_PRESET_PASS (\{.*\})')
        $failLines = @($combined -split "`r?`n" | Where-Object { $_ -match 'CAELESTIA_TILING_PRESET_FAIL|ReferenceError|TypeError|qml: .*Error|file:///.*:\d+:' })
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
    assertions = [int]($results | ForEach-Object { $_.fixture.assertions } | Measure-Object -Sum).Sum
}
$summary | ConvertTo-Json -Depth 10
if ($failed) { exit 1 }
exit 0
