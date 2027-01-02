module simd

// DecodeResult reports how many source bytes were consumed and how many
// Unicode codepoints were written.
pub struct DecodeResult {
pub:
	consumed uint
	decoded  uint
}

@[inline; noalloc]
fn utf8_continuation(value u8) bool {
	return value & 0xc0 == 0x80
}

// scan_ascii_printable_len_scalar is the pure-V scalar implementation of
// scan_ascii_printable_len for fallback and SIMD-vs-scalar parity verification.
@[direct_array_access; inline; noalloc]
pub fn scan_ascii_printable_len_scalar(input []u8) int {
	if input.len == 0 {
		return 0
	}
	mut i := 0
	for i < input.len {
		b := input[i]
		if b < 0x20 || b > 0x7e {
			return i
		}
		i++
	}
	return input.len
}

// scan_ascii_printable_len returns the count of leading printable ASCII bytes
// (0x20..0x7E) using inline SIMD bitmask scanning when available.
@[direct_array_access; inline; noalloc]
pub fn scan_ascii_printable_len(input []u8) int {
	if input.len == 0 {
		return 0
	}
	$if !js && !wasm32 && !no_simd ? {
		return int(C.witty_simd_scan_ascii_printable(input.data, uint(input.len)))
	}
	return scan_ascii_printable_len_scalar(input)
}

// scan_ascii_0x20_0x7f_len_scalar is the pure-V scalar implementation of
// scan_ascii_0x20_0x7f_len for fallback and SIMD-vs-scalar parity verification.
@[direct_array_access; inline; noalloc]
pub fn scan_ascii_0x20_0x7f_len_scalar(input []u8) int {
	if input.len == 0 {
		return 0
	}
	mut i := 0
	for i < input.len {
		b := input[i]
		if b < 0x20 || b >= 0x80 {
			return i
		}
		i++
	}
	return input.len
}

// scan_ascii_0x20_0x7f_len returns the count of leading 7-bit non-C0 bytes
// (0x20..0x7F), safe for bulk OSC/APC payload scanning without C0/C1/UTF-8 bytes.
@[direct_array_access; inline; noalloc]
pub fn scan_ascii_0x20_0x7f_len(input []u8) int {
	if input.len == 0 {
		return 0
	}
	$if !js && !wasm32 && !no_simd ? {
		return int(C.witty_simd_scan_ascii_0x20_0x7f(input.data, uint(input.len)))
	}
	return scan_ascii_0x20_0x7f_len_scalar(input)
}

@[inline; noalloc]
fn utf8_valid_second_byte(b0 u8, b1 u8) bool {
	if b0 == 0xe0 {
		return b1 >= 0xa0 && b1 <= 0xbf
	}
	if b0 == 0xed {
		return b1 >= 0x80 && b1 <= 0x9f
	}
	if b0 == 0xf0 {
		return b1 >= 0x90 && b1 <= 0xbf
	}
	if b0 == 0xf4 {
		return b1 >= 0x80 && b1 <= 0x8f
	}
	return utf8_continuation(b1)
}

@[direct_array_access; inline; noalloc]
fn utf8_maximal_subpart_len(input []u8, pos int, end int) int {
	rem := end - pos
	b0 := input[pos]
	if b0 >= 0xc2 && b0 <= 0xdf {
		return 1
	}
	if b0 >= 0xe0 && b0 <= 0xef {
		if rem < 2 || !utf8_valid_second_byte(b0, input[pos + 1]) {
			return 1
		}
		if rem < 3 || !utf8_continuation(input[pos + 2]) {
			return 2
		}
		return 1
	}
	if b0 >= 0xf0 && b0 <= 0xf4 {
		if rem < 2 || !utf8_valid_second_byte(b0, input[pos + 1]) {
			return 1
		}
		if rem < 3 || !utf8_continuation(input[pos + 2]) {
			return 2
		}
		if rem < 4 || !utf8_continuation(input[pos + 3]) {
			return 3
		}
		return 1
	}
	return 1
}

@[direct_array_access; inline; noalloc]
fn utf8_trim_partial_end(input []u8, start int, end int) int {
	rem := end - start
	if rem >= 1 {
		b0 := input[end - 1]
		if b0 >= 0xc2 && b0 <= 0xf4 {
			return end - 1
		}
	}
	if rem >= 2 {
		b0 := input[end - 2]
		b1 := input[end - 1]
		if b0 >= 0xe0 && b0 <= 0xf4 && utf8_valid_second_byte(b0, b1) {
			return end - 2
		}
	}
	if rem >= 3 {
		b0 := input[end - 3]
		b1 := input[end - 2]
		b2 := input[end - 1]
		if b0 >= 0xf0 && b0 <= 0xf4 && utf8_valid_second_byte(b0, b1)
			&& utf8_continuation(b2) {
			return end - 3
		}
	}
	return end
}

// utf8_decode_until_control_seq decodes UTF-8 until the first ESC byte. It
// preserves Unicode Standard Table 3-7 semantics: valid incomplete trailing
// prefixes (without ESC) are deferred, malformed input emits U+FFFD for each
// maximal subpart, and an invalid sequence before ESC is consumed up to ESC.
@[direct_array_access]
pub fn utf8_decode_until_control_seq(input []u8, mut output []u32) DecodeResult {
	assert output.len >= input.len
	if input.len == 0 {
		return DecodeResult{}
	}
	$if !js && !wasm32 && !no_simd ? {
		// Short ASCII fast path in V avoids C-FFI and Highway dispatch overhead
		// on small SGR-delimited text runs.
		if input.len < 32 {
			mut p := 0
			for p < input.len {
				b := input[p]
				if b == 0x1b {
					return DecodeResult{
						consumed: uint(p)
						decoded:  uint(p)
					}
				}
				if b >= 0x80 {
					break
				}
				output[p] = u32(b)
				p++
			}
			if p == input.len {
				return DecodeResult{
					consumed: uint(p)
					decoded:  uint(p)
				}
			}
			mut tail_decoded := uint(0)
			tail_consumed := C.ghostty_simd_decode_utf8_until_control_seq(unsafe { &u8(input.data) + p },
				uint(input.len - p), unsafe { &u32(output.data) + p }, &tail_decoded)
			return DecodeResult{
				consumed: uint(p) + tail_consumed
				decoded:  uint(p) + tail_decoded
			}
		}
		mut decoded := uint(0)
		consumed := C.ghostty_simd_decode_utf8_until_control_seq(input.data, uint(input.len),
			output.data, &decoded)
		return DecodeResult{
			consumed: consumed
			decoded:  decoded
		}
	}

	return utf8_decode_until_control_seq_scalar(input, mut output)
}

// utf8_decode_until_control_seq_scalar is the pure-V scalar implementation of
// utf8_decode_until_control_seq for fallback and SIMD-vs-scalar parity verification.
@[direct_array_access]
pub fn utf8_decode_until_control_seq_scalar(input []u8, mut output []u32) DecodeResult {
	assert output.len >= input.len
	if input.len == 0 {
		return DecodeResult{}
	}
	// Scalar fallback: fast single-pass ASCII loop, then UTF-8 decode up to ESC
	// (or trimmed partial UTF-8 tail when no ESC is present).
	mut i := 0
	for i < input.len {
		b := input[i]
		if b == 0x1b {
			return DecodeResult{
				consumed: uint(i)
				decoded:  uint(i)
			}
		}
		if b >= 0x80 {
			break
		}
		output[i] = u32(b)
		i++
	}
	if i == input.len {
		return DecodeResult{
			consumed: uint(i)
			decoded:  uint(i)
		}
	}

	mut end := i
	mut found_esc := false
	for end < input.len {
		if input[end] == 0x1b {
			found_esc = true
			break
		}
		end++
	}
	if !found_esc {
		end = utf8_trim_partial_end(input, i, end)
	}

	mut out_count := i
	mut pos := i
	for pos < end {
		b0 := input[pos]
		if b0 < 0x80 {
			output[out_count] = u32(b0)
			out_count++
			pos++
			continue
		}
		if b0 >= 0xc2 && b0 <= 0xdf {
			if pos + 1 < end && utf8_continuation(input[pos + 1]) {
				output[out_count] = (u32(b0 & 0x1f) << 6) | u32(input[pos + 1] & 0x3f)
				out_count++
				pos += 2
				continue
			}
			output[out_count] = 0xfffd
			out_count++
			pos += utf8_maximal_subpart_len(input, pos, end)
			continue
		}
		if b0 >= 0xe0 && b0 <= 0xef {
			if pos + 2 < end {
				b1 := input[pos + 1]
				b2 := input[pos + 2]
				if utf8_valid_second_byte(b0, b1) && utf8_continuation(b2) {
					output[out_count] = (u32(b0 & 0x0f) << 12) | (u32(b1 & 0x3f) << 6) | u32(b2 & 0x3f)
					out_count++
					pos += 3
					continue
				}
			}
			output[out_count] = 0xfffd
			out_count++
			pos += utf8_maximal_subpart_len(input, pos, end)
			continue
		}
		if b0 >= 0xf0 && b0 <= 0xf4 {
			if pos + 3 < end {
				b1 := input[pos + 1]
				b2 := input[pos + 2]
				b3 := input[pos + 3]
				if utf8_valid_second_byte(b0, b1) && utf8_continuation(b2)
					&& utf8_continuation(b3) {
					output[out_count] = (u32(b0 & 0x07) << 18) | (u32(b1 & 0x3f) << 12) | (u32(b2 & 0x3f) << 6) | u32(b3 & 0x3f)
					out_count++
					pos += 4
					continue
				}
			}
			output[out_count] = 0xfffd
			out_count++
			pos += utf8_maximal_subpart_len(input, pos, end)
			continue
		}
		// Overlong 0xc0..0xc1, invalid >0xf4 lead byte, or bare continuation byte.
		output[out_count] = 0xfffd
		out_count++
		pos++
	}

	return DecodeResult{
		consumed: uint(end)
		decoded:  uint(out_count)
	}
}
