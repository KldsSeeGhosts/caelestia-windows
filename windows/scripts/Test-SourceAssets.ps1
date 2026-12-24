[CmdletBinding()]
param([string]$OutputDirectory = (Join-Path $env:TEMP ('caelestia-source-test-' + [guid]::NewGuid().ToString('N'))))

. (Join-Path $PSScriptRoot 'Caelestia-SourceAssets.ps1')
. "$PSScriptRoot\Test-Common.ps1"
Set-Alias -Name Assert-Recipe -Value Assert-TestAttempted
$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory).TrimEnd('\')
Assert-SourceNoLinks $OutputDirectory
if (Test-Path -LiteralPath $OutputDirectory) { throw 'Fixture output must be new.' }
[IO.Directory]::CreateDirectory($OutputDirectory) | Out-Null
$script:assertions = 0
$script:cases = 0
function Assert-RecipeRefused([scriptblock]$Action, [string]$Expected) {
    $caught = $null
    try { & $Action | Out-Null } catch { $caught = "$_" }
    Assert-Recipe ($null -ne $caught -and $caught -match $Expected) "Expected refusal '$Expected'; got '$caught'"
}
function New-RecipeFixtureZip([string]$Path, [string[]]$Names) {
    $stream = [IO.File]::Create($Path)
    $zip = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in $Names) {
            $entry = $zip.CreateEntry($name)
            $writer = [IO.StreamWriter]::new($entry.Open())
            try { $writer.Write('disposable supplier fixture') } finally { $writer.Dispose() }
        }
    } finally { $zip.Dispose(); $stream.Dispose() }
}

foreach ($path in @('../escape', '/root', 'C:/escape', 'a\b', 'a//b', 'a/./b', 'CON.txt', 'a/NUL', 'a/trailing.', 'a/trailing ', 'a:stream', 'a/*')) {
    Assert-RecipeRefused { Assert-SourceRelativePath $path } 'Unsafe'
}
$script:cases++
foreach ($path in @('a/LICENSE', 'rust-src-1.0/library/vendor/a+b/LICENSE-MIT', 'font/Unicode-name.txt')) {
    Assert-SourceRelativePath $path
    Assert-Recipe $true 'Valid relative path'
}
$script:cases++

$qtPins = @(1..6 | ForEach-Object {
    [pscustomobject]@{ path = "sources/qt/qtfixture$_.tar.xz"; url = "https://download.qt.io/qtfixture$_"; sha256 = 'a' * 64 }
})
$servicing = [pscustomobject]@{ referenceVersion = '1'; version = '2'; archives = $qtPins }
$qtReview = [pscustomobject]@{
    schema = 'caelestia-qt-source-review'; version = 1; qtVersion = '2'; archives = $qtPins
    noticeProvenance = @([pscustomobject]@{ originalNotice = 'notices/Qt-2/LICENSE' })
    supplementalNotices = @([pscustomobject]@{ path = 'Qt-2/LICENSE'; sha256 = 'e' * 64 })
    payloadFiles = @([pscustomobject]@{ path = 'payload/Qt6Core.dll'; sha256 = 'b' * 64 })
}
$qtReference = [pscustomobject]@{
    toolchain = [pscustomobject]@{ qt = '1' }
    archives = @([pscustomobject]@{ path = 'sources/qt/old.tar.xz' }, [pscustomobject]@{ path = 'sources/rust/unchanged.tar.xz' })
    noticeProvenance = @([pscustomobject]@{ originalNotice = 'notices/Qt-1/LICENSE' }, [pscustomobject]@{ originalNotice = 'notices/Rust/LICENSE' })
}
$qtApp = [pscustomobject]@{
    supplementalNotices = @([pscustomobject]@{ path = 'Qt-1/LICENSE' }, [pscustomobject]@{ path = 'Rust/LICENSE' })
    files = @([pscustomobject]@{ path = 'payload/Qt6Core.dll'; sha256 = 'a' * 64 },
        [pscustomobject]@{ path = 'payload/qs.exe'; sha256 = 'c' * 64 },
        [pscustomobject]@{ path = 'payload/licenses/supplemental/Qt-1/LICENSE'; sha256 = 'f' * 64 })
}
Assert-RecipeRefused { Set-SourceQtReview $qtReference $qtApp $qtReview $servicing ([pscustomobject]@{ qtVersion = 'wrong' }) } 'identity'
$qtReview.payloadFiles += [pscustomobject]@{ path = 'payload/extra.dll'; sha256 = 'd' * 64 }
Assert-RecipeRefused { Set-SourceQtReview $qtReference $qtApp $qtReview $servicing ([pscustomobject]@{ qtVersion = '2' }) } 'allowlist'
$qtReview.payloadFiles = @($qtReview.payloadFiles[0])
Set-SourceQtReview $qtReference $qtApp $qtReview $servicing ([pscustomobject]@{ qtVersion = '2' })
Assert-Recipe ($qtReference.toolchain.qt -ceq '2' -and $qtReference.archives.Count -eq 7 -and
    $qtReference.noticeProvenance.Count -eq 2 -and $qtApp.supplementalNotices.Count -eq 2 -and
    $qtApp.files.Count -eq 3 -and @($qtApp.files | Where-Object sha256 -CEQ ('b' * 64)).Count -eq 1 -and
    @($qtApp.files | Where-Object path -CEQ 'payload/licenses/supplemental/Qt-2/LICENSE').Count -eq 1 -and
    @($qtApp.files | Where-Object path -CLike 'payload/licenses/supplemental/Qt-1/*').Count -eq 0 -and
    @($qtApp.files | Where-Object sha256 -CEQ ('c' * 64)).Count -eq 1) 'Qt review changed unrelated supplier or project rules'
Assert-Recipe ((Convert-SourceQtPayloadPath 'payload/qml/QtQuick/Controls/Windows/plugins.qmltypes' '6.11.2' '6.12.1') -ceq
    'payload/qml/QtQuick/Controls/Windows/QuickControls2Windows.qmltypes') 'Qt 6.12.1 Windows style typeinfo rename not tracked'
Assert-Recipe ((Convert-SourceQtPayloadPath 'payload/qml/QtQuick/NativeStyle/qtquickcontrols2nativestyleplugin.dll' '6.11.2' '6.12.1') -ceq
    'payload/qml/QtQuick/NativeStyle/qtquicknativestyleplugin.dll') 'Qt 6.12.1 NativeStyle plugin rename not tracked'
Assert-Recipe ((Convert-SourceQtPayloadPath 'payload/qml/QtQuick/NativeStyle/qtquickcontrols2nativestyleplugin.dll' '6.11.2' '2') -ceq
    'payload/qml/QtQuick/NativeStyle/qtquickcontrols2nativestyleplugin.dll') 'Qt payload rename leaked outside the reviewed version'
Assert-Recipe ((@(Get-SourceQtAdditionalPayloadPaths '6.12.1') -join "`n") -ceq
    (@('payload/Qt6QuickControls2FluentWinUI3.dll', 'payload/Qt6QuickControls2Windows.dll', 'payload/Qt6QuickNativeStyle.dll',
        'payload/qml/QtQuick/Effects/BlurItem.qml') -join "`n") -and
    @(Get-SourceQtAdditionalPayloadPaths '2').Count -eq 0) 'Qt 6.12.1 style and effect dependencies not tracked'
$script:cases++

$file = Join-Path $OutputDirectory 'fixture.txt'
$recipeRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$currentRecipe = Get-Content -LiteralPath (Join-Path $recipeRoot 'windows/release/source-assets.json') -Raw | ConvertFrom-Json
$revision = (Invoke-SourceGit $recipeRoot @('rev-parse', 'HEAD')) -join ''
$buildInputs = @(Get-SourceShellBuildInputs $recipeRoot $revision $currentRecipe.shellBuildInputs $OutputDirectory)
Assert-Recipe ($buildInputs.Count -eq $currentRecipe.shellBuildInputs.Count -and
    @($buildInputs | Where-Object path -CEQ 'assets/caelestia.ico').Count -eq 1) 'Missing committed shell build inputs'
Assert-Recipe ((@($buildInputs | Where-Object path -CEQ 'assets/caelestia.ico')[0].sha256) -ceq
    (Get-SourceHash (Join-Path $recipeRoot 'assets/caelestia.ico'))) 'Committed Windows icon differs from the build input'
Assert-RecipeRefused { Get-SourceShellBuildInputs $recipeRoot $revision @('assets/caelestia.ico', 'assets/caelestia.ico') $OutputDirectory } 'unique'
Assert-RecipeRefused { Get-SourceShellBuildInputs $recipeRoot $revision @('assets/nonexistent-wave2-fixture.ico') $OutputDirectory } 'Git operation failed: archive'
$script:cases++
$reviewPath = Join-Path $recipeRoot $currentRecipe.qtServicing.reviewPath
Assert-Recipe ((Get-SourceRecipeHash $reviewPath) -ceq $currentRecipe.qtServicing.reviewSha256) 'Qt review checksum differs'
$reviewData = Get-Content -LiteralPath $reviewPath -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-Recipe ($reviewData.qtVersion -ceq $currentRecipe.qtServicing.version -and
    @($reviewData.archives).Count -eq 6 -and @($reviewData.noticeProvenance).Count -eq 511 -and
    @($reviewData.supplementalNotices).Count -eq 513) 'Incomplete Qt source review'
foreach ($notice in $reviewData.supplementalNotices | Where-Object { $_.PSObject.Properties['text'] }) {
    [IO.File]::WriteAllText($file, [string]$notice.text, [Text.UTF8Encoding]::new($false))
    Assert-SourceHash $file $notice.sha256
    $script:assertions++
}
$script:cases++
[IO.File]::WriteAllText($file, 'fixture', [Text.UTF8Encoding]::new($false))
$hash = Get-SourceHash $file
Assert-SourceHash $file $hash
Assert-RecipeRefused { Assert-SourceHash $file ('0' * 64) } 'wrong SHA256'
Assert-RecipeRefused { Assert-SourceHash (Join-Path $OutputDirectory 'missing') $hash } 'Missing'
$cache = Join-Path $OutputDirectory 'cache'
[IO.Directory]::CreateDirectory($cache) | Out-Null
Assert-RecipeRefused { Get-SourceDownload 'https://static.crates.io/missing' $hash $cache -Offline } 'offline cache'
Assert-RecipeRefused { Get-SourceDownload 'http://static.crates.io/missing' $hash $cache } 'HTTPS'
Assert-RecipeRefused { Get-SourceDownload 'https://user:secret@github.com/file' $hash $cache } 'HTTPS'
Copy-Item -LiteralPath $file -Destination (Join-Path $cache $hash)
Assert-Recipe ((Get-SourceDownload 'https://static.crates.io/fixture' $hash $cache -Offline) -eq (Join-Path $cache $hash)) 'Verified cache not reused'
[IO.File]::WriteAllText((Join-Path $cache $hash), 'changed cache')
Assert-RecipeRefused { Get-SourceDownload 'https://static.crates.io/fixture' $hash $cache -Offline } 'wrong SHA256'
$script:cases++

foreach ($test in @(@('traversal.zip', @('../escape')), @('duplicate.zip', @('a/LICENSE', 'a/LICENSE')),
    @('case-duplicate.zip', @('a/LICENSE', 'a/license')), @('separator-duplicate.zip', @('a/LICENSE', 'a\LICENSE')))) {
    $path = Join-Path $OutputDirectory $test[0]
    New-RecipeFixtureZip $path $test[1]
    Assert-RecipeRefused { $zip = Open-SourceZip $path; $zip.Dispose() } 'Unsafe|Duplicate'
}
$validZip = Join-Path $OutputDirectory 'valid.zip'
New-RecipeFixtureZip $validZip @('root/LICENSE')
$zip = Open-SourceZip $validZip
try {
    Assert-Recipe ((Get-SourceZipEntry $zip 'LICENSE').FullName -ceq 'root/LICENSE') 'Wrong ZIP member'
    Assert-RecipeRefused { Get-SourceZipEntry $zip 'NOTICE' } 'Missing'
    Assert-RecipeRefused { Copy-SourceZipEntry $zip 'LICENSE' (Join-Path $OutputDirectory 'wrong-notice') ('0' * 64) } 'wrong SHA256'
} finally { $zip.Dispose() }
$script:cases++

$linkedZipPath = Join-Path $OutputDirectory 'linked.zip'
New-RecipeFixtureZip $linkedZipPath @('root/LICENSE')
$linkedZip = [IO.Compression.ZipFile]::Open($linkedZipPath, [IO.Compression.ZipArchiveMode]::Update)
try { $linkedZip.Entries[0].ExternalAttributes = -1577123840 } finally { $linkedZip.Dispose() }
Assert-RecipeRefused { $zip = Open-SourceZip $linkedZipPath; $zip.Dispose() } 'Linked ZIP'
$script:cases++

$cargo = @'
version = 4
[[package]]
name = "fixture"
version = "1.2.3"
source = "registry+https://github.com/rust-lang/crates.io-index"
checksum = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
'@
$archives = @([pscustomobject]@{ path = 'sources/crates/fixture-1.2.3.crate'; sha256 = 'a' * 64 })
Assert-SourceCargoCoverage $cargo $archives
Assert-RecipeRefused { Assert-SourceCargoCoverage $cargo @() } 'inventory differs'
Assert-RecipeRefused { Assert-SourceCargoCoverage ($cargo.Replace(('a' * 64), ('b' * 64))) $archives } 'not reviewed'
Assert-RecipeRefused { Assert-SourceCargoCoverage ($cargo.Replace('registry+https://github.com/rust-lang/crates.io-index', 'git+https://example.com/private')) $archives } 'Unreviewed Cargo'
Assert-RecipeRefused { Assert-SourceCargoCoverage ($cargo + "`n" + $cargo.Replace('fixture', 'other')) ($archives + $archives) } 'not reviewed'
Assert-RecipeRefused { Assert-SourceCargoCoverage ($cargo.Replace('fixture', 'Fixture')) $archives } 'not reviewed'
$script:cases++

# Model the immutable Preview 2 rows, with an unrelated crate that must survive.
$review = $currentRecipe.cargoServicing
$supplier = [pscustomobject]@{ archives = $archives; noticeProvenance = @() }
$app = [pscustomobject]@{ supplementalNotices = @(); files = @() }
foreach ($pin in $review.crates) {
    $old = "$($pin.name)-$($pin.referenceVersion)"
    $supplier.archives += [pscustomobject]@{
        path = "sources/crates/$old.crate"; url = 'old'; bytes = 1; sha256 = 'b' * 64; licenses = @('MIT OR Apache-2.0')
    }
    foreach ($member in @('Cargo.toml', 'LICENSE-APACHE', 'LICENSE-MIT')) {
        $path = "Cargo/$old/$member"
        $supplier.noticeProvenance += [pscustomobject]@{
            originalNotice = "notices/$path"; sourceArchive = "sources/crates/$old.crate"
            sourceMember = "$old/$member"; sourceUrl = 'old'; sha256 = 'c' * 64
            derivation = 'verbatim bytes from supplier archive'
        }
        $app.supplementalNotices += [pscustomobject]@{ path = $path; sha256 = 'c' * 64 }
    }
}
$app.supplementalNotices += @($reviewData.supplementalNotices | Where-Object path -CIn @('README.txt', 'NOTICE-PROVENANCE.md'))
$app.files = @($app.supplementalNotices | ForEach-Object {
    [pscustomobject]@{ path = 'payload/licenses/supplemental/' + $_.path; sha256 = $_.sha256 }
})
$fixtureJson = $supplier | ConvertTo-Json -Depth 6
$bad = $fixtureJson | ConvertFrom-Json
$bad.archives[1].licenses = @('MIT')
Assert-RecipeRefused { Set-SourceCargoReview $bad $app $review } 'identity differs'
$bad = $fixtureJson | ConvertFrom-Json
$bad.noticeProvenance[0].sourceMember = 'wrong/Cargo.toml'
Assert-RecipeRefused { Set-SourceCargoReview $bad $app $review } 'provenance differs'
Assert-RecipeRefused { Set-SourceCargoReview $supplier $app ([pscustomobject]@{ crates = $review.crates[0..2] }) } 'allowlist'
$changed = @(Set-SourceCargoReview $supplier $app $review)
Assert-Recipe ($changed.Count -eq 4 -and $supplier.archives.Count -eq 5 -and
    $supplier.archives[0].path -ceq 'sources/crates/fixture-1.2.3.crate') 'Cargo servicing changed unrelated archives'
$captureLock = Get-Content -LiteralPath (Join-Path $recipeRoot 'windows/capture/Cargo.lock') -Raw
foreach ($pin in $review.crates) {
    $id = "$($pin.name)-$($pin.version)"
    $archive = @($supplier.archives | Where-Object path -CEQ "sources/crates/$id.crate")[0]
    $block = @($captureLock -split '(?m)^\[\[package\]\]' | Where-Object { $_.Contains("name = `"$($pin.name)`"") })
    Assert-SourceCargoCoverage ("[[package]]" + $block[0]) @($archive)
    Assert-Recipe ($archive.path -cin $changed -and $archive.url -ceq "https://static.crates.io/crates/$($pin.name)/$id.crate" -and
        $archive.bytes -eq $pin.bytes) "Wrong serviced origin: $id"
    foreach ($member in @('Cargo.toml', 'LICENSE-APACHE', 'LICENSE-MIT')) {
        $path = "Cargo/$id/$member"
        $hash = if ($member -ceq 'Cargo.toml') { $pin.manifestSha256 } else { 'c' * 64 }
        $origin = @($supplier.noticeProvenance | Where-Object originalNotice -CEQ "notices/$path")[0]
        Assert-Recipe ($origin.sourceArchive -ceq $archive.path -and $origin.sourceUrl -ceq $archive.url -and
            $origin.sourceMember -ceq "$id/$member" -and $origin.sha256 -ceq $hash -and
            @($app.supplementalNotices | Where-Object { $_.path -ceq $path -and $_.sha256 -ceq $hash }).Count -eq 1 -and
            @($app.files | Where-Object { $_.path -ceq "payload/licenses/supplemental/$path" -and $_.sha256 -ceq $hash }).Count -eq 1
        ) "Wrong serviced notice: $path"
    }
}
foreach ($summary in $app.supplementalNotices | Where-Object path -CIn @('README.txt', 'NOTICE-PROVENANCE.md')) {
    [IO.File]::WriteAllText($file, $summary.text, [Text.UTF8Encoding]::new($false))
    Assert-SourceHash $file $summary.sha256
}
$script:cases++

$toolchain = [pscustomobject]@{ qtVersion = '1'; rustVersion = '2'; cli11Version = '3'; clangVersion = '4' }
$reference = [pscustomobject]@{ qt = '1'; rust = '2'; cli11 = '3'; llvm = '4' }
Assert-SourceToolchain $toolchain $reference
$toolchain.qtVersion = 'unreviewed'
Assert-RecipeRefused { Assert-SourceToolchain $toolchain $reference } 'rule update'
$script:cases++

$known = @{ 'payload/qs.exe' = 'backend'; 'payload/glazier.exe' = 'capture' }
$staged = @{ 'payload/shell/new.qml' = 'shell' }
Assert-Recipe ((Get-SourcePayloadOwner 'payload/qs.exe' $known $staged) -eq 'backend') 'Backend ownership'
Assert-Recipe ((Get-SourcePayloadOwner 'payload/shell/new.qml' $known $staged) -eq 'shell') 'New mapped QML ownership'
Assert-RecipeRefused { Get-SourcePayloadOwner 'payload/Qt6Unknown.dll' $known $staged } 'Unknown payload'
Assert-RecipeRefused { Get-SourcePayloadOwner 'payload/scheme/venv/python.exe' $known $staged } 'Unknown payload'
Assert-Recipe ((Get-SourceSupplierId 'sources/crates/a-b-1.2+spec.crate') -ceq 'crate-a-b-1.2+spec') 'Crate identity'
$supplierComponents = @(Get-SourceSupplierComponents @(
    [ordered]@{ component = 'crate-a-b-1.2+spec'; path = 'sources/crates/a-b-1.2+spec.crate'; url = 'https://static.crates.io/a'; recordedLicenses = @('MIT') },
    [ordered]@{ component = 'rust'; path = 'sources/rust/source.tar.xz'; url = 'https://static.rust-lang.org/a'; recordedLicenses = @('MIT', 'Apache-2.0') },
    [ordered]@{ component = 'rust'; path = 'sources/rust/std.tar.xz'; url = 'https://static.rust-lang.org/b'; recordedLicenses = @('MIT') }
) ([pscustomobject]@{ rustVersion = '1.0' }))
Assert-Recipe ($supplierComponents.Count -eq 2 -and $supplierComponents[0].id -ceq 'crate-a-b-1.2+spec' -and
    $supplierComponents[0].version -ceq '1.2+spec' -and $supplierComponents[1].source.Count -eq 2) 'Ordered supplier records lost their identity/version'
$script:cases++

$inventory = [pscustomobject]@{
    sourceRevision = 'a' * 40; projects = @([pscustomobject]@{ id = 'backend'; revision = 'b' * 40 })
    toolchain = [pscustomobject]@{ qtVersion = '6.0.0' }
    components = @(
        [pscustomobject]@{ id = 'backend'; role = 'runtime'; shipped = $null },
        [pscustomobject]@{ id = 'shell'; role = 'runtime'; shipped = $null },
        [pscustomobject]@{ id = 'qt'; role = 'runtime'; shipped = $null },
        [pscustomobject]@{ id = 'python'; role = 'optional'; shipped = $false }
    )
    notices = @([pscustomobject]@{ path = 'LICENSE'; sha256 = 'c' * 64 })
    projectNotices = @([pscustomobject]@{ payloadPath = 'payload/licenses/LICENSE'; sha256 = 'd' * 64 })
    payloadRules = [pscustomobject]@{
        reference = @(
            [pscustomobject]@{ path = 'payload/qs.exe'; component = 'backend'; sha256 = '0' * 64 },
            [pscustomobject]@{ path = 'payload/Qt6Core.dll'; component = 'qt'; sha256 = 'e' * 64 },
            [pscustomobject]@{ path = 'payload/licenses/LICENSE'; component = 'shell'; sha256 = 'd' * 64 },
            [pscustomobject]@{ path = 'payload/licenses/supplemental/LICENSE'; component = 'shell'; sha256 = 'c' * 64 },
            [pscustomobject]@{ path = 'payload/shell/stale.qml'; component = 'shell'; sha256 = 'f' * 64 },
            [pscustomobject]@{ path = 'payload/Caelestia-ElevatedHelper.ps1'; component = 'shell'; sha256 = '9' * 64; sourcePath = 'windows/scripts/Caelestia-ElevatedHelper.ps1'; sourceSha256 = '9' * 64 }
        )
        staged = @([pscustomobject]@{ path = 'payload/shell/new.qml'; component = 'shell'; sha256 = 'f' * 64 })
    }
}
$manifest = [pscustomobject]@{
    sourceRevision = 'a' * 40; qtVersion = '6.0.0'
    dependencies = [pscustomobject]@{ quickshell = [pscustomobject]@{ revision = 'b' * 40 } }
    files = @(
        [pscustomobject]@{ path = 'payload/qs.exe'; sha256 = '1' * 64; size = 1 },
        [pscustomobject]@{ path = 'payload/Qt6Core.dll'; sha256 = 'e' * 64; size = 1 },
        [pscustomobject]@{ path = 'payload/licenses/LICENSE'; sha256 = 'd' * 64; size = 1 },
        [pscustomobject]@{ path = 'payload/licenses/supplemental/LICENSE'; sha256 = 'c' * 64; size = 1 },
        [pscustomobject]@{ path = 'payload/shell/new.qml'; sha256 = 'f' * 64; size = 1 },
        [pscustomobject]@{ path = 'payload/Caelestia-ElevatedHelper.ps1'; sha256 = '9' * 64; size = 1 },
        [pscustomobject]@{ path = 'payload/caelestia-elevated-helper.exe'; sha256 = '2' * 64; size = 1 }
    )
}
$covered = @(Assert-SourcePayloadCoverage $inventory $manifest)
Assert-Recipe ($covered.Count -eq 7) 'Coverage lost application files'
$coveredHelper = @($covered | Where-Object path -CEQ 'payload/caelestia-elevated-helper.exe')
Assert-Recipe ($coveredHelper.Count -eq 1 -and $coveredHelper[0].component -ceq 'backend') 'Elevated helper ownership must not depend on the reference'
Assert-Recipe ($inventory.components[0].shipped -and -not $inventory.components[3].shipped) 'Optional absent component falsely shipped'
$manifest.sourceRevision = '0' * 40
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'candidate revisions differ'
$manifest.sourceRevision = 'a' * 40
$manifest.dependencies.quickshell.revision = '0' * 40
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'source mismatch'
$manifest.dependencies.quickshell.revision = 'b' * 40
$manifest.files[1].sha256 = '0' * 64
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'Unreviewed Qt'
$manifest.files[1].sha256 = 'e' * 64
$manifest.files[3].sha256 = '0' * 64
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'wrong packaged notice'
$manifest.files[3].sha256 = 'c' * 64
$manifest.files[2].sha256 = '0' * 64
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'wrong project notice'
$manifest.files[2].sha256 = 'd' * 64
$savedFiles = $manifest.files
$manifest.files = @($savedFiles | Where-Object path -notlike '*supplemental/*')
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'Missing.*packaged notice'
$manifest.files = @($savedFiles | Where-Object path -ne 'payload/shell/new.qml')
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'Missing candidate staged'
$manifest.files = $savedFiles + [pscustomobject]@{ path = 'payload/shell/stale.qml'; sha256 = 'f' * 64; size = 1 }
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'not in candidate staging map'
$manifest.files = $savedFiles + [pscustomobject]@{ path = 'payload/caelestia-elevated-helper-unknown.exe'; sha256 = 'f' * 64; size = 1 }
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'Unknown payload'
$manifest.files = $savedFiles
$manifest.files[5].sha256 = '0' * 64
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'Wrong current source payload bytes'
$manifest.files[5].sha256 = '9' * 64
$manifest.files = @($savedFiles | Where-Object path -ne 'payload/Caelestia-ElevatedHelper.ps1')
Assert-RecipeRefused { Assert-SourcePayloadCoverage $inventory $manifest } 'Missing current source payload'
$manifest.files = $savedFiles
$script:cases++

$tarRoot = Join-Path $OutputDirectory 'supplier'
[IO.Directory]::CreateDirectory($tarRoot) | Out-Null
[IO.File]::WriteAllText((Join-Path $tarRoot 'LICENSE'), 'supplier legal text')
$tar = Join-Path $OutputDirectory 'supplier.tar'
& (Get-SourceTarExecutable) -cf $tar -C $tarRoot LICENSE
if ($LASTEXITCODE -ne 0) { throw 'Fixture tar creation failed.' }
$extract = Join-Path $OutputDirectory 'extracted'
Export-SourceTarMembers $tar @('LICENSE') $extract
Assert-Recipe ((Get-SourceHash (Join-Path $extract 'LICENSE')) -eq (Get-SourceHash (Join-Path $tarRoot 'LICENSE'))) 'Verbatim notice extraction'
Assert-RecipeRefused { Export-SourceTarMembers $tar @('NOTICE') (Join-Path $OutputDirectory 'missing-tar') } 'Missing'
# xz supplier archives are decompressed by Python, never handed to System32
# tar (older runner builds stall in their external-xz fallback).
$xzTar = Join-Path $OutputDirectory 'supplier.tar.xz'
$python = @(Get-Command python.exe -CommandType Application)[0].Source
$xzCode = 'import lzma,shutil,sys' + "`n" +
    'with open(sys.argv[1], ''rb'') as s, lzma.open(sys.argv[2], ''xb'') as d: shutil.copyfileobj(s, d)'
& $python -I -B -c $xzCode $tar $xzTar
if ($LASTEXITCODE -ne 0) { throw 'Fixture xz creation failed.' }
Assert-Recipe (Test-SourceXzArchive $xzTar) 'xz magic detection'
Assert-Recipe (-not (Test-SourceXzArchive $tar)) 'Plain tar misdetected as xz'
$xzExtract = Join-Path $OutputDirectory 'xz-extracted'
Export-SourceTarMembers $xzTar @('LICENSE') $xzExtract
Assert-Recipe ((Get-SourceHash (Join-Path $xzExtract 'LICENSE')) -eq (Get-SourceHash (Join-Path $tarRoot 'LICENSE'))) 'Verbatim xz notice extraction'
Assert-Recipe (-not (Test-Path -LiteralPath "$xzExtract.tar")) 'Decompressed scratch tar was retained'
Assert-RecipeRefused { Export-SourceTarMembers $xzTar @('NOTICE') (Join-Path $OutputDirectory 'missing-xz') } 'Missing'
$linkTar = Join-Path $OutputDirectory 'linked.tar'
$tarBytes = [byte[]]::new(1536)
foreach ($field in @(@(0, 'NOTICE'), @(100, "0000777`0"), @(108, "0000000`0"), @(116, "0000000`0"),
    @(124, "00000000000`0"), @(136, "00000000000`0"), @(148, '        '), @(156, '2'), @(157, '../../outside'))) {
    $fieldBytes = [Text.Encoding]::ASCII.GetBytes($field[1])
    [Array]::Copy($fieldBytes, 0, $tarBytes, $field[0], $fieldBytes.Length)
}
$sum = 0
foreach ($byte in $tarBytes[0..511]) { $sum += $byte }
$check = [Text.Encoding]::ASCII.GetBytes([Convert]::ToString($sum, 8).PadLeft(6, '0') + "`0 ")
[Array]::Copy($check, 0, $tarBytes, 148, 8)
[IO.File]::WriteAllBytes($linkTar, $tarBytes)
Assert-RecipeRefused { Export-SourceTarMembers $linkTar @('NOTICE') (Join-Path $OutputDirectory 'linked-tar') } 'nonregular'
Assert-Recipe (-not (Test-Path -LiteralPath (Join-Path $OutputDirectory 'outside'))) 'Link fixture escaped'
$script:cases++

$gitRoot = Join-Path $OutputDirectory 'repo'
$null = & git init --quiet $gitRoot
if ($LASTEXITCODE -ne 0) { throw 'Fixture repository initialization failed.' }
[IO.File]::WriteAllText((Join-Path $gitRoot 'LICENSE'), 'disposable source')
$null = Invoke-SourceGit $gitRoot @('add', 'LICENSE')
$null = Invoke-SourceGit $gitRoot @('-c', 'user.name=Recipe Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '--quiet', '-m', 'fixture')
$revision = (Invoke-SourceGit $gitRoot @('rev-parse', 'HEAD')) -join ''
$bundle = Join-Path $OutputDirectory 'fixture.bundle'
New-SourceBundle $gitRoot $revision $bundle (Join-Path $OutputDirectory 'bundle-work')
Assert-Recipe ((Get-Item -LiteralPath $bundle).Length -gt 0) 'Empty source bundle'
Assert-RecipeRefused { New-SourceBundle $gitRoot ('0' * 40) (Join-Path $OutputDirectory 'wrong.bundle') (Join-Path $OutputDirectory 'wrong-work') } 'Git operation failed'
$script:cases++

$captureRoot = Join-Path $gitRoot 'windows\capture'
[IO.Directory]::CreateDirectory($captureRoot) | Out-Null
foreach ($name in @('Cargo.lock', 'LICENSE', 'THIRD_PARTY_NOTICES.md')) {
    [IO.File]::WriteAllText((Join-Path $captureRoot $name), 'future integrated fixture')
}
$null = Invoke-SourceGit $gitRoot @('add', 'windows/capture')
$null = Invoke-SourceGit $gitRoot @('-c', 'user.name=Recipe Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '--quiet', '-m', 'integrated capture fixture')
$integratedRevision = (Invoke-SourceGit $gitRoot @('rev-parse', 'HEAD')) -join ''
$pinLock = [pscustomobject]@{ glazier = [pscustomobject]@{ path = 'windows/deps/glazier'; revision = $revision } }
$pinned = Get-SourceCaptureInput $gitRoot $integratedRevision $pinLock 'Pinned' ''
Assert-Recipe ($pinned.revision -eq $revision -and $pinned.cargoPath -ceq 'Cargo.lock') 'Existing capture pin form changed'
$integrated = Get-SourceCaptureInput $gitRoot $integratedRevision $pinLock 'Integrated' 'windows/capture'
Assert-Recipe ($integrated.revision -eq $integratedRevision -and $integrated.cargoPath -ceq 'windows/capture/Cargo.lock') 'Future integrated source form failed'
Assert-RecipeRefused { Get-SourceCaptureInput $gitRoot $integratedRevision $pinLock 'Pinned' 'windows/capture' } 'explicit Integrated'
Assert-RecipeRefused { Get-SourceCaptureInput $gitRoot $revision $pinLock 'Integrated' 'windows/capture' } 'committed source directory'
$script:cases++

# Exercise the actual read-only entry point plus the existing release verifier.
# Files named .exe/.dll below contain inert generated text, never programs.
$bundleFixture = Join-Path $OutputDirectory 'coverage-bundle'
$assetFixture = Join-Path $OutputDirectory 'coverage-assets'
[IO.Directory]::CreateDirectory($bundleFixture) | Out-Null
[IO.Directory]::CreateDirectory($assetFixture) | Out-Null
$parseErrors = $null
$parseTokens = $null
$verifierAst = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot 'Install-CaelestiaRelease.ps1'), [ref]$parseTokens, [ref]$parseErrors)
$requiredLoop = @($verifierAst.FindAll({
    param($node)
    $node -is [Management.Automation.Language.ForEachStatementAst] -and $node.Variable.VariablePath.UserPath -eq 'required'
}, $true))
Assert-Recipe ($parseErrors.Count -eq 0 -and $requiredLoop.Count -eq 1) 'Cannot read verifier required-file contract'
$requiredNames = @($requiredLoop[0].Condition.FindAll({
    param($node)
    $node -is [Management.Automation.Language.StringConstantExpressionAst] -or
    $node -is [Management.Automation.Language.ExpandableStringExpressionAst]
}, $true) | ForEach-Object {
    if ($_ -is [Management.Automation.Language.ExpandableStringExpressionAst]) {
        # Read the one known product-name seam without evaluating bundle code.
        Assert-Recipe ($_.Value -ceq 'payload/$captureExecutable' -and
            $_.NestedExpressions.Count -eq 1 -and
            $_.NestedExpressions[0] -is [Management.Automation.Language.VariableExpressionAst] -and
            $_.NestedExpressions[0].VariablePath.UserPath -ceq 'captureExecutable') 'Unknown dynamic required-file expression'
        'payload/glazier.exe'
    } else { $_.Value }
}) + @('payload/licenses/supplemental/fixture-LICENSE', 'payload/shell/extra.qml')
$header = "//@ pragma DataDir @CAELESTIA_PROFILE@/data`n//@ pragma StateDir @CAELESTIA_PROFILE@/state`n//@ pragma CacheDir @CAELESTIA_PROFILE@/cache`n"
foreach ($name in $requiredNames) {
    $target = Join-Path $bundleFixture $name
    [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
    [IO.File]::WriteAllText($target, $(if ($name -ceq 'payload/shell/shell.qml') { $header + 'fixture' } else { 'inert generated fixture' }), [Text.UTF8Encoding]::new($false))
}
$shellHash = Get-SourceHash (Join-Path $bundleFixture 'payload/shell/shell.qml')
$extraHash = Get-SourceHash (Join-Path $bundleFixture 'payload/shell/extra.qml')
Write-SourceJson (Join-Path $bundleFixture 'payload/shell/sources.json') @([ordered]@{
    source = 'shell.qml'; staged = 'shell.qml'; sourceSha256 = $shellHash; stagedSha256 = $shellHash
}, [ordered]@{
    source = 'extra.qml'; staged = 'extra.qml'; sourceSha256 = $extraHash; stagedSha256 = $extraHash
})
$fixtureManifest = [ordered]@{
    schema = 'caelestia-windows-release'; version = 1; platform = 'windows-x64'; releaseId = 'source-fixture'
    sourceRevision = 'a' * 40; nativeSourceRevision = 'a' * 40; backendRevision = 'b' * 40; qtVersion = '6.0.0'
    dependencies = [ordered]@{
        quickshell = @{ revision = 'b' * 40 }; glazier = @{ revision = 'c' * 40 }; m3shapes = @{ revision = 'd' * 40 }
    }
    prerequisites = @{ visualCppRuntime = @{
        deployment = 'system'; architecture = 'x64'; minimumVersion = '14.44.35211.0'
        downloadUrl = 'https://aka.ms/vc14/vc_redist.x64.exe'
    } }
    relocation = 'profile-pragmas-v1'
    files = @($requiredNames | ForEach-Object {
        $item = Get-Item -LiteralPath (Join-Path $bundleFixture $_)
        [ordered]@{ path = $_; size = $item.Length; sha256 = (Get-SourceHash $item.FullName) }
    })
}
$fixtureOwners = Get-SourceReferenceOwners $fixtureManifest.files
$captureOwners = Get-SourceReferenceOwners @(
    @{ path = 'payload/caelestia-capture.exe' },
    @{ path = 'payload/licenses/Caelestia-Capture-ORIGIN.md' })
Assert-Recipe ($captureOwners['payload/caelestia-capture.exe'] -ceq 'capture' -and
    $captureOwners['payload/licenses/Caelestia-Capture-ORIGIN.md'] -ceq 'capture') 'First-party capture ownership was lost'
$fixtureProjects = @()
foreach ($id in @('shell', 'backend', 'capture', 'm3shapes')) {
    $fixtureBundle = Join-Path $assetFixture ('project-source/' + $id + '.bundle')
    [IO.Directory]::CreateDirectory((Split-Path -Parent $fixtureBundle)) | Out-Null
    Copy-Item -LiteralPath $bundle -Destination $fixtureBundle
    $fixtureProjects += [ordered]@{
        id = $id; revision = $(switch ($id) { shell { 'a' * 40 } backend { 'b' * 40 } capture { 'c' * 40 } m3shapes { 'd' * 40 } })
        bundle = $id + '.bundle'; sha256 = (Get-SourceHash $fixtureBundle)
    }
}
$fixtureNotice = Join-Path $assetFixture 'notices/fixture-LICENSE'
[IO.Directory]::CreateDirectory((Split-Path -Parent $fixtureNotice)) | Out-Null
Copy-Item -LiteralPath (Join-Path $bundleFixture 'payload/licenses/supplemental/fixture-LICENSE') -Destination $fixtureNotice
$fixtureInventory = [ordered]@{
    schema = 'caelestia-component-inventory'; version = 1; sourceRevision = 'a' * 40
    recipeSha256 = (Get-SourceRecipeHash (Join-Path $PSScriptRoot '../release/source-assets.json'))
    payloadState = 'not-supplied'; projects = $fixtureProjects; suppliers = @()
    toolchain = @{ qtVersion = '6.0.0' }
    notices = @(@{ path = 'fixture-LICENSE'; sha256 = (Get-SourceHash $fixtureNotice) })
    projectNotices = @(@{ payloadPath = 'payload/licenses/LICENSE'; sha256 = (Get-SourceHash (Join-Path $bundleFixture 'payload/licenses/LICENSE')) })
    components = @(@('shell', 'backend', 'capture', 'm3shapes', 'qt', 'python') | ForEach-Object {
        [ordered]@{ id = $_; role = $(if ($_ -eq 'python') { 'optional' } else { 'runtime' }); shipped = $null }
    })
    payloadRules = [ordered]@{
        reference = @($fixtureManifest.files | ForEach-Object {
            [ordered]@{ path = $_.path; component = $fixtureOwners[$_.path]; sha256 = $_.sha256 }
        })
        staged = @(
            @{ path = 'payload/shell/shell.qml'; component = 'shell'; sourcePath = 'shell.qml'; sourceSha256 = $shellHash; sha256 = $shellHash },
            @{ path = 'payload/shell/extra.qml'; component = 'shell'; sourcePath = 'extra.qml'; sourceSha256 = $extraHash; sha256 = $extraHash })
    }
}
$fixtureManifestPath = Join-Path $bundleFixture 'release.json'
$fixtureInventoryPath = Join-Path $assetFixture 'component-inventory.json'
Write-SourceJson $fixtureManifestPath $fixtureManifest
Write-SourceJson $fixtureInventoryPath $fixtureInventory
$coverageArguments = @{
    AssetsRoot = $assetFixture; BundleRoot = $bundleFixture
    ExpectedManifestSha256 = (Get-SourceHash $fixtureManifestPath)
    ExpectedInventorySha256 = (Get-SourceHash $fixtureInventoryPath)
    CoverageOutputDirectory = (Join-Path $OutputDirectory 'coverage-result')
}
# Coverage still executes the actual verifier on this inert bundle, but its
# local test copy additionally refuses any non-VerifyOnly invocation.
# Data-only verification works on Server 2022 without removing the install floor.
$coverageTools = Join-Path $OutputDirectory 'coverage-tools'
$coverageScripts = Join-Path $coverageTools 'windows\scripts'
[IO.Directory]::CreateDirectory($coverageScripts) | Out-Null
[IO.Directory]::CreateDirectory((Join-Path $coverageTools 'windows\release')) | Out-Null
foreach ($name in @('Prepare-CaelestiaSourceAssets.ps1', 'Caelestia-SourceAssets.ps1')) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $coverageScripts
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../release/source-assets.json') -Destination (Join-Path $coverageTools 'windows\release')
$coverageVerifier = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Install-CaelestiaRelease.ps1'))
$floorBoundary = 'if ([Environment]::OSVersion.Version.Build -lt 22000) {'
$platformBoundary = 'if ($env:OS -ne'
Assert-Recipe ([regex]::Matches($coverageVerifier, [regex]::Escape($floorBoundary)).Count -eq 1 -and
    [regex]::Matches($coverageVerifier, [regex]::Escape($platformBoundary)).Count -eq 1) 'Unknown release verifier platform boundary'
$coverageVerifier = $coverageVerifier.Replace($platformBoundary,
    "if (-not `$VerifyOnly) { throw 'Inert fixture verifier requires VerifyOnly.' }`r`n" + $platformBoundary)
[IO.File]::WriteAllText((Join-Path $coverageScripts 'Install-CaelestiaRelease.ps1'), $coverageVerifier, [Text.UTF8Encoding]::new($false))
& (Join-Path $coverageScripts 'Prepare-CaelestiaSourceAssets.ps1') @coverageArguments
$coverageResult = Get-Content -LiteralPath (Join-Path $coverageArguments.CoverageOutputDirectory 'component-inventory.json') -Raw | ConvertFrom-Json
Assert-Recipe ($coverageResult.payloadState -ceq 'verified-original-bundle' -and $coverageResult.application.files.Count -eq $requiredNames.Count) 'Read-only coverage entry point failed'
Assert-Recipe (-not @($coverageResult.components | Where-Object id -eq 'python')[0].shipped) 'Read-only coverage falsely shipped Python'
$coverageArguments.CoverageOutputDirectory = Join-Path $OutputDirectory 'coverage-refused'
[IO.File]::WriteAllText($fixtureNotice, 'changed notice')
Assert-RecipeRefused { & (Join-Path $coverageScripts 'Prepare-CaelestiaSourceAssets.ps1') @coverageArguments } 'wrong SHA256'
Assert-Recipe (-not (Test-Path -LiteralPath $coverageArguments.CoverageOutputDirectory)) 'Rejected coverage created a final receipt'
$script:cases++

$installerErrors = $null
$installerTokens = $null
$installerAst = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot 'Install-Caelestia.ps1'), [ref]$installerTokens, [ref]$installerErrors)
$schemeLoops = @($installerAst.FindAll({
    param($node)
    $node -is [Management.Automation.Language.ForEachStatementAst] -and
        $node.Variable.VariablePath.UserPath -ceq 'schemeFile'
}, $true))
Assert-Recipe ($installerErrors.Count -eq 0 -and $schemeLoops.Count -eq 1) 'Expected one bounded scheme payload copy'
$schemeRuntimeFiles = @($schemeLoops[0].Condition.SafeGetValue())
Assert-Recipe (@(Compare-Object @('win_scheme.py', 'fcntl.py', 'requirements.lock.txt') $schemeRuntimeFiles).Count -eq 0) 'Scheme tests or unknown files must not be packaged'
$script:cases++

$zipRoot = Join-Path $OutputDirectory 'zip-input'
[IO.Directory]::CreateDirectory($zipRoot) | Out-Null
[IO.File]::WriteAllText((Join-Path $zipRoot 'a.txt'), 'stable')
$zipOne = Join-Path $OutputDirectory 'one.zip'
$zipTwo = Join-Path $OutputDirectory 'two.zip'
New-SourceZip $zipRoot $zipOne
[IO.File]::SetLastWriteTimeUtc((Join-Path $zipRoot 'a.txt'), [DateTime]::UtcNow.AddYears(-1))
New-SourceZip $zipRoot $zipTwo
Assert-Recipe ((Get-SourceHash $zipOne) -ceq (Get-SourceHash $zipTwo)) 'ZIP timestamp normalization failed'
$script:cases++
Write-SourceJson (Join-Path $OutputDirectory 'receipt.json') ([ordered]@{
    cases = $script:cases; assertions = $script:assertions; outcome = 'pass'
    scope = 'Disposable source, cache, extraction, manifest-rule and bundle fixtures; no installation or desktop.'
})
Write-Output "SOURCE_ASSETS_TEST_PASS cases=$script:cases assertions=$script:assertions"
