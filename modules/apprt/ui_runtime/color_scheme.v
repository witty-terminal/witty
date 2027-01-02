module ui_runtime

import apprt

// decode_portal_color_scheme maps org.freedesktop.appearance color-scheme
// values (XDG Desktop Portal Settings v1): 1 = dark, 2 = light, 0 = none.
pub fn decode_portal_color_scheme(value u32) ?apprt.ColorScheme {
	return match value {
		1 { apprt.ColorScheme.dark }
		2 { apprt.ColorScheme.light }
		else { none }
	}
}

// decode_windows_apps_use_light_theme maps HKCU Personalize AppsUseLightTheme
// DWORD values: 0 = dark, non-zero = light.
pub fn decode_windows_apps_use_light_theme(value u32) apprt.ColorScheme {
	return if value == 0 { apprt.ColorScheme.dark } else { apprt.ColorScheme.light }
}

// ColorSchemeWatcherState deduplicates OS appearance notifications so theme
// reloads and DEC mode 2031 DSR reports only fire on real transitions.
pub struct ColorSchemeWatcherState {
pub mut:
	last_scheme ?apprt.ColorScheme
}

pub fn (mut s ColorSchemeWatcherState) apply_if_changed(next apprt.ColorScheme) bool {
	if current := s.last_scheme {
		if current == next {
			return false
		}
	}
	s.last_scheme = next
	return true
}

// mode_2031_report_seq returns the exact DEC private mode 2031 DSR sequence
// emitted for a color scheme transition.
pub fn mode_2031_report_seq(scheme apprt.ColorScheme) string {
	return match scheme {
		.dark { '\x1b[?997;1n' }
		.light { '\x1b[?997;2n' }
	}
}
