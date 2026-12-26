module ui_runtime

import configpkg

$if !vinix ? {
	#include "@VMODROOT/apprt/ui_runtime/x11_window.h"

	fn C.witty_ui_x11_identify(class_name &char, instance_name &char)
	fn C.witty_ui_x11_set_opacity(opacity f64)
	fn C.witty_ui_x11_resize(width u32, height u32) bool
	fn C.witty_ui_x11_scale() f64

	fn identify_window_with_instance(class_name string, instance_name string) {
		C.witty_ui_x11_identify(&char(class_name.str), &char(instance_name.str))
	}

	fn configure_window_background(config &configpkg.Config) {
		C.witty_ui_x11_set_opacity(config.background_opacity)
	}

	fn set_initial_window_size(width u32, height u32) bool {
		return C.witty_ui_x11_resize(width, height)
	}

	fn linux_x11_scale() f64 {
		return C.witty_ui_x11_scale()
	}
}
