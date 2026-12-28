module simd

import unicode

// codepoint_width returns the display column width of a Unicode codepoint
// without per-codepoint FFI overhead, matching unicode.get(cp).width() across
// all 0..0x10FFFF codepoints.
@[inline]
pub fn codepoint_width(cp u32) i8 {
	if cp >= 0x20 && cp <= 0x7e {
		return 1
	}
	if cp <= 0x9f {
		return 0
	}
	if cp <= 0x2ff {
		return 1
	}
	if cp > 0x1fffff {
		return 1
	}
	return i8(unicode.get(cp).width())
}
