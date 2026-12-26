module simd

import unicode

// codepoint_width is the scalar fallback from Ghostty's
// src/simd/codepoint_width.zig. Witty does not link the optional Highway C++
// backend, so the pinned source selects this exact uucode table path.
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
	$if !js && !wasm32 && !no_simd ? {
		return C.ghostty_simd_codepoint_width(cp)
	}
	if cp > 0x1fffff {
		return 1
	}
	return i8(unicode.get(cp).width())
}
