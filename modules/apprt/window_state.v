module apprt

import configpkg
import os

pub const window_state_min_dim = u32(200)
pub const window_state_max_dim = u32(16384)
pub const window_state_min_pos = i32(-16384)
pub const window_state_max_pos = i32(16384)
const window_state_max_file_bytes = 16384

pub struct SavedWindowState {
pub mut:
	width        u32
	height       u32
	has_size     bool
	x            i32
	y            i32
	has_position bool
	maximized    bool
}

pub struct ResolvedWindowGeometry {
pub:
	width        u32
	height       u32
	x            i32
	y            i32
	has_position bool
	maximized    bool
	from_saved   bool
}

// should_restore_window_state reports whether saved window geometry should be
// loaded for the given window-save-state mode and platform default policy.
pub fn should_restore_window_state(mode configpkg.WindowSaveState, platform_default bool) bool {
	return match mode {
		.never { false }
		.always { true }
		.default { platform_default }
	}
}

// should_save_window_state reports whether window geometry should be persisted
// on close/exit for the given window-save-state mode and platform default policy.
pub fn should_save_window_state(mode configpkg.WindowSaveState, platform_default bool) bool {
	return match mode {
		.never { false }
		.always { true }
		.default { platform_default }
	}
}

// window_state_path returns the platform-standard path for persisted window geometry.
pub fn window_state_path() string {
	$if windows {
		local_app_data := os.getenv('LOCALAPPDATA').trim_space()
		if local_app_data.len > 0 {
			return os.join_path(local_app_data, 'witty', 'window-state')
		}
		app_data := os.getenv('APPDATA').trim_space()
		if app_data.len > 0 {
			return os.join_path(app_data, 'witty', 'window-state')
		}
		return os.join_path(os.home_dir(), 'AppData', 'Local', 'witty', 'window-state')
	} $else $if macos {
		return os.join_path(os.home_dir(), 'Library', 'Application Support', 'witty', 'window-state')
	} $else {
		xdg := os.getenv('XDG_STATE_HOME').trim_space()
		if xdg.len > 0 && os.is_abs_path(xdg) {
			return os.join_path(xdg, 'witty', 'window-state')
		}
		return os.join_path(os.home_dir(), '.local', 'state', 'witty', 'window-state')
	}
}

fn clamp_window_dim(v i64) u32 {
	if v < i64(window_state_min_dim) {
		return window_state_min_dim
	}
	if v > i64(window_state_max_dim) {
		return window_state_max_dim
	}
	return u32(v)
}

fn clamp_window_pos(v i64) i32 {
	if v < i64(window_state_min_pos) {
		return window_state_min_pos
	}
	if v > i64(window_state_max_pos) {
		return window_state_max_pos
	}
	return i32(v)
}

fn parse_strict_i64(s string) ?i64 {
	trimmed := s.trim_space()
	if trimmed.len == 0 {
		return none
	}
	mut start := 0
	if trimmed[0] == `-` || trimmed[0] == `+` {
		if trimmed.len == 1 {
			return none
		}
		start = 1
	}
	for i in start .. trimmed.len {
		ch := trimmed[i]
		if ch < `0` || ch > `9` {
			return none
		}
	}
	return trimmed.i64()
}

// parse_window_state parses a key=value window-state document, clamping values
// and ignoring corrupt or unknown lines without failing.
pub fn parse_window_state(raw string) SavedWindowState {
	mut state := SavedWindowState{}
	mut has_w := false
	mut has_h := false
	mut has_x := false
	mut has_y := false
	for line in raw.split_into_lines() {
		trimmed := line.trim_space()
		if trimmed.len == 0 || trimmed.starts_with('#') {
			continue
		}
		eq := trimmed.index('=') or { continue }
		key := trimmed[..eq].trim_space()
		val := trimmed[eq + 1..].trim_space()
		match key {
			'width' {
				if n := parse_strict_i64(val) {
					if n > 0 {
						state.width = clamp_window_dim(n)
						has_w = true
					}
				}
			}
			'height' {
				if n := parse_strict_i64(val) {
					if n > 0 {
						state.height = clamp_window_dim(n)
						has_h = true
					}
				}
			}
			'x' {
				if n := parse_strict_i64(val) {
					state.x = clamp_window_pos(n)
					has_x = true
				}
			}
			'y' {
				if n := parse_strict_i64(val) {
					state.y = clamp_window_pos(n)
					has_y = true
				}
			}
			'maximized' {
				match val.to_lower() {
					'true', '1' { state.maximized = true }
					'false', '0' { state.maximized = false }
					else {}
				}
			}
			else {}
		}
	}
	state.has_size = has_w && has_h
	state.has_position = has_x && has_y
	if !state.has_size {
		state.width = 0
		state.height = 0
	}
	if !state.has_position {
		state.x = 0
		state.y = 0
	}
	return state
}

// format_window_state encodes window geometry in human-readable key=value form.
pub fn format_window_state(state SavedWindowState) string {
	mut lines := []string{cap: 5}
	if state.has_size && state.width > 0 && state.height > 0 {
		lines << 'width=${clamp_window_dim(i64(state.width))}'
		lines << 'height=${clamp_window_dim(i64(state.height))}'
	}
	if state.has_position {
		lines << 'x=${clamp_window_pos(i64(state.x))}'
		lines << 'y=${clamp_window_pos(i64(state.y))}'
	}
	lines << 'maximized=${state.maximized}'
	return lines.join('\n') + '\n'
}

// load_window_state_from_path reads and parses saved window state, returning an
// empty state when the file is missing, oversized, or unreadable.
pub fn load_window_state_from_path(path string) SavedWindowState {
	if path.len == 0 || !os.is_file(path) {
		return SavedWindowState{}
	}
	if os.file_size(path) > u64(window_state_max_file_bytes) {
		return SavedWindowState{}
	}
	raw := os.read_file(path) or { return SavedWindowState{} }
	return parse_window_state(raw)
}

// load_window_state reads saved window state from the default platform path.
pub fn load_window_state() SavedWindowState {
	return load_window_state_from_path(window_state_path())
}

// save_window_state_to_path atomically persists window state with restrictive
// directory and file permissions on Unix.
pub fn save_window_state_to_path(path string, state SavedWindowState) ! {
	if path.len == 0 {
		return error('window state path is empty')
	}
	if !state.has_size && !state.has_position {
		return
	}
	dir := os.dir(path)
	if dir.len > 0 && !os.is_dir(dir) {
		os.mkdir_all(dir)!
	}
	$if !windows {
		if dir.len > 0 {
			os.chmod(dir, 0o700) or {}
		}
	}
	tmp_path := os.join_path(dir, '.window-state.${os.getpid()}.tmp')
	content := format_window_state(state)
	os.write_file(tmp_path, content) or { return err }
	$if !windows {
		os.chmod(tmp_path, 0o600) or {}
	}
	os.mv(tmp_path, path) or {
		$if windows {
			os.rm(path) or {}
			os.mv(tmp_path, path) or {
				os.rm(tmp_path) or {}
				return err
			}
		} $else {
			os.rm(tmp_path) or {}
			return err
		}
	}
}

// save_window_state atomically persists window state to the default platform path.
pub fn save_window_state(state SavedWindowState) ! {
	save_window_state_to_path(window_state_path(), state)!
}

// resolve_startup_geometry merges config overrides and persisted window state.
// Explicit config/CLI dimensions and coordinates always take precedence over
// saved geometry.
pub fn resolve_startup_geometry(cfg &configpkg.Config, saved SavedWindowState, default_w u32, default_h u32, allow_position bool, platform_default_restore bool) ResolvedWindowGeometry {
	restore := should_restore_window_state(cfg.window_save_state, platform_default_restore)
	has_explicit_size := cfg.window_width > 0 && cfg.window_height > 0
	mut width := default_w
	mut height := default_h
	mut from_saved := false
	if !has_explicit_size && restore && saved.has_size && saved.width > 0 && saved.height > 0 {
		width = clamp_window_dim(i64(saved.width))
		height = clamp_window_dim(i64(saved.height))
		from_saved = true
	}

	mut x := i32(0)
	mut y := i32(0)
	mut has_position := false
	if allow_position {
		has_explicit_pos := cfg.window_position_x != none || cfg.window_position_y != none
		if has_explicit_pos {
			if px := cfg.window_position_x {
				if py := cfg.window_position_y {
					x = clamp_window_pos(i64(px))
					y = clamp_window_pos(i64(py))
					has_position = true
				}
			}
		} else if restore && saved.has_position {
			x = clamp_window_pos(i64(saved.x))
			y = clamp_window_pos(i64(saved.y))
			has_position = true
		}
	}

	maximized := if cfg.maximize {
		true
	} else if restore {
		saved.maximized
	} else {
		false
	}
	return ResolvedWindowGeometry{
		width:        width
		height:       height
		x:            x
		y:            y
		has_position: has_position
		maximized:    maximized
		from_saved:   from_saved
	}
}
