# Windows focus-follows-mouse service

`windows.focusFollowsMouse` in `shell.json` enables Caelestia's managed hover
focus. Hovering skips elevated windows. An explicit click can still focus
them. The option is off by default.

```json
{
  "windows": {
    "focusFollowsMouse": {
      "enabled": true,
      "delay": 100,
      "raise": false
    }
  }
}
```

- `enabled`: use managed hover focus while the shell runs. Default `false`.
- `delay`: milliseconds before focus changes, clamped to 0-5000. Default `100`.
- `raise`: bring the focused window to the top. Default `false`.

`FocusFollowsMouse.qml` watches the config and loads `NativeFocusFollowsMouse.qml`
only when enabled. The wrapper sets `focusFollowsMouseDelayMs`, `raiseOnFocus`
and `focusFollowsMouse` on `Quickshell.Windows.InputSettings`. It releases its
request on disable or destruction. The backend coordinates overlapping QML
engines during a reload.

The shell requires `InputSettings.managedFocusFollowsMouseSupported`. An older
backend leaves the feature unavailable without writing any focus settings.
There is no fallback to Windows X-Mouse. The managed backend temporarily
suppresses Windows X-Mouse if it was on and restores it when the last managed
owner releases it. It does not change the stored Windows preference.

## Validation

The offscreen `focus-follows-mouse-qml` CTest fixture runs the production QML
against recording fakes. It checks settings at enable, live changes, disable,
teardown, and no writes on a legacy backend. A live check with the paired
backend should verify that an ordinary window focuses on hover, an elevated
window does not, and a click still focuses the elevated window.
