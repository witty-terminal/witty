@[has_globals]
module ui_runtime

import configpkg
import sokol.sapp

#flag windows -lcomctl32
#include "@VMODROOT/apprt/ui_runtime/quick_terminal_windows.h"

fn C.witty_win_register_hotkey(hwnd voidptr, id i32, mods u32, vk u32, toggle fn ()) i32
fn C.witty_win_unregister_hotkey(hwnd voidptr, id i32) i32
fn C.witty_win_get_work_area(hwnd voidptr, out_x &i32, out_y &i32, out_w &i32, out_h &i32) i32
fn C.witty_win_apply_quick_terminal(hwnd voidptr, visible i32, x i32, y i32, w i32, h i32) i32

__global (
	g_win_quick_terminal_visible bool
	g_win_quick_terminal_hotkey_id i32
)

fn win_quick_hotkey() {
	if !isnil(g_app) && g_app.ready {
		toggle_quick_terminal_platform(&g_app.runtime.config)
	}
}

fn ensure_quick_hotkey() bool {
	// Win+grave, with Ctrl+Alt+grave if another application owns it.
	return g_win_quick_terminal_hotkey_id > 0
		|| register_quick_terminal_hotkey(0x571, win_mod_win | win_mod_norepeat, 0xc0)
		|| register_quick_terminal_hotkey(0x571, win_mod_control | win_mod_alt | win_mod_norepeat, 0xc0)
}

pub fn register_quick_terminal_hotkey(id i32, mods u32, vk u32) bool {
	if !sapp.isvalid() {
		return false
	}
	hwnd := sapp.win32_get_hwnd()
	if hwnd == unsafe { nil } {
		return false
	}
	if C.witty_win_register_hotkey(hwnd, id, mods, vk, win_quick_hotkey) == 0 {
		return false
	}
	g_win_quick_terminal_hotkey_id = id
	return true
}

pub fn unregister_quick_terminal_hotkey() bool {
	if g_win_quick_terminal_hotkey_id <= 0 || !sapp.isvalid() {
		return false
	}
	hwnd := sapp.win32_get_hwnd()
	if hwnd == unsafe { nil } {
		return false
	}
	ok := C.witty_win_unregister_hotkey(hwnd, g_win_quick_terminal_hotkey_id) != 0
	if ok {
		g_win_quick_terminal_hotkey_id = 0
	}
	return ok
}

fn toggle_quick_terminal_platform(config &configpkg.Config) bool {
	if !sapp.isvalid() {
		return false
	}
	hwnd := sapp.win32_get_hwnd()
	if hwnd == unsafe { nil } {
		return false
	}
	// Never hide the only HWND without a working recall path.
	if !ensure_quick_hotkey() { return false }
	next_visible := !g_win_quick_terminal_visible
	mut wx := i32(0)
	mut wy := i32(0)
	mut ww := i32(1280)
	mut wh := i32(720)
	if next_visible {
		_ = C.witty_win_get_work_area(hwnd, &wx, &wy, &ww, &wh)
	}
	rect := quick_terminal_rect(int(ww), int(wh), config.quick_terminal_position,
		config.quick_terminal_size)
	// ShowWindow can synchronously emit focus loss.
	g_win_quick_terminal_visible = next_visible
	if C.witty_win_apply_quick_terminal(hwnd, if next_visible { i32(1) } else { i32(0) },
		wx + i32(rect.x), wy + i32(rect.y), i32(rect.width), i32(rect.height)) == 0 {
		g_win_quick_terminal_visible = !next_visible
		return false
	}
	return true
}
