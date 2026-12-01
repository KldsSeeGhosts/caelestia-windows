# Capture color policy: HDR and SDR

The original SDR output decision is in
[decisions/capture-color-policy.md](decisions/capture-color-policy.md).
This page covers the capture routes, formats and manual checks.

The exact shell, backend and Glazier revisions for a package are recorded in
its release manifest and `windows/sources.lock.json`.

## Every capture route and its owner

| Route | Owner | Capture path and pixel format | Consumer | Shipped | Output needs |
| --- | --- | --- | --- | --- | --- |
| Screenshot (hotkeys, launcher, IPC) | QML area picker | Non-live `ScreencopyView` monitor frame; with a compatible backend, recognized HDR monitors can use FP16 capture with tone mapping to SDR before QML composition | PNG save or image clipboard | yes | SDR sRGB |
| Screen recording | Glazier `--record` | WGC monitor, `B8G8R8A8UIntNormalized` (`src/recording_media.rs`) | H.264 MP4, MF `MFVideoFormat_RGB32` | yes | SDR sRGB |
| Bar active-window preview | Backend `ScreencopyView` | WGC window, SDR frame pool (`src/windows/capture.cpp`) | Shared NT-handle texture, then a Qt Quick D3D11 texture (`src/windows/wayland/screencopy_view.cpp`) | yes | SDR sRGB |
| `Screenshot` QML singleton | Backend `CaptureThread::grabMonitor` | WGC monitor, SDR frame pool, staging readback to `QImage` | PNG | no shell consumer | SDR sRGB |
| Video wallpaper | Backend `video_wallpaper.cpp` | Media Foundation decode into a shared BGRA8 frame; not screen capture | Qt Quick texture | yes | SDR sRGB |

The shell owns screenshot selection, editing and output. The in-tree helper
owns recording encoding and finalization. The backend still registers the
`Screenshot` singleton in `Quickshell.Windows`, but no shipped QML references
it. The backend no longer includes the unused `ScreenRecorder` singleton.

## Policy: SDR output everywhere

No route needs HDR preservation. Screenshots and recordings are shared as 8-bit
PNG and SDR H.264; the preview is an sRGB Qt Quick thumbnail. An HDR file would
look wrong for every consumer.

On an HDR display, Windows.Graphics.Capture with an 8-bit pool gives an SDR
frame, but it is **not** the system's tone-mapped frame. Microsoft documents
that HDR capture needs `R16G16B16A16_FLOAT` through the whole pipeline plus
app-side HDR-to-SDR tone mapping, and warns that 8-bit capture of HDR content
overclips ("washed out")
([Screen capture](https://learn.microsoft.com/en-us/windows/apps/develop/media-authoring-processing/screen-capture),
[Use DirectX with Advanced Color](https://learn.microsoft.com/en-us/windows/win32/direct3darticles/high-dynamic-range#capturing-hdr-and-wcg-screen-content)).
OBS's WGC implementation makes the same distinction: it requests FP16 on an HDR
monitor and tone maps in its own shader, while its "force SDR" option is the
8-bit path.

Only the area picker's frozen monitor view opts into `toneMapHdr`. With a
backend that supports this property, a monitor that reports DXGI HDR10 can use
FP16 scRGB capture and tone mapping to 8-bit sRGB before the frame reaches Qt
Quick. The backend scales against that monitor's SDR white level, or uses the
80-nit scRGB reference when the metadata is missing or ambiguous. If the HDR
attempt fails without device loss, the backend tries legacy SDR capture once.
That fallback can still clip HDR highlights.

SDR and unrecognized display modes use the legacy capture path. Recording,
live window previews and the `Screenshot` singleton do not opt in. The
picker's PNG and clipboard exports still receive SDR pixels.

## Code policy

- `src/windows/capture_format.hpp` owns the SDR layout once:
  `SDR_FRAME_FORMAT` = `B8G8R8A8_UNORM` / `B8G8R8A8UIntNormalized` /
  `QImage::Format_RGB32`, the format Microsoft documents for the WGC pool.
- For legacy SDR capture, `chooseFrameFormat` tries that format, then the
  8-bit `R8G8B8A8` fallback (the format the backend used before the policy was
  explicit), then reports that no format is available. Each rejected attempt
  logs its HRESULT; a session with no format stops with `stopped(true)` instead
  of staying silently black.
- The chosen format travels with the frame: `SharedFrame::format` is set by the
  producer and the Qt consumer creates its scene-graph texture with
  `frame->format`. The producer, the shared texture and the consumer cannot
  drift apart.
- The Qt consumer imports the texture through the RHI with the layout that
  matches `frame->format` (`capture_texture.cpp`), shared with the video
  wallpaper. `QSGD3D11Texture::fromNative` is not used: in Qt 6.11.2 it wraps a
  BGRA8 texture as RGBA8, D3D11 rejects the SRV and the preview stays empty.
- `grabMonitor` reads back with the chosen `QImage` layout.
- Device loss: `GetDeviceRemovedReason()` is checked in the frame callback and
  at start. A lost device stops the session with `stopped(true)` and a warning.
  Recovery needs a new device and frame pool; this policy does not claim
  automatic device recreation.

## Validation limits

The public production smoke does not start capture sessions. The offscreen
picker fixture checks that the frozen view loads with `toneMapHdr` enabled and
exercises export with synthetic frames. It does not verify live HDR capture,
image quality on physical displays or panel recovery after monitor changes.
Format negotiation must keep policy/fallback descriptors, negotiation order
and the Qt RHI texture format consistent; a no-format outcome must remain
explicit. Repeated live sessions' handle and GPU object lifetime also need
separate checks. Driver-retained shared-resource handles alone do not
establish an application leak.

## Manual check (three steps)

Run with explicit authorization on one HDR and one SDR display. Record the display
mode and SDR white level with the result.

1. On the HDR display, put a bright HDR window (HDR game or video) next to an
   SDR window. Hover the bar's active-window preview over each. Correct: the SDR
   window matches the screen; the HDR window may lose highlight detail but has
   no red/blue swap, banding or black frame.
2. On the HDR display, use the area picker to capture both SDR content and HDR
   highlights. Compare the frozen frame, saved PNG and pasted image in an SDR
   viewer. Check for neutral grays, distinct highlights and matching crop sizes.
   Repeat on the SDR display and compare with legacy SDR capture. Check a
   short Glazier recording separately; recording still uses the legacy SDR path.
3. Move that window from the SDR display to the HDR display while the preview is
   live. Correct: the preview keeps updating and its colors stay correct after
   the move.

