module ui_runtime

$if linux && !vinix ? {
	import apprt

	#flag linux -I@VMODROOT/modules
	#include "@VMODROOT/modules/apprt/ui_runtime/color_scheme_linux.h"

	fn C.witty_portal_read_color_scheme_raw(out_value &u32) int

	// detect_system_color_scheme queries org.freedesktop.portal.Settings.Read
	// ("org.freedesktop.appearance", "color-scheme") over a raw AF_UNIX D-Bus
	// socket with zero GLib/GIO dependency.
	pub fn detect_system_color_scheme() ?apprt.ColorScheme {
		mut val := u32(0)
		if C.witty_portal_read_color_scheme_raw(&val) == 0 {
			return none
		}
		return decode_portal_color_scheme(val)
	}

	pub fn poll_system_color_scheme(mut state ColorSchemeWatcherState) ?apprt.ColorScheme {
		scheme := detect_system_color_scheme()?
		if !state.apply_if_changed(scheme) {
			return none
		}
		return scheme
	}
}
