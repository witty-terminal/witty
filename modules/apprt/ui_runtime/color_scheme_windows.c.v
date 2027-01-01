module ui_runtime

$if windows {
	import apprt

	#flag windows -DNTDDI_VERSION=0x0A000006
	#include "@VMODROOT/modules/apprt/ui_runtime/color_scheme_windows.h"

	fn C.witty_query_apps_use_light_theme(out_value &u32) int

	// detect_system_color_scheme reads Windows AppsUseLightTheme from HKCU.
	pub fn detect_system_color_scheme() ?apprt.ColorScheme {
		mut val := u32(0)
		if C.witty_query_apps_use_light_theme(&val) == 0 {
			return none
		}
		return decode_windows_apps_use_light_theme(val)
	}

	pub fn poll_system_color_scheme(mut state ColorSchemeWatcherState) ?apprt.ColorScheme {
		scheme := detect_system_color_scheme()?
		if !state.apply_if_changed(scheme) {
			return none
		}
		return scheme
	}
}
