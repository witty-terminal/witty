module ui_runtime

import configpkg
import ui

$if !vinix ? {
	#include "@VMODROOT/apprt/ui_runtime/x11_window.h"
	#include "@VMODROOT/apprt/ui_runtime/wayland_window.h"

	fn C.witty_ui_x11_identify(class_name &char, instance_name &char)
	fn C.witty_ui_x11_set_opacity(opacity f64)
	fn C.witty_ui_x11_resize(width u32, height u32) bool
	fn C.witty_ui_x11_scale() f64
	fn C.witty_ui_x11_scale_resolve(raw_scale f64, xft_dpi f64, gdk_scale &char) f64
	fn C.witty_ui_wayland_sync_opaque_region(display voidptr, surface voidptr, opaque bool, width i32, height i32, commit bool) bool
	fn C.witty_ui_wayland_set_translucent(display voidptr, surface voidptr, translucent bool)

	fn identify_window_with_instance(class_name string, instance_name string) {
		if ui.is_wayland() {
			return
		}
		C.witty_ui_x11_identify(&char(class_name.str), &char(instance_name.str))
	}

	fn sync_window_opaque_region(config &configpkg.Config, width int, height int, commit bool) {
		if !ui.is_wayland() {
			return
		}
		wl_disp, wl_surf := ui.wayland_handles()
		if wl_disp != unsafe { nil } && wl_surf != unsafe { nil } {
			opaque := config.background_opacity >= 1.0
			C.witty_ui_wayland_sync_opaque_region(wl_disp, wl_surf, opaque, i32(width),
				i32(height), commit)
		}
	}

	fn configure_window_background(config &configpkg.Config) {
		if ui.is_wayland() {
			bounds := ui.bounds()
			sync_window_opaque_region(config, int(bounds.width), int(bounds.height), true)
			return
		}
		C.witty_ui_x11_set_opacity(config.background_opacity)
	}

	fn set_initial_window_size(width u32, height u32) bool {
		if ui.is_wayland() {
			return false
		}
		return C.witty_ui_x11_resize(width, height)
	}

	fn linux_x11_scale() f64 {
		return C.witty_ui_x11_scale()
	}
}
