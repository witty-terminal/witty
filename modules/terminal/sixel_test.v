module terminal

fn test_sixel_golden_raster_rgb_hls_and_rle() ! {
	// 4x2 declared raster, transparent background (P2=1), RGB red register 2, HLS register 3.
	stream := '"1;1;4;2#2;2;100;0;0#3;1;120;50;100!2?~$-#2!2@#3!2B'.bytes()
	mut dcs := DcsHandler{}
	defer { dcs.deinit() }
	assert dcs.hook(DcsParams{ params: [u16(0), 1, 0], final_byte: `q` }) == none
	for b in stream {
		assert dcs.put(b) == none
	}
	mut cmd := dcs.unhook() or { return error('expected DcsCommandSixel') }
	defer { cmd.deinit() }
	assert cmd is DcsCommandSixel
	if cmd is DcsCommandSixel {
		img := cmd.image
		assert img.width == 4
		assert img.height == 8
		assert img.data.len == int(img.width * img.height * 4)
		// (0,0) untouched -> transparent because P2=1.
		assert img.data[3] == 0
		// (2,0) set by !2~ using register 2 (pure red).
		idx_2_0 := (0 * 4 + 2) * 4
		assert img.data[idx_2_0] == 255
		assert img.data[idx_2_0 + 1] == 0
		assert img.data[idx_2_0 + 2] == 0
		assert img.data[idx_2_0 + 3] == 255
		// Row 6, col 0 set by #2!2@ (bit 0 -> row 6).
		idx_0_6 := (6 * 4 + 0) * 4
		assert img.data[idx_0_6] == 255
		assert img.data[idx_0_6 + 3] == 255
		// Row 7, col 2 set by #3!2B (bit 1 -> row 7, HLS hue 120 = red in VT340).
		idx_2_7 := (7 * 4 + 2) * 4
		assert img.data[idx_2_7] == 255
		assert img.data[idx_2_7 + 1] == 0
		assert img.data[idx_2_7 + 2] == 0
		assert img.data[idx_2_7 + 3] == 255
	}
}

fn test_sixel_opaque_background_and_chunk_invariance() ! {
	payload := '#0;2;0;100;0#1;2;0;0;100!3A-!3B'.bytes()
	mut full_dcs := DcsHandler{}
	defer { full_dcs.deinit() }
	full_dcs.hook(DcsParams{ params: [u16(0), 0, 0], final_byte: `q` })
	for b in payload {
		full_dcs.put(b)
	}
	mut full_cmd := full_dcs.unhook() or { return error('expected Sixel image') }
	defer { full_cmd.deinit() }

	mut chunk_dcs := DcsHandler{}
	defer { chunk_dcs.deinit() }
	chunk_dcs.hook(DcsParams{ params: [u16(0), 0, 0], final_byte: `q` })
	mut i := 0
	for i < payload.len {
		end := if i + 3 < payload.len { i + 3 } else { payload.len }
		for b in payload[i..end] {
			chunk_dcs.put(b)
		}
		i = end
	}
	mut chunk_cmd := chunk_dcs.unhook() or { return error('expected chunked Sixel image') }
	defer { chunk_cmd.deinit() }

	if full_cmd is DcsCommandSixel && chunk_cmd is DcsCommandSixel {
		assert full_cmd.image.width == chunk_cmd.image.width
		assert full_cmd.image.height == chunk_cmd.image.height
		assert full_cmd.image.data == chunk_cmd.image.data
		// Opaque background fills untouched (0,0) with register 0 (green).
		assert full_cmd.image.data[0] == 0
		assert full_cmd.image.data[1] == 255
		assert full_cmd.image.data[2] == 0
		assert full_cmd.image.data[3] == 255
	} else {
		assert false
	}
}

fn test_sixel_dos_bounds_and_malformed_sequences() ! {
	// Oversized raster attributes fail cleanly without panic.
	mut dec := SixelDecoder.init(0, 0, 0)!
	for b in '"1;1;5000;5000'.bytes() {
		dec.put(b) or {
			assert err.msg().contains('exceed')
			return
		}
	}
	if _ := dec.finish() {
		assert false, 'expected oversized raster rejection'
	}

	// Huge repeat count rejected safely.
	mut rdec := SixelDecoder.init(0, 0, 0)!
	mut rejected := false
	for b in '!999999~'.bytes() {
		rdec.put(b) or {
			rejected = true
			break
		}
	}
	assert rejected

	// Empty stream returns none from DcsHandler without panicking.
	mut empty_dcs := DcsHandler{}
	defer { empty_dcs.deinit() }
	empty_dcs.hook(DcsParams{ final_byte: `q` })
	assert empty_dcs.unhook() == none

	// Truncated repeat sequence with no data byte does not panic.
	mut trunc := SixelDecoder.init(0, 0, 0)!
	for b in '~!5'.bytes() {
		trunc.put(b)!
	}
	img := trunc.finish()!
	assert img.width == 1
	assert img.height == 6
}

fn test_sixel_decsdm_mode_entry() {
	mode := mode_from_int(80, false) or {
		assert false, 'DECSDM mode 80 should be registered'
		return
	}
	assert mode == .sixel_scrolling
}
