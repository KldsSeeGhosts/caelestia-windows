#requires -Version 5.1
# Precompiles a staged shell tree into shell\.qmlcache\bundle.bin. The backend
# uses a unit only while the MD5 of its source still matches, so an edited file
# compiles from source as before. Packaging-time only: users need no Qt tools.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ShellRoot,
    # The Qt being deployed. Its qmlcachegen must match the Qt that loads the units.
    [Parameter(Mandatory)][string]$QtPrefix,
    [Parameter(Mandatory)][string]$Generator,
    [string]$Python = 'python'
)
$ErrorActionPreference = 'Stop'
$bundleRoot = Join-Path $ShellRoot '.qmlcache'
$compiler = Join-Path $QtPrefix 'bin\qmlcachegen.exe'
if (Test-Path -LiteralPath $bundleRoot) { throw 'The staged shell already has a QML bundle.' }
foreach ($file in @($Generator, $compiler)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing QML bundle prerequisite: $(Split-Path -Leaf $file)" }
}
$pythonPath = (Get-Command $Python -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
$complete = $false
try {
    # Windows PowerShell turns redirected native stderr into terminating errors.
    $ErrorActionPreference = 'Continue'
    # The release installer writes the profile path into shell.qml, so a unit
    # for that one file would always be stale.
    $output = @(& $pythonPath -I -B $Generator $ShellRoot --qmlcachegen $compiler --exclude shell.qml 2>&1 |
        ForEach-Object { "$_" })
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    # A skipped file would quietly lose its share of the startup gain.
    if ($exitCode -ne 0 -or ($output -join "`n") -notmatch '(?m)^qmlcache: [1-9]\d* units, 0 skipped, ' -or
        -not (Test-Path -LiteralPath (Join-Path $bundleRoot 'bundle.bin') -PathType Leaf)) {
        throw "QML bundle generation failed with exit code ${exitCode}: $(@($output | Select-Object -Last 5) -join ' ')"
    }
    $complete = $true
} finally {
    if (-not $complete -and (Test-Path -LiteralPath $bundleRoot)) { Remove-Item -LiteralPath $bundleRoot -Recurse -Force }
}
