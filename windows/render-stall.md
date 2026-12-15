# Render stall investigation

December 14, 2026, Eastern time. The last hook rearm at 03:57:07
preceded four AppsFolder scans. That gap does not date the freeze.
Reload at 11:48:20 repainted the clock once. At 11:54:00 the shell
still logged a click, an active-window event and a completed placement.
Neither earlier rotated log records a graphics device loss.

The supervisor accepts a nonce echoed on the GUI thread without checking
Qt Quick. A stopped frame or animation scheduler fits these observations.
The threaded D3D11 path uses a vsync-dependent animation driver, but there
is no dump or presentation trace to identify the blocked component.
Automatic display-off was disabled on AC and set to three minutes on DC.
On recurrence, compare authenticated pongs with forced frame completions
and capture thread stacks plus a DXGI presentation trace before restart.

The backend now requests one update per probe on a stable exposed Quick
window. The optional `frame` sequence changes on target replacement or
the first swap following a request. Offscreen Qt 6.12.1 tests passed for
static and hidden windows and the old and extended pong formats.

The supervisor now treats 120 seconds of unchanged samples as a render
stall. It uses the existing restart policy and discards samples when the
session display is not known to be on. The isolated liveness checks run
without starting a shell or changing desktop state.

December 15, 2026, Eastern time. A live memory dump and disassembly of a
frozen `qs.exe` (Qt 6.12.1) identified the root cause in Qt's
`QDxgiVSyncService`: when `m_dxgiFactory->IsCurrent()` returns false,
`QDxgiVSyncService::beginFrame()` tears down and re-registers each
adapter LUID once without preserving `AdapterData::refCount`, collapsing
the refcount from `N` active `QRhiD3D11` devices to `1`. The next window
teardown (such as a reload or `releaseHiddenGraphics()` 10 s after
closing a transient overlay) drops the refcount to `0` and stops
`QDxgiVSyncThread` while remaining windows stay registered in `m_windows`.
`QDxgiVSyncService::supportsWindow()` still returns true, leaving
`QWindowPrivate::updateRequest` permanently set to `1` and parking
`QSGRenderThread` in `QWaitCondition::wait`. Setting
`QT_D3D_NO_VBLANK_THREAD=1` via `DefaultEnv` disables `QDxgiVSyncService`
before `QGuiApplication` initializes so Qt uses its standard timer-backed
`QPlatformWindow::requestUpdate()` path.

In the same incident, `SupervisorControl.HelloTimeoutMs` (`5000` ms)
expired during a 7 s restart before the backend plugin connected,
dropping the supervisor to legacy IPC probes (`renderFrame: null`). The
handshake timeout is now `30000` ms and logs timeouts to
`watchdog-error.log`.
