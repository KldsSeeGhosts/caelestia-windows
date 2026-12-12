# Qt 6.12.1 qualification

## Windows capture regression

Qt 6.12.1 `Canvas.save` passes absolute filenames directly to the image
writer. For the same 61 by 61 pixel crop, the old `/C:/...` path failed and
the native `C:/...` path succeeded. The offscreen picker and all six scale
combinations passed with the native path. The 150% window and 125% capture
case reopened the saved PNG and checked its size, opaque corners and ink.

## Native warning review

The first plugin test build identified five ignored `LayerRegistry::get`
results and the deprecated `QRegularExpression::match` overload for string
views. The migration tests now check the returned layers. Capture cleanup
uses `matchView` on the same filename with the same pattern.

The clean pinned build at `602418e2` had no owned warnings. The 754 unique
diagnostics were in M3Shapes and QuickShell. The six local integration
stages passed, including 16 Services checks, 17 plugin tests, 37 Shell
checks and the offscreen first-frame smoke. These checks do not establish
live desktop or hardware acceptance.

## Advisory review

On 2026-12-11, we compared [Qt's security advisories](https://www.qt.io/security-advisories)
and [6.12.1 security fixes](https://code.qt.io/cgit/qt/qtreleasenotes.git/plain/qt/6.12.1/release-note.md)
with the Windows [payload inventory](../release/component-inventory.json).
The inventory at `67115038` identifies the modules in scope, not the bytes of
the new build. This review covers the [released Qt version](https://www.qt.io/blog/qt-6.12.1-released),
not SDK installation, packaging or runtime validation.

### Qt Network

The payload includes `Qt6Network.dll`. [Requests](../../plugin/src/Caelestia/requests.cpp)
uses `QNetworkAccessManager` for [weather](../../services/Weather.qml).
Optional [quota requests](../quota/services/Quota.qml) use QML `XMLHttpRequest`.
These paths justify servicing Qt Network. They do not establish HTTP/2
negotiation or reachability of a particular defect.

| Advisory | Vendor evidence for 6.12.1 |
| --- | --- |
| [CVE-2026-116337](https://www.qt.io/blog/security-issue-cve-2026-116337?hsLang=en) | Qt's solution names 6.12.1 for HTTP response resource consumption. The [Qt CVE record](https://www.cve.org/CVERecord?id=CVE-2026-116337) excludes 6.12.1 from the affected range and the 6.12.1 release notes list the fix in qtbase. |
| [CVE-2026-95620](https://www.qt.io/blog/security-advisory-cve-2026-95620) | Qt lists 6.12.0 or later for the HTTP/2 client use-after-free. |
| [CVE-2026-96432](https://www.qt.io/blog/security-advisory-cve-2026-96432) | The affected ranges end at 6.8.9 and 6.11.2. The [6.12.0 release notes](https://code.qt.io/cgit/qt/qtreleasenotes.git/plain/qt/6.12.0/release-note.md) list the null pointer fix in qtbase. |

The [6.11.3 mitigation](QT-6.11.3-QUALIFICATION.md) expired on 2026-12-10.
Application response limits do not patch Qt's header handling. The patched
review applies only to 6.12.1 and does not renew the 6.11.3 acceptance.

### Other module checks

Qt also identifies 6.12.1 as fixed for these components:

- `Qt6Core.dll` supplies [CBOR to JSON conversion](https://www.qt.io/blog/security-advisory-cve-2026-105924)
  and [QXmlStreamReader](https://www.qt.io/blog/security-advisory-cve-2026-131915-qt).
  We did not establish conversion of untrusted CBOR or reader reuse across documents.
- `Qt6Svg.dll` and the SVG image and icon plugins put the
  [Gaussian blur filter](https://www.qt.io/blog/security-advisory-cve-2026-95611-qt)
  in scope. The presence of the plugins does not establish use of that filter.
- Qt Quick ships. Qt limits the [VectorImage advisory](https://www.qt.io/blog/security-advisory-cve-2026-123706-qt)
  to embedded devices without 32-bit GPU index buffers. We include the fix
  conservatively, without assuming this Windows configuration meets those conditions.

The 6.12.1 security list also identifies CVE-2026-105943 and CVE-2026-124670
in qtbase, CVE-2026-121815 in qtdeclarative and CVE-2026-126606 in qtsvg.
For these four, the release notes establish the fixed release and source
module only. The other fixes in that list concern Qt 5 Compat, HTTP Server,
3D, WebSockets, Multimedia and Connectivity, outside the reviewed DLL set.
Recheck this scope if the payload changes.

The [advisory index](https://www.qt.io/security-advisories) and 6.12.0
release notes also put earlier fixes on the 6.12 branch before this patch:
NTLM and HTTP caching (CVE-2026-105946, CVE-2026-76151), CBOR and XML
parsing (CVE-2026-107157, CVE-2026-16762, CVE-2026-78253), VectorImage
and path processing (CVE-2026-105923, CVE-2026-79616), and SVG parsing
and rendering (CVE-2026-8168, CVE-2026-6210).

### Review progress and remaining evidence

The [review records](../release/advisory-exceptions.json) cover 11 fixes for
exactly 6.12.1. They retain the existing patched review deadline of 2027-02-10.
Any version change requires another review.

The dependency tests and `dependencies.py inventory --check` passed with
the 6.12.1 pins and regenerated inventory. The same review records failed
validation for 6.11.3 and 6.12.0.

[CVE-2026-111497](https://www.qt.io/blog/security-advisory-cve-2026-111497-qt)
requires a separate Windows build check. Qt's binary fix for HarmonyOS does
not establish the version of an external Brotli library. Qt Network's
[6.12.1 configuration](https://code.qt.io/cgit/qt/qtbase.git/plain/src/network/configure.cmake?h=v6.12.1)
enables Brotli support when it finds the dependency.

The reviewed Windows SDK establishes that Brotli is disabled in this Qt Network
build. `include/QtNetwork/qtnetwork-config.h` defines `QT_FEATURE_brotli -1`
and `QT_NO_BROTLI 1`; `lib/cmake/Qt6Network/Qt6NetworkTargets.cmake` records
`brotli` in `QT_DISABLED_PUBLIC_FEATURES`; `mkspecs/modules/qt_lib_network.pri`
records it in `QT.network.disabled_features`; and the configure summary reports
`Brotli Decompression Support` as `no`. The SDK `bin/Qt6Network.dll` SHA-256 is
`33A483D772F327303C6992DA5C4E6FA36D77F4F72E1D144BA1388E5FA07B2DCF`.

The local application bundle at `602418e2` contained `Qt6Network.dll` with
that exact hash. This review grants no exception for Brotli.

### Source input findings

The six official Qt 6.12.1 source archives matched the hashes pinned in
`../release/source-assets.json`. The reviewer produced 511 provenance records
and 513 supplemental notices. Its source-only consistency check passed with
six archives, exact archive bytes and sidecar checksums, unique notice paths,
complete non-test attribution IDs, and verbatim or attribution derivations.

The qtshadertools update moves glslang from 16.1.0 to 16.3.0. The Khronos
permission text in `SPIRV/GLSL.ext.KHR.h` is unchanged while the file adds
extension constants. `SPIRV/NonSemanticShaderDebugInfo100.h` is replaced by
`SPIRV/NonSemanticShaderDebugInfo.h`; both begin with the same Khronos
permission notice, while the new header renames the guard and updates the
version enum. The glslang `LICENSE.txt` SHA-256 remains
`adb783e734e906d1f46db5df29991dbde84bdb0ceab502ac2febb44fe3c2b5f4` and
`COPYRIGHT.txt` remains
`7a0986b241205c038dcea76b343dd9b7030a424b644a7d59585200824831dae8`. No new
deployed-component attribution was identified.

The qttools update moves litehtml from 0.9 to 0.10. The litehtml license,
gumbo license and Gumbo authors text are byte-identical to 6.11.3. Upstream
removed its 1,110-file top-level `test/` tree. Its test container now carries
updated Terminus fonts plus Ahem test font files; the retained `OFL.txt` is
byte-identical, and those files remain inside the complete upstream source
archive. They are test assets, not a new deployed-component attribution.
Re-review this boundary if any test container code or font is copied into a
runtime payload.

### QML deployment layout evidence

Qt 6.12.1 renames the canonical `QtQuick.NativeStyle` plugin target from
`qtquickcontrols2nativestyleplugin` to `qtquicknativestyleplugin`. The separate
`QtQuick.Controls.Native` module uses the old DLL name only as a compatibility
shim that forwards to the platform style; it is not the `QtQuick.NativeStyle`
implementation. The Windows style module now names its typeinfo file
`QuickControls2Windows.qmltypes` instead of `plugins.qmltypes`. The review data
tracks those two renames explicitly.

Import-table inspection of the reviewed SDK also shows that the thin style
plugins require three root DLLs absent from the 6.11.2 reference inventory:
`qtquicknativestyleplugin.dll` imports `Qt6QuickNativeStyle.dll`,
`qtquickcontrols2windowsstyleplugin.dll` imports `Qt6QuickControls2Windows.dll`,
and `qtquickcontrols2fluentwinui3styleplugin.dll` imports
`Qt6QuickControls2FluentWinUI3.dll`. Those three files are explicit reviewed
additions.

A focused 6.12.1 `windeployqt` probe used the SDK `qml.exe` and a minimal QML
file importing `QtQuick.Controls` in a disposable worktree directory. It deployed
`qtquicknativestyleplugin.dll`, `QuickControls2Windows.qmltypes` and all three
root DLLs byte-identically to the review rows. It deployed no
`qml/QtQuick/Controls/Native` file and no `Qt6QuickControls2Native.dll`. This
probe preceded the application deployment check.

The local bundle at `602418e2` used the merged QuickShell `17f5ce58`.
Both renamed files and all three root DLLs matched the reviewed hashes.
Neither the old names nor the compatibility module shipped. Source coverage
also identified `qml/QtQuick/Effects/BlurItem.qml`, an internal type in
the module's `qmldir`. The deployed file matches the SDK byte for byte and
the pinned qtdeclarative `src/effects/BlurItem.qml` after CRLF normalization.
The 6.12.1 review now includes its exact path and SDK hash.

A direct scan of the 93 candidate Qt DLLs and 24 Qt SBOM files with the release
privacy scanner found no private key or token material. The same 93 DLLs and
11 SBOM files trigger the generic build-path rule and are the exact vendor
exceptions. The local bundle passed the assembler's privacy scan and
manifest verification. The preview signature policy verified all 93 Qt
DLLs. Trusted main CI must verify its own build and package before release.
