module security

pub const max_kitty_image_dimension = u32(10000)
pub const max_kitty_image_pixels = u64(100_000_000)
pub const default_max_kitty_image_bytes = uint(64 * 1024 * 1024)
pub const hard_max_kitty_image_bytes = uint(400 * 1024 * 1024)

pub const default_osc_normal_bytes = uint(2048)
pub const max_osc_dnd_bytes = uint(8192)
pub const max_osc_clipboard_bytes = uint(2 * 1024 * 1024)
pub const max_apc_payload_bytes = uint(16 * 1024 * 1024)

pub const max_sixel_width = u32(4096)
pub const max_sixel_height = u32(4096)
pub const max_sixel_bytes = uint(64 * 1024 * 1024)

pub const max_agent_snapshot_bytes = uint(4 * 1024 * 1024)
pub const max_agent_scrollback_lines = u32(50_000)
pub const max_agent_blocks = int(500)
pub const max_mcp_ipc_payload_bytes = uint(1 * 1024 * 1024)
pub const max_mcp_tool_name_len = 128

pub struct AgentResourceLimits {
pub:
	max_snapshot_bytes    uint = max_agent_snapshot_bytes
	max_scrollback_lines  u32  = max_agent_scrollback_lines
	max_blocks            int  = max_agent_blocks
	max_ipc_payload_bytes uint = max_mcp_ipc_payload_bytes
}

// validate_agent_snapshot_request enforces bounded scrollback line counts,
// command block counts, and snapshot payload bytes for --agent, session, and
// MCP queries.
pub fn validate_agent_snapshot_request(scrollback_lines u32, block_count int, payload_bytes uint, limits AgentResourceLimits) ! {
	line_cap := if limits.max_scrollback_lines > 0 && limits.max_scrollback_lines <= max_agent_scrollback_lines {
		limits.max_scrollback_lines
	} else {
		max_agent_scrollback_lines
	}
	if scrollback_lines > line_cap {
		return error('agent scrollback lines ${scrollback_lines} exceeds cap ${line_cap}')
	}
	block_cap := if limits.max_blocks > 0 && limits.max_blocks <= max_agent_blocks {
		limits.max_blocks
	} else {
		max_agent_blocks
	}
	if block_count < 0 || block_count > block_cap {
		return error('agent block count ${block_count} exceeds cap ${block_cap}')
	}
	byte_cap := if limits.max_snapshot_bytes > 0 && limits.max_snapshot_bytes <= max_agent_snapshot_bytes {
		limits.max_snapshot_bytes
	} else {
		max_agent_snapshot_bytes
	}
	if payload_bytes > byte_cap {
		return error('agent snapshot payload ${payload_bytes} exceeds cap ${byte_cap}')
	}
}

// validate_mcp_payload enforces bounded IPC / JSON-RPC method names and
// payload byte caps for headless session and MCP transport endpoints.
pub fn validate_mcp_payload(method string, payload_bytes uint, limits AgentResourceLimits) ! {
	if method.len == 0 || method.len > max_mcp_tool_name_len {
		return error('invalid MCP method name length')
	}
	for ch in method.bytes() {
		if ch == 0 || ch < 0x20 || ch == 0x7f {
			return error('MCP method name contains control byte')
		}
	}
	byte_cap := if limits.max_ipc_payload_bytes > 0 && limits.max_ipc_payload_bytes <= max_mcp_ipc_payload_bytes {
		limits.max_ipc_payload_bytes
	} else {
		max_mcp_ipc_payload_bytes
	}
	if payload_bytes == 0 || payload_bytes > byte_cap {
		return error('MCP IPC payload size ${payload_bytes} out of bounds (1..${byte_cap})')
	}
}

pub enum KittyMedium as u8 {
	direct
	file
	temporary_file
	shared_memory
	verified_file
	verified_temporary_file
	verified_shared_memory
}

pub fn kitty_medium_from_code(code u8) !KittyMedium {
	return match code {
		`d` { .direct }
		`f` { .file }
		`t` { .temporary_file }
		`s` { .shared_memory }
		`F` { .verified_file }
		`T` { .verified_temporary_file }
		`S` { .verified_shared_memory }
		else { return error('unknown Kitty transmission medium') }
	}
}

pub fn (m KittyMedium) is_verified_non_direct() bool {
	return m == .verified_file || m == .verified_temporary_file || m == .verified_shared_memory
}

pub fn (m KittyMedium) is_unverified_non_direct() bool {
	return m == .file || m == .temporary_file || m == .shared_memory
}

// constant_time_equal compares two byte slices without short-circuiting on the
// first differing byte.
pub fn constant_time_equal(a []u8, b []u8) bool {
	if a.len != b.len {
		return false
	}
	mut diff := u8(0)
	for i in 0 .. a.len {
		diff |= a[i] ^ b[i]
	}
	return diff == 0
}

pub struct KittyTransmissionPolicy {
pub:
	allow_non_direct  bool
	allow_verified    bool = true
	harden_graphics   bool
	max_width         u32  = max_kitty_image_dimension
	max_height        u32  = max_kitty_image_dimension
	max_pixels        u64  = max_kitty_image_pixels
	max_payload_bytes uint = default_max_kitty_image_bytes
}

pub struct KittyTransmissionRequest {
pub:
	medium      KittyMedium = .direct
	width       u32
	height      u32
	bpp         u32 = 4
	payload_len uint
	is_png      bool
}

// validate_kitty_transmission enforces default-deny for unverified non-direct
// Kitty graphics mediums (t=f, t=t, t=s), rejects them with EPERM when
// harden_graphics is enabled, allows verified mediums (t=F, t=T, t=S) by
// default, and caps pixel dimensions and byte sizes without integer overflow.
pub fn validate_kitty_transmission(req KittyTransmissionRequest, policy KittyTransmissionPolicy) ! {
	if req.medium.is_unverified_non_direct() {
		if policy.harden_graphics {
			return error('EPERM: unverified graphics transmission medium is disabled')
		}
		if !policy.allow_non_direct {
			return error('unsupported medium: non-direct Kitty transmission is disabled by default')
		}
	} else if req.medium.is_verified_non_direct() {
		if !policy.allow_verified && !policy.allow_non_direct {
			return error('unsupported medium: verified Kitty transmission is disabled')
		}
	}
	if req.width > policy.max_width || req.height > policy.max_height {
		return error('dimensions too large: exceeds ${policy.max_width}x${policy.max_height}')
	}
	pixels := u64(req.width) * u64(req.height)
	if pixels > policy.max_pixels {
		return error('dimensions too large: pixel count ${pixels} exceeds ${policy.max_pixels}')
	}
	byte_cap := if policy.max_payload_bytes > 0 && policy.max_payload_bytes <= hard_max_kitty_image_bytes {
		policy.max_payload_bytes
	} else {
		default_max_kitty_image_bytes
	}
	if req.payload_len > byte_cap {
		return error('image payload too large: ${req.payload_len} exceeds ${byte_cap}')
	}
	if !req.is_png && req.width > 0 && req.height > 0 {
		if req.bpp == 0 || req.bpp > 4 {
			return error('unsupported pixel depth')
		}
		if pixels > u64(byte_cap) / u64(req.bpp) {
			return error('decoded image size exceeds maximum byte cap (${byte_cap})')
		}
	}
}

pub fn validate_osc_payload(payload_len uint, is_clipboard bool) ! {
	limit := if is_clipboard { max_osc_clipboard_bytes } else { default_osc_normal_bytes }
	if payload_len > limit {
		return error('OSC payload exceeds limit (${payload_len} > ${limit})')
	}
}

pub fn validate_apc_payload(payload_len uint) ! {
	if payload_len > max_apc_payload_bytes {
		return error('APC payload exceeds limit (${payload_len} > ${max_apc_payload_bytes})')
	}
}

pub fn validate_sixel_dimensions(width u32, height u32, data_len uint) ! {
	if width == 0 || height == 0 {
		return error('Sixel dimensions must be non-zero')
	}
	if width > max_sixel_width || height > max_sixel_height {
		return error('Sixel dimensions exceed ${max_sixel_width}x${max_sixel_height}')
	}
	if data_len > max_sixel_bytes {
		return error('Sixel payload exceeds ${max_sixel_bytes} bytes')
	}
	pixels := u64(width) * u64(height)
	if pixels > u64(max_sixel_bytes) / 4 {
		return error('Sixel framebuffer exceeds ${max_sixel_bytes} bytes')
	}
}
