[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$QtPrefix,
    [Parameter(Mandatory)][string]$BuildRoot,
    # Keep Quickshell's production scene-graph context and animation driver
    # (the fast suite forces QT_QUICK_BACKEND=software), request D3D11, and
    # save companion frames. The result reports the graphics API Qt used: the
    # offscreen platform has no RHI on Windows and falls back to the software
    # adaptation, so D3D11 pixels need a native, owner-supervised run.
    [switch]$Render,
    # Frame output folder for -Render. Defaults to a new temporary folder.
    [string]$CaptureDirectory
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Caelestia-QmlFixture.ps1"

$environment = @{}
if ($Render) {
    if (-not $CaptureDirectory) {
        $CaptureDirectory = Join-Path ([IO.Path]::GetTempPath()) ('caelestia-drawer-focus-frames-' + [guid]::NewGuid().ToString('N'))
    }
    $CaptureDirectory = [IO.Path]::GetFullPath($CaptureDirectory)
    New-Item -ItemType Directory -Force -Path $CaptureDirectory | Out-Null
    $environment['CAELESTIA_DRAWER_FOCUS_RENDER'] = '1'
    $environment['CAELESTIA_DRAWER_FOCUS_CAPTURE_DIR'] = $CaptureDirectory.Replace('\', '/')
}

$result = Invoke-QmlFixture -QtPrefix $QtPrefix -BuildRoot $BuildRoot -Name drawer-focus-window -ShellFixture -UseQuickshell `
    -Sources @('windows/tests/DrawerFocusWindowTest.qml') -FixtureFile 'windows/tests/DrawerFocusWindowTest.qml' `
    -Marker CAELESTIA_DRAWER_FOCUS -MinimumAssertions 300 -TimeoutMs 90000 `
    -Environment $environment -Render:$Render -LogSuffix $(if ($Render) { 'render' } else { $null })

if ($Render) {
    # Every frame must exist and show the launcher card. A blank exit frame
    # means the card left the companion's scene during its exit animation.
    Add-Type -AssemblyName System.Drawing
    $frames = @()
    $names = @($result.fixture.captures)
    if ($result.passed -and $names.Count -eq 0) {
        $result.passed = $false
        $result.diagnostics += 'Render mode recorded no frames.'
    }
    foreach ($name in $names) {
        $path = Join-Path $CaptureDirectory "$name.png"
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            $result.passed = $false
            $result.diagnostics += "Missing render frame $name."
            continue
        }
        $bitmap = [Drawing.Bitmap]::FromFile($path)
        try {
            # The software layer sometimes reads back without alpha. Count
            # non-black pixels then; those frames are inspection aids only.
            $hasAlpha = [Drawing.Image]::IsAlphaPixelFormat($bitmap.PixelFormat)
            $visible = 0
            $left = $bitmap.Width; $top = $bitmap.Height; $right = -1; $bottom = -1
            for ($y = 0; $y -lt $bitmap.Height; $y += 2) {
                for ($x = 0; $x -lt $bitmap.Width; $x += 2) {
                    $pixel = $bitmap.GetPixel($x, $y)
                    $shown = if ($hasAlpha) { $pixel.A -gt 16 } else { ($pixel.R + $pixel.G + $pixel.B) -gt 24 }
                    if ($shown) {
                        $visible++
                        if ($x -lt $left) { $left = $x }; if ($x -gt $right) { $right = $x }
                        if ($y -lt $top) { $top = $y }; if ($y -gt $bottom) { $bottom = $y }
                    }
                }
            }
            $frames += [ordered]@{
                name = $name; width = $bitmap.Width; height = $bitmap.Height; alpha = $hasAlpha; visibleSamples = $visible
                bounds = if ($right -ge 0) { "$left,$top $($right - $left + 1)x$($bottom - $top + 1)" } else { '' }
                path = $path
            }
            if ($visible -lt 200) {
                $result.passed = $false
                $result.diagnostics += "Render frame $name shows no launcher content ($visible visible samples)."
            }
        } finally {
            $bitmap.Dispose()
        }
    }
    $result['graphicsApi'] = $result.fixture.graphicsApi
    $result['captureDirectory'] = $CaptureDirectory
    $result['frames'] = @($frames)
}

$result | ConvertTo-Json -Depth 8
if (-not $result.passed) { throw "Drawer focus companion fixture failed. See $($result.stderr)." }
