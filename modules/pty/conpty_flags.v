module pty

// Windows ConPTY creation flags.
// PSEUDOCONSOLE_PASSTHROUGH_MODE passes modern VT sequences (Kitty keyboard,
// truecolor, hyperlinks, synchronized output) through ConPTY without lossy
// console translation on Windows 11 builds that support it.
pub const pseudoconsole_inherit_cursor = u32(1)
pub const pseudoconsole_resize_quirk = u32(2)
pub const pseudoconsole_win32_input_mode = u32(4)
pub const pseudoconsole_passthrough_mode = u32(8)

pub const conpty_inherit_cursor_min_build = u32(18362)
pub const conpty_passthrough_min_build = u32(22000)

pub struct ConPtyCapabilities {
pub:
	build_number            u32
	supports_inherit_cursor bool
	supports_passthrough    bool
	preferred_flags         u32
}

// detect_conpty_capabilities computes preferred CreatePseudoConsole flags for
// a Windows OS build number and optional WITTY_CONPTY_PASSTHROUGH override
// ("0"/"false"/"off" disables passthrough, "1"/"true"/"on" forces probing it).
pub fn detect_conpty_capabilities(build_number u32, env_override string) ConPtyCapabilities {
	inherit_cursor := build_number >= conpty_inherit_cursor_min_build
	override_norm := env_override.trim_space().to_lower()
	passthrough := match override_norm {
		'0', 'false', 'off', 'no' { false }
		'1', 'true', 'on', 'yes' { true }
		else { build_number >= conpty_passthrough_min_build }
	}
	mut flags := u32(0)
	if inherit_cursor {
		flags |= pseudoconsole_inherit_cursor
	}
	if passthrough {
		flags |= pseudoconsole_passthrough_mode
	}
	return ConPtyCapabilities{
		build_number:            build_number
		supports_inherit_cursor: inherit_cursor
		supports_passthrough:    passthrough
		preferred_flags:         flags
	}
}

// conpty_flag_fallbacks returns deduplicated CreatePseudoConsole flag attempts
// ordered from most capable to legacy default (0).
pub fn conpty_flag_fallbacks(preferred u32) []u32 {
	mut attempts := []u32{cap: 3}
	attempts << preferred
	without_passthrough := preferred & ~pseudoconsole_passthrough_mode
	if without_passthrough !in attempts {
		attempts << without_passthrough
	}
	if u32(0) !in attempts {
		attempts << u32(0)
	}
	return attempts
}
