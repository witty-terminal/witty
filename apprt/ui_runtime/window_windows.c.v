module ui_runtime

import configpkg
import sokol.sapp

#flag windows -DNTDDI_VERSION=0x0A000006
#include "@VMODROOT/apprt/ui_runtime/window_windows_dwm.h"

fn C.witty_win_read_system_dark_mode() int
fn C.witty_win_apply_dwm(hwnd voidptr, dark_mode int, backdrop_type int, corner_pref int, extend_frame int)
fn C.witty_win_set_app_user_model_id(app_id &char)
fn C.witty_win_set_client_size(hwnd voidptr, width u32, height u32) int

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
