#pragma once

#include <qt_windows.h>

namespace caelestia::shell::windows {

// Chords that must not reach another application while the opt-in lock is
// displayed. Normal printable keys are deliberately absent: the password
// field keeps ordinary typing. Releases pass unless this hook swallowed the
// matching press. The activating chord can still be physically held when the
// hook is installed, and releasing a key whose press predates the hook must
// pass so the modifier state can drain. Ctrl+Alt+Del never reaches a
// low-level hook and is outside this policy by design.
[[nodiscard]] constexpr bool lockInputShouldSwallow(int vk, bool ctrl, bool alt, bool keyDown) noexcept {
	if (!keyDown) return false;
	if (vk == VK_LWIN || vk == VK_RWIN) return true;
	if (alt && (vk == VK_TAB || vk == VK_ESCAPE || vk == VK_F4)) return true;
	// Escape with Ctrl covers both Ctrl+Esc and Ctrl+Shift+Esc.
	if (ctrl && vk == VK_ESCAPE) return true;
	return false;
}

} // namespace caelestia::shell::windows
