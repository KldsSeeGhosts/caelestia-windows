# Private helpers for the source recipe and its disposable fixtures.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem


if (-not ('Caelestia.SourceHashing' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Security.Cryptography;
using System.Threading.Tasks;
namespace Caelestia {
    public static class SourceHashing {
        public static string Sha256(string path) {
            using (FileStream stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1048576, FileOptions.SequentialScan))
            using (SHA256 sha = SHA256.Create()) {
                return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
            }
        }
        public static string[] Sha256Many(string[] paths, int workers) {
            string[] hashes = new string[paths.Length];
            Parallel.For(0, paths.Length, new ParallelOptions { MaxDegreeOfParallelism = workers }, i => {
                hashes[i] = Sha256(paths[i]);
            });
            return hashes;
        }
    }
}
'@
}

function Assert-SourceRelativePath([string]$Path) {
    if (-not $Path -or $Path -match '[\\:\x00-\x1f\x7f*?"<>|]' -or $Path.StartsWith('/') -or
        @($Path.Split('/') | Where-Object {
            $_ -in @('', '.', '..') -or $_ -match '[. ]$|^(?i:CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|CLOCK\$|COM[0-9\u00b9\u00b2\u00b3]|LPT[0-9\u00b9\u00b2\u00b3])(?:\.|$)'
        }).Count) { throw "Unsafe source asset path: $Path" }
}

function Assert-SourceNoLinks([string]$Path) {
    $full = [IO.Path]::GetFullPath($Path)
    $current = $full
    while ($current) {
        if (Test-Path -LiteralPath $current) {
            if ((Get-Item -LiteralPath $current -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw 'Source recipe paths must not traverse reparse points.'
            }
        }
        $current = Split-Path -Parent $current
    }
    if (Test-Path -LiteralPath $full -PathType Container) {
        foreach ($child in Get-ChildItem -LiteralPath $full -Force) {
            if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked source asset refused.' }
            if ($child.PSIsContainer) { Assert-SourceNoLinks $child.FullName }
        }
    }
}

function Get-SourceHash([string]$Path) {
    return [Caelestia.SourceHashing]::Sha256($Path)
}

function Get-SourceHashes([string[]]$Paths) {
    if (-not $Paths.Count) { return ,([string[]]@()) }
    $workers = [Math]::Min(4, [Math]::Max(1, [Environment]::ProcessorCount))
    if ($Paths.Count -lt 8 -or $workers -eq 1) {
        return ,([string[]]@($Paths | ForEach-Object { Get-SourceHash $_ }))
    }
    return ,([string[]][Caelestia.SourceHashing]::Sha256Many($Paths, $workers))
}

function Assert-SourceHashRows([object[]]$Rows) {
    foreach ($row in $Rows) {
        if ([string]$row.sha256 -cnotmatch '^[a-f0-9]{64}$' -or
            -not (Test-Path -LiteralPath ([string]$row.path) -PathType Leaf)) {
            throw "Missing or wrong SHA256: $(Split-Path -Leaf ([string]$row.path))"
        }
    }
    $paths = [string[]]@($Rows | ForEach-Object { [string]$_.path })
    $hashes = Get-SourceHashes $paths
    for ($index = 0; $index -lt $Rows.Count; $index++) {
        if ($hashes[$index] -cne [string]$Rows[$index].sha256) {
            throw "Missing or wrong SHA256: $(Split-Path -Leaf ([string]$Rows[$index].path))"
        }
    }
}

function Get-SourceRecipeHash([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $text = [IO.File]::ReadAllText($Path).Replace("`r`n", "`n")
        return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))).Replace('-', '').ToLowerInvariant()
    } finally { $sha.Dispose() }
}

function Get-SourceArchiveConfiguration([string]$Root) {
    $settings = [ordered]@{}
    foreach ($key in @('core.autocrlf', 'core.eol')) {
        $value = @(& git -C $Root config --get $key)
        if ($LASTEXITCODE -notin @(0, 1)) { throw 'Cannot record Git archive line-ending configuration.' }
        $settings[$key] = $(if ($value.Count) { $value -join '' } else { 'unspecified' })
    }
    return $settings
}

function Assert-SourceHash([string]$Path, [string]$Hash) {
    if ($Hash -cnotmatch '^[a-f0-9]{64}$' -or -not (Test-Path -LiteralPath $Path -PathType Leaf) -or
        (Get-SourceHash $Path) -cne $Hash) { throw "Missing or wrong SHA256: $(Split-Path -Leaf $Path)" }
}

function Write-SourceJson([string]$Path, $Value) {
    [IO.File]::WriteAllText($Path, (($Value | ConvertTo-Json -Depth 32) + "`n"), [Text.UTF8Encoding]::new($false))
}

function Invoke-SourceGit([string]$Root, [string[]]$Arguments) {
    $result = @(& git -c core.hooksPath=NUL -C $Root @Arguments)
    if ($LASTEXITCODE -ne 0) { throw "Source Git operation failed: $($Arguments[0])" }
    return $result
}

function Get-SourceGitJson([string]$Root, [string]$Revision, [string]$Path) {
    return ((Invoke-SourceGit $Root @('show', "${Revision}:$Path")) -join "`n") | ConvertFrom-Json
}

function Get-SourceDownload([string]$Url, [string]$Hash, [string]$CacheRoot, [switch]$Offline) {
    $uri = [uri]$Url
    if ($uri.Scheme -cne 'https' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or
        $uri.Host -notin @('github.com', 'codeload.github.com', 'static.crates.io', 'static.rust-lang.org', 'download.qt.io') -or
        $Hash -cnotmatch '^[a-f0-9]{64}$') { throw 'Only recorded anonymous public HTTPS origins are allowed.' }
    $target = Join-Path $CacheRoot $Hash
    Assert-SourceNoLinks $target
    if (Test-Path -LiteralPath $target) {
        Assert-SourceHash $target $Hash
        return $target
    }
    if ($Offline) { throw "Missing archive in offline cache: $($uri.AbsolutePath)" }
    $temporary = Join-Path $CacheRoot ($Hash + '.' + [guid]::NewGuid().ToString('N') + '.partial')
    # --disable is deliberately first: no curlrc, account cookies, credentials,
    # provider configuration, persistent authentication, or retry after denial.
    & curl.exe --disable --fail --location --proto '=https' --proto-redir '=https' `
        --connect-timeout 20 --max-time 300 --silent --show-error --output $temporary $Url
    if ($LASTEXITCODE -ne 0) { throw "Anonymous download failed; partial retained, no authentication retry: $($uri.Host)" }
    Assert-SourceHash $temporary $Hash
    Move-Item -LiteralPath $temporary -Destination $target
    return $target
}

function Open-SourceZip([string]$Path) {
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $names = @{}
        foreach ($entry in $zip.Entries) {
            # .NET Framework's published Windows ZIPs use backslashes.
            # Normalize before validation/collision checks, never before a
            # whole-tree extraction (we only copy selected entry streams).
            $name = $entry.FullName.Replace('\', '/').TrimEnd('/')
            if (-not $name) { continue }
            Assert-SourceRelativePath $name
            if ($names.ContainsKey($name)) { throw "Duplicate ZIP member: $name" }
            $names[$name] = $true
            $mode = ($entry.ExternalAttributes -shr 16) -band 0xf000
            if ($mode -eq 0xa000) { throw "Linked ZIP member: $name" }
        }
        return $zip
    } catch { $zip.Dispose(); throw }
}

function Get-SourceZipEntry($Zip, [string]$Suffix) {
    Assert-SourceRelativePath $Suffix
    $matches = @($Zip.Entries | Where-Object {
        $_.FullName.Replace('\', '/') -ceq $Suffix -or
            $_.FullName.Replace('\', '/').EndsWith('/' + $Suffix, [StringComparison]::Ordinal)
    })
    if ($matches.Count -ne 1) { throw "Missing or ambiguous ZIP member: $Suffix" }
    return $matches[0]
}

function Read-SourceZipJson($Zip, [string]$Suffix) {
    $reader = [IO.StreamReader]::new((Get-SourceZipEntry $Zip $Suffix).Open())
    try { return $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
}

function Copy-SourceZipEntry($Zip, [string]$Suffix, [string]$Target, [string]$Hash) {
    $entry = Get-SourceZipEntry $Zip $Suffix
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Target)) | Out-Null
    $inputStream = $entry.Open()
    $outputStream = [IO.File]::Create($Target)
    try { $inputStream.CopyTo($outputStream) } finally { $outputStream.Dispose(); $inputStream.Dispose() }
    Assert-SourceHash $Target $Hash
}

function Assert-SourceCargoCoverage([string]$Text, [object[]]$Archives) {
    $expected = [hashtable]::new([StringComparer]::Ordinal)
    foreach ($block in [regex]::Split($Text, '(?m)^\[\[package\]\]\s*$') | Select-Object -Skip 1) {
        $name = [regex]::Match($block, '(?m)^name = "([^"]+)"').Groups[1].Value
        $version = [regex]::Match($block, '(?m)^version = "([^"]+)"').Groups[1].Value
        $origin = [regex]::Match($block, '(?m)^source = "([^"]+)"').Groups[1].Value
        if (-not $origin) { continue }
        if ($origin -cne 'registry+https://github.com/rust-lang/crates.io-index') {
            throw "Unreviewed Cargo source: $name"
        }
        $hash = [regex]::Match($block, '(?m)^checksum = "([a-f0-9]{64})"').Groups[1].Value
        $path = "sources/crates/$name-$version.crate"
        if ($expected.ContainsKey($path) -or -not $hash) { throw "Invalid Cargo package: $name" }
        $expected[$path] = $hash
    }
    $actual = @($Archives | Where-Object path -like 'sources/crates/*')
    if (-not $expected.Count -or $expected.Count -ne $actual.Count) { throw 'Cargo supplier inventory differs from the candidate lockfile.' }
    foreach ($archive in $actual) {
        if (-not $expected.ContainsKey($archive.path) -or $expected[$archive.path] -cne $archive.sha256) {
            throw "Cargo source/checksum not reviewed: $($archive.path)"
        }
        $expected.Remove($archive.path)
    }
}

function Set-SourceCargoReview($Reference, $Application, $Servicing) {
    # Only these four crates retain the reference licence expression, both
    # licence files byte-for-byte, and the same three verbatim notice members.
    if (($Servicing.crates.name -join ',') -cne 'serde,serde_core,serde_derive,serde_json') {
        throw 'Cargo servicing crate allowlist differs.'
    }
    $prefix = 'payload/licenses/supplemental/'
    foreach ($pin in $Servicing.crates) {
        $old = "$($pin.name)-$($pin.referenceVersion)"
        $new = "$($pin.name)-$($pin.version)"
        $archive = @($Reference.archives | Where-Object path -CEQ "sources/crates/$old.crate")
        if ($archive.Count -ne 1 -or ($archive[0].licenses -join ',') -cne 'MIT OR Apache-2.0' -or
            $pin.version -cnotmatch '^\d+\.\d+\.\d+$' -or $pin.version -ceq $pin.referenceVersion -or
            $pin.sha256 -cnotmatch '^[a-f0-9]{64}$' -or $pin.manifestSha256 -cnotmatch '^[a-f0-9]{64}$' -or
            $pin.bytes -le 0) { throw "Cargo servicing identity differs: $old" }
        $archive = $archive[0]
        $archive.path = "sources/crates/$new.crate"
        $archive.url = "https://static.crates.io/crates/$($pin.name)/$new.crate"
        $archive.sha256 = $pin.sha256
        $archive.bytes = $pin.bytes
        foreach ($member in @('Cargo.toml', 'LICENSE-APACHE', 'LICENSE-MIT')) {
            $path = "Cargo/$old/$member"
            $origin = @($Reference.noticeProvenance | Where-Object originalNotice -CEQ "notices/$path")
            $notice = @($Application.supplementalNotices | Where-Object path -CEQ $path)
            $file = @($Application.files | Where-Object path -CEQ "$prefix$path")
            if ($origin.Count -ne 1 -or $notice.Count -ne 1 -or $file.Count -ne 1 -or
                $origin[0].sourceArchive -cne "sources/crates/$old.crate" -or $origin[0].sourceMember -cne "$old/$member" -or
                $origin[0].derivation -cne 'verbatim bytes from supplier archive' -or
                $origin[0].sha256 -cne $notice[0].sha256 -or $file[0].sha256 -cne $notice[0].sha256) {
                throw "Cargo notice provenance differs: $path"
            }
            $hash = if ($member -ceq 'Cargo.toml') { $pin.manifestSha256 } else { $origin[0].sha256 }
            $origin[0].originalNotice = "notices/Cargo/$new/$member"
            $origin[0].sourceArchive = $archive.path
            $origin[0].sourceUrl = $archive.url
            $origin[0].sourceMember = "$new/$member"
            $origin[0].sha256 = $hash
            $notice[0].path = "Cargo/$new/$member"
            $notice[0].sha256 = $hash
            $file[0].path = $prefix + $notice[0].path
            $file[0].sha256 = $hash
        }
        # The immutable supplier ZIP cannot seed a serviced archive.
        $archive.path
    }
    # These two generated summaries are supplied by the Qt review. Pin the
    # resulting bytes independently; do not edit historical supplier text.
    foreach ($rule in @(
        @('README.txt', 'exact public Glazier Cargo.lock', 'in-tree Caelestia capture Cargo.lock', $Servicing.readmeSha256),
        @('NOTICE-PROVENANCE.md', '32 locked Glazier', '32 locked Caelestia capture', $Servicing.provenanceSha256)
    )) {
        $notice = @($Application.supplementalNotices | Where-Object path -CEQ $rule[0])
        $file = @($Application.files | Where-Object path -CEQ ($prefix + $rule[0]))
        if ($notice.Count -ne 1 -or $file.Count -ne 1 -or -not $notice[0].text.Contains($rule[1])) {
            throw "Cargo summary differs: $($rule[0])"
        }
        $notice[0].text = $notice[0].text.Replace($rule[1], $rule[2])
        $notice[0].sha256 = $rule[3]
        $file[0].sha256 = $rule[3]
    }
}

function Assert-SourceToolchain($Toolchain, $Reference) {
    foreach ($pair in @(@('qtVersion', 'qt'), @('rustVersion', 'rust'), @('cli11Version', 'cli11'), @('clangVersion', 'llvm'))) {
        if ($Toolchain.($pair[0]) -cne $Reference.($pair[1])) {
            throw "Supplier rule update required for $($pair[0]); do not reuse stale notices."
        }
    }
}

function Convert-SourceQtPayloadPath([string]$Path, [string]$ReferenceVersion, [string]$QtVersion) {
    $updated = $Path.Replace($ReferenceVersion, $QtVersion)
    if ($QtVersion -cne '6.12.1') { return $updated }
    if ($updated -ceq 'payload/qml/QtQuick/Controls/Windows/plugins.qmltypes') {
        return 'payload/qml/QtQuick/Controls/Windows/QuickControls2Windows.qmltypes'
    }
    if ($updated -ceq 'payload/qml/QtQuick/NativeStyle/qtquickcontrols2nativestyleplugin.dll') {
        # QtQuick.NativeStyle is the canonical renamed module. The same old
        # DLL name under QtQuick/Controls/Native is only the compatibility
        # shim that forwards to the platform style.
        return 'payload/qml/QtQuick/NativeStyle/qtquicknativestyleplugin.dll'
    }
    return $updated
}

function Get-SourceQtAdditionalPayloadPaths([string]$QtVersion) {
    if ($QtVersion -cne '6.12.1') { return @() }
    # Style plugin dependencies and the internal QtQuick.Effects QML type.
    return @(
        'payload/Qt6QuickControls2FluentWinUI3.dll',
        'payload/Qt6QuickControls2Windows.dll',
        'payload/Qt6QuickNativeStyle.dll',
        'payload/qml/QtQuick/Effects/BlurItem.qml'
    )
}

function Set-SourceQtReview($Reference, $Application, $Review, $Servicing, $Toolchain) {
    if ($Review.schema -cne 'caelestia-qt-source-review' -or $Review.version -ne 1 -or
        $Review.qtVersion -cne $Servicing.version -or $Review.qtVersion -cne $Toolchain.qtVersion -or
        $Reference.toolchain.qt -cne $Servicing.referenceVersion) { throw 'Qt servicing review identity differs.' }
    if (@($Review.archives).Count -ne 6 -or @($Servicing.archives).Count -ne 6) { throw 'Qt servicing requires six source archives.' }
    foreach ($archive in $Review.archives) {
        $pin = @($Servicing.archives | Where-Object path -CEQ $archive.path)
        if ($pin.Count -ne 1 -or $pin[0].sha256 -cne $archive.sha256 -or $pin[0].url -cne $archive.url) {
            throw 'Qt servicing source pins differ.'
        }
    }
    $oldOwners = Get-SourceReferenceOwners $Application.files
    $expectedPaths = @($Application.files | Where-Object {
        $oldOwners[$_.path] -ceq 'qt' -and $_.path -cne 'payload/qt.conf'
    } | ForEach-Object { Convert-SourceQtPayloadPath $_.path $Servicing.referenceVersion $Review.qtVersion })
    $expectedPaths = @($expectedPaths + @(Get-SourceQtAdditionalPayloadPaths $Review.qtVersion))
    $expectedPaths = @($expectedPaths | Sort-Object)
    $actualPaths = @($Review.payloadFiles.path | Sort-Object -Unique)
    if ($actualPaths.Count -ne @($Review.payloadFiles).Count -or
        ($expectedPaths -join "`n") -cne ($actualPaths -join "`n")) { throw 'Qt servicing payload allowlist differs.' }
    # The replacement is a bounded reviewed data set. Other supplier inputs,
    # toolchain identities and payload ownership rules remain unchanged.
    $Reference.archives = @($Reference.archives | Where-Object path -CNotLike 'sources/qt/*') + @($Review.archives)
    $Reference.noticeProvenance = @($Reference.noticeProvenance | Where-Object originalNotice -CNotLike 'notices/Qt-*') + @($Review.noticeProvenance)
    $Reference.toolchain.qt = $Review.qtVersion
    $Application.supplementalNotices = @($Application.supplementalNotices | Where-Object {
        $_.path -cnotlike 'Qt-*' -and $_.path -cnotin @('README.txt', 'NOTICE-PROVENANCE.md')
    }) + @($Review.supplementalNotices)
    # Supplemental notices are packaged under payload/licenses/supplemental and
    # owned per Qt module, so they need their own replacement; otherwise the
    # payload coverage gate sees the new version's notice paths as unknown.
    $supplementalPrefix = 'payload/licenses/supplemental/'
    $replacedNotices = @($Review.supplementalNotices | ForEach-Object { $supplementalPrefix + $_.path })
    $Application.files = @($Application.files | Where-Object {
        ($oldOwners[$_.path] -cne 'qt' -or $_.path -ceq 'payload/qt.conf') -and
        $_.path -cnotlike ($supplementalPrefix + 'Qt-*') -and $_.path -cnotin $replacedNotices
    }) + @($Review.payloadFiles) + @($Review.supplementalNotices | ForEach-Object {
        [pscustomobject]@{ path = $supplementalPrefix + $_.path; sha256 = $_.sha256 }
    })
}

function Test-SourceXzArchive([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    try {
        $magic = [byte[]]::new(6)
        $read = $stream.Read($magic, 0, 6)
    } finally { $stream.Dispose() }
    return $read -eq 6 -and (-join ($magic | ForEach-Object { $_.ToString('x2') })) -ceq 'fd377a585a00'
}

function Expand-SourceXzArchive([string]$Archive, [string]$Destination) {
    # Older System32 bsdtar builds (Windows Server 2022 runners) lack liblzma
    # and fall back to an external xz pipe that can stall indefinitely on
    # large supplier archives. Decompress once with Python's lzma instead; the
    # plain tar then gets the same member-only listing and extraction checks.
    $python = @(Get-Command python.exe -CommandType Application -ErrorAction SilentlyContinue)[0]
    if (-not $python) { throw 'Python 3 is required to read xz supplier archives.' }
    # Single-quoted Python literals: Windows PowerShell 5.1 strips embedded
    # double quotes from native-command arguments.
    $code = 'import lzma,shutil,sys' + "`n" +
        'with lzma.open(sys.argv[1]) as s, open(sys.argv[2], ''xb'') as d: shutil.copyfileobj(s, d, 1048576)'
    & $python.Source -I -B -c $code $Archive $Destination
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $Destination -PathType Leaf)) {
        throw 'Supplier xz archive decompression failed.'
    }
}

function Export-SourceTarMembers([string]$Archive, [string[]]$Members, [string]$Destination) {
    $membersUnique = @($Members | Sort-Object -Unique)
    foreach ($member in $membersUnique) { Assert-SourceRelativePath $member }
    [IO.Directory]::CreateDirectory($Destination) | Out-Null
    $plainTar = $null
    if (Test-SourceXzArchive $Archive) {
        $plainTar = $Destination.TrimEnd('\', '/') + '.tar'
        if (Test-Path -LiteralPath $plainTar) { throw 'Supplier tar scratch path already exists.' }
        Expand-SourceXzArchive $Archive $plainTar
        $Archive = $plainTar
    }
    try {
        Export-SourceTarBatches $Archive $membersUnique $Destination
    } finally {
        if ($plainTar) { Remove-Item -LiteralPath $plainTar -Force -ErrorAction SilentlyContinue }
    }
    Assert-SourceNoLinks $Destination
}

function Get-SourceTarExecutable {
    # Invoke Windows' inbox bsdtar explicitly. A POSIX shell inherited by a
    # local test runner can otherwise resolve MSYS tar.exe, which treats the
    # drive colon in a Windows archive path as a remote host separator.
    $systemTar = Join-Path $env:SystemRoot 'System32\tar.exe'
    if (Test-Path -LiteralPath $systemTar -PathType Leaf) { return $systemTar }
    return 'tar.exe'
}

function Export-SourceTarBatches([string]$Archive, [string[]]$membersUnique, [string]$Destination) {
    # Select only recorded members. Never unpack a whole supplier tree or
    # follow archive symlinks/hardlinks. Batch below Windows' command-line limit.
    $tarExecutable = Get-SourceTarExecutable
    for ($offset = 0; $offset -lt $membersUnique.Count; $offset += 40) {
        $last = [Math]::Min($membersUnique.Count - 1, $offset + 39)
        $batch = @($membersUnique[$offset..$last])
        $listing = @(& $tarExecutable -tvf $Archive -- @batch)
        if ($LASTEXITCODE -ne 0 -or $listing.Count -ne $batch.Count -or
            @($listing | Where-Object { $_ -notmatch '^-' -or $_ -match ' link to | -> ' }).Count) {
            throw 'Missing, nonregular, or linked supplier notice member.'
        }
        & $tarExecutable -xf $Archive -C $Destination -- @batch
        if ($LASTEXITCODE -ne 0) { throw 'Supplier notice extraction failed.' }
    }
}

function New-SourceBundle([string]$Source, [string]$Revision, [string]$Destination, [string]$Scratch) {
    if ($Revision -cnotmatch '^[a-f0-9]{40}$') { throw 'A full source commit is required.' }
    # Work only in a disposable bare repository. Never add refs to the caller's
    # checkout, consume its branches/tags, or bundle unrelated/private refs.
    $null = & git init --bare --quiet $Scratch
    if ($LASTEXITCODE -ne 0) { throw 'Cannot initialize source bundle repository.' }
    $null = Invoke-SourceGit $Scratch @('fetch', '--quiet', '--no-tags', $Source, $Revision)
    $null = Invoke-SourceGit $Scratch @('update-ref', 'refs/heads/source', $Revision)
    $null = Invoke-SourceGit $Scratch @('bundle', 'create', $Destination, 'refs/heads/source')
    # Verify in an empty repo, so missing prerequisites cannot hide in a clone.
    $verifyRoot = $Scratch + '-verify'
    $null = & git init --bare --quiet $verifyRoot
    if ($LASTEXITCODE -ne 0) { throw 'Cannot initialize bundle verifier.' }
    $null = Invoke-SourceGit $verifyRoot @('bundle', 'verify', $Destination)
    $heads = (Invoke-SourceGit $verifyRoot @('bundle', 'list-heads', $Destination)) -join "`n"
    if ($heads -cne "$Revision refs/heads/source") { throw 'Bundle does not declare the exact source revision.' }
    $null = Invoke-SourceGit $verifyRoot @('fetch', '--quiet', $Destination, 'refs/heads/source')
    $actual = (Invoke-SourceGit $verifyRoot @('rev-parse', 'FETCH_HEAD^{commit}')) -join ''
    if ($actual -cne $Revision) { throw 'Bundle does not contain its declared commit.' }
    $null = Invoke-SourceGit $verifyRoot @('update-ref', 'refs/heads/source', $Revision)
    $null = Invoke-SourceGit $verifyRoot @('fsck', '--full', '--no-reflogs')
}

function Export-SourceGitMembers([string]$Root, [string]$Revision, [string[]]$Members, [string]$Destination, [string]$Scratch) {
    $membersUnique = @($Members | Sort-Object -Unique)
    for ($offset = 0; $offset -lt $membersUnique.Count; $offset += 40) {
        $last = [Math]::Min($membersUnique.Count - 1, $offset + 39)
        $batch = @($membersUnique[$offset..$last])
        $tar = Join-Path $Scratch 'git-members.tar'
        $null = Invoke-SourceGit $Root (@('archive', '--format=tar', "--output=$tar", $Revision, '--') + $batch)
        Export-SourceTarMembers $tar $batch $Destination
    }
}

function Get-SourceShellBuildInputs([string]$Root, [string]$Revision, [string[]]$Paths, [string]$Scratch) {
    if (-not $Paths.Count -or $Paths.Count -ne @($Paths | Sort-Object -Unique).Count) {
        throw 'Shell build input paths must be nonempty and unique.'
    }
    foreach ($path in $Paths) { Assert-SourceRelativePath $path }
    $exportRoot = Join-Path $Scratch 'shell-build-inputs'
    Export-SourceGitMembers $Root $Revision $Paths $exportRoot $Scratch
    $hashes = Get-SourceHashes ([string[]]@($Paths | ForEach-Object { Join-Path $exportRoot $_ }))
    for ($index = 0; $index -lt $Paths.Count; $index++) {
        [ordered]@{ path = $Paths[$index]; sha256 = $hashes[$index] }
    }
}

function Get-SourceCaptureInput([string]$Root, [string]$Revision, $Lock, [string]$Layout, [string]$IntegratedPath) {
    if ($Layout -eq 'Integrated') {
        Assert-SourceRelativePath $IntegratedPath
        $tree = (Invoke-SourceGit $Root @('ls-tree', $Revision, '--', $IntegratedPath)) -join ''
        if ($tree -notmatch '^040000 tree ') { throw 'Integrated capture must be a real committed source directory, not a gitlink.' }
        return [pscustomobject]@{ root = $Root; revision = $Revision; cargoPath = "$IntegratedPath/Cargo.lock"; licenseRoot = "$IntegratedPath/" }
    }
    if ($IntegratedPath) { throw 'IntegratedCapturePath requires the explicit Integrated layout.' }
    return [pscustomobject]@{
        root = (Join-Path $Root $Lock.glazier.path); revision = $Lock.glazier.revision
        cargoPath = 'Cargo.lock'; licenseRoot = ''
    }
}

function New-SourceZip([string]$Root, [string]$Target) {
    $stream = [IO.File]::Create($Target)
    $zip = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($file in Get-ChildItem -LiteralPath $Root -File -Recurse | Sort-Object FullName) {
            $relative = $file.FullName.Substring($Root.Length + 1).Replace('\', '/')
            Assert-SourceRelativePath $relative
            $compressedExtensions = @('.7z', '.xz', '.gz', '.bz2', '.zip', '.crate', '.zst')
            $compression = if ($file.Extension -in $compressedExtensions) {
                [IO.Compression.CompressionLevel]::NoCompression
            } else {
                [IO.Compression.CompressionLevel]::Optimal
            }
            $entry = $zip.CreateEntry($relative, $compression)
            $entry.LastWriteTime = [DateTimeOffset]::new(2000, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
            $inputStream = $file.OpenRead()
            $outputStream = $entry.Open()
            try { $inputStream.CopyTo($outputStream) } finally { $outputStream.Dispose(); $inputStream.Dispose() }
        }
    } finally { $zip.Dispose(); $stream.Dispose() }
}

function Get-SourceSupplierId([string]$Path) {
    if ($Path -match '^(?:sources/crates/|Cargo/)([^/]+?)(?:\.crate)?(?:/.*)?$') { return 'crate-' + $Matches[1] }
    if ($Path -match '^(?:sources/qt/|Qt-[^/]+/)(qt[a-z]+)') { return 'qt-' + $Matches[1] }
    if ($Path -match '^(?:sources/rust/|Rust-)') { return 'rust' }
    if ($Path -match '^(?:sources/CLI11|CLI11-)') { return 'cli11' }
    return 'shell'
}

function Get-SourceSupplierComponents([object[]]$Archives, $Toolchain) {
    # A scriptblock is required for ordered dictionaries on Windows PowerShell
    # 5.1. Group-Object component silently groups their missing CLR property.
    foreach ($group in $Archives | Group-Object { $_.component }) {
        $version = switch -Wildcard ($group.Name) {
            'qt-*' { $Toolchain.qtVersion }
            'rust' { $Toolchain.rustVersion }
            'cli11' { $Toolchain.cli11Version }
            'crate-*' {
                if ($group.Group[0].path -notmatch '^sources/crates/.+?-(\d[^/]*)\.crate$') { throw 'Unrecognized recorded crate version.' }
                $Matches[1]
            }
            default { throw "Unrecognized supplier component: $($group.Name)" }
        }
        [ordered]@{
            id = $group.Name; role = 'supplier-conservative'; version = $version
            source = @($group.Group | ForEach-Object { $_.url })
            recordedLicenses = @($group.Group | ForEach-Object { $_.recordedLicenses } | Sort-Object -Unique)
            shipped = $null
        }
    }
}

function Get-SourcePayloadOwner([string]$Path, [hashtable]$Known, [hashtable]$Staged) {
    Assert-SourceRelativePath $Path
    if ($Staged.ContainsKey($Path)) { return $Staged[$Path] }
    # Generated from the staged QML by New-CaelestiaQmlBundle.ps1.
    if ($Path -ceq 'payload/shell/.qmlcache/bundle.bin') { return 'shell' }
    if ($Path -like 'payload/shell/*' -and $Path -cne 'payload/shell/sources.json') {
        throw "Unknown payload component (not in candidate staging map): $Path"
    }
    if ($Known.ContainsKey($Path)) { return $Known[$Path] }
    # The pinned backend builds this executable even when the reference predates it.
    if ($Path -ceq 'payload/caelestia-elevated-helper.exe') { return 'backend' }
    if ($Path -ceq 'payload/caelestia-admin-helper.exe' -or $Path -ceq 'payload/caelestia-admin.exe') { return 'shell' }
    throw "Unknown payload component: $Path"
}

function Assert-SourcePayloadCoverage($Inventory, $Manifest) {
    if ($Manifest.sourceRevision -cne $Inventory.sourceRevision) { throw 'Application and source candidate revisions differ.' }
    foreach ($project in $Inventory.projects | Where-Object id -ne 'shell') {
        $key = if ($project.id -eq 'backend') { 'quickshell' } elseif ($project.id -eq 'capture') { 'glazier' } else { $project.id }
        if ($Manifest.dependencies.$key.revision -cne $project.revision) { throw "Application source mismatch: $key" }
    }
    if ($Manifest.qtVersion -cne $Inventory.toolchain.qtVersion) { throw 'Application Qt version differs from supplier sources.' }
    $known = @{}
    $referenceHashes = @{}
    $currentSourceHashes = @{}
    foreach ($entry in $Inventory.payloadRules.reference) {
        if ($known.ContainsKey($entry.path)) { throw 'Duplicate payload reference rule.' }
        $known[$entry.path] = $entry.component
        $referenceHashes[$entry.path] = $entry.sha256
        if ($entry.PSObject.Properties['sourceSha256']) {
            if ($entry.sourceSha256 -cnotmatch '^[a-f0-9]{64}$') { throw 'Invalid current source payload hash.' }
            $currentSourceHashes[$entry.path] = $entry.sourceSha256
        }
    }
    $staged = @{}
    foreach ($entry in $Inventory.payloadRules.staged) {
        if ($staged.ContainsKey($entry.path)) { throw 'Duplicate candidate staging target.' }
        $staged[$entry.path] = $entry.component
    }
    $components = @{}
    foreach ($component in $Inventory.components) {
        if ($components.ContainsKey($component.id)) { throw 'Duplicate component identity.' }
        $components[$component.id] = $component
    }
    $files = @()
    $actual = @{}
    foreach ($file in $Manifest.files) {
        if ($actual.ContainsKey($file.path)) { throw 'Duplicate application file.' }
        $owner = Get-SourcePayloadOwner $file.path $known $staged
        if (-not $components.ContainsKey($owner)) { throw "Unrecorded component: $owner" }
        if ($owner -eq 'qt' -and $referenceHashes[$file.path] -cne $file.sha256) {
            throw "Unreviewed Qt supplier bytes: $($file.path)"
        }
        if ($currentSourceHashes.ContainsKey($file.path) -and $currentSourceHashes[$file.path] -cne $file.sha256) {
            throw "Wrong current source payload bytes: $($file.path)"
        }
        $record = [ordered]@{ path = $file.path; component = $owner; sha256 = $file.sha256; size = $file.size }
        $files += $record
        $actual[$file.path] = $record
    }
    foreach ($path in $currentSourceHashes.Keys) {
        if (-not $actual.ContainsKey($path)) { throw "Missing current source payload: $path" }
    }
    foreach ($notice in $Inventory.notices) {
        $target = 'payload/licenses/supplemental/' + $notice.path
        if (-not $actual.ContainsKey($target) -or $actual[$target].sha256 -cne $notice.sha256) {
            throw "Missing or wrong packaged notice: $($notice.path)"
        }
    }
    foreach ($notice in $Inventory.projectNotices) {
        if (-not $actual.ContainsKey($notice.payloadPath) -or $actual[$notice.payloadPath].sha256 -cne $notice.sha256) {
            throw "Missing or wrong project notice: $($notice.payloadPath)"
        }
    }
    foreach ($entry in $Inventory.payloadRules.staged) {
        if (-not $actual.ContainsKey($entry.path)) { throw "Missing candidate staged file: $($entry.path)" }
        if ($entry.PSObject.Properties['sha256'] -and $entry.sha256 -and $actual[$entry.path].sha256 -cne $entry.sha256) {
            throw "Wrong staged source bytes: $($entry.path)"
        }
    }
    foreach ($component in $Inventory.components) {
        $codeFiles = @($files | Where-Object { $_.component -eq $component.id -and $_.path -notlike 'payload/licenses/*' })
        $noticeFiles = @($files | Where-Object { $_.component -eq $component.id -and $_.path -like 'payload/licenses/*' })
        # A notice for an SDK/proc-macro crate is not evidence that its code
        # ships. Aggregate Qt runtime mapping is explicit; transitive linkage
        # and module-level legal applicability remain separate review work.
        $component.shipped = if ($component.role -eq 'supplier-conservative') { $null } else { $codeFiles.Count -gt 0 }
        $component | Add-Member -Force -NotePropertyName payloadEvidence -NotePropertyValue ([ordered]@{
            directCodeFiles = $codeFiles.Count; noticeFiles = $noticeFiles.Count
            transitiveLinkage = $(if ($component.role -eq 'supplier-conservative') { 'not-inferred-from-source-or-notice-inclusion' } else { 'not-applicable' })
        })
        if ($component.role -eq 'optional' -and $component.shipped) { throw "Optional payload requires a reviewed recipe rule: $($component.id)" }
    }
    return $files
}

function Get-SourceReferenceOwners($Files) {
    $owners = @{}
    foreach ($file in $Files) {
        $p = [string]$file.path
        $owner = 'shell'
        if ($p -in @('payload/qs.exe', 'payload/caelestia-elevated-helper.exe') -or $p -like 'payload/qml/Quickshell/*' -or $p -like 'payload/licenses/Quickshell*' -or
            $p -match '^payload/licenses/(MaterialColor-LICENSE|LGPL-3.0.txt|GPL-3.0.txt)$') { $owner = 'backend' }
        elseif ($p -in @('payload/glazier.exe', 'payload/caelestia-capture.exe', 'payload/licenses/Caelestia-Capture-ORIGIN.md') -or
            $p -like 'payload/licenses/Glazier-*') { $owner = 'capture' }
        elseif ($p -eq 'payload/m3shapes.dll' -or $p -like 'payload/qml/M3Shapes/*' -or $p -eq 'payload/licenses/M3Shapes-LICENSE') { $owner = 'm3shapes' }
        elseif ($p -like 'payload/licenses/fonts/*') { $owner = 'font-' + $p.Split('/')[3] }
        elseif ($p -like 'payload/licenses/supplemental/*') { $owner = Get-SourceSupplierId $p.Substring('payload/licenses/supplemental/'.Length) }
        elseif ($p -like 'payload/Qt6*' -or $p -like 'payload/plugins/*' -or
            ($p -like 'payload/qml/*' -and $p -notlike 'payload/qml/Caelestia/*') -or $p -like 'payload/licenses/Qt/*' -or
            $p -like 'payload/licenses/Qt-sbom/*' -or $p -eq 'payload/qt.conf') { $owner = 'qt' }
        $owners[$p] = $owner
    }
    return $owners
}
