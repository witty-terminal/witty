module ui_runtime

import configpkg

// DWM_SYSTEMBACKDROP_TYPE values (Windows 11 22H2+, DWMWA_SYSTEMBACKDROP_TYPE = 38).
pub enum WinBackdropType as i32 {
	auto             = 0
	none_            = 1
	main_window      = 2 // Mica
	transient_window = 3 // Acrylic
	tabbed_window    = 4 // Mica Alt / Tabbed
}

// DWM_WINDOW_CORNER_PREFERENCE values (Windows 11+, DWMWA_WINDOW_CORNER_PREFERENCE = 33).
pub enum WinCornerPreference as i32 {
	default      = 0
	do_not_round = 1
	round        = 2
	round_small  = 3
}

pub struct WinDwmSettings {
pub:
	dark_mode                     bool
	backdrop                      WinBackdropType
	corner_preference             WinCornerPreference
	extend_frame_for_transparency bool
}

// resolve_win_dwm_settings maps Witty window theme, opacity, and blur settings
// to Windows 11 DWM attributes. Dark mode follows explicit theme overrides or
// the host AppsUseLightTheme preference.
pub fn resolve_win_dwm_settings(config &configpkg.Config, system_dark bool) WinDwmSettings {
	dark_mode := match config.window_theme {
		.dark { true }
		.light { false }
		.auto, .system, .witty { system_dark }
	}
	backdrop := if config.background_opacity >= 1.0 {
		WinBackdropType.none_
	} else {
		match config.background_blur {
			configpkg.BackgroundBlurFalse {
				WinBackdropType.none_
			}
			configpkg.BackgroundBlurTrue {
				WinBackdropType.main_window
			}
			configpkg.BackgroundBlurRadius {
				if config.background_blur.radius == 0 {
					WinBackdropType.none_
				} else if config.background_blur.radius >= 20 {
					WinBackdropType.transient_window
				} else {
					WinBackdropType.main_window
				}
			}
			configpkg.BackgroundBlurMacosGlassRegular {
				WinBackdropType.tabbed_window
			}
			configpkg.BackgroundBlurMacosGlassClear {
				WinBackdropType.transient_window
			}
		}
	}
	return WinDwmSettings{
		dark_mode:                     dark_mode
		backdrop:                      backdrop
		corner_preference:             .round
		extend_frame_for_transparency: config.background_opacity < 1.0 && backdrop != .none_
	}
}
