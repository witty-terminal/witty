module ui_runtime

import apprt
import configpkg
import sokol.sapp

#flag windows -DNTDDI_VERSION=0x0A000006
#include "@VMODROOT/modules/apprt/ui_runtime/window_windows_dwm.h"
#include "@VMODROOT/modules/apprt/ui_runtime/input_windows.h"

fn C.witty_win_read_system_dark_mode() int
fn C.witty_win_apply_dwm(hwnd voidptr, dark_mode int, backdrop_type int, corner_pref int, extend_frame int)
fn C.witty_win_set_app_user_model_id(app_id &char)
fn C.witty_win_set_client_size(hwnd voidptr, width u32, height u32) int
fn C.witty_win_set_window_position(hwnd voidptr, x int, y int) int
fn C.witty_win_set_maximized(hwnd voidptr, maximized int)
fn C.witty_win_get_geometry(hwnd voidptr, x &int, y &int, width &u32, height &u32, maximized &int) int
fn C.witty_win_install_key_scancode_fix(hwnd voidptr)

fn identify_window_with_instance(class_name string, _ string) {
	if class_name.len == 0 {
		return
	}
	C.witty_win_set_app_user_model_id(&char(class_name.str))
}

fn configure_window_background(config &configpkg.Config) {
	if !sapp.isvalid() {
		return
	}
	hwnd := sapp.win32_get_hwnd()
	if hwnd == unsafe { nil } {
		return
	}
	system_dark := C.witty_win_read_system_dark_mode() != 0
	settings := resolve_win_dwm_settings(config, system_dark)
	C.witty_win_apply_dwm(hwnd, if settings.dark_mode { 1 } else { 0 }, int(settings.backdrop),
		int(settings.corner_preference), if settings.extend_frame_for_transparency { 1 } else { 0 })
	configure_quick_terminal(hwnd, config)
	C.witty_win_install_key_scancode_fix(hwnd)
}

fn set_initial_window_size(width u32, height u32) bool {
	if !sapp.isvalid() {
		return false
	}
	hwnd := sapp.win32_get_hwnd()
	if hwnd == unsafe { nil } {
		return false
	}
	return C.witty_win_set_client_size(hwnd, width, height) != 0
}

fn set_initial_window_position(x i32, y i32) bool {
	if !sapp.isvalid() {
		return false
	}
	hwnd := sapp.win32_get_hwnd()
	if hwnd == unsafe { nil } {
		return false
	}
	return C.witty_win_set_window_position(hwnd, int(x), int(y)) != 0
}

fn set_initial_window_maximized(maximized bool) {
	if !maximized || !sapp.isvalid() {
		return
	}
	hwnd := sapp.win32_get_hwnd()
	if hwnd == unsafe { nil } {
		return
	}
	C.witty_win_set_maximized(hwnd, 1)
}

fn get_window_geometry() ?apprt.SavedWindowState {
	if !sapp.isvalid() {
		return none
	}
	hwnd := sapp.win32_get_hwnd()
	if hwnd == unsafe { nil } {
		return none
	}
	mut x := 0
	mut y := 0
	mut w := u32(0)
	mut h := u32(0)
	mut max_flag := 0
	if C.witty_win_get_geometry(hwnd, &x, &y, &w, &h, &max_flag) == 0 || w == 0 || h == 0 {
		return none
	}
	return apprt.SavedWindowState{
		width:        w
		height:       h
		has_size:     true
		x:            i32(x)
		y:            i32(y)
		has_position: true
		maximized:    max_flag != 0
	}
}
