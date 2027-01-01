module pty

fn test_detect_conpty_capabilities_windows_10_legacy() {
	caps := detect_conpty_capabilities(17763, '')
	assert !caps.supports_inherit_cursor
	assert !caps.supports_passthrough
	assert caps.preferred_flags == 0
	assert conpty_flag_fallbacks(caps.preferred_flags) == [u32(0)]
}

fn test_detect_conpty_capabilities_windows_10_1903() {
	caps := detect_conpty_capabilities(18362, '')
	assert caps.supports_inherit_cursor
	assert !caps.supports_passthrough
	assert caps.preferred_flags == pseudoconsole_inherit_cursor
	assert conpty_flag_fallbacks(caps.preferred_flags) == [
		pseudoconsole_inherit_cursor,
		u32(0),
	]
}

fn test_detect_conpty_capabilities_windows_11_passthrough() {
	caps := detect_conpty_capabilities(22631, '')
	assert caps.supports_inherit_cursor
	assert caps.supports_passthrough
	assert caps.preferred_flags == (pseudoconsole_inherit_cursor | pseudoconsole_passthrough_mode)
	assert conpty_flag_fallbacks(caps.preferred_flags) == [
		pseudoconsole_inherit_cursor | pseudoconsole_passthrough_mode,
		pseudoconsole_inherit_cursor,
		u32(0),
	]
}

fn test_detect_conpty_capabilities_env_override() {
	disabled := detect_conpty_capabilities(22631, '0')
	assert disabled.supports_inherit_cursor
	assert !disabled.supports_passthrough
	assert disabled.preferred_flags == pseudoconsole_inherit_cursor

	forced := detect_conpty_capabilities(19045, 'true')
	assert forced.supports_inherit_cursor
	assert forced.supports_passthrough
	assert forced.preferred_flags == (pseudoconsole_inherit_cursor | pseudoconsole_passthrough_mode)
}
