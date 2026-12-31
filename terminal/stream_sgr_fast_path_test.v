module terminal

struct CsiInterCaptureH {
mut:
	events []string
}

pub fn (mut self CsiInterCaptureH) vt(action ActionKey, value ActionValue) ! {
	match action {
		.set_mode {
			if value is ActionMode {
				self.events << 'sm:${value.mode}'
			}
		}
		.reset_mode {
			if value is ActionMode {
				self.events << 'rm:${value.mode}'
			}
		}
		.device_status {
			if value is ActionDeviceStatus {
				self.events << 'dsr:${value.request}'
			}
		}
		.device_attributes {
			if value is DeviceAttributeReq {
				self.events << 'da:${value}'
			}
		}
		.xtversion {
			self.events << 'xtversion'
		}
		.modify_key_format {
			if value is ModifyKeyFormat {
				self.events << 'mkf:${value}'
			}
		}
		.query_modify_key_format {
			if value is u16 {
				self.events << 'qmkf:${value}'
			}
		}
		else {}
	}
}

pub fn (mut self CsiInterCaptureH) vt_print(value ActionPrint) ! {
	_ = value
}

pub fn (mut self CsiInterCaptureH) deinit() {}

fn test_screen_apply_sgr_raw_and_fallback_parity() ! {
	mut term := Terminal.init(Options{ cols: 40, rows: 8 })!
	defer { term.deinit() }
	mut screen := term.screens.active

	assert screen.apply_sgr_raw([]u16{}, 0, SepList{})!
	assert screen.cursor.style.default()

	params := [u16(1), 2, 3, 4, 5, 7, 8, 9, 53, 38, 2, 12, 34, 56, 48, 5, 200, 58, 2, 77, 88, 99]
	assert screen.apply_sgr_raw(params, params.len, SepList{})!
	st := screen.cursor.style
	assert st.flags.bold()
	assert st.flags.faint()
	assert st.flags.italic()
	assert st.flags.underline() == .single
	assert st.flags.blink()
	assert st.flags.inverse()
	assert st.flags.invisible()
	assert st.flags.strikethrough()
	assert st.flags.overline()
	assert st.fg_color == StyleColor(StyleColorRgb{
		rgb: RGB{ r: 12, g: 34, b: 56 }
	})
	assert st.bg_color == StyleColor(StyleColorPalette{ index: 200 })
	assert st.underline_color == StyleColor(StyleColorRgb{
		rgb: RGB{ r: 77, g: 88, b: 99 }
	})

	// Unknown or colon-separated params must return false without mutating style.
	before := screen.cursor.style
	assert !screen.apply_sgr_raw([u16(22), 999], 2, SepList{})!
	assert screen.cursor.style.eql(&before)
	assert !screen.apply_sgr_raw([u16(38), 2, 10], 3, SepList{})!
	assert screen.cursor.style.eql(&before)
	assert !screen.apply_sgr_raw([u16(38), 2, 1, 2, 3], 5, SepList{ bits: 1 })!
	assert screen.cursor.style.eql(&before)

	// Bright palette and selective resets.
	assert screen.apply_sgr_raw([u16(21), 22, 23, 25, 27, 28, 29, 55, 59, 91, 102], 11, SepList{})!
	st2 := screen.cursor.style
	assert st2.flags.underline() == .double
	assert !st2.flags.bold()
	assert !st2.flags.faint()
	assert !st2.flags.italic()
	assert !st2.flags.blink()
	assert !st2.flags.inverse()
	assert !st2.flags.invisible()
	assert !st2.flags.strikethrough()
	assert !st2.flags.overline()
	assert st2.underline_color == StyleColor(StyleColorNone{})
	assert st2.fg_color == StyleColor(StyleColorPalette{ index: 9 })
	assert st2.bg_color == StyleColor(StyleColorPalette{ index: 10 })

	// Reset back to default.
	assert screen.apply_sgr_raw([u16(0)], 1, SepList{})!
	assert screen.cursor.style.default()
	assert screen.cursor.style_id == default_style_id
}

fn test_screen_clear_cells_fast_zero_path() ! {
	mut term := Terminal.init(Options{ cols: 20, rows: 4 })!
	defer { term.deinit() }
	mut screen := term.screens.active

	for ch in 'hello world!'.bytes() {
		term.print(u32(ch))!
	}
	mut page := &screen.cursor.page_pin.node.data
	mut row := screen.cursor.page_row
	assert !row.header.blank
	assert !row.header.styled
	assert !row.header.grapheme
	assert !row.header.hyperlink

	mut partial := unsafe { page.get_cells(row)[0..5] }
	screen.clear_cells(mut page, mut row, mut partial)
	assert !row.header.blank
	assert page.get_cells(row)[0].is_zero()
	assert page.get_cells(row)[4].is_zero()
	assert page.get_cells(row)[5].codepoint() == u32(` `)
	assert page.get_cells(row)[6].codepoint() == u32(`w`)

	mut full := page.get_cells(row)
	screen.clear_cells(mut page, mut row, mut full)
	assert row.header.blank
	for c in full {
		assert c.is_zero()
	}
}

fn test_stream_log_unsupported_once_64_slots() {
	mut s := Stream.init[CsiInterCaptureH](CsiInterCaptureH{})
	defer { s.deinit() }

	assert s.log_unsupported_once(0)
	assert !s.log_unsupported_once(0)
	assert !s.log_unsupported_once(1)

	for i in u64(2) .. u64(65) {
		assert s.log_unsupported_once(i)
		assert !s.log_unsupported_once(i)
	}
	// Table is now full (64 distinct slots occupied).
	assert !s.log_unsupported_once(9999)
}

fn test_stream_fast_csi_intermediate_dispatch_parity() ! {
	payload := '\x1b[?25l\x1b[?25h\x1b[4h\x1b[4l\x1b[?6n\x1b[?15n\x1b[?998n\x1b[?4m\x1b[>c\x1b[>q\x1b[>4;2m\x1b[>m\x1b[?9999h\x1b[?9999h'.bytes()

	mut fast_s := Stream.init[CsiInterCaptureH](CsiInterCaptureH{})
	defer { fast_s.deinit() }
	mut byte_s := Stream.init[CsiInterCaptureH](CsiInterCaptureH{})
	defer { byte_s.deinit() }

	fast_s.next_slice(payload)!
	for b in payload {
		byte_s.next(b)!
	}

	assert fast_s.handler.events == byte_s.handler.events
	assert fast_s.handler.events.len == 11
	assert 'dsr:printer_status' in fast_s.handler.events
	assert 'dsr:visibility' in fast_s.handler.events
	assert 'qmkf:4' in fast_s.handler.events
}

fn test_stream_raw_sgr_matches_byte_parser_with_fallback() ! {
	payload := '\x1b[1;38;2;20;40;60;48;5;123mfast\x1b[0m\x1b[1;999;31mmixed\x1b[38:2:9:8:7mcolon\x1b[mplain'.bytes()

	mut fast_term := Terminal.init(Options{ cols: 40, rows: 4 })!
	defer { fast_term.deinit() }
	mut fast_s := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut fast_term))
	defer { fast_s.deinit() }

	mut byte_term := Terminal.init(Options{ cols: 40, rows: 4 })!
	defer { byte_term.deinit() }
	mut byte_s := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut byte_term))
	defer { byte_s.deinit() }

	fast_s.next_slice(payload)!
	for b in payload {
		byte_s.next(b)!
	}

	assert fast_term.plain_string()! == byte_term.plain_string()!
	for x in 0 .. 19 {
		fp := fast_term.screens.active.pages.pin(Point.new(.active, Coordinate{ x: u16(x), y: 0 })) or {
			assert false
			return
		}
		bp := byte_term.screens.active.pages.pin(Point.new(.active, Coordinate{ x: u16(x), y: 0 })) or {
			assert false
			return
		}
		assert fp.style(fp.row_and_cell().cell) == bp.style(bp.row_and_cell().cell)
	}
}
