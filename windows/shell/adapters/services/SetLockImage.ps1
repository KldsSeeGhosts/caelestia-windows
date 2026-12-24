param([Parameter(Mandatory)][string]$ImagePath)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$storageFile = [Windows.Storage.StorageFile, Windows.Storage, ContentType=WindowsRuntime]
$lockScreen = [Windows.System.UserProfile.LockScreen, Windows.System.UserProfile, ContentType=WindowsRuntime]
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
        $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
}
$asTaskAction = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
        $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' }

$path = (Get-Item -LiteralPath $ImagePath).FullName
$temporary = $null
try {
    # Freeze animated previews and convert the bundled WebP to a Windows still.
    if ($path -match '\.(gif|webp)$') {
        Add-Type -AssemblyName PresentationCore
        $decoder = [Windows.Media.Imaging.BitmapDecoder]::Create([uri]$path, 'None', 'OnLoad')
        $encoder = New-Object Windows.Media.Imaging.PngBitmapEncoder
        $encoder.Frames.Add($decoder.Frames[0])
        $temporary = Join-Path ([IO.Path]::GetTempPath()) ("caelestia-" + [guid]::NewGuid() + ".png")
        $stream = [IO.File]::Create($temporary)
        try { $encoder.Save($stream) } finally { $stream.Dispose() }
        $path = $temporary
    }
    $operation = $storageFile::GetFileFromPathAsync($path)
    $file = $asTask.MakeGenericMethod($storageFile).Invoke($null, @($operation)).GetAwaiter().GetResult()
    $asTaskAction.Invoke($null, @($lockScreen::SetImageFileAsync($file))).GetAwaiter().GetResult()
} finally {
    if ($temporary) { Remove-Item -LiteralPath $temporary -ErrorAction SilentlyContinue }
}
