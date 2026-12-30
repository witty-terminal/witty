module font

// DirectWrite rendering and DPI scaling helpers shared between the Windows
// DirectWrite backend and cross-platform unit tests.

pub enum DWriteRenderingMode as u8 {
	default                     = 0
	aliased                     = 1
	grayscale                   = 2
	cleartype_natural           = 4
	cleartype_natural_symmetric = 5
}

pub struct DWriteFontMetrics {
pub:
	ascent_px      f64
	descent_px     f64
	line_gap_px    f64
	cell_width_px  f64
	cell_height_px f64
	dpi_scale      f64
}

pub const dwrite_default_dpi = f64(96.0)

// dwrite_scale_points_to_px converts CSS/typographic points (72 pt/in) to
// physical device pixels at the given Windows monitor DPI scale factor
// (1.0 = 100%, 1.25 = 125%, 1.5 = 150%, 2.0 = 200%).
pub fn dwrite_scale_points_to_px(points f64, dpi_scale f64) f64 {
	effective_scale := if dpi_scale > 0.0 { dpi_scale } else { 1.0 }
	return points * (dwrite_default_dpi / 72.0) * effective_scale
}

// dwrite_select_rendering_mode picks symmetric ClearType at standard DPIs and
// grayscale antialiasing when subpixel rendering is disabled or at >= 200% DPI.
pub fn dwrite_select_rendering_mode(dpi_scale f64, subpixel bool) DWriteRenderingMode {
	if !subpixel || dpi_scale >= 2.0 {
		return .grayscale
	}
	return .cleartype_natural_symmetric
}

// dwrite_cleartype_to_coverage collapses DirectWrite RGB ClearType coverage
// triples (3 bytes per pixel) into 1-byte grayscale alpha values.
pub fn dwrite_cleartype_to_coverage(rgb_alpha []u8) []u8 {
	pixels := rgb_alpha.len / 3
	mut out := []u8{len: pixels}
	for i in 0 .. pixels {
		base := i * 3
		// Weighted luminance approximation matching DirectWrite natural blending.
		r := u32(rgb_alpha[base])
		g := u32(rgb_alpha[base + 1])
		b := u32(rgb_alpha[base + 2])
		out[i] = u8((r * 77 + g * 150 + b * 29 + 128) >> 8)
	}
	return out
}

// dwrite_preferred_fallback_families returns ordered Windows system fallback
// font families for emoji, CJK, Indic, and symbol codepoints.
pub fn dwrite_preferred_fallback_families(cp u32) []string {
	if (cp >= 0x1F300 && cp <= 0x1FAFF) || (cp >= 0x2600 && cp <= 0x27BF) {
		return ['Segoe UI Emoji', 'Segoe UI Symbol']
	}
	if (cp >= 0x4E00 && cp <= 0x9FFF) || (cp >= 0x3400 && cp <= 0x4DBF) {
		return ['Yu Gothic UI', 'Microsoft YaHei UI', 'Malgun Gothic', 'SimSun']
	}
	if cp >= 0xAC00 && cp <= 0xD7AF {
		return ['Malgun Gothic', 'Microsoft YaHei UI']
	}
	if cp >= 0x3040 && cp <= 0x30FF {
		return ['Yu Gothic UI', 'Meiryo UI', 'MS Gothic']
	}
	if cp >= 0x0900 && cp <= 0x0DFF {
		return ['Nirmala UI', 'Segoe UI']
	}
	if (cp >= 0xE000 && cp <= 0xF8FF) || (cp >= 0x2500 && cp <= 0x259F) {
		return ['Cascadia Mono', 'Consolas', 'Segoe UI Symbol']
	}
	return ['Cascadia Mono', 'Consolas', 'Courier New']
}

// dwrite_normalize_family_match matches a requested family name
// case-insensitively against discovered DirectWrite system families.
pub fn dwrite_normalize_family_match(requested string, candidates []string) ?string {
	target := requested.trim_space().to_lower()
	if target.len == 0 {
		return none
	}
	for candidate in candidates {
		if candidate.trim_space().to_lower() == target {
			return candidate
		}
	}
	return none
}
