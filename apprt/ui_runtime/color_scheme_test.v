module ui_runtime

import apprt

fn test_decode_portal_color_scheme() {
	assert decode_portal_color_scheme(0) == none
	dark := decode_portal_color_scheme(1) or { panic('expected dark') }
	assert dark == apprt.ColorScheme.dark
	light := decode_portal_color_scheme(2) or { panic('expected light') }
	assert light == apprt.ColorScheme.light
	assert decode_portal_color_scheme(99) == none
}

fn test_decode_windows_apps_use_light_theme() {
	assert decode_windows_apps_use_light_theme(0) == apprt.ColorScheme.dark
	assert decode_windows_apps_use_light_theme(1) == apprt.ColorScheme.light
	assert decode_windows_apps_use_light_theme(2) == apprt.ColorScheme.light
}

fn test_color_scheme_watcher_deduplicates_and_formats_mode_2031() {
	mut state := ColorSchemeWatcherState{}
	assert state.apply_if_changed(.dark)
	assert !state.apply_if_changed(.dark)
	assert state.apply_if_changed(.light)
	assert !state.apply_if_changed(.light)
	assert state.apply_if_changed(.dark)

	assert mode_2031_report_seq(.dark) == '\x1b[?997;1n'
	assert mode_2031_report_seq(.light) == '\x1b[?997;2n'
}
