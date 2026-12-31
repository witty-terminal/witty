module simd

import unicode

fn ref_is_cont(b u8) bool {
	return b & 0xc0 == 0x80
}

fn ref_valid_second_byte(b0 u8, b1 u8) bool {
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
	return ref_is_cont(b1)
}

fn ref_maximal_subpart_len(input []u8, pos int, end int) int {
	rem := end - pos
	b0 := input[pos]
	if b0 >= 0xc2 && b0 <= 0xdf {
		return 1
	}
	if b0 >= 0xe0 && b0 <= 0xef {
		if rem < 2 || !ref_valid_second_byte(b0, input[pos + 1]) {
			return 1
		}
		if rem < 3 || !ref_is_cont(input[pos + 2]) {
			return 2
		}
		return 1
	}
	if b0 >= 0xf0 && b0 <= 0xf4 {
		if rem < 2 || !ref_valid_second_byte(b0, input[pos + 1]) {
			return 1
		}
		if rem < 3 || !ref_is_cont(input[pos + 2]) {
			return 2
		}
		if rem < 4 || !ref_is_cont(input[pos + 3]) {
			return 3
		}
		return 1
	}
	return 1
}

fn ref_utf8_decode_until_control_seq(input []u8) (DecodeResult, []u32) {
	mut out := []u32{cap: input.len}
	mut end := 0
	mut found_esc := false
	for end < input.len {
		if input[end] == 0x1b {
			found_esc = true
			break
		}
		end++
	}
	if !found_esc {
		if end >= 1 && input[end - 1] >= 0xc2 && input[end - 1] <= 0xf4 {
			end -= 1
		} else if end >= 2 && input[end - 2] >= 0xe0 && input[end - 2] <= 0xf4
			&& ref_valid_second_byte(input[end - 2], input[end - 1]) {
			end -= 2
		} else if end >= 3 && input[end - 3] >= 0xf0 && input[end - 3] <= 0xf4
			&& ref_valid_second_byte(input[end - 3], input[end - 2])
			&& ref_is_cont(input[end - 1]) {
			end -= 3
		}
	}

	mut pos := 0
	for pos < end {
		b0 := input[pos]
		if b0 < 0x80 {
			out << u32(b0)
			pos++
			continue
		}
		if b0 >= 0xc2 && b0 <= 0xdf {
			if pos + 1 < end && ref_is_cont(input[pos + 1]) {
				out << (u32(b0 & 0x1f) << 6) | u32(input[pos + 1] & 0x3f)
				pos += 2
				continue
			}
			out << 0xfffd
			pos += ref_maximal_subpart_len(input, pos, end)
			continue
		}
		if b0 >= 0xe0 && b0 <= 0xef {
			if pos + 2 < end {
				b1 := input[pos + 1]
				b2 := input[pos + 2]
				if ref_valid_second_byte(b0, b1) && ref_is_cont(b2) {
					out << (u32(b0 & 0x0f) << 12) | (u32(b1 & 0x3f) << 6) | u32(b2 & 0x3f)
					pos += 3
					continue
				}
			}
			out << 0xfffd
			pos += ref_maximal_subpart_len(input, pos, end)
			continue
		}
		if b0 >= 0xf0 && b0 <= 0xf4 {
			if pos + 3 < end {
				b1 := input[pos + 1]
				b2 := input[pos + 2]
				b3 := input[pos + 3]
				if ref_valid_second_byte(b0, b1) && ref_is_cont(b2) && ref_is_cont(b3) {
					out << (u32(b0 & 0x07) << 18) | (u32(b1 & 0x3f) << 12) | (u32(b2 & 0x3f) << 6) | u32(b3 & 0x3f)
					pos += 4
					continue
				}
			}
			out << 0xfffd
			pos += ref_maximal_subpart_len(input, pos, end)
			continue
		}
		out << 0xfffd
		pos++
	}
	return DecodeResult{
		consumed: uint(end)
		decoded:  uint(out.len)
	}, out
}

fn diff_prng_next(state u64) u64 {
	mut x := state
	x ^= x << 13
	x ^= x >> 7
	x ^= x << 17
	return x
}

fn test_vt_decode_differential_vector_boundaries_and_edge_cases() {
	mut out := []u32{len: 8192}

	// Test ASCII runs and ESC placement across vector boundaries (1..260).
	for len in [0, 1, 2, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 128, 129, 257] {
		mut buf := []u8{len: len}
		for i in 0 .. len {
			buf[i] = u8(` ` + (i % 95))
		}
		exp_res, exp_out := ref_utf8_decode_until_control_seq(buf)
		got_res := utf8_decode_until_control_seq(buf, mut out)
		assert got_res == exp_res
		assert out[..int(got_res.decoded)] == exp_out

		if len > 0 {
			for esc_pos in [0, len / 2, len - 1] {
				mut esc_buf := buf.clone()
				esc_buf[esc_pos] = 0x1b
				er, eo := ref_utf8_decode_until_control_seq(esc_buf)
				gr := utf8_decode_until_control_seq(esc_buf, mut out)
				assert gr == er
				assert out[..int(gr.decoded)] == eo
			}
		}
	}

	// Malformed UTF-8, overlongs, surrogates, and incomplete tails before/without ESC.
	edge_cases := [
		[]u8{},
		[u8(0x1b)],
		[u8(0x00), 0x07, 0x0a, 0x0d, 0x7f],
		[u8(`a`), 0xc2],
		[u8(`a`), 0xc2, 0x01],
		[u8(`a`), 0xc2, 0x1b, `[`, `m`],
		[u8(`a`), 0xc0, 0xaf],
		[u8(`a`), 0xc1, 0xbf, `z`],
		[u8(`a`), 0xe0, 0x80, 0x80, `x`],
		[u8(`a`), 0xe0, 0xa0],
		[u8(`a`), 0xed, 0xa0, 0x80],
		[u8(`a`), 0xed, 0xbf, 0xbf, 0x1b],
		[u8(`a`), 0xf0, 0x80, 0x80, 0x80],
		[u8(`a`), 0xf0, 0x90, 0x80],
		[u8(`a`), 0xf4, 0x90, 0x80, 0x80],
		[u8(`a`), 0xff],
		[u8(`a`), 0xff, `b`],
		[u8(`a`), 0xff, 0x1b],
		[u8(`a`), 0x80, `b`],
		[u8(0xf5), 0x80, 0x80, `k`],
		'é€👻日本語테스트 café naïve 🚀\x1b[0m'.bytes(),
		('a'.repeat(35) + 'é€👻' + 'b'.repeat(40) + '\x1b[38;2;1;2;3m').bytes(),
		('a'.repeat(31) + '🚀').bytes(),
	]
	for case_bytes in edge_cases {
		er, eo := ref_utf8_decode_until_control_seq(case_bytes)
		gr := utf8_decode_until_control_seq(case_bytes, mut out)
		assert gr == er
		assert out[..int(gr.decoded)] == eo
	}

	// Short UTF-8, overlong, surrogate, C0/0x7f/C1, and invalid byte spans (< 32 bytes)
	// embedded at the head of larger buffers (>= 32..4096 bytes) before ESC at offsets 1..65.
	short_heads := [
		'\u2801\u28ff'.bytes(), // Braille U+2800..U+28FF
		'\u250c\u2500\u2510'.bytes(), // Box drawing
		'a\u00e9\u20ac\U0001f680'.bytes(), // 1+2+3+4-byte UTF-8
		[u8(0xc0), 0xaf, 0xe0, 0x80, 0x80], // overlongs
		[u8(0xed), 0xa0, 0x80, 0xf4, 0x90, 0x80, 0x80], // surrogate + >U+10FFFF
		[u8(0x00), 0x07, 0x1f, 0x7f, 0xc2, 0x80, 0xff], // C0 + DEL + C1 + invalid
	]
	padding := '\x1b[38;2;1;2;3m' + 'X'.repeat(128)
	for head in short_heads {
		for total_tail in [0, 16, 32, 64, 512] {
			mut case_buf := head.clone()
			case_buf << padding.bytes()
			if total_tail > 0 {
				case_buf << []u8{len: total_tail, init: u8(`Z`)}
			}
			er, eo := ref_utf8_decode_until_control_seq(case_buf)
			gr := utf8_decode_until_control_seq(case_buf, mut out)
			assert gr == er
			assert out[..int(gr.decoded)] == eo
		}
	}
	// Sweep ESC position from 0..66 inside a large Braille/ASCII buffer.
	for esc_pos in 0 .. 67 {
		mut sweep := []u8{len: 256}
		for idx := 0; idx + 2 < sweep.len; idx += 3 {
			sweep[idx] = 0xe2
			sweep[idx + 1] = 0xa0
			sweep[idx + 2] = u8(0x80 + (idx % 64))
		}
		sweep[esc_pos] = 0x1b
		er, eo := ref_utf8_decode_until_control_seq(sweep)
		gr := utf8_decode_until_control_seq(sweep, mut out)
		assert gr == er
		assert out[..int(gr.decoded)] == eo
	}
}

fn test_vt_decode_differential_prng_fuzz() {
	mut rng := u64(0x9e3779b97f4a7c15)
	mut out := []u32{len: 2048}
	valid_utf8 := [
		'A'.bytes(),
		' '.bytes(),
		'é'.bytes(),
		'€'.bytes(),
		'中'.bytes(),
		'👻'.bytes(),
		'🚀'.bytes(),
		'\n'.bytes(),
	]
	for iter in 0 .. 400 {
		rng = diff_prng_next(rng)
		target_len := int(rng % 512) + 1
		mut buf := []u8{cap: target_len + 8}
		for buf.len < target_len {
			rng = diff_prng_next(rng)
			choice := rng % 12
			if choice < 6 {
				// Printable ASCII
				buf << u8(0x20 + (rng >> 8) % 95)
			} else if choice < 9 {
				// Valid multi-byte UTF-8
				buf << valid_utf8[int((rng >> 16) % u64(valid_utf8.len))]
			} else if choice == 9 {
				// Malformed/random high byte
				buf << u8(0x80 + (rng >> 24) % 128)
			} else if choice == 10 {
				// C0 control (excluding ESC)
				c := u8((rng >> 12) % 0x20)
				buf << if c == 0x1b { u8(0x0a) } else { c }
			} else if iter % 3 == 0 {
				// Occasional ESC
				buf << u8(0x1b)
			} else {
				buf << u8(`x`)
			}
		}
		er, eo := ref_utf8_decode_until_control_seq(buf)
		gr := utf8_decode_until_control_seq(buf, mut out)
		assert gr == er
		assert out[..int(gr.decoded)] == eo
	}
}

fn test_index_of_differential_boundaries() {
	for len in [0, 1, 2, 15, 16, 17, 31, 32, 33, 63, 64, 65, 256] {
		mut buf := []u8{len: len, init: u8(`a`)}
		assert index_of(buf, 0x1b) == none
		if len > 0 {
			for pos in [0, 1, len / 2, len - 1] {
				if pos >= len {
					continue
				}
				buf[pos] = 0x1b
				found := index_of(buf, 0x1b) or {
					assert false, 'missing needle at pos=${pos}'
					return
				}
				assert found == uint(pos)
				buf[pos] = `a`
			}
		}
	}
}

fn test_codepoint_width_boundaries() {
	for cp in u32(0x20) .. u32(0x7f) {
		assert codepoint_width(cp) == 1
	}
	assert codepoint_width(0x0300) == 0 // combining grave accent
	assert codepoint_width(0x061c) == 0 // Arabic letter mark
	assert codepoint_width(0x070f) == 1 // Syriac abbreviation mark
	assert codepoint_width(0x0890) == 1 // Arabic pound mark
	assert codepoint_width(0x0897) == 0 // Arabic pepet
	assert codepoint_width(0x115f) == 0 // Hangul choseong filler
	assert codepoint_width(0x200b) == 0 // zero width space
	assert codepoint_width(0x2028) == 0 // line separator
	assert codepoint_width(0x2630) == 2 // trigram for heaven
	assert codepoint_width(0x1100) == 2 // Hangul jamo
	assert codepoint_width(0x3400) == 2 // CJK Ext A
	assert codepoint_width(0x4e00) == 2 // CJK Unified
	assert codepoint_width(0x9fff) == 2 // CJK Unified end
	assert codepoint_width(0xac00) == 2 // Hangul syllable
	assert codepoint_width(0xd7a3) == 2 // Hangul syllable end
	assert codepoint_width(0x1f600) == 2 // emoji
	assert codepoint_width(0x20000) == 2 // CJK Ext B
	assert codepoint_width(0x30000) == 2 // CJK Ext G
	assert codepoint_width(0xe0100) == 0 // variation selector supplement
	assert codepoint_width(0x200000) == 1

	// Full Unicode 0..0x10FFFF parity against unicode.get(cp).width().
	for cp in u32(0) .. u32(0x110000) {
		assert codepoint_width(cp) == i8(unicode.get(cp).width())
	}
}

fn test_base64_differential_roundtrip_and_invalid() {
	alphabet := 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
	mut rng := u64(0x123456789abcdef0)
	for n in 0 .. 96 {
		mut raw := []u8{len: n}
		for i in 0 .. n {
			rng = diff_prng_next(rng)
			raw[i] = u8(rng & 0xff)
		}
		// Encode using standard base64
		mut enc := []u8{cap: ((n + 2) / 3) * 4}
		mut i := 0
		for i < n {
			b0 := u32(raw[i])
			b1 := if i + 1 < n { u32(raw[i + 1]) } else { u32(0) }
			b2 := if i + 2 < n { u32(raw[i + 2]) } else { u32(0) }
			triple := (b0 << 16) | (b1 << 8) | b2
			enc << alphabet[int((triple >> 18) & 0x3f)]
			enc << alphabet[int((triple >> 12) & 0x3f)]
			enc << if i + 1 < n { alphabet[int((triple >> 6) & 0x3f)] } else { `=` }
			enc << if i + 2 < n { alphabet[int(triple & 0x3f)] } else { `=` }
			i += 3
		}
		mut out := []u8{len: int(max_len(enc)) + 16}
		decoded := decode(enc, mut out) or {
			assert false, 'valid base64 failed at len=${n}: ${err}'
			return
		}
		assert decoded == raw
	}
}

fn ref_scan_ascii_printable_len(input []u8) int {
	for i, b in input {
		if b < 0x20 || b > 0x7e {
			return i
		}
	}
	return input.len
}

fn ref_scan_ascii_0x20_0x7f_len(input []u8) int {
	for i, b in input {
		if b < 0x20 || b >= 0x80 {
			return i
		}
	}
	return input.len
}

fn test_scan_ascii_bitmask_differential_boundaries() {
	stop_bytes := [u8(0x00), 0x07, 0x0a, 0x18, 0x1a, 0x1b, 0x1f, 0x7f, 0x80, 0x9c, 0xff]
	mut backing := []u8{len: 200, init: u8(`A`)}
	for align in [0, 1, 7, 15, 16, 17, 31] {
		for len in [0, 1, 2, 7, 15, 16, 17, 31, 32, 33, 63, 64, 65, 96, 129] {
			mut slice := unsafe { backing[align..align + len] }
			for k in 0 .. len {
				slice[k] = u8(` ` + (k % 0x5f))
			}
			assert scan_ascii_printable_len(slice) == ref_scan_ascii_printable_len(slice)
			assert scan_ascii_0x20_0x7f_len(slice) == ref_scan_ascii_0x20_0x7f_len(slice)
			if len == 0 {
				continue
			}
			mut positions := [0, 1, len - 1]
			if len > 16 {
				positions << 15
				positions << 16
				positions << 17
			}
			if len > 32 {
				positions << 31
				positions << 32
				positions << 33
			}
			for pos in positions {
				if pos >= len {
					continue
				}
				orig := slice[pos]
				for sb in stop_bytes {
					slice[pos] = sb
					assert scan_ascii_printable_len(slice) == ref_scan_ascii_printable_len(slice)
					assert scan_ascii_0x20_0x7f_len(slice) == ref_scan_ascii_0x20_0x7f_len(slice)
				}
				slice[pos] = orig
			}
		}
	}
}
