module simd

fn test_vt_decode_no_escape() {
	input := 'hello'.repeat(128).bytes()
	mut output := []u32{len: 1024}
	result := utf8_decode_until_control_seq(input, mut output)
	assert result == DecodeResult{
		consumed: uint(input.len)
		decoded: uint(input.len)
	}
}

fn test_vt_decode_ascii_to_escape() {
	prefix := 'hello'.repeat(64)
	input := (prefix + '\x1b' + 'world'.repeat(64)).bytes()
	mut output := []u32{len: 1024}
	result := utf8_decode_until_control_seq(input, mut output)
	assert result == DecodeResult{
		consumed: uint(prefix.len)
		decoded: uint(prefix.len)
	}
}

fn test_vt_decode_immediate_escape() {
	input := '\x1b[?5s'.bytes()
	mut output := []u32{len: 64}
	assert utf8_decode_until_control_seq(input, mut output) == DecodeResult{}
}

fn test_vt_decode_incomplete_utf8() {
	mut output := []u32{len: 64}
	// Valid incomplete Table 3-7 prefixes are deferred.
	for input in [
		[u8(`h`), `e`, `l`, `l`, `o`, 0xc2],
		[u8(`h`), `e`, `l`, `l`, `o`, 0xe0, 0xa0],
		[u8(`h`), `e`, `l`, `l`, `o`, 0xf0, 0x90],
		[u8(`h`), `e`, `l`, `l`, `o`, 0xf0, 0x90, 0x80],
	] {
		assert utf8_decode_until_control_seq(input, mut output) == DecodeResult{
			consumed: uint(5)
			decoded:  uint(5)
		}
	}
	// Invalid second byte after 0xe0 is not a valid prefix and decodes immediately.
	invalid_prefix := [u8(`h`), `e`, `l`, `l`, `o`, 0xe0, 0x00]
	assert utf8_decode_until_control_seq(invalid_prefix, mut output) == DecodeResult{
		consumed: uint(7)
		decoded:  uint(7)
	}
	assert output[5] == 0xfffd
	assert output[6] == 0x00
}

fn test_vt_decode_invalid_utf8() {
	input := [u8(`h`), `e`, `l`, `l`, `o`, 0xc2, 0x01]
	mut output := []u32{len: 64}
	result := utf8_decode_until_control_seq(input, mut output)
	assert result == DecodeResult{
		consumed: uint(7)
		decoded:  uint(7)
	}
	assert output[5] == 0xfffd
	assert output[6] == 0x01
}

fn test_vt_decode_invalid_leading_byte_is_replaced_immediately() {
	input := [u8(`h`), `e`, `l`, `l`, `o`, 0xff]
	mut output := []u32{len: 64}
	result := utf8_decode_until_control_seq(input, mut output)
	assert result == DecodeResult{
		consumed: uint(6)
		decoded:  uint(6)
	}
	assert output[5] == 0xfffd
}

fn test_vt_decode_multibyte_codepoints() {
	input := 'é€👻'.bytes()
	mut output := []u32{len: input.len}
	result := utf8_decode_until_control_seq(input, mut output)
	assert result.consumed == uint(input.len)
	assert result.decoded == uint(3)
	assert output[..3] == [u32(0xe9), 0x20ac, 0x1f47b]
}

struct MaxSubpartCase {
	input    []u8
	expected []u32
}

fn test_vt_decode_table_3_7_maximal_subpart_and_mixed_simd() {
	// Test exact Table 3-7 replacement counts for overlongs, surrogates,
	// >U+10FFFF, truncated 2/3/4-byte sequences, and bare continuations.
	cases := [
		MaxSubpartCase{ input: [u8(0xc0), 0xaf], expected: [u32(0xfffd), 0xfffd] },
		MaxSubpartCase{ input: [u8(0xc1), 0xbf], expected: [u32(0xfffd), 0xfffd] },
		MaxSubpartCase{ input: [u8(0xe0), 0x80, 0x80], expected: [u32(0xfffd), 0xfffd, 0xfffd] },
		MaxSubpartCase{ input: [u8(0xe0), 0x9f, 0xbf], expected: [u32(0xfffd), 0xfffd, 0xfffd] },
		MaxSubpartCase{ input: [u8(0xed), 0xa0, 0x80], expected: [u32(0xfffd), 0xfffd, 0xfffd] },
		MaxSubpartCase{ input: [u8(0xed), 0xbf, 0xbf], expected: [u32(0xfffd), 0xfffd, 0xfffd] },
		MaxSubpartCase{ input: [u8(0xf0), 0x80, 0x80, 0x80], expected: [u32(0xfffd), 0xfffd, 0xfffd, 0xfffd] },
		MaxSubpartCase{ input: [u8(0xf4), 0x90, 0x80, 0x80], expected: [u32(0xfffd), 0xfffd, 0xfffd, 0xfffd] },
		MaxSubpartCase{ input: [u8(0xf5), 0x80, 0x80, 0x80], expected: [u32(0xfffd), 0xfffd, 0xfffd, 0xfffd] },
		// Valid 2-byte prefix of 3-byte seq followed by non-continuation -> 1 U+FFFD + 'A'.
		MaxSubpartCase{ input: [u8(0xe2), 0x82, `A`], expected: [u32(0xfffd), `A`] },
		// Valid 3-byte prefix of 4-byte seq followed by non-continuation -> 1 U+FFFD + 'B'.
		MaxSubpartCase{ input: [u8(0xf0), 0x9f, 0x98, `B`], expected: [u32(0xfffd), `B`] },
		// Valid 2-byte prefix of 4-byte seq interrupted by valid emoji -> 1 U+FFFD + U+1F604.
		MaxSubpartCase{ input: [u8(0xf0), 0x9f, 0xf0, 0x9f, 0x98, 0x84], expected: [u32(0xfffd), 0x1f604] },
		// Bare continuation bytes.
		MaxSubpartCase{ input: [u8(0x80), 0xbf, `x`], expected: [u32(0xfffd), 0xfffd, `x`] },
	]
	mut out := []u32{len: 4096}
	for c in cases {
		// Short (<32 byte) path.
		short_res := utf8_decode_until_control_seq(c.input, mut out)
		assert short_res.consumed == uint(c.input.len)
		assert short_res.decoded == uint(c.expected.len)
		assert out[..int(short_res.decoded)] == c.expected

		// Scalar fallback parity.
		scalar_res := utf8_decode_until_control_seq_scalar(c.input, mut out)
		assert scalar_res == short_res
		assert out[..int(scalar_res.decoded)] == c.expected

		// Long (>=32 byte) SIMD error-aware path: valid multi-byte prefix + bad + valid tail.
		mut long_buf := 'é€👻'.repeat(6).bytes() // 54 bytes valid UTF-8
		long_buf << c.input
		long_buf << '日本語🚀test'.repeat(4).bytes()
		long_buf << u8(0x1b) // stop before ESC so partial check doesn't defer
		simd_res := utf8_decode_until_control_seq(long_buf, mut out)
		mut scalar_out := []u32{len: long_buf.len}
		ref_res := utf8_decode_until_control_seq_scalar(long_buf, mut scalar_out)
		assert simd_res == ref_res
		assert out[..int(simd_res.decoded)] == scalar_out[..int(ref_res.decoded)]
	}

	// Mixed valid + malformed multi-KiB buffer (>4 KiB) with multiple errors.
	mut big := []u8{}
	for i in 0 .. 128 {
		big << 'hello é€👻 world '.bytes()
		match i % 5 {
			0 { big << [u8(0xed), 0xa0, 0x80] }
			1 { big << [u8(0xf0), 0x9f, 0x98] }
			2 { big << [u8(0xc0), 0xaf] }
			3 { big << [u8(0xf4), 0x90, 0x80, 0x80] }
			else { big << [u8(0xff), 0x80] }
		}
	}
	big << u8(0x1b)
	mut big_simd := []u32{len: big.len}
	mut big_scalar := []u32{len: big.len}
	br := utf8_decode_until_control_seq(big, mut big_simd)
	sr := utf8_decode_until_control_seq_scalar(big, mut big_scalar)
	assert br == sr
	assert big_simd[..int(br.decoded)] == big_scalar[..int(sr.decoded)]
}
