@[has_globals]
module ui_runtime

import configpkg
import input

// Win32 RegisterHotKey modifier bitmask values.
pub const win_mod_alt = u32(0x0001)
pub const win_mod_control = u32(0x0002)
pub const win_mod_shift = u32(0x0004)
pub const win_mod_win = u32(0x0008)
pub const win_mod_norepeat = u32(0x4000)

// Win32 SetWindowPos flag values used for topmost dropdown positioning.
pub const win_swp_nosize = u32(0x0001)
pub const win_swp_nomove = u32(0x0002)
pub const win_swp_showwindow = u32(0x0040)
pub const win_swp_hidewindow = u32(0x0080)

// quick_terminal_win_hotkey_mods maps Witty input.Mods to Win32 RegisterHotKey
// MOD_* flags (always including MOD_NOREPEAT to avoid toggle oscillation).
pub fn quick_terminal_win_hotkey_mods(mods input.Mods) u32 {
	mut out := win_mod_norepeat
	if mods.alt() {
		out |= win_mod_alt
	}
	if mods.ctrl() {
		out |= win_mod_control
	}
	if mods.shift() {
		out |= win_mod_shift
	}
	if mods.super_() {
		out |= win_mod_win
	}
	return out
}

// quick_terminal_win_swp_flags returns the SetWindowPos visibility flag for a
// Quick Terminal show/hide transition.
pub fn quick_terminal_win_swp_flags(visible bool) u32 {
	return if visible { win_swp_showwindow } else { win_swp_hidewindow }
}

$if !windows {
	fn toggle_quick_terminal_platform(config &configpkg.Config) bool {
		_ = quick_terminal_layer_anchor(config.quick_terminal_position)
		_ = quick_terminal_rect(1280, 720, config.quick_terminal_position,
			config.quick_terminal_size)
		return false
	}
}

