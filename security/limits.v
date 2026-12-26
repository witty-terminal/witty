module security

pub const max_kitty_image_dimension = u32(10000)
pub const max_kitty_image_pixels = u64(100_000_000)
pub const default_max_kitty_image_bytes = uint(64 * 1024 * 1024)
pub const hard_max_kitty_image_bytes = uint(400 * 1024 * 1024)

pub const default_osc_normal_bytes = uint(2048)
pub const max_osc_clipboard_bytes = uint(2 * 1024 * 1024)
pub const max_apc_payload_bytes = uint(16 * 1024 * 1024)

pub const max_sixel_width = u32(4096)
pub const max_sixel_height = u32(4096)
pub const max_sixel_bytes = uint(64 * 1024 * 1024)

pub enum KittyMedium as u8 {
	direct
	file
	temporary_file
	shared_memory
}

pub fn kitty_medium_from_code(code u8) !KittyMedium {
	return match code {
		`d` { .direct }
		`f` { .file }
		`t` { .temporary_file }
		`s` { .shared_memory }
		else { return error('unknown Kitty transmission medium') }
	}
}

pub struct KittyTransmissionPolicy {
pub:
	allow_non_direct  bool
	max_width         u32   = max_kitty_image_dimension
	max_height        u32   = max_kitty_image_dimension
	max_pixels        u64   = max_kitty_image_pixels
	max_payload_bytes uint  = default_max_kitty_image_bytes
}

pub struct KittyTransmissionRequest {
pub:
	medium      KittyMedium = .direct
	width       u32
	height      u32
	bpp         u32  = 4
	payload_len uint
	is_png      bool
}

// validate_kitty_transmission enforces default-deny for non-direct Kitty
// graphics mediums (t=f, t=t, t=s) and caps pixel dimensions and byte sizes
// without integer overflow.
pub fn validate_kitty_transmission(req KittyTransmissionRequest, policy KittyTransmissionPolicy) ! {
	if req.medium != .direct && !policy.allow_non_direct {
		return error('unsupported medium: non-direct Kitty transmission is disabled by default')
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
