module security

fn test_kitty_non_direct_mediums_blocked_by_default() {
	for medium in [KittyMedium.file, .temporary_file, .shared_memory] {
		if _ := validate_kitty_transmission(KittyTransmissionRequest{
			medium:      medium
			width:       10
			height:      10
			bpp:         3
			payload_len: 300
		}, KittyTransmissionPolicy{}) {
			assert false, 'expected non-direct medium ${medium} to be blocked'
		}
	}
	// Direct medium within bounds passes.
	validate_kitty_transmission(KittyTransmissionRequest{
		medium:      .direct
		width:       100
		height:      100
		bpp:         4
		payload_len: 40000
	}, KittyTransmissionPolicy{})!

	// Explicit opt-in policy permits non-direct when required by trusted config.
	validate_kitty_transmission(KittyTransmissionRequest{
		medium:      .file
		width:       10
		height:      10
		bpp:         3
		payload_len: 300
	}, KittyTransmissionPolicy{ allow_non_direct: true })!
}

fn test_kitty_dimension_and_overflow_caps() {
	if _ := validate_kitty_transmission(KittyTransmissionRequest{
		medium:      .direct
		width:       10001
		height:      10
		bpp:         4
		payload_len: 100
	}, KittyTransmissionPolicy{}) {
		assert false, 'expected oversized width rejection'
	}
	// 10000 * 10000 * 4 = 400 MB exceeds default 64 MiB byte cap.
	if _ := validate_kitty_transmission(KittyTransmissionRequest{
		medium:      .direct
		width:       10000
		height:      10000
		bpp:         4
		payload_len: 1024
	}, KittyTransmissionPolicy{}) {
		assert false, 'expected decoded byte cap rejection'
	}
}

fn test_osc_apc_and_sixel_bounds() {
	validate_osc_payload(default_osc_normal_bytes, false)!
	if _ := validate_osc_payload(default_osc_normal_bytes + 1, false) {
		assert false, 'normal OSC above cap must fail'
	}
	validate_osc_payload(max_osc_clipboard_bytes, true)!
	if _ := validate_osc_payload(max_osc_clipboard_bytes + 1, true) {
		assert false, 'clipboard OSC above cap must fail'
	}
	validate_apc_payload(max_apc_payload_bytes)!
	if _ := validate_apc_payload(max_apc_payload_bytes + 1) {
		assert false, 'APC above cap must fail'
	}
	validate_sixel_dimensions(800, 600, 1024)!
	if _ := validate_sixel_dimensions(0, 100, 10) {
		assert false, 'zero Sixel dimension must fail'
	}
	if _ := validate_sixel_dimensions(5000, 100, 10) {
		assert false, 'oversized Sixel dimension must fail'
	}
}

fn test_agent_and_mcp_resource_caps() {
	limits := AgentResourceLimits{}
	validate_agent_snapshot_request(1000, 50, 64 * 1024, limits)!
	validate_agent_snapshot_request(max_agent_scrollback_lines, max_agent_blocks,
		max_agent_snapshot_bytes, limits)!

	if _ := validate_agent_snapshot_request(max_agent_scrollback_lines + 1, 10, 1024, limits) {
		assert false, 'oversized scrollback lines must fail'
	}
	if _ := validate_agent_snapshot_request(100, max_agent_blocks + 1, 1024, limits) {
		assert false, 'oversized block count must fail'
	}
	if _ := validate_agent_snapshot_request(100, -1, 1024, limits) {
		assert false, 'negative block count must fail'
	}
	if _ := validate_agent_snapshot_request(100, 10, max_agent_snapshot_bytes + 1, limits) {
		assert false, 'oversized snapshot bytes must fail'
	}

	validate_mcp_payload('session/snapshot', 4096, limits)!
	if _ := validate_mcp_payload('', 128, limits) {
		assert false, 'empty MCP method must fail'
	}
	if _ := validate_mcp_payload('bad\x00method', 128, limits) {
		assert false, 'NUL MCP method must fail'
	}
	if _ := validate_mcp_payload('session/snapshot', 0, limits) {
		assert false, 'empty MCP payload must fail'
	}
	if _ := validate_mcp_payload('session/snapshot', max_mcp_ipc_payload_bytes + 1, limits) {
		assert false, 'oversized MCP payload must fail'
	}
}

fn test_kitty_verified_mediums_hardening_and_constant_time_equal() {
	assert kitty_medium_from_code(`F`)! == .verified_file
	assert kitty_medium_from_code(`T`)! == .verified_temporary_file
	assert kitty_medium_from_code(`S`)! == .verified_shared_memory

	// Hardening rejects unverified mediums with EPERM while allowing direct
	// and verified mediums.
	for medium in [KittyMedium.file, .temporary_file, .shared_memory] {
		validate_kitty_transmission(KittyTransmissionRequest{
			medium:      medium
			width:       1
			height:      1
			bpp:         3
			payload_len: 3
		}, KittyTransmissionPolicy{ harden_graphics: true }) or {
			assert err.msg().contains('EPERM')
			continue
		}
		assert false, 'expected EPERM for unverified medium ${medium} under harden_graphics'
	}
	for medium in [KittyMedium.direct, .verified_file, .verified_temporary_file, .verified_shared_memory] {
		validate_kitty_transmission(KittyTransmissionRequest{
			medium:      medium
			width:       4
			height:      4
			bpp:         4
			payload_len: 64
		}, KittyTransmissionPolicy{ harden_graphics: true })!
	}

	assert constant_time_equal([]u8{}, []u8{})
	assert constant_time_equal([u8(1), 2, 3, 4], [u8(1), 2, 3, 4])
	assert !constant_time_equal([u8(1), 2, 3, 4], [u8(0), 2, 3, 4])
	assert !constant_time_equal([u8(1), 2, 3, 4], [u8(1), 2, 3, 5])
	assert !constant_time_equal([u8(1), 2, 3], [u8(1), 2, 3, 4])
}
