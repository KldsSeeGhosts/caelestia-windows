# Offline release fixture. Run under both the inbox bootstrap and pwsh.
$ErrorActionPreference = 'Stop'
$installer = Join-Path $PSScriptRoot 'Install-CaelestiaRelease.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($installer, [ref]$null, [ref]$null)
foreach ($definition in $ast.FindAll({ param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -in @(
        'Assert-ReleaseComponents', 'Assert-ReleaseDirectory', 'Open-ReleaseVerifiedInstaller',
        'Install-ReleaseArke', 'Set-ReleaseArkePreference')
}, $true)) { . ([scriptblock]::Create($definition.Extent.Text)) }
$arkeDefinition = $ast.Find({ param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Install-ReleaseArke'
}, $true)
$gateIndex = $arkeDefinition.Extent.Text.IndexOf('if (-not $Consent -and -not $Offer) { return }')
$consoleIndex = $arkeDefinition.Extent.Text.IndexOf('[Console]::IsInputRedirected')
if ($gateIndex -lt 0 -or $consoleIndex -lt 0 -or $gateIndex -gt $consoleIndex) {
    throw 'Install-ReleaseArke must return without consent or an offer before checking interactivity.'
}
$call = $ast.Find({ param($node)
    $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Install-ReleaseArke'
}, $true)
$invoke = [scriptblock]::Create($ast.ParamBlock.Extent.Text + "`n" + $call.Extent.Text)
$root = Join-Path ([IO.Path]::GetTempPath()) ('arke-test-' + [guid]::NewGuid().ToString('N'))
$config = Join-Path $root 'config\windows.json'
$payloadSource = Join-Path $root 'payload'
$exe = Join-Path $root 'Programs\Arke\arke.exe'
$saved = $env:LOCALAPPDATA, $env:USERPROFILE, $env:ProgramFiles
$script:downloads = 0
$script:runs = 0
$script:prompts = 0
function Read-Host($Prompt) {
    $script:prompts++
    return 'y'
}
function New-ReleasePrivateStagingDirectory($Kind) {
    return [IO.Directory]::CreateDirectory((Join-Path $root 'download')).FullName
}
function Invoke-WebRequest($Uri, $OutFile, $TimeoutSec, [switch]$UseBasicParsing) {
    if ($offline) { throw 'Fixture network failure' }
    $script:downloads++
    if ($Uri -notmatch '/download/v([\d.]+)/arke-\1-setup\.exe(\.sha256)?$') { throw "Unexpected URL: $Uri" }
    if ($Uri.EndsWith('.sha256')) {
        $hash = if ($badHash) { '0' * 64 } else { (Get-FileHash -LiteralPath $installer).Hash }
        [IO.File]::WriteAllText($OutFile, "$hash  fixture.exe")
    } else { [IO.File]::Copy($installer, $OutFile) }
}
function Start-Process($FilePath, $ArgumentList, [switch]$Wait, [switch]$PassThru) {
    $script:runs++
    if (-not $Wait -or -not $PassThru -or
        ($ArgumentList -join ' ') -cne '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CURRENTUSER /TASKS=') {
        throw 'Incorrect setup flags'
    }
    if ($setupExit) { return [pscustomobject]@{ ExitCode = $setupExit } }
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($exe))
    [IO.File]::WriteAllText($exe, 'fake')
    return [pscustomobject]@{ ExitCode = 0 }
}
try {
    [void][IO.Directory]::CreateDirectory("$payloadSource\defaults")
    [IO.File]::WriteAllText("$payloadSource\defaults\windows.json", '{"windows":{"keep":42}}')
    $env:LOCALAPPDATA = $env:USERPROFILE = $env:ProgramFiles = $root
    $badHash = $true
    $offline = $false
    $setupExit = 0
    $updateOptions = @{ ProfileRoot = $root; Restart = $true; Autostart = $true; PrepareSchemeRuntime = $true }
    $result = & $invoke @updateOptions 3>&1
    if ($result -or $prompts -or $downloads -or $runs -or (Test-Path $config)) { throw 'Update invocation offered or installed Arke' }
    $options = @{ ProfileRoot = $root; NonInteractive = $true }
    $result = & $invoke @options 3>&1
    if ($result -or $downloads -or $runs -or (Test-Path $config)) { throw 'Unattended install opted into Arke' }
    $result = & $invoke @options -WithArke 3>&1
    if ("$result" -notmatch 'SHA-256 mismatch.*Explorer' -or $runs -or (Test-Path $config)) {
        throw "Bad hash did not skip setup safely: $result"
    }
    $badHash = $false
    $offline = $true
    $result = & $invoke @options -WithArke 3>&1
    if ("$result" -notmatch 'network failure.*Explorer' -or $runs -or (Test-Path $config)) {
        throw "Network failure changed the profile: $result"
    }
    $offline = $false
    $setupExit = 17
    $result = & $invoke @options -WithArke 3>&1
    if ("$result" -notmatch 'code 17.*Explorer' -or $runs -ne 1 -or (Test-Path $config)) {
        throw "Failed setup changed the profile: $result"
    }
    $setupExit = 0
    $result = & $invoke @options -WithArke 3>&1
    $settings = ([IO.File]::ReadAllText($config) | ConvertFrom-Json).windows
    if ($runs -ne 2 -or $downloads -ne 6 -or $settings.keep -ne 42 -or $settings.fileManager.preferred -ne 'arke') {
        throw "Verified setup failed: $result"
    }
    $original = "{`r`n" + ' "other":[{"preferred":"keep"}], "big":9007199254740993,"windows":{ "fileManager":{"preferred" : "explorer", "arkePath":"x"} }}'
    [IO.File]::WriteAllText($config, $original, [Text.Encoding]::UTF8)
    $result = & $invoke @options -WithArke 3>&1
    $actual = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($config))
    if ($downloads -ne 6 -or $runs -ne 2 -or $actual -cne ([string][char]0xfeff + $original.Replace('explorer','arke'))) {
        throw "Existing Arke was reinstalled or unrelated profile bytes changed: $result"
    }
    Write-Output 'PASS Arke: update path, unattended default, hash/network/setup failures, verified setup, existing install and profile preservation.'
} finally {
    $env:LOCALAPPDATA, $env:USERPROFILE, $env:ProgramFiles = $saved
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
