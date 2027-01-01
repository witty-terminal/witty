module apprt

import configpkg
import os

fn test_window_state_parse_format_and_clamping() {
	raw := '
# Witty saved window state
width = 1280
height = 720
x = -120
y = 90
maximized = true
unknown_key = ignored
'
	parsed := parse_window_state(raw)
	assert parsed.has_size
	assert parsed.width == 1280
	assert parsed.height == 720
	assert parsed.has_position
	assert parsed.x == -120
	assert parsed.y == 90
	assert parsed.maximized

	formatted := format_window_state(parsed)
	assert formatted == 'width=1280\nheight=720\nx=-120\ny=90\nmaximized=true\n'

	// Bounds clamping on absurdly small/large values.
	clamped := parse_window_state('width=10\nheight=999999\nx=-99999\ny=99999\nmaximized=0\n')
	assert clamped.has_size
	assert clamped.width == window_state_min_dim
	assert clamped.height == window_state_max_dim
	assert clamped.has_position
	assert clamped.x == window_state_min_pos
	assert clamped.y == window_state_max_pos
	assert !clamped.maximized
}

fn test_window_state_corrupt_and_partial_tolerance() {
	assert parse_window_state('') == SavedWindowState{}
	assert parse_window_state('\x00\xffcorrupt!!!\nwidth=abc\nheight=-5\n') == SavedWindowState{}

	// Size-only (e.g. Wayland) keeps has_position false.
	size_only := parse_window_state('width=960\nheight=640\n')
	assert size_only.has_size
	assert size_only.width == 960
	assert size_only.height == 640
	assert !size_only.has_position

	// Missing height invalidates size rather than mixing partial dimensions.
	half_size := parse_window_state('width=960\nx=42\n')
	assert !half_size.has_size
	assert half_size.width == 0
	assert !half_size.has_position
	assert half_size.x == 0
}

fn test_window_state_atomic_save_reload_and_missing_file() ! {
	tmp := os.join_path(os.temp_dir(), 'witty_winstate_test_${os.getpid()}')
	defer {
		os.rmdir_all(tmp) or {}
	}
	path := os.join_path(tmp, 'nested', 'window-state')

	// Missing file returns empty state.
	assert load_window_state_from_path(path) == SavedWindowState{}

	first := SavedWindowState{
		width:        1024
		height:       768
		has_size:     true
		x:            100
		y:            200
		has_position: true
		maximized:    false
	}
	save_window_state_to_path(path, first)!
	loaded := load_window_state_from_path(path)
	assert loaded == first

	$if !windows {
		st := os.stat(path)!
		assert (st.mode & 0o777) == 0o600
	}

	// Overwrite cleanly with Wayland size-only state.
	second := SavedWindowState{
		width:    1440
		height:   900
		has_size: true
	}
	save_window_state_to_path(path, second)!
	loaded2 := load_window_state_from_path(path)
	assert loaded2 == second
	assert !loaded2.has_position

	// Oversized corrupt file is ignored gracefully.
	huge := '#'.repeat(window_state_max_file_bytes + 128)
	os.write_file(path, huge)!
	assert load_window_state_from_path(path) == SavedWindowState{}
}

fn test_window_save_state_mode_and_geometry_resolution() {
	assert !should_restore_window_state(.never, true)
	assert !should_save_window_state(.never, true)
	assert should_restore_window_state(.always, false)
	assert should_save_window_state(.always, false)
	assert !should_restore_window_state(.default, false)
	assert should_restore_window_state(.default, true)

	saved := SavedWindowState{
		width:        1200
		height:       800
		has_size:     true
		x:            50
		y:            60
		has_position: true
		maximized:    true
	}

	// .never ignores saved state completely.
	mut cfg := configpkg.Config.default()
	cfg.window_save_state = .never
	g_never := resolve_startup_geometry(&cfg, saved, 800, 600, true, false)
	assert g_never.width == 800 && g_never.height == 600
	assert !g_never.has_position && !g_never.maximized && !g_never.from_saved

	// .default on Linux/Windows (platform_default_restore=false) ignores saved state.
	cfg.window_save_state = .default
	g_def := resolve_startup_geometry(&cfg, saved, 800, 600, true, false)
	assert g_def.width == 800 && g_def.height == 600 && !g_def.has_position && !g_def.from_saved

	// .always restores size + position + maximized on X11/Windows.
	cfg.window_save_state = .always
	g_always := resolve_startup_geometry(&cfg, saved, 800, 600, true, false)
	assert g_always.width == 1200 && g_always.height == 800 && g_always.from_saved
	assert g_always.has_position && g_always.x == 50 && g_always.y == 60
	assert g_always.maximized

	// Wayland size-only restoration omits position.
	g_wl := resolve_startup_geometry(&cfg, saved, 800, 600, false, false)
	assert g_wl.width == 1200 && g_wl.height == 800 && g_wl.from_saved
	assert !g_wl.has_position

	// Explicit config/CLI size and position override saved values.
	cfg.window_width = 100
	cfg.window_height = 30
	cfg.window_position_x = i16(15)
	cfg.window_position_y = i16(25)
	g_ovr := resolve_startup_geometry(&cfg, saved, 800, 600, true, false)
	assert !g_ovr.from_saved
	assert g_ovr.has_position && g_ovr.x == 15 && g_ovr.y == 25
}

fn test_window_state_path_respects_xdg_state_home() {
	$if linux {
		old_xdg := os.getenv_opt('XDG_STATE_HOME')
		defer {
			if val := old_xdg {
				os.setenv('XDG_STATE_HOME', val, true)
			} else {
				os.unsetenv('XDG_STATE_HOME')
			}
		}
		os.setenv('XDG_STATE_HOME', '/tmp/custom-witty-state', true)
		assert window_state_path() == '/tmp/custom-witty-state/witty/window-state'

		// Relative XDG_STATE_HOME must be ignored per XDG spec.
		os.setenv('XDG_STATE_HOME', 'relative/state', true)
		assert window_state_path().ends_with('/.local/state/witty/window-state')
	}
}
