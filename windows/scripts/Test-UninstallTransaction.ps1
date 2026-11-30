[CmdletBinding()]
param(
    [string]$OutputRoot,
    # Negative control: read only this revision's uninstall into the sandbox.
    [ValidatePattern('^$|^[a-f0-9]{40}$')][string]$UninstallSourceRevision = '',
    [ValidatePattern('^$|^[a-f0-9]{40}$')][string]$ManageSourceRevision = '',
    [switch]$StaleReadOnly,
    [int]$LaneCount = 6
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Caelestia-InstallCommon.ps1')
. "$PSScriptRoot\Test-Common.ps1"
Set-Alias -Name Assert -Value Assert-TestAttempted
if (-not $OutputRoot) {
    $OutputRoot = Join-Path ([IO.Path]::GetTempPath()) ('caelestia-uninstall-transaction-' + [guid]::NewGuid().ToString('N'))
}
$OutputRoot = Resolve-CaelestiaDirectory $OutputRoot
if (Test-Path -LiteralPath $OutputRoot) {
    Assert-CaelestiaNoReparsePoints $OutputRoot
    $marker = Join-Path $OutputRoot '.erm629-fixture-owner'
    if (-not (Test-Path -LiteralPath $marker) -or
        [IO.File]::ReadAllText($marker) -ne 'caelestia-uninstall-transaction-v1') {
        throw 'Output directory exists without this fixture ownership marker.'
    }
} else {
    [IO.Directory]::CreateDirectory($OutputRoot) | Out-Null
    [IO.File]::WriteAllText((Join-Path $OutputRoot '.erm629-fixture-owner'), 'caelestia-uninstall-transaction-v1')
}
$runRoot = Join-Path $OutputRoot ('run-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($runRoot) | Out-Null
$script:assertions = 0
$script:children = @()
$script:scenarios = @()
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $repoRoot 'windows\capture\Source.ps1')
$captureSource = Get-CaelestiaCaptureSource $repoRoot
$revision = (& git -C $repoRoot rev-parse HEAD).Trim()
$uninstallText = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Uninstall-Caelestia.ps1'))
$manageText = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Manage-Caelestia.ps1'))
if ($UninstallSourceRevision) {
    $uninstallText = (& git -C $repoRoot show "${UninstallSourceRevision}:windows/scripts/Uninstall-Caelestia.ps1") -join "`n"
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read negative-control revision.' }
}
if ($ManageSourceRevision) {
    $manageText = (& git -C $repoRoot show "${ManageSourceRevision}:windows/scripts/Manage-Caelestia.ps1") -join "`n"
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read negative-control Manage revision.' }
}
$boundary = Join-Path $PSScriptRoot 'UninstallTransaction-FixtureBoundary.ps1'
$importBoundary = "`r`n. '" + $boundary.Replace("'", "''") + "'"
function Replace-Exactly([string]$Text, [string]$Old, [string]$New) {
    if ([regex]::Matches($Text, [regex]::Escape($Old)).Count -ne 1) { throw 'Fixture injection boundary changed; refusing to run.' }
    return $Text.Replace($Old, $New)
}
function Write-FixtureText([string]$Path, [string]$Text) {
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
}
# The invariant part of a case is identical across every scenario, so it is
# built once and cloned. Only the install records embed per-case paths.
function New-CaseTemplate([string]$Case) {
    $prefix = Join-Path $case 'prefix'
    $profile = Join-Path $case 'profile'
    $scripts = Join-Path $case 'scripts'
    [IO.Directory]::CreateDirectory($scripts) | Out-Null
    foreach ($name in @('Caelestia-InstallCommon.ps1', 'Caelestia-Versions.ps1', 'Manage-Caelestia.ps1',
        'Switch-CaelestiaToWindows.ps1', 'Caelestia-Launcher.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $scripts
    }
    foreach ($name in @('Caelestia-SemVer.ps1', 'Caelestia-UpdateTrust.ps1', 'Caelestia-Update.ps1', 'Caelestia-UpdateSecurity.cs')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $scripts
    }
    $import = ". (Join-Path `$PSScriptRoot 'Caelestia-InstallCommon.ps1')"
    $manage = Replace-Exactly $manageText $import ($import + $importBoundary + "`r`nInvoke-FixtureBoundary 'entry'")
    # Pause after the real mutable read, not a fabricated selector. Old Manage
    # read before locking; the changed path reads only after acquiring.
    $manage = $manage.Replace('$record = Read-CaelestiaInstall $Prefix',
        "`$record = Read-CaelestiaInstall `$Prefix`r`nInvoke-FixtureBoundary 'record-read'")
    Write-FixtureText (Join-Path $scripts 'Manage-Caelestia.ps1') $manage
    $sourceInstall = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Install-Caelestia.ps1'))
    Write-FixtureText (Join-Path $scripts 'Install-Caelestia.ps1') (Replace-Exactly $sourceInstall $import ($import + $importBoundary))
    $fixtureCapture = Join-Path $case 'source-repo\windows\capture'
    [IO.Directory]::CreateDirectory($fixtureCapture) | Out-Null
    Copy-Item -LiteralPath (Join-Path $repoRoot 'windows\capture\Source.ps1') -Destination $fixtureCapture
    # Source installer preflight runs against data-only prerequisites. Tests
    # either refuse busy, or throw at its first post-lock external boundary,
    # before assembly, deployment or compilation can execute.
    foreach ($relative in @('source-build\quickshell\qs.exe', 'source-build\quickshell\caelestia-elevated-helper.exe',
        'source-build\install\caelestia-capture.exe',
        'source-build\install\qml\Caelestia\Windows\qmldir', 'source-build\install\qml\M3Shapes\qmldir',
        'source-qt\bin\windeployqt.exe', 'source-crt\msvcp140.dll',
        'source-crt\vcruntime140.dll', 'source-crt\vcruntime140_1.dll', 'source-repo\fixture.txt')) {
        Write-FixtureText (Join-Path $case $relative) 'synthetic prerequisite; never execute'
    }
    [IO.Directory]::CreateDirectory((Join-Path $case 'tasks')) | Out-Null
    $uninstall = Replace-Exactly $uninstallText $import ($import + $importBoundary)
    # By default the boundary replaces the single integration cleanup function,
    # so the real uninstall reaches no registry key, Start-menu directory or COM
    # shortcut. The two integration-failure cases switch the boundary to real
    # cleanup against disposable files and HKCU test roots only.
    Write-FixtureText (Join-Path $scripts 'Uninstall-Caelestia.ps1') $uninstall
    $launcher = @'
param($Prefix, $Command = 'Start', [switch]$PreparedSchemeRuntime)
. (Join-Path $PSScriptRoot 'Caelestia-InstallCommon.ps1')
$fixtureRoot = $env:CAELESTIA_FIXTURE_PREFIX
# Uninstall calls the stable entry. Upgrade and rollback call the retained
# payload directly, with that payload's directory as -Prefix.
if ($Command -ne 'Quit' -or -not $fixtureRoot -or -not (Test-CaelestiaSamePath $Prefix $PSScriptRoot) -or
    (-not (Test-CaelestiaSamePath $Prefix $fixtureRoot) -and
     -not (Test-CaelestiaSamePath (Split-Path -Parent $Prefix) (Join-Path $fixtureRoot 'versions')))) {
    throw 'Blocked unexpected fixture launcher command.'
}
Add-Content -LiteralPath (Join-Path $env:CAELESTIA_FIXTURE_CONTROL 'boundaries.txt') -Value 'quit'
'@
    # A complete synthetic release passes the REAL manifest/path/hash verifier.
    # Its EXE/DLL files are data only; launch/task boundaries above never run them.
    $bundle = Join-Path $case 'bundle'
    $required = @(
        'Install.cmd', 'Install-CaelestiaRelease.ps1', 'INSTALL-RELEASE.md',
        'payload/qs.exe', 'payload/glazier.exe', 'payload/qt.conf',
        'payload/caelestia-elevated-helper.exe', 'payload/Caelestia-ElevatedHelper.ps1',
        'payload/Qt6Core.dll', 'payload/Qt6Qml.dll', 'payload/Qt6Quick.dll',
        'payload/plugins/platforms/qwindows.dll', 'payload/qml/Caelestia/Windows/qmldir',
        'payload/qml/M3Shapes/qmldir', 'payload/m3shapes.dll', 'payload/shell/shell.qml',
        'payload/shell/sources.json', 'payload/defaults/shell.json', 'payload/defaults/windows.json',
        'payload/defaults/keybinds.json', 'payload/DesktopTakeover.dll', 'payload/DesktopTakeover.build.json',
        'payload/Start-Caelestia.ps1', 'payload/Start-CaelestiaEntry.ps1',
        'payload/Manage-Caelestia.ps1', 'payload/Uninstall-Caelestia.ps1',
        'payload/Caelestia-InstallCommon.ps1', 'payload/Caelestia-Versions.ps1',
        'payload/Switch-CaelestiaToWindows.ps1', 'payload/Caelestia-Launcher.ps1',
        'payload/Caelestia-SemVer.ps1', 'payload/Caelestia-Update.ps1',
        'payload/Caelestia-UpdateTrust.ps1', 'payload/Caelestia-UpdateSecurity.cs',
        'payload/Start-DesktopShell.ps1', 'payload/Watch-DesktopShell.ps1', 'payload/Restore-Desktop.ps1',
        'payload/Install-SchemeRuntime.ps1', 'payload/Get-AccountPicture.ps1', 'payload/Banner-Suppression.ps1',
        'payload/scheme/requirements.lock.txt', 'payload/scheme/win_scheme.py', 'payload/scheme/fcntl.py',
        'payload/licenses/LICENSE', 'payload/licenses/THIRD-PARTY-NOTICES.md',
        'payload/licenses/sources.lock.json', 'payload/licenses/Glazier-LICENSE',
        'payload/licenses/Glazier-THIRD_PARTY_NOTICES.md', 'payload/licenses/M3Shapes-LICENSE',
        'payload/licenses/Quickshell-LICENSE', 'payload/licenses/Qt/LGPL-3.0.txt'
    )
    foreach ($relative in $required) { Write-FixtureText (Join-Path $bundle $relative) 'synthetic fixture data' }
    foreach ($name in @('Caelestia-InstallCommon.ps1', 'Caelestia-Versions.ps1', 'Manage-Caelestia.ps1', 'Uninstall-Caelestia.ps1',
        'Switch-CaelestiaToWindows.ps1', 'Caelestia-Launcher.ps1',
        'Caelestia-SemVer.ps1', 'Caelestia-UpdateTrust.ps1', 'Caelestia-Update.ps1', 'Caelestia-UpdateSecurity.cs')) {
        Copy-Item -LiteralPath (Join-Path $scripts $name) -Destination (Join-Path $bundle "payload\$name") -Force
    }
    foreach ($name in @('Start-Caelestia.ps1', 'Start-CaelestiaEntry.ps1')) {
        Write-FixtureText (Join-Path $bundle "payload\$name") $launcher
    }
    $releaseScript = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Install-CaelestiaRelease.ps1'))
    $releaseImport = ". (Join-Path `$payloadSource 'Caelestia-InstallCommon.ps1')"
    $releaseScript = Replace-Exactly $releaseScript $releaseImport ($releaseImport + $importBoundary)
    # This copy installs inert data through mocked launch/integration boundaries,
    # including on Server 2022 CI. It does not qualify the real Windows 11 app.
    # Keep the native Windows/x64 checks; exclude only the app's OS-build floor.
    $releaseScript = Replace-Exactly $releaseScript `
        'if ([Environment]::OSVersion.Version.Build -lt 22000) {' 'if ($false) {'
    # The machine's VC runtime is not a prerequisite for data-only fixtures.
    $releaseScript = Replace-Exactly $releaseScript `
        'if (-not (Test-ReleaseVCRuntime ([version]$release.prerequisites.visualCppRuntime.minimumVersion))) {' `
        'if (-not ($true)) {'
    Write-FixtureText (Join-Path $bundle 'Install-CaelestiaRelease.ps1') $releaseScript
    $header = "//@ pragma DataDir @CAELESTIA_PROFILE@/data`n//@ pragma StateDir @CAELESTIA_PROFILE@/state`n//@ pragma CacheDir @CAELESTIA_PROFILE@/cache`n"
    Write-FixtureText (Join-Path $bundle 'payload\shell\shell.qml') ($header + 'fixture')
    Write-FixtureText (Join-Path $bundle 'payload\shell\sources.json') '[{"staged":"shell.qml","stagedSha256":"fixture"}]'
    $backend = '2965cccd7964a00cbe07ada947d4a739e645c723'
    $files = foreach ($relative in $required) {
        $path = Join-Path $bundle $relative
        @{ path = $relative; size = (Get-Item -LiteralPath $path).Length; sha256 = (Get-FileHash -LiteralPath $path).Hash }
    }
    $manifest = @{
        schema = 'caelestia-windows-release'; version = 1; platform = 'windows-x64'
        sourceRevision = $revision; nativeSourceRevision = $revision; backendRevision = $backend
        releaseId = 'uninstall-fixture'; relocation = 'profile-pragmas-v1'; files = @($files)
        elevatedHelper = 'scheduled-task-v1'
        dependencies = @{
            quickshell = @{ revision = $backend }
            glazier = @{ revision = '37f795041cbbb32ed46cba103f3f000a3a99ac13' }
            m3shapes = @{ revision = '32ad9ce328bb77ed349b40a3be10ee9ea610b8ab' }
        }
        prerequisites = @{ visualCppRuntime = @{
            deployment = 'system'; architecture = 'x64'; minimumVersion = '14.44.35211.0'
            downloadUrl = 'https://aka.ms/vc14/vc_redist.x64.exe'
        } }
    }
    Write-FixtureText (Join-Path $bundle 'release.json') ($manifest | ConvertTo-Json -Depth 10)
    # Two disposable valid retained versions, not a live installation.
    foreach ($id in @('v1', 'v2')) {
        $runtime = Join-Path $prefix "versions\$id"
        [IO.Directory]::CreateDirectory($runtime) | Out-Null
        foreach ($name in @('Caelestia-InstallCommon.ps1', 'Caelestia-Versions.ps1', 'Manage-Caelestia.ps1', 'Uninstall-Caelestia.ps1',
            'Switch-CaelestiaToWindows.ps1', 'Caelestia-Launcher.ps1',
            'Caelestia-SemVer.ps1', 'Caelestia-UpdateTrust.ps1', 'Caelestia-Update.ps1', 'Caelestia-UpdateSecurity.cs')) {
            Copy-Item -LiteralPath (Join-Path $scripts $name) -Destination $runtime
        }
        Write-FixtureText (Join-Path $runtime 'Start-CaelestiaEntry.ps1') $launcher
        Write-FixtureText (Join-Path $runtime 'Start-Caelestia.ps1') $launcher
        Write-FixtureText (Join-Path $runtime 'qs.exe') $id
        $script:caseExecutableHash[$id] = (Get-FileHash -LiteralPath (Join-Path $runtime 'qs.exe')).Hash
    }
    Write-FixtureText (Join-Path $profile 'config\sentinel.txt') 'owned profile content'
    Write-FixtureText (Join-Path $profile 'cache\sentinel.txt') 'owned cache content'
    Write-FixtureText (Join-Path $case 'localappdata\quickshell\cache\crashes\other\other-123.dmp') 'shared crash content'
    Write-FixtureText (Join-Path $profile 'state\update-operation.json') '{"schema":1,"phase":"fixture"}'
    Write-FixtureText (Join-Path $case 'unrelated-profile\sentinel.txt') 'unrelated profile content'
    Write-FixtureText (Join-Path $case 'integration\shortcut.lnk') 'owned shortcut'
    Write-FixtureText (Join-Path $case 'integration\switch-back.lnk') 'owned switch-back shortcut'
    Write-FixtureText (Join-Path $case 'integration\desktop.lnk') 'owned desktop shortcut'
}
$script:caseExecutableHash = @{}
$script:caseTemplate = $null
function New-Case([string]$Name, [switch]$RealIntegration) {
    $case = Join-Path $runRoot $Name
    if (-not $script:caseTemplate) {
        $script:caseTemplate = Join-Path $runRoot '.template'
        New-CaseTemplate $script:caseTemplate
    }
    foreach ($dir in [IO.Directory]::EnumerateDirectories($script:caseTemplate, '*', [IO.SearchOption]::AllDirectories)) {
        [IO.Directory]::CreateDirectory($dir.Replace($script:caseTemplate, $case)) | Out-Null
    }
    foreach ($file in [IO.Directory]::EnumerateFiles($script:caseTemplate, '*', [IO.SearchOption]::AllDirectories)) {
        [IO.File]::Copy($file, $file.Replace($script:caseTemplate, $case))
    }
    $prefix = Join-Path $case 'prefix'
    $profile = Join-Path $case 'profile'
    foreach ($id in @('v1', 'v2')) {
        $runtime = Join-Path $prefix "versions\$id"
        $record = @{
            product = 'caelestia-windows'; version = 1; prefix = $runtime; installRoot = $prefix; versionId = $id
            profile = $profile; installId = 'erm629-fixture'; sourceRevision = $revision
            executableSha256 = $script:caseExecutableHash[$id]
        }
        Write-FixtureText (Join-Path $runtime 'install.json') ($record | ConvertTo-Json)
    }
    $current = Read-CaelestiaInstall (Join-Path $prefix 'versions\v2')
    Write-CaelestiaJsonAtomic (Join-Path $prefix 'install.json') (New-CaelestiaRootRecord $prefix $current 'v1')
    Copy-CaelestiaRootEntries $prefix (Join-Path $prefix 'versions\v2')
    Write-CaelestiaProfileOwner $profile $prefix 'erm629-fixture' $true
    # Prefix-derived per-user entries, simulated as data. The fixture boundary
    # proves the real uninstall calls the single integration cleanup, and
    # Assert-Uninstalled proves this whole directory is emptied. The real-
    # integration cases use only the three shortcut files and a disposable HKCU
    # root, so the production cleanup and its snapshot/restore run unchanged.
    if (-not $RealIntegration) {
        Write-FixtureText (Join-Path $case 'integration\fixture-run') 'owned run value'
        Write-FixtureText (Join-Path $case 'integration\apps-features.json') 'owned Apps & features entry'
    }
    $script:case = $case
    return $case
}
function Start-Worker([string]$Case, [string]$Operation, [string]$Pause = '', [bool]$Purge = $false,
    [bool]$KeepAlive = $false, [bool]$ThrowAtBoundary = $false, [bool]$AliasPrefix = $false, [string]$OperationId = '',
    [switch]$RealIntegration, [string]$IntegrationFailure = '') {
    $control = Join-Path $Case ('control-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($control) | Out-Null
    $arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' +
        (Join-Path $PSScriptRoot 'Invoke-UninstallTransactionFixture.ps1') + '" -CaseRoot "' + $Case +
        '" -Control "' + $control + '" -Operation ' + $Operation
    if ($Pause) { $arguments += ' -Pause ' + $Pause }
    if ($Purge) { $arguments += ' -Purge' }
    if ($KeepAlive) { $arguments += ' -KeepAlive' }
    if ($ThrowAtBoundary) { $arguments += ' -ThrowAtBoundary' }
    if ($AliasPrefix) { $arguments += ' -AliasPrefix' }
    if ($OperationId) { $arguments += ' -OperationId ' + $OperationId }
    if ($RealIntegration) { $arguments += ' -RealIntegration' }
    if ($IntegrationFailure) { $arguments += ' -IntegrationFailure ' + $IntegrationFailure }
    if (-not $script:fixturePowerShell) { $script:fixturePowerShell = Get-CaelestiaPowerShellPath }
    $process = Start-Process -FilePath $script:fixturePowerShell -ArgumentList $arguments `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $control 'stdout.txt') `
        -RedirectStandardError (Join-Path $control 'stderr.txt')
    # Retain the handle before a fast busy refusal exits (Windows PS 5.1).
    $null = $process.Handle
    $worker = [pscustomobject]@{ Process = $process; Control = $control }
    $script:children += $worker
    return $worker
}
function Wait-Marker($Worker, [string]$Name) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $path = Join-Path $Worker.Control $Name
    while (-not (Test-Path -LiteralPath $path)) {
        if ($Worker.Process.HasExited -or $clock.Elapsed.TotalSeconds -gt 30) {
            $detail = ''
            $resultPath = Join-Path $Worker.Control 'result.json'
            if (Test-Path -LiteralPath $resultPath) {
                try {
                    $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
                    $reason = Protect-CaelestiaText ([string]$result.message)
                    if ($reason.Length -gt 512) { $reason = $reason.Substring(0, 512) }
                    $detail = " Result $($result.status): $reason"
                } catch { $detail = ' Saved worker result is unreadable.' }
            }
            throw "Worker failed before $Name.$detail Inspect local worker diagnostics."
        }
        Start-Sleep -Milliseconds 20
    }
}
function Release-Worker($Worker) { [IO.File]::WriteAllText((Join-Path $Worker.Control 'release'), 'release') }
function Finish-Worker($Worker) {
    [IO.File]::WriteAllText((Join-Path $Worker.Control 'finish'), 'finish')
    Assert ($Worker.Process.WaitForExit(10000)) 'Worker did not exit.'
    Assert ($Worker.Process.ExitCode -eq 0) "Worker returned a failing exit code: $($Worker.Process.ExitCode)."
}
function Assert-Result($Worker, [string]$Expected) {
    Wait-Marker $Worker 'result.json'
    $result = Get-Content -LiteralPath (Join-Path $Worker.Control 'result.json') -Raw | ConvertFrom-Json
    Assert ($result.status -eq $Expected) "Expected $Expected, got $($result.status): $($result.message)"
}
function Read-Result($Worker) {
    Wait-Marker $Worker 'result.json'
    return Get-Content -LiteralPath (Join-Path $Worker.Control 'result.json') -Raw | ConvertFrom-Json
}
function Finish-ErrorWorker($Worker) {
    Assert-Result $Worker 'Error'
    [IO.File]::WriteAllText((Join-Path $Worker.Control 'finish'), 'finish')
    Assert ($Worker.Process.WaitForExit(10000)) 'Refused worker did not exit.'
    Assert ($Worker.Process.ExitCode -eq 1) 'Expected refusal exit code.'
}
function Start-QueuedOperation([string]$Case) {
    $queue = Start-Worker $Case 'Queue'
    Assert-Result $queue 'Success'
    $id = (Read-Result $queue).operationId
    Assert ($id -match '^[a-f0-9]{32}$') 'Queue did not return its tracked operation.'
    Finish-Worker $queue
    return $id
}
function Snapshot([string]$Case) {
    $lines = foreach ($tree in @('prefix', 'profile', 'integration', 'unrelated-profile', 'tasks')) {
        $path = Join-Path $Case $tree
        if (-not (Test-Path -LiteralPath $path)) { "$tree ABSENT"; continue }
        $tree
        foreach ($item in Get-ChildItem -LiteralPath $path -Recurse -Force | Sort-Object FullName) {
            $relative = $item.FullName.Substring($Case.Length + 1)
            if ($item.PSIsContainer) { $relative + ' DIRECTORY' }
            else { $relative + ' ' + (Get-FileHash -LiteralPath $item.FullName).Hash }
        }
    }
    # Staging/tombstone siblings are transaction state too, not invisible
    # leftovers outside the prefix snapshot.
    $lines += foreach ($item in Get-ChildItem -LiteralPath $Case -Force |
        Where-Object { $_.Name -like 'prefix.staging-*' -or $_.Name -like 'prefix.uninstall-*' } | Sort-Object Name) {
        $item.Name
        foreach ($file in Get-ChildItem -LiteralPath $item.FullName -File -Recurse -Force | Sort-Object FullName) {
            $file.FullName.Substring($Case.Length + 1) + ' ' + (Get-FileHash -LiteralPath $file.FullName).Hash
        }
    }
    return $lines -join "`n"
}
function Assert-Coherent([string]$Case) {
    $prefix = Join-Path $Case 'prefix'
    $record = Read-CaelestiaInstall $prefix
    Assert ($record.version -eq 2) 'Versioned selector missing.'
    Assert (Test-CaelestiaVersionPayload $prefix $record.current) 'Selected payload is not coherent.'
    Assert (Test-CaelestiaVersionPayload $prefix $record.previous) 'Previous payload is not coherent.'
    Assert ((Read-CaelestiaProfileOwner (Join-Path $Case 'profile')).installId -eq $record.installId) 'Profile owner changed.'
    Assert (@(Get-ChildItem -LiteralPath $Case -Directory -Filter 'prefix.staging-*').Count -eq 0) 'Staging sibling was left behind.'
    # Install and rollback must leave the prefix-derived integration entries
    # alone. The uninstall scenarios then prove they are really removed.
    Assert (@(Get-ChildItem -LiteralPath (Join-Path $Case 'integration') -Force).Count -eq 5) 'A non-uninstall transaction changed the integration fixture.'
}
function Assert-Uninstalled([string]$Case, [bool]$Purge) {
    Assert (-not (Test-Path -LiteralPath (Join-Path $Case 'prefix'))) 'Prefix not removed.'
    Assert (@(Get-ChildItem -LiteralPath $Case -Directory -Filter 'prefix.uninstall-*').Count -eq 0) 'Tombstone not cleaned.'
    Assert (@(Get-ChildItem -LiteralPath $Case -Directory -Filter 'prefix.staging-*').Count -eq 0) 'Staging sibling was left behind.'
    $ownedTasks = @(foreach ($file in Get-ChildItem -LiteralPath (Join-Path $Case 'tasks') -File) {
        $task = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
        if (@($task.Actions | Where-Object { $_.WorkingDirectory -eq (Join-Path $Case 'prefix') }).Count) { $task }
    })
    Assert ($ownedTasks.Count -eq 0) 'Owned maintenance tasks were left behind.'
    Assert (@(Get-ChildItem -LiteralPath (Join-Path $Case 'integration') -Force).Count -eq 0) 'Integration not removed.'
    Assert ((Test-Path -LiteralPath (Join-Path $Case 'profile')) -eq (-not $Purge)) 'Purge/profile preservation mismatch.'
    Assert ([IO.File]::ReadAllText((Join-Path $Case 'localappdata\quickshell\cache\crashes\other\other-123.dmp')) -eq 'shared crash content') 'Uninstall removed shared Quickshell diagnostics outside its owned profile.'
    if (-not $Purge) {
        Assert ([IO.File]::ReadAllText((Join-Path $Case 'profile\cache\sentinel.txt')) -eq 'owned cache content') 'Profile-preserving uninstall modified its cache.'
        Assert ([IO.File]::ReadAllText((Join-Path $Case 'profile\config\sentinel.txt')) -eq 'owned profile content') 'Kept profile modified.'
    }
    Assert ([IO.File]::ReadAllText((Join-Path $Case 'unrelated-profile\sentinel.txt')) -eq 'unrelated profile content') 'Unrelated profile modified.'
}
# The real-integration cases use disposable files and an HKCU test root whose
# name is derived from the case path, exactly as the fixture worker derives it.
function Get-IntegrationRegistryRoot([string]$Case) {
    return 'HKCU:\Software\CaelestiaWindowsTests\' + (Get-CaelestiaInstallLockKey $Case).Substring(0, 16)
}
function Initialize-RealIntegration([string]$Case, [string]$Root) {
    $runKey = $Root + '\Run'
    $appsKey = $Root + '\Uninstall\fixture-apps'
    New-CaelestiaRegistryKey $runKey
    New-ItemProperty -Path $runKey -Name 'fixture-run' -PropertyType String `
        -Value '"C:\Windows\System32\wscript.exe" //B //Nologo "C:\old\Caelestia-Launcher.vbs" start "C:\old"' -Force | Out-Null
    New-CaelestiaRegistryKey $appsKey
    foreach ($pair in @(
        @('DisplayName', 'Caelestia for Windows'), @('DisplayVersion', '1.0.0'),
        @('Publisher', 'KldsSeeGhosts'), @('UninstallString', '"C:\old" uninstall')
    )) {
        New-ItemProperty -Path $appsKey -Name $pair[0] -PropertyType String -Value $pair[1] -Force | Out-Null
    }
}
function Get-IntegrationRegistryState([string]$Root) {
    $lines = @()
    foreach ($path in @($Root + '\Run', $Root + '\Uninstall\fixture-apps')) {
        if (-not (Test-Path -LiteralPath $path)) { $lines += "$path ABSENT"; continue }
        $lines += $path
        $key = Get-Item -LiteralPath $path
        foreach ($name in @($key.GetValueNames() | Sort-Object)) {
            $lines += $name + '=' + [string]$key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        }
    }
    return $lines -join "`n"
}
function Test-PrerequisiteInstallation {
    # Run the real bootstrap in memory, with synthetic bundle bytes and every
    # external prerequisite action replaced before the runtime gate. Never run
    # an EXE, use the network, request UAC, or import bundle maintenance code.
    $source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Install-CaelestiaRelease.ps1'))
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$errors)
    Assert ($errors.Count -eq 0) 'Release bootstrap does not parse.'
    $confirm = $ast.Find({ param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Confirm-ReleaseVCRuntimeInstall'
    }, $true)
    . ([scriptblock]::Create($confirm.Extent.Text))
    function Read-Host { throw 'Unattended prerequisite handling must not prompt.' }
    Assert (-not (Confirm-ReleaseVCRuntimeInstall -Unattended)) 'Unattended consent was implicit.'
    $source = Replace-Exactly $source 'if ([Environment]::OSVersion.Version.Build -lt 22000) {' 'if ($false) {'
    # Prerequisites now run after the verified payload import and elevation
    # gate. Remove both for this in-memory prerequisite slice, then stop at the
    # first real installation mutation after prerequisite handling.
    $source = Replace-Exactly $source ". (Join-Path `$payloadSource 'Caelestia-InstallCommon.ps1')" ''
    $source = Replace-Exactly $source 'Assert-CaelestiaInstallerNotElevated' "`$null = 'fixture elevation gate'"
    $source = Replace-Exactly $source '# Supplied maintenance code was loaded immediately after verification above.' "throw 'fixture-prerequisite-passed'"
    $injection = @'
function Test-ReleaseVCRuntime([version]$MinimumVersion) {
    Assert ($MinimumVersion -eq [version]'14.44.35211.0') 'Detection ignored manifest minimum.'
    $global:CaelestiaPrereqFixtureState.probes++
    if (($global:CaelestiaPrereqFixtureState.probes -eq 1 -and -not $global:CaelestiaPrereqFixtureState.present) -or $global:CaelestiaPrereqFixtureState.stillMissing) {
        if ($global:CaelestiaPrereqFixtureState.missing) { return Test-ReleaseVCRuntimeVersions 0 '' @() $MinimumVersion }
        $v = [version]'14.0.0.0'
        return Test-ReleaseVCRuntimeVersions 1 'v14.0.0.0' @($v, $v, $v) $MinimumVersion
    }
    $v = [version]'14.44.35211.0'
    return Test-ReleaseVCRuntimeVersions 1 'v14.44.35211.0' @($v, $v, $v) $MinimumVersion
}
function Confirm-ReleaseVCRuntimeInstall([switch]$Unattended) {
    $global:CaelestiaPrereqFixtureState.prompts++
    return $global:CaelestiaPrereqFixtureState.consent -and -not $Unattended
}
function Invoke-WebRequest($Uri, $OutFile, [switch]$UseBasicParsing) {
    Assert ($Uri -ceq 'https://aka.ms/vc14/vc_redist.x64.exe') 'Unexpected download URL.'
    Assert $UseBasicParsing 'Download must support Windows PowerShell.'
    Assert (-not (Test-Path -LiteralPath $OutFile)) 'Download must use a fresh file.'
    $acl = Get-Acl -LiteralPath (Split-Path -Parent $OutFile)
    $expected = @([Security.Principal.WindowsIdentity]::GetCurrent().User.Value, 'S-1-5-18', 'S-1-5-32-544')
    $owners = @($acl.Access | ForEach-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value })
    Assert ($acl.AreAccessRulesProtected -and $owners.Count -eq 3 -and -not (Compare-Object $expected $owners)) 'Download staging is not restricted to this user, SYSTEM and read-only administrators.'
    $adminRule = @($acl.Access | Where-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value -eq 'S-1-5-32-544' }) | Select-Object -First 1
    $readExecute = [Security.AccessControl.FileSystemRights]::ReadAndExecute -bor [Security.AccessControl.FileSystemRights]::Synchronize
    Assert ($adminRule -and $adminRule.FileSystemRights -eq $readExecute) 'Administrator staging access must be ReadAndExecute without write or modify rights.'
    $global:CaelestiaPrereqFixtureState.download = $OutFile
    [IO.File]::WriteAllText($OutFile, 'inert fixture, never execute')
    if ($global:CaelestiaPrereqFixtureState.networkFailure) { throw 'fixture network failure' }
}
function Get-AuthenticodeSignature($LiteralPath) {
    Assert ($LiteralPath -eq $global:CaelestiaPrereqFixtureState.download) 'Signature checked a different file.'
    $locked = $false
    try { [IO.File]::Open($LiteralPath, 'Open', 'ReadWrite', 'ReadWrite').Dispose() }
    catch [IO.IOException] { $locked = $true }
    Assert $locked 'Signature verification ran before the no-write-share lock was acquired.'
    $global:CaelestiaPrereqFixtureState.signatures++
    return [pscustomobject]@{ Status = $global:CaelestiaPrereqFixtureState.signature; SignerCertificate = [pscustomobject]@{ Subject = $global:CaelestiaPrereqFixtureState.subject } }
}
function Test-ReleaseMicrosoftChain($Certificate) { return $global:CaelestiaPrereqFixtureState.chain }
function Start-Process($FilePath, $ArgumentList, $Verb, [switch]$Wait, [switch]$PassThru) {
    Assert ($FilePath -eq $global:CaelestiaPrereqFixtureState.download -and $global:CaelestiaPrereqFixtureState.signatures -eq 1) 'Launch preceded signature verification.'
    Assert (($ArgumentList -join ' ') -ceq '/install /quiet /norestart') 'Unexpected runtime arguments.'
    Assert ($Verb -ceq 'RunAs' -and $Wait -and $PassThru) 'Runtime launch must elevate once and wait.'
    $global:CaelestiaPrereqFixtureState.launches++
    if ($global:CaelestiaPrereqFixtureState.uacFailure) { throw 'fixture UAC cancelled' }
    return [pscustomobject]@{ ExitCode = $global:CaelestiaPrereqFixtureState.exitCode }
}
'@
    $gate = 'if (-not (Test-ReleaseVCRuntime ([version]$release.prerequisites.visualCppRuntime.minimumVersion))) {'
    $source = Replace-Exactly $source $gate ($injection + "`n" + $gate)
    $prereqScript = [scriptblock]::Create($source)
    foreach ($scenario in @('declined', 'noninteractive', 'bad-signature', 'wrong-signer', 'wrong-root',
        'network-failure', 'uac-cancelled', 'failure-exit', 'still-missing', 'success', 'reboot', 'newer', 'prompt-consent', 'already-present')) {
        $case = New-Case "prerequisite-$scenario"
        $before = Snapshot $case
        $scenarioExitCode = 0
        if ($scenario -eq 'failure-exit') { $scenarioExitCode = 1603 }
        elseif ($scenario -eq 'reboot') { $scenarioExitCode = 3010 }
        elseif ($scenario -eq 'newer') { $scenarioExitCode = 1638 }
        # Build the complete inputs in one object. The in-memory bootstrap runs
        # as a child scriptblock, especially inside parallel lane runspaces, so
        # post-hoc mutation of an object initialized before scenario selection
        # is not the contract being tested here.
        $global:CaelestiaPrereqFixtureState = @{
            probes = 0; prompts = 0; consent = $scenario -ne 'declined'; download = ''
            signature = $(if ($scenario -eq 'bad-signature') { 'HashMismatch' } else { 'Valid' })
            subject = $(if ($scenario -eq 'wrong-signer') { 'CN=Microsoft Corporation, O=Not Microsoft Corporation, C=US' } else { 'CN=Microsoft Corporation, O=Microsoft Corporation, C=US' })
            chain = ($scenario -ne 'wrong-root'); signatures = 0; launches = 0; exitCode = $scenarioExitCode
            networkFailure = $scenario -eq 'network-failure'; uacFailure = $scenario -eq 'uac-cancelled'
            stillMissing = $scenario -eq 'still-missing'
            missing = $scenario -in @('declined', 'network-failure', 'success', 'reboot')
            present = $scenario -eq 'already-present'
        }
        $message = ''
        $warnings = @()
        try {
            & $prereqScript -BundleRoot (Join-Path $case 'bundle') `
                -Prefix (Join-Path $case 'new-prefix') -ProfileRoot (Join-Path $case 'new-profile') `
                -InstallPrerequisites:($scenario -notin @('declined', 'noninteractive', 'prompt-consent')) `
                -NonInteractive:($scenario -eq 'noninteractive') -WarningVariable warnings -WarningAction SilentlyContinue
        } catch { $message = $_.Exception.Message }
        $success = $scenario -in @('success', 'reboot', 'newer', 'prompt-consent', 'already-present')
        if ($success) {
            Assert ($message -eq 'fixture-prerequisite-passed') "Prerequisite did not pass: $message"
            if ($global:CaelestiaPrereqFixtureState.present) {
                Assert ($global:CaelestiaPrereqFixtureState.probes -eq 1 -and -not $global:CaelestiaPrereqFixtureState.download -and $global:CaelestiaPrereqFixtureState.prompts -eq 0) 'Present runtime triggered prerequisite installation.'
            } else {
                Assert ($global:CaelestiaPrereqFixtureState.probes -eq 2 -and $global:CaelestiaPrereqFixtureState.launches -eq 1) 'Success skipped re-detection or launched twice.'
            }
        } else {
            Assert ($message -match 'Microsoft Visual C\+\+ x64 Redistributable') "Missing refusal: $message"
        }
        if ($scenario -eq 'failure-exit') { Assert ($message -match '1603') "Failure omitted exit code: $message" }
        if ($scenario -eq 'still-missing') { Assert ($global:CaelestiaPrereqFixtureState.probes -eq 2) 'Missing post-install detection.' }
        if ($scenario -eq 'reboot') { Assert (($warnings -join ' ') -match 'reboot') 'Missing reboot notice.' }
        if ($scenario -in @('declined', 'noninteractive')) {
            Assert (-not $global:CaelestiaPrereqFixtureState.download) 'Declined consent downloaded a file.'
        }
        if ($scenario -in @('bad-signature', 'wrong-signer', 'wrong-root', 'network-failure')) {
            Assert ($global:CaelestiaPrereqFixtureState.launches -eq 0) 'Untrusted or partial download was launched.'
        }
        if ($global:CaelestiaPrereqFixtureState.download) {
            Assert (-not (Test-Path -LiteralPath (Split-Path -Parent $global:CaelestiaPrereqFixtureState.download))) 'Runtime temporary directory leaked.'
        }
        Assert ((Snapshot $case) -ceq $before) 'Prerequisite handling wrote Caelestia-owned files.'
        Assert (-not (Test-Path -LiteralPath (Join-Path $case 'new-prefix')) -and
            -not (Test-Path -LiteralPath (Join-Path $case 'new-profile'))) 'Prerequisite handling created install/profile roots.'
        $script:scenarios += "prerequisite-$scenario"
    }
}

# Scenario units are independent: every New-Case clones the immutable template
# into its own directory whose install-lock key, journal, tasks and HKCU root
# derive from that path. Units therefore run on parallel runspaces sharing only
# the extracted helper text; each unit's assertions and scenario names are
# merged back in declaration order. Falls back to the original sequential flow
# when there is too little work or the pool cannot start.
function Invoke-ScenarioLanes([Collections.Generic.List[object]]$Units, [int]$LaneCount = 6) {
    if ($LaneCount -lt 2 -or $Units.Count -lt 2) {
        foreach ($unit in $Units) { $splat = $unit.A; & $unit.S @splat }
        return $null
    }
    try { $null = Read-CaelestiaAppExecLink $PSCommandPath } catch { }
    $selfText = [IO.File]::ReadAllText($PSCommandPath)
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput($selfText, [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw 'Unit lane extraction could not parse this file.' }
    $scriptsLiteral = $PSScriptRoot.Replace("'", "''")
    $defs = foreach ($fn in $ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
        if ($fn.Name -ceq 'Invoke-ScenarioLanes') { continue }
        $fn.Extent.Text.Replace('$PSScriptRoot', "'" + $scriptsLiteral + "'")
    }
    $laneScript = @'
param($Ctx)
$ErrorActionPreference = 'Stop'
. $Ctx.CommonPath
. $Ctx.TestCommonPath
Set-Alias -Name Assert -Value Assert-TestAttempted
$script:assertions = 0
$script:scenarios = @()
$script:children = @()
$script:caseTemplate = $Ctx.CaseTemplate
$script:caseExecutableHash = $Ctx.CaseExecutableHash
$runRoot = $Ctx.RunRoot
$repoRoot = $Ctx.RepoRoot
$revision = $Ctx.Revision
$boundary = $Ctx.Boundary
$importBoundary = $Ctx.ImportBoundary
$manageText = $Ctx.ManageText
$uninstallText = $Ctx.UninstallText
$captureSource = $Ctx.CaptureSource
__FUNCTIONDEFS__
while (-not $Ctx.Stop.Value) {
    $unit = $null
    if (-not $Ctx.Queue.TryDequeue([ref]$unit)) { break }
    $result = [ordered]@{ Index = $unit.Index; Assertions = 0; Scenarios = @(); Error = $null }
    $assertBefore = $script:assertions
    $scenBefore = $script:scenarios.Count
    $script:case = $null
    try {
        $splat = $unit.Args
        & ([scriptblock]::Create($unit.Text)) @splat
    } catch {
        $result.Error = [ordered]@{
            Message = (Protect-CaelestiaText $_.Exception.Message)
            Line = ($unit.Line + $_.InvocationInfo.ScriptLineNumber - 1)
            Case = $(if ($script:case) { Split-Path -Leaf $script:case } else { 'setup' })
        }
        $Ctx.Stop.Value = $true
    }
    $result.Assertions = $script:assertions - $assertBefore
    $result.Scenarios = @($script:scenarios | Select-Object -Skip $scenBefore)
    $Ctx.Results.Enqueue($result)
    if ($result.Error) { break }
}
foreach ($child in $script:children) {
    if (-not $child.Process.HasExited) { $child.Process.Kill(); $child.Process.WaitForExit() }
    foreach ($name in @('stdout.txt', 'stderr.txt')) {
        $path = Join-Path $child.Control $name
        if (Test-Path -LiteralPath $path) {
            $text = [IO.File]::ReadAllText($path)
            Write-FixtureText $path (Protect-CaelestiaText $text)
        }
    }
    $child.Process.Dispose()
}
'@
    $laneScript = $laneScript.Replace('__FUNCTIONDEFS__', ($defs -join "`n"))
    $Ctx = @{
        Queue = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
        Results = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
        Stop = [ref]$false
        CommonPath = (Join-Path $PSScriptRoot 'Caelestia-InstallCommon.ps1')
        TestCommonPath = (Join-Path $PSScriptRoot 'Test-Common.ps1')
        CaseTemplate = $script:caseTemplate
        CaseExecutableHash = $script:caseExecutableHash
        RunRoot = $runRoot; RepoRoot = $repoRoot; Revision = $revision
        Boundary = $boundary; ImportBoundary = $importBoundary
        ManageText = $manageText; UninstallText = $uninstallText; CaptureSource = $captureSource
    }
    for ($i = 0; $i -lt $Units.Count; $i++) {
        $Ctx.Queue.Enqueue(@{
            Index = $i; Text = $Units[$i].S.ToString(); Args = $Units[$i].A
            Line = $Units[$i].S.Ast.Extent.StartLineNumber })
    }
    $workers = @()
    $pool = $null
    $laneCrash = $null
    try {
        $pool = [runspacefactory]::CreateRunspacePool(1, [Math]::Min($LaneCount, $Units.Count))
        $pool.Open()
    } catch { $pool = $null }
    if (-not $pool) {
        foreach ($unit in $Units) { $splat = $unit.A; & $unit.S @splat }
        return $null
    }
    try {
        foreach ($i in 1..([Math]::Min($LaneCount, $Units.Count))) {
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            $null = $ps.AddScript($laneScript).AddArgument($Ctx)
            $workers += [pscustomobject]@{ PS = $ps; Async = $ps.BeginInvoke() }
        }
        foreach ($worker in $workers) {
            try { $worker.PS.EndInvoke($worker.Async) }
            catch { if (-not $laneCrash) { $laneCrash = $_.Exception.Message } }
            finally { $worker.PS.Dispose() }
        }
    } finally {
        $pool.Close(); $pool.Dispose()
        foreach ($worker in $workers) { if ($worker.PS) { $worker.PS.Dispose() } }
    }
    $merged = @{ Assertions = 0; Scenarios = @(); Error = $null }
    foreach ($result in @($Ctx.Results.ToArray() | Sort-Object { $_['Index'] })) {
        $merged.Assertions += [int]$result.Assertions
        $merged.Scenarios += @($result.Scenarios)
        if (-not $merged.Error -and $result.Error) { $merged.Error = $result.Error }
    }
    if ($laneCrash -and -not $merged.Error) {
        $merged.Error = @{ Message = (Protect-CaelestiaText $laneCrash); Line = $null; Case = 'setup' }
    }
    return $merged
}

$passed = $false
$failure = ''
$failureLine = $null
$failureCase = $null
try {
    $units = [Collections.Generic.List[object]]::new()
    $script:caseTemplate = Join-Path $runRoot '.template'
    New-CaseTemplate $script:caseTemplate
    # The in-memory prerequisite bootstrap relies on function redefinition and
    # global fixture state. Run this fast unit in the invoking runspace rather
    # than an extracted parallel lane, whose function scoping is intentionally
    # unlike the production script scope it is simulating.
    if (-not $StaleReadOnly) { Test-PrerequisiteInstallation }
    if (-not $StaleReadOnly) {
    foreach ($recovery in @('orphan-queued', 'dead-working', 'expired-queued', 'legacy-queued', 'foreign-task')) {
        $units.Add(@{ S = { param($recovery)
        $case = New-Case "queue-recovery-$recovery"
        $oldId = Start-QueuedOperation $case
        $journalPath = Join-Path $case 'profile\state\update-operation.json'
        $journal = Get-Content -LiteralPath $journalPath -Raw | ConvertFrom-Json
        $oldTaskPaths = @(
            (Join-Path $case "tasks\Caelestia-Maintenance-$oldId.json"),
            (Join-Path $case "tasks\Caelestia-MaintenanceWatch-$oldId.json"))
        $foreignBefore = ''
        if ($recovery -eq 'orphan-queued') {
            foreach ($path in $oldTaskPaths) { Remove-Item -LiteralPath $path }
        } elseif ($recovery -eq 'dead-working') {
            # No worker owns the lock. The registered records must not make a
            # dead 'working' journal permanently block later requests.
            $journal.phase = 'working'
        } elseif ($recovery -eq 'expired-queued') {
            $journal | Add-Member -NotePropertyName queuedDeadlineUtc -NotePropertyValue ([DateTime]::UtcNow.AddSeconds(-1).ToString('o')) -Force
        } elseif ($recovery -eq 'legacy-queued') {
            $journal.PSObject.Properties.Remove('queuedDeadlineUtc')
        } else {
            foreach ($path in $oldTaskPaths) {
                $task = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
                $task.Actions[0].WorkingDirectory = Join-Path $case 'unrelated-prefix'
                Write-FixtureText $path ($task | ConvertTo-Json -Depth 6)
            }
            $foreignBefore = ($oldTaskPaths | ForEach-Object { [IO.File]::ReadAllText($_) }) -join "`n"
        }
        Write-FixtureText $journalPath ($journal | ConvertTo-Json)
        $newId = Start-QueuedOperation $case
        Assert ($newId -ne $oldId) 'Stale request did not receive a new fenced identity.'
        $journal = Get-Content -LiteralPath $journalPath -Raw | ConvertFrom-Json
        Assert ($journal.operationId -eq $newId -and $journal.phase -eq 'queued') 'Recovered queue did not publish its new identity.'
        Assert ([DateTime]::Parse($journal.queuedDeadlineUtc).ToUniversalTime() -gt [DateTime]::UtcNow) 'Queue has no future deadline.'
        if ($recovery -eq 'foreign-task') {
            Assert ((($oldTaskPaths | ForEach-Object { [IO.File]::ReadAllText($_) }) -join "`n") -ceq $foreignBefore) 'Queue recovery changed foreign-prefix tasks.'
        } else {
            foreach ($path in $oldTaskPaths) { Assert (-not (Test-Path -LiteralPath $path)) 'Stale request left an owned task behind.' }
        }
        $before = Snapshot $case
        $late = Start-Worker $case 'TrackedRollback' -OperationId $oldId
        Finish-ErrorWorker $late
        Assert ((Snapshot $case) -ceq $before) 'Fenced old worker changed the new operation or installation.'
        Assert-Coherent $case
        $script:scenarios += "queue-recovery-$recovery"
            }; A = @{ recovery = $recovery } })
    }
        $units.Add(@{ S = {
    $case = New-Case 'live-queued-request-refused'
    $id = Start-QueuedOperation $case
    $before = Snapshot $case
    $duplicate = Start-Worker $case 'Queue'
    Assert-Result $duplicate 'Busy'
    Finish-Worker $duplicate
    Assert ((Snapshot $case) -ceq $before) 'Live queued duplicate changed managed state.'
    $script:scenarios += 'live-queued-request-refused'
        }; A = @{} })

        $units.Add(@{ S = {
    $case = New-Case 'malformed-journal-uninstall'
    Write-FixtureText (Join-Path $case 'profile\state\update-operation.json') '{invalid'
    $uninstall = Start-Worker $case 'Uninstall'
    Assert-Result $uninstall 'Success'
    Finish-Worker $uninstall
    Assert-Uninstalled $case $false
    $script:scenarios += 'malformed-journal-uninstall'
        }; A = @{} })

        $units.Add(@{ S = {
    $case = New-Case 'orphaned-launch-task-sweep'
    $prefix = Join-Path $case 'prefix'
    $launcher = Join-Path $prefix 'Start-Caelestia.ps1'
    $ownedName = 'Caelestia-Start-' + ('a' * 32)
    $foreignName = 'Caelestia-Start-' + ('b' * 32)
    $otherUserName = 'Caelestia-Start-' + ('c' * 32)
    $commandName = 'Caelestia-Start-' + ('d' * 32)
    $launchArguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $launcher + '" -Prefix "'
    $ownedTask = [ordered]@{
        TaskName = $ownedName
        Principal = @{ UserId = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
        Actions = @([ordered]@{
            Execute = 'powershell.exe'; WorkingDirectory = $env:USERPROFILE
            Arguments = $launchArguments + $prefix + '"'
        })
    }
    $ownedPath = Join-Path $case "tasks\$ownedName.json"
    Write-FixtureText $ownedPath ($ownedTask | ConvertTo-Json -Depth 5)
    $foreignTask = [ordered]@{
        TaskName = $foreignName
        Principal = $ownedTask.Principal
        Actions = @([ordered]@{
            Execute = 'powershell.exe'; WorkingDirectory = $env:USERPROFILE
            Arguments = $launchArguments + (Join-Path $case 'other-prefix') + '"'
        })
    }
    $foreignPath = Join-Path $case "tasks\$foreignName.json"
    Write-FixtureText $foreignPath ($foreignTask | ConvertTo-Json -Depth 5)
    $foreignBefore = [IO.File]::ReadAllText($foreignPath)
    $otherUser = [ordered]@{ TaskName = $otherUserName; Principal = @{ UserId = 'S-1-5-18' }; Actions = $ownedTask.Actions }
    $otherUserPath = Join-Path $case "tasks\$otherUserName.json"
    Write-FixtureText $otherUserPath ($otherUser | ConvertTo-Json -Depth 5)
    $commandTask = [ordered]@{
        TaskName = $commandName; Principal = $ownedTask.Principal
        Actions = @(@{ Execute = 'pwsh.exe'; Arguments = '-Command "Write-Output '' -File "' + $launcher + '" -Prefix "' + $prefix + '"''"' })
    }
    $commandTaskPath = Join-Path $case "tasks\$commandName.json"
    Write-FixtureText $commandTaskPath ($commandTask | ConvertTo-Json -Depth 5)
    $uninstall = Start-Worker $case 'Uninstall'
    Assert-Result $uninstall 'Success'
    Finish-Worker $uninstall
    Assert-Uninstalled $case $false
    Assert (-not (Test-Path -LiteralPath $ownedPath)) 'Orphaned owned launch task survived uninstall.'
    Assert ([IO.File]::ReadAllText($foreignPath) -ceq $foreignBefore) 'Uninstall changed a similarly named foreign launch task.'
    Assert (Test-Path -LiteralPath $otherUserPath) 'Uninstall removed a launch task owned by a different user.'
    Assert (Test-Path -LiteralPath $commandTaskPath) 'Uninstall removed a -Command task containing launch flags in script text.'
    $script:scenarios += 'orphaned-launch-task-sweep'
        }; A = @{} })

        $units.Add(@{ S = {
    $case = New-Case 'malformed-journal-maintenance-refusal'
    Write-FixtureText (Join-Path $case 'profile\state\update-operation.json') '{invalid'
    $before = Snapshot $case
    $queue = Start-Worker $case 'Queue'
    Finish-ErrorWorker $queue
    Assert ((Snapshot $case) -ceq $before) 'Unreadable journal refusal changed managed state.'
    Assert-Coherent $case
    $script:scenarios += 'malformed-journal-maintenance-refusal'
        }; A = @{} })

    foreach ($purge in @($false, $true)) {
        foreach ($operation in @('Install', 'Rollback')) {
        $units.Add(@{ S = { param($purge, $operation)
            $name = "held-$operation-purge-$purge"
            $case = New-Case $name
            $pause = if ($operation -eq 'Install') { 'processes' } else { 'scheme' }
            $owner = Start-Worker $case $operation $pause
            Wait-Marker $owner 'ready'
            $before = Snapshot $case
            $contender = Start-Worker $case 'Uninstall' '' $purge $false $false $true
            Assert-Result $contender 'Busy'
            Finish-Worker $contender
            Assert ((Snapshot $case) -ceq $before) 'Busy uninstall mutated prefix, profile or integration.'
            Release-Worker $owner
            Assert-Result $owner 'Success'
            Finish-Worker $owner
            Assert-Coherent $case
            if ($operation -eq 'Rollback') {
                Assert ((Read-CaelestiaInstall (Join-Path $case 'prefix')).current -eq 'v1') 'Real rollback selector did not change.'
                Assert ((Get-Content -LiteralPath (Join-Path $owner.Control 'boundaries.txt')) -contains 'quit') 'Rollback did not quit the outgoing payload.'
            } else {
                Assert ((Read-CaelestiaInstall (Join-Path $case 'prefix')).current -notin @('v1', 'v2')) 'Real release install did not publish a payload.'
            }
            $uninstall = Start-Worker $case 'Uninstall' '' $purge $true
            Assert-Result $uninstall 'Success'
            Assert-Uninstalled $case $purge
            # A new real installation succeeds while successful uninstall's
            # process is still alive, proving release was finally, not exit.
            $probe = Start-Worker $case 'Install'
            Assert-Result $probe 'Success'
            Finish-Worker $probe
            Finish-Worker $uninstall
            $script:scenarios += $name
            }; A = @{ purge = $purge; operation = $operation } })
        }
        foreach ($operation in @('Install', 'Rollback', 'SourceInstall', 'Queue')) {
        $units.Add(@{ S = { param($purge, $operation)
            $name = "held-Uninstall-vs-$operation-purge-$purge"
            $case = New-Case $name
            $owner = Start-Worker $case 'Uninstall' 'integration' $purge $true
            Wait-Marker $owner 'ready'
            $before = Snapshot $case
            $contender = Start-Worker $case $operation
            Assert-Result $contender 'Busy'
            Finish-Worker $contender
            Assert ((Snapshot $case) -ceq $before) 'Busy transaction mutated managed data, journal, tasks or integration.'
            Release-Worker $owner
            Assert-Result $owner 'Success'
            Assert-Uninstalled $case $purge
            Finish-Worker $owner
            $script:scenarios += $name
            }; A = @{ purge = $purge; operation = $operation } })
        }
        foreach ($operation in @('Install', 'Rollback', 'Uninstall')) {
        $units.Add(@{ S = { param($purge, $operation)
            $name = "abandoned-$operation-purge-$purge"
            $case = New-Case $name
            $pause = switch ($operation) { Install { 'processes' } Rollback { 'scheme' } Uninstall { 'integration' } }
            $owner = Start-Worker $case $operation $pause $purge
            Wait-Marker $owner 'ready'
            # Keep kernel objects alive after termination, so the next real
            # operation encounters abandoned ownership, not a fresh mutex.
            $key = Get-CaelestiaInstallLockKey (Join-Path $case 'prefix')
            $globalObserver = [Threading.Mutex]::OpenExisting('Global\CaelestiaInstall-' + $key)
            $localObserver = [Threading.Mutex]::OpenExisting('Local\CaelestiaInstall-' + $key)
            try {
                $before = Snapshot $case
                $owner.Process.Kill()
                Assert ($owner.Process.WaitForExit(10000)) 'Interrupted fixture owner did not exit.'
                Assert ((Snapshot $case) -ceq $before) 'Interrupted boundary mutated managed state.'
                Assert-Coherent $case
                $next = Start-Worker $case 'Uninstall' '' $purge
                Assert-Result $next 'Success'
                Finish-Worker $next
                Assert-Uninstalled $case $purge
            } finally {
                $localObserver.Dispose()
                $globalObserver.Dispose()
            }
            $script:scenarios += $name
            }; A = @{ purge = $purge; operation = $operation } })
        }
        $units.Add(@{ S = { param($purge)
        $name = "exception-release-purge-$purge"
        $case = New-Case $name
        $before = Snapshot $case
        $owner = Start-Worker $case 'Uninstall' 'integration' $purge $true $true
        Wait-Marker $owner 'ready'
        Release-Worker $owner
        Assert-Result $owner 'Injected'
        Assert ((Snapshot $case) -ceq $before) 'Injected pre-mutation exception changed managed state.'
        $next = Start-Worker $case 'Rollback'
        Assert-Result $next 'Success'
        Finish-Worker $next
        Assert-Coherent $case
        Finish-Worker $owner
        $script:scenarios += $name
            }; A = @{ purge = $purge } })
    }

    # An integration-cleanup failure must not strand the uninstall after the
    # prefix is gone. The real cleanup runs against disposable shortcut files
    # and a disposable HKCU root; a locked shortcut and a denied Apps & features
    # key removal each fail after the tombstone rename. Recovery must restore
    # the prefix and every owned entry byte-for-byte, and a retry must succeed.
    foreach ($failure in @('locked-shortcut', 'registry-denial')) {
        $units.Add(@{ S = { param($failure)
        $name = "cleanup-failure-$failure"
        $case = New-Case $name -RealIntegration
        $registryRoot = Get-IntegrationRegistryRoot $case
        try {
            Initialize-RealIntegration $case $registryRoot
            $before = Snapshot $case
            $registryBefore = Get-IntegrationRegistryState $registryRoot
            $lock = $null
            if ($failure -eq 'locked-shortcut') {
                $lock = [IO.File]::Open((Join-Path $case 'integration\shortcut.lnk'),
                    [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            }
            try {
                $worker = Start-Worker $case 'Uninstall' '' $false $false $false $false '' `
                    -RealIntegration -IntegrationFailure $failure
                Assert-Result $worker 'Error'
                Finish-ErrorWorker $worker
            } finally {
                if ($lock) { $lock.Dispose() }
            }
            Assert ((Snapshot $case) -ceq $before) 'A failed cleanup changed the installation, left a tombstone or lost an entry.'
            Assert ((Get-IntegrationRegistryState $registryRoot) -ceq $registryBefore) 'A failed cleanup lost the Run value or the Apps & features entry.'
            Assert (@(Get-ChildItem -LiteralPath $case -Directory -Filter 'prefix.uninstall-*').Count -eq 0) 'A failed cleanup left its tombstone.'
            $retry = Start-Worker $case 'Uninstall' '' $false $false $false $false '' -RealIntegration
            Assert-Result $retry 'Success'
            Finish-Worker $retry
            Assert-Uninstalled $case $false
            Assert ($null -eq (Get-ItemProperty -LiteralPath ($registryRoot + '\Run') -Name 'fixture-run' -ErrorAction SilentlyContinue)) 'The retry left the Run value behind.'
            Assert (-not (Test-Path -LiteralPath ($registryRoot + '\Uninstall\fixture-apps'))) 'The retry left the Apps & features key behind.'
            $script:scenarios += $name
        } finally {
            if (Test-Path -LiteralPath $registryRoot) { Remove-Item -LiteralPath $registryRoot -Recurse -Force }
        }
            }; A = @{ failure = $failure } })
    }

    # A snapshot that fails on the second shortcut must not leak the backup it
    # already made for the first one. The lock denies reads, so the snapshot copy
    # fails before the tombstone rename and nothing is written.
        $units.Add(@{ S = {
    $case = New-Case 'snapshot-partial-backup' -RealIntegration
    $registryRoot = Get-IntegrationRegistryRoot $case
    try {
        Initialize-RealIntegration $case $registryRoot
        $before = Snapshot $case
        $switchBackPath = Join-Path $case 'integration\switch-back.lnk'
        $lock = [IO.File]::Open($switchBackPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        try {
            $worker = Start-Worker $case 'Uninstall' '' $false $false $false $false '' -RealIntegration
            Assert-Result $worker 'Error'
            Finish-ErrorWorker $worker
        } finally {
            $lock.Dispose()
        }
        Assert ((Snapshot $case) -ceq $before) 'A failed snapshot changed the installation or left a backup behind.'
        Assert (@(Get-ChildItem -LiteralPath (Join-Path $case 'integration') -Filter '*.integration-*' -Force).Count -eq 0) 'A failed snapshot leaked a shortcut backup.'
        Assert (@(Get-ChildItem -LiteralPath $case -Directory -Filter 'prefix.uninstall-*').Count -eq 0) 'A failed snapshot left a tombstone.'
        $retry = Start-Worker $case 'Uninstall' '' $false $false $false $false '' -RealIntegration
        Assert-Result $retry 'Success'
        Finish-Worker $retry
        Assert-Uninstalled $case $false
        $script:scenarios += 'snapshot-partial-backup'
    } finally {
        if (Test-Path -LiteralPath $registryRoot) { Remove-Item -LiteralPath $registryRoot -Recurse -Force }
    }
        }; A = @{} })
        $units.Add(@{ S = {
    $case = New-Case 'busy-before-manifest-read'
    $owner = Start-Worker $case 'Install' 'processes'
    Wait-Marker $owner 'ready'
    $manifestPath = Join-Path $case 'prefix\install.json'
    $saved = [IO.File]::ReadAllText($manifestPath)
    Write-FixtureText $manifestPath 'invalid mutable manifest'
    $before = Snapshot $case
    $next = Start-Worker $case 'Uninstall' '' $true
    Assert-Result $next 'Busy'
    Finish-Worker $next
    Assert ((Snapshot $case) -ceq $before) 'Busy uninstall read/mutated invalid mutable identity.'
    Write-FixtureText $manifestPath $saved
    Release-Worker $owner
    Assert-Result $owner 'Success'
    Finish-Worker $owner
    Assert-Coherent $case
    $script:scenarios += 'busy-before-manifest-read'
        }; A = @{} })

        $units.Add(@{ S = {
    $case = New-Case 'foreign-profile-purge-refusal'
    Write-CaelestiaProfileOwner (Join-Path $case 'profile') (Join-Path $case 'unrelated-prefix') 'foreign' $true
    $before = Snapshot $case
    $next = Start-Worker $case 'Uninstall' '' $true $true
    Assert-Result $next 'Error'
    Assert ((Snapshot $case) -ceq $before) 'Refused purge mutated managed state.'
    # Worker intentionally reports the production refusal as Error/exit 1.
    [IO.File]::WriteAllText((Join-Path $next.Control 'finish'), 'finish')
    Assert ($next.Process.WaitForExit(10000)) 'Refusal worker did not exit.'
    Assert ($next.Process.ExitCode -eq 1) 'Expected refusal exit code.'
    $script:scenarios += 'foreign-profile-purge-refusal'
        }; A = @{} })
    }
        $units.Add(@{ S = {
    $case = New-Case 'rollback-read-vs-purge'
    $owner = Start-Worker $case 'Rollback' 'record-read'
    Wait-Marker $owner 'ready'
    $before = Snapshot $case
    $purgeWorker = Start-Worker $case 'Uninstall' '' $true
    $purgeResult = Read-Result $purgeWorker
    if ($purgeResult.status -ne 'Busy') {
        # Negative control completes the stale read race, not merely its first
        # half: old Manage mkdirs/writes AFTER successful purge.
        Release-Worker $owner
        $null = Read-Result $owner
        $resurrected = Test-Path -LiteralPath (Join-Path $case 'profile')
        throw "Stale-read race: purge returned $($purgeResult.status); profile recreated=$resurrected."
    }
    Assert-Result $purgeWorker 'Busy'
    Finish-Worker $purgeWorker
    Assert ((Snapshot $case) -ceq $before) 'Purge changed a locked rollback snapshot.'
    Release-Worker $owner
    Assert-Result $owner 'Success'
    Finish-Worker $owner
    Assert-Coherent $case
    $script:scenarios += 'rollback-read-vs-purge'
        }; A = @{} })

        $units.Add(@{ S = {
    $case = New-Case 'purged-before-rollback-entry'
    $owner = Start-Worker $case 'Rollback' 'entry'
    Wait-Marker $owner 'ready'
    $purgeWorker = Start-Worker $case 'Uninstall' '' $true
    Assert-Result $purgeWorker 'Success'
    Finish-Worker $purgeWorker
    Assert-Uninstalled $case $true
    $before = Snapshot $case
    Release-Worker $owner
    Finish-ErrorWorker $owner
    foreach ($operation in @('Queue', 'TrackedRollback', 'Watch')) {
        $next = Start-Worker $case $operation -OperationId ('a' * 32)
        if ($operation -eq 'Watch') { Assert-Result $next 'Success'; Finish-Worker $next }
        else { Finish-ErrorWorker $next }
        Assert ((Snapshot $case) -ceq $before) 'Late maintenance recreated a purged profile or changed integration.'
    }
    $script:scenarios += 'purged-before-rollback-entry'
        }; A = @{} })

    if (-not $StaleReadOnly) {
    foreach ($failureMode in @('Success', 'Injected')) {
        $units.Add(@{ S = { param($failureMode)
        $case = New-Case "direct-journal-free-$failureMode"
        $journalPath = Join-Path $case 'profile\state\update-operation.json'
        Remove-Item -LiteralPath $journalPath
        Remove-Item -LiteralPath (Join-Path $case 'profile\state')
        $pause = if ($failureMode -eq 'Injected') { 'scheme' } else { '' }
        $direct = Start-Worker $case 'Rollback' $pause -ThrowAtBoundary:($failureMode -eq 'Injected')
        if ($pause) { Wait-Marker $direct 'ready'; Release-Worker $direct }
        Assert-Result $direct $failureMode
        Finish-Worker $direct
        Assert (-not (Test-Path -LiteralPath (Join-Path $case 'profile\state'))) 'Untracked rollback created its journal directory.'
        Assert-Coherent $case
        $script:scenarios += "direct-journal-free-$failureMode"
            }; A = @{ failureMode = $failureMode } })
    }
    foreach ($failureMode in @('Success', 'Injected')) {
        $units.Add(@{ S = { param($failureMode)
        $case = New-Case "direct-preserves-journal-$failureMode"
        $journalPath = Join-Path $case 'profile\state\update-operation.json'
        $before = [IO.File]::ReadAllText($journalPath)
        $pause = if ($failureMode -eq 'Injected') { 'scheme' } else { '' }
        $direct = Start-Worker $case 'Rollback' $pause -ThrowAtBoundary:($failureMode -eq 'Injected')
        if ($pause) { Wait-Marker $direct 'ready'; Release-Worker $direct }
        Assert-Result $direct $failureMode
        Finish-Worker $direct
        Assert ([IO.File]::ReadAllText($journalPath) -ceq $before) 'Untracked rollback rewrote an existing operation journal.'
        Assert-Coherent $case
        $script:scenarios += "direct-preserves-journal-$failureMode"
            }; A = @{ failureMode = $failureMode } })
    }

        $units.Add(@{ S = {
    $case = New-Case 'source-installer-held'
    $owner = Start-Worker $case 'SourceInstall' 'processes' -ThrowAtBoundary:$true
    Wait-Marker $owner 'ready'
    $before = Snapshot $case
    $next = Start-Worker $case 'Uninstall' '' $true
    Assert-Result $next 'Busy'
    Finish-Worker $next
    Assert ((Snapshot $case) -ceq $before) 'Busy uninstall changed source-installer transaction state.'
    Release-Worker $owner
    Assert-Result $owner 'Injected'
    Finish-Worker $owner
    Assert ((Snapshot $case) -ceq $before) 'Source installer crossed the injected pre-assembly boundary.'
    Assert-Coherent $case
    $script:scenarios += 'source-installer-held'
        }; A = @{} })

        $units.Add(@{ S = {
    $case = New-Case 'tracked-contention-watchdog'
    $id = Start-QueuedOperation $case
    $taskPath = Join-Path $case "tasks\Caelestia-MaintenanceWatch-$id.json"
    $task = Get-Content -LiteralPath $taskPath -Raw | ConvertFrom-Json
    Assert ($task.Settings.RestartCount -eq 3 -and $task.Settings.RestartIntervalSeconds -eq 60) 'Watchdog has no bounded contention retry policy.'
    Assert ($task.Settings.ExecutionTimeLimitSeconds -eq 180) 'Watchdog execution lost its bounded restart allowance.'
    $owner = Start-Worker $case 'SourceInstall' 'processes' -ThrowAtBoundary:$true
    Wait-Marker $owner 'ready'
    $before = Snapshot $case
    foreach ($operation in @('TrackedRollback', 'Watch', 'Queue')) {
        $next = Start-Worker $case $operation -OperationId $id
        Assert-Result $next 'Busy'
        Finish-Worker $next
        Assert ((Snapshot $case) -ceq $before) 'Tracked busy refusal changed bytes or removed its watchdog.'
    }
    Release-Worker $owner
    Assert-Result $owner 'Injected'
    Finish-Worker $owner
    $watch = Start-Worker $case 'Watch' -OperationId $id
    Assert-Result $watch 'Success'
    Finish-Worker $watch
    $journal = Get-Content -LiteralPath (Join-Path $case 'profile\state\update-operation.json') -Raw | ConvertFrom-Json
    Assert ($journal.operationId -eq $id -and $journal.phase -eq 'failed') 'Watchdog did not report its deferred failure after lock release.'
    Assert (@(Get-ChildItem -LiteralPath (Join-Path $case 'tasks') -File).Count -eq 0) 'Watchdog did not clean its tasks.'
    $before = Snapshot $case
    $late = Start-Worker $case 'TrackedRollback' -OperationId $id
    Finish-ErrorWorker $late
    Assert ((Snapshot $case) -ceq $before) 'Late tracked worker overwrote a terminal operation.'
    Assert-Coherent $case
    $script:scenarios += 'tracked-contention-watchdog'
        }; A = @{} })

    foreach ($purge in @($false, $true)) {
        $units.Add(@{ S = { param($purge)
        $case = New-Case "queued-vs-uninstall-purge-$purge"
        $queue = Start-Worker $case 'Queue' 'start-task'
        Wait-Marker $queue 'ready'
        # If queue still held its lock, this real source installer could not
        # reach process preflight. It throws there, before any assembly.
        $probe = Start-Worker $case 'SourceInstall' 'processes' -ThrowAtBoundary:$true
        Wait-Marker $probe 'ready'
        Release-Worker $probe
        Assert-Result $probe 'Injected'
        Finish-Worker $probe
        Release-Worker $queue
        Assert-Result $queue 'Success'
        $id = (Read-Result $queue).operationId
        Finish-Worker $queue
        $owner = Start-Worker $case 'Uninstall' 'integration' $purge -AliasPrefix:$true
        Wait-Marker $owner 'ready'
        $before = Snapshot $case
        foreach ($operation in @('TrackedRollback', 'Watch')) {
            $next = Start-Worker $case $operation -OperationId $id
            Assert-Result $next 'Busy'
            Finish-Worker $next
            Assert ((Snapshot $case) -ceq $before) 'Queued busy operation changed uninstall-owned data or tasks.'
        }
        Release-Worker $owner
        Assert-Result $owner 'Success'
        Finish-Worker $owner
        Assert-Uninstalled $case $purge
        $before = Snapshot $case
        $late = Start-Worker $case 'Watch' -OperationId $id
        Assert-Result $late 'Success'
        Finish-Worker $late
        Assert ((Snapshot $case) -ceq $before) 'Late watchdog resurrected cancelled installation/profile state.'
        $script:scenarios += "queued-vs-uninstall-purge-$purge"
            }; A = @{ purge = $purge } })
    }
    foreach ($failureMode in @('Success', 'Injected')) {
        $units.Add(@{ S = { param($failureMode)
        $case = New-Case "tracked-terminal-$failureMode"
        $id = Start-QueuedOperation $case
        $pause = if ($failureMode -eq 'Injected') { 'scheme' } else { '' }
        $worker = Start-Worker $case 'TrackedRollback' $pause -ThrowAtBoundary:($failureMode -eq 'Injected') -OperationId $id
        if ($pause) { Wait-Marker $worker 'ready'; Release-Worker $worker }
        Assert-Result $worker $failureMode
        Finish-Worker $worker
        $journal = Get-Content -LiteralPath (Join-Path $case 'profile\state\update-operation.json') -Raw | ConvertFrom-Json
        $phase = if ($failureMode -eq 'Success') { 'complete' } else { 'failed' }
        Assert ($journal.operationId -eq $id -and $journal.phase -eq $phase) 'Tracked terminal result is not truthful.'
        Assert (@(Get-ChildItem -LiteralPath (Join-Path $case 'tasks') -File).Count -eq 0) 'Tracked terminal result left tasks behind.'
        Assert-Coherent $case
        $script:scenarios += "tracked-terminal-$failureMode"
            }; A = @{ failureMode = $failureMode } })
    }
        $units.Add(@{ S = {
    $case = New-Case 'foreign-task-preserved'
    $id = Start-QueuedOperation $case
    $taskPath = Join-Path $case "tasks\Caelestia-MaintenanceWatch-$id.json"
    $foreignTask = Get-Content -LiteralPath $taskPath -Raw | ConvertFrom-Json
    $foreignTask.Actions[0].WorkingDirectory = Join-Path $case 'unrelated-prefix'
    Write-FixtureText $taskPath ($foreignTask | ConvertTo-Json -Depth 6)
    $before = [IO.File]::ReadAllText($taskPath)
    $owner = Start-Worker $case 'Uninstall' '' $true
    Assert-Result $owner 'Success'
    Finish-Worker $owner
    Assert ([IO.File]::ReadAllText($taskPath) -ceq $before) 'Uninstall touched a task belonging to another prefix.'
    Assert-Uninstalled $case $true
    $script:scenarios += 'foreign-task-preserved'
        }; A = @{} })
        $units.Add(@{ S = {
    $case = New-Case 'interrupted-queue-orphan-watchdog'
    $owner = Start-Worker $case 'Queue' 'after-register-task'
    Wait-Marker $owner 'ready'
    Assert (@(Get-ChildItem -LiteralPath (Join-Path $case 'tasks') -File).Count -eq 1) 'Queue did not reach its pre-journal watchdog registration window.'
    $before = Snapshot $case
    $next = Start-Worker $case 'Uninstall' '' $true
    Assert-Result $next 'Busy'
    Finish-Worker $next
    Assert ((Snapshot $case) -ceq $before) 'Busy uninstall changed interrupted queue state.'
    $owner.Process.Kill()
    Assert ($owner.Process.WaitForExit(10000)) 'Queue owner did not exit.'
    $retry = Start-Worker $case 'Uninstall' '' $true
    Assert-Result $retry 'Success'
    Finish-Worker $retry
    Assert-Uninstalled $case $true
    $script:scenarios += 'interrupted-queue-orphan-watchdog'
        }; A = @{} })
    foreach ($interrupted in @($false, $true)) {
        $units.Add(@{ S = { param($interrupted)
        $case = New-Case "post-rename-interrupted-$interrupted"
        $prefix = Join-Path $case 'prefix'
        $owner = Start-Worker $case 'Uninstall' 'remove-integration' $true $true (-not $interrupted)
        Wait-Marker $owner 'ready'
        Assert (-not (Test-Path -LiteralPath $prefix)) 'Post-rename boundary did not execute after the real rename.'
        $tombstones = @(Get-ChildItem -LiteralPath $case -Directory -Filter 'prefix.uninstall-*')
        Assert ($tombstones.Count -eq 1) 'Expected exactly one interrupted tombstone.'
        $before = Snapshot $case
        foreach ($operation in @('Rollback', 'SourceInstall', 'Watch')) {
            $next = Start-Worker $case $operation -OperationId ('b' * 32)
            Assert-Result $next 'Busy'
            Finish-Worker $next
            Assert ((Snapshot $case) -ceq $before) 'Post-rename contender changed transaction state.'
        }
        if ($interrupted) { $owner.Process.Kill(); Assert ($owner.Process.WaitForExit(10000)) 'Post-rename owner did not exit.' }
        else {
            Release-Worker $owner
            Assert-Result $owner 'Error'
            Finish-ErrorWorker $owner
        }
        Assert ([IO.File]::ReadAllText((Join-Path $case 'profile\config\sentinel.txt')) -eq 'owned profile content') 'Pre-purge interruption modified profile content.'
        Assert ([IO.File]::ReadAllText((Join-Path $case 'unrelated-profile\sentinel.txt')) -eq 'unrelated profile content') 'Post-rename interruption touched unrelated profile.'
        if (-not $interrupted) {
            # A thrown cleanup failure is not a crash: the uninstall restores
            # the prefix and leaves no tombstone, so the Settings entry stays
            # resolvable and the retry below can run.
            Assert (Test-Path -LiteralPath $prefix) 'A post-rename cleanup exception did not restore the prefix.'
            Assert (@(Get-ChildItem -LiteralPath $case -Directory -Filter 'prefix.uninstall-*').Count -eq 0) 'A post-rename cleanup exception left a tombstone.'
            $retry = Start-Worker $case 'Uninstall' '' $true
            Assert-Result $retry 'Success'
            Finish-Worker $retry
            Assert-Uninstalled $case $true
            $script:scenarios += "post-rename-interrupted-$interrupted"
            return
        }
        # Explicit fixture recovery, not a claim of automatic production crash
        # recovery. Validate exact owned paths before moving the tree back.
        $tombstone = Resolve-CaelestiaDirectory $tombstones[0].FullName
        Assert ($tombstone -match ('^' + [regex]::Escape($prefix) + '\.uninstall-[a-f0-9]{32}$')) 'Unsafe interrupted recovery target.'
        $record = Get-Content -LiteralPath (Join-Path $tombstone 'install.json') -Raw | ConvertFrom-Json
        Assert ($record.product -eq 'caelestia-windows' -and $record.prefix -eq $prefix -and $record.installId -eq 'erm629-fixture') 'Tombstone ownership mismatch.'
        Assert-CaelestiaNoReparsePoints $tombstone
        [IO.Directory]::Move($tombstone, $prefix)
        $retry = Start-Worker $case 'Uninstall' '' $true
        Assert-Result $retry 'Success'
        Finish-Worker $retry
        Assert-Uninstalled $case $true
        $script:scenarios += "post-rename-interrupted-$interrupted"
            }; A = @{ interrupted = $interrupted } })
    }
    }
    $laneResult = Invoke-ScenarioLanes $units $LaneCount
    if ($laneResult) {
        $script:assertions += $laneResult.Assertions
        $script:scenarios += @($laneResult.Scenarios)
        if ($laneResult.Error) {
            $failure = $laneResult.Error.Message
            $failureLine = $laneResult.Error.Line
            $failureCase = $laneResult.Error.Case
        }
    }
    if (-not $laneResult.Error) {
        Assert ($script:scenarios.Count -ge $(if ($StaleReadOnly) { 2 } else { 38 })) 'Required transaction scenarios did not execute.'
        $passed = $true
    }
} catch {
    $failure = Protect-CaelestiaText $_.Exception.Message
    $failureLine = $_.InvocationInfo.ScriptLineNumber
    $failureCase = $(if ($case) { Split-Path -Leaf $case } else { 'setup' })
} finally {
    foreach ($child in $script:children) {
        if (-not $child.Process.HasExited) { $child.Process.Kill(); $child.Process.WaitForExit() }
        # Retain sanitized diagnostics only, including failures. No raw logs
        # or security descriptors are part of the evidence artifact.
        foreach ($name in @('stdout.txt', 'stderr.txt')) {
            $path = Join-Path $child.Control $name
            if (Test-Path -LiteralPath $path) {
                $text = [IO.File]::ReadAllText($path)
                Write-FixtureText $path (Protect-CaelestiaText $text)
            }
        }
        $child.Process.Dispose()
    }
    $receipt = [ordered]@{
        passed = $passed; assertions = $script:assertions; scenarios = $script:scenarios; failure = $failure
        failureLine = $failureLine; failureCase = $failureCase
        sourceRevision = $revision; negativeControlRevision = $UninstallSourceRevision
        negativeControlManageRevision = $ManageSourceRevision; staleReadOnly = [bool]$StaleReadOnly
        uninstallSha256 = (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'Uninstall-Caelestia.ps1')).Hash
        manageSha256 = (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'Manage-Caelestia.ps1')).Hash
        backendRevision = (& git -C (Join-Path $repoRoot 'windows\deps\quickshell') rev-parse HEAD).Trim()
        glazierRevision = $captureSource.originRevision
        captureSourcePath = $captureSource.relativePath
        captureSourceRevision = $captureSource.sourceRevision
        captureCargoLockSha256 = $captureSource.cargoLockSha256
        m3shapesRevision = (& git -C (Join-Path $repoRoot 'windows\deps\m3shapes') rev-parse HEAD).Trim()
        windowsVersion = [Environment]::OSVersion.Version.ToString(); powershellVersion = $PSVersionTable.PSVersion.ToString()
        windowsBuild = [string](Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name CurrentBuildNumber) +
            '.' + [string](Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name UBR)
        architecture = $env:PROCESSOR_ARCHITECTURE
        sourceDirty = [bool](& git -C $repoRoot status --porcelain)
        fullAcceptanceComplete = $false
        limit = 'Fixture/component only; strict busy snapshots have no journal exclusion. Scheduler retries are configured but unqualified. Later queue requests recover dead/orphaned/expired journals under the prefix lock; Test-UpdateManager separately qualifies the consumer deadline. Post-rename crash recovery is explicit fixture recovery, not automatic production recovery. No live desktop/integration or release qualification.'
    }
    Write-FixtureText (Join-Path $runRoot 'receipt.json') ($receipt | ConvertTo-Json -Depth 6)
}
Write-Output ("Uninstall transaction fixture: passed={0}; assertions={1}; scenarios={2}; run={3}" -f $passed, $script:assertions, $script:scenarios.Count, (Split-Path -Leaf $runRoot))
if (-not $passed) { Write-Output "Failure case=$failureCase scriptLine=$failureLine" }
if (-not $passed) { throw $failure }
