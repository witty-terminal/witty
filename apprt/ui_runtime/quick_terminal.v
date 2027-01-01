@[has_globals]
module ui_runtime

import apprt
import configpkg
import input
import ui

// Win32 RegisterHotKey modifier bitmask values.
pub const win_mod_alt = u32(0x0001)
pub const win_mod_control = u32(0x0002)
pub const win_mod_shift = u32(0x0004)
pub const win_mod_win = u32(0x0008)
pub const win_mod_norepeat = u32(0x4000)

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

$if !windows {
	fn toggle_quick_terminal_platform(config &configpkg.Config) bool {
		$if linux && !vinix ? && (sw_wayland ? || sokol_wayland ? || sw_wayland_fallback ?) {
			return apprt.launch_quick_terminal(config)
		}
		return false
	}
}

$if !windows {
	fn is_quick_terminal() bool {
		return false
	}
}

// Only standalone global toggles should intercept another app's shortcuts.
fn quick_terminal_global_triggers(config &configpkg.Config) []input.Trigger {
	mut triggers := []input.Trigger{}
	for entry in config.keybind.set.bindings {
		leaf := entry.value.generic() or { continue }
		actions := leaf.actions_slice()
		if leaf.flags.global() && actions.len == 1 && actions[0].tag() == .toggle_quick_terminal {
			triggers << entry.trigger
		}
	}
	return triggers
}

fn quick_terminal_window_config(mut config configpkg.Config) {
	config.window_decoration = .none_
	config.window_save_state = .never
	config.window_position_x = none
	config.window_position_y = none
	config.fullscreen = false
	config.maximize = false
}

// Compute the Win32 dropdown rectangle within a monitor work area.
pub fn quick_terminal_rect(screen_w int, screen_h int, pos configpkg.QuickTerminalPosition, size configpkg.QuickTerminalSize) ui.Rect {
	sw := if screen_w > 0 { u32(screen_w) } else { u32(1280) }
	sh := if screen_h > 0 { u32(screen_h) } else { u32(720) }
	dims := size.calculate(pos, configpkg.QuickTerminalDimensions{
		width:  sw
		height: sh
	})
	w := if dims.width > 0 && dims.width <= sw { dims.width } else { sw }
	h := if dims.height > 0 && dims.height <= sh { dims.height } else { sh }
	mut x := f64(0)
	mut y := f64(0)
	match pos {
		.top {
			x = f64(sw - w) / 2.0
			y = 0
		}
		.bottom {
			x = f64(sw - w) / 2.0
			y = f64(sh - h)
		}
		.left {
			x = 0
			y = f64(sh - h) / 2.0
		}
		.right {
			x = f64(sw - w)
			y = f64(sh - h) / 2.0
		}
		.center {
			x = f64(sw - w) / 2.0
			y = f64(sh - h) / 2.0
		}
	}
	return ui.rect(x, y, f64(w), f64(h))
}
