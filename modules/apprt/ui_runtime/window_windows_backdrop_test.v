module ui_runtime

import configpkg

fn test_resolve_win_dwm_settings_theme_modes() {
	mut cfg := configpkg.Config{}
	cfg.window_theme = .auto
	assert resolve_win_dwm_settings(&cfg, true).dark_mode
	assert !resolve_win_dwm_settings(&cfg, false).dark_mode

	cfg.window_theme = .system
	assert resolve_win_dwm_settings(&cfg, true).dark_mode
	assert !resolve_win_dwm_settings(&cfg, false).dark_mode

	cfg.window_theme = .dark
	assert resolve_win_dwm_settings(&cfg, false).dark_mode

	cfg.window_theme = .light
	assert !resolve_win_dwm_settings(&cfg, true).dark_mode
}

fn test_resolve_win_dwm_settings_backdrop_mapping() {
	mut cfg := configpkg.Config{}
	cfg.background_opacity = 1.0
	cfg.background_blur = configpkg.BackgroundBlurTrue{}
	opaque := resolve_win_dwm_settings(&cfg, true)
	assert opaque.backdrop == .none_
	assert !opaque.extend_frame_for_transparency
	assert opaque.corner_preference == .round

	cfg.background_opacity = 0.85
	mica := resolve_win_dwm_settings(&cfg, true)
	assert mica.backdrop == .main_window
	assert mica.extend_frame_for_transparency

	cfg.background_blur = configpkg.BackgroundBlurRadius{ radius: 0 }
	assert resolve_win_dwm_settings(&cfg, true).backdrop == .none_

	cfg.background_blur = configpkg.BackgroundBlurRadius{ radius: 12 }
	assert resolve_win_dwm_settings(&cfg, true).backdrop == .main_window

	cfg.background_blur = configpkg.BackgroundBlurRadius{ radius: 24 }
	acrylic := resolve_win_dwm_settings(&cfg, true)
	assert acrylic.backdrop == .transient_window
	assert acrylic.extend_frame_for_transparency

	cfg.background_blur = configpkg.BackgroundBlurMacosGlassRegular{}
	assert resolve_win_dwm_settings(&cfg, true).backdrop == .tabbed_window
}
