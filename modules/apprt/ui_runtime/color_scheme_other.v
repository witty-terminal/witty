module ui_runtime

$if !windows && !(linux && !vinix ?) {
	import apprt

	// macOS delivers live NSAppearance updates through apprt/embedded.v.
	pub fn detect_system_color_scheme() ?apprt.ColorScheme {
		return none
	}

	pub fn poll_system_color_scheme(mut state ColorSchemeWatcherState) ?apprt.ColorScheme {
		_ = state
		return none
	}
}
