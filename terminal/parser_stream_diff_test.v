module terminal

fn assert_terminal_state_equal(mut a Terminal, mut b Terminal) ! {
	assert a.plain_string()! == b.plain_string()!
	assert a.screens.active.dump_string_alloc(.screen)! == b.screens.active.dump_string_alloc(.screen)!
	assert a.screens.active.cursor.x == b.screens.active.cursor.x
	assert a.screens.active.cursor.y == b.screens.active.cursor.y
	assert a.screens.active.cursor.pending_wrap == b.screens.active.cursor.pending_wrap
	assert a.previous_char == b.previous_char

	for y in u32(0) .. u32(a.rows) {
		a_pin := a.screens.active.pages.pin(Point.new(.active, Coordinate{
			x: 0
			y: y
		})) or { continue }
		b_pin := b.screens.active.pages.pin(Point.new(.active, Coordinate{
			x: 0
			y: y
		})) or { continue }
		a_row := a_pin.row_and_cell().row
		b_row := b_pin.row_and_cell().row
		assert a_row.header.wrap == b_row.header.wrap
		assert a_row.header.styled == b_row.header.styled
		assert a_row.header.grapheme == b_row.header.grapheme
		assert a_row.header.hyperlink == b_row.header.hyperlink
		for x in u16(0) .. a.cols {
			ac_pin := a.screens.active.pages.pin(Point.new(.active, Coordinate{
				x: x
				y: y
			})) or { continue }
			bc_pin := b.screens.active.pages.pin(Point.new(.active, Coordinate{
				x: x
				y: y
			})) or { continue }
			ac := ac_pin.row_and_cell().cell
			bc := bc_pin.row_and_cell().cell
			assert ac.content_tag == bc.content_tag
			assert ac.codepoint == bc.codepoint
			assert ac.wide == bc.wide
			assert ac.has_hyperlink == bc.has_hyperlink
			assert ac_pin.style(ac) == bc_pin.style(bc)
		}
	}
}

fn run_chunked_vs_byte_parity(rows u16, cols u16, payload []u8, chunk_sizes []int) ! {
	mut byte_term := Terminal.init(Options{
		rows: rows
		cols: cols
	})!
	defer { byte_term.deinit() }
	mut byte_stream := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut byte_term))
	defer { byte_stream.deinit() }
	for b in payload {
		byte_stream.next(b)!
	}

	for chunk_size in chunk_sizes {
		mut chunk_term := Terminal.init(Options{
			rows: rows
			cols: cols
		})!
		mut chunk_stream := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut chunk_term))
		mut pos := 0
		for pos < payload.len {
			end := if pos + chunk_size < payload.len { pos + chunk_size } else { payload.len }
			chunk_stream.next_slice(payload[pos..end])!
			pos = end
		}
		assert_terminal_state_equal(mut chunk_term, mut byte_term)!
		chunk_stream.deinit()
		chunk_term.deinit()
	}
}

fn test_stream_differential_sgr_csi_utf8_chunk_splits() ! {
	payload := ('\x1b[0mplain\x1b[38;2;255;128;64mrgb\x1b[48:2::10:20:30mcolon-rgb' +
		'\x1b[4:3;38;5;196;58:2:0:12:34:56munderline-all\x1b[0m\r\n' +
		'\x1b[;5H\x1b[2Kcursor-and-erase\x1b[?25l\x1b[?25h\r\n' +
		'UTF8: café € 日本語 🚀✨\x1b[1;2;3;4;7;9mstyles\x1b[22;23;24;27;29mreset\r\n' +
		// Overflow and invalid CSI cases: colon in csi_entry, >24 params, 256-digit param.
		'\x1b[:38;2;1;2;3mignored-colon-entry' +
		'\x1b[1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1mtoo-many-params' +
		'\x1b[' + '1'.repeat(256) + 'm256-digit-wrap' +
		// OSC 8 hyperlink + title (BEL and ST)
		'\x1b]0;title-bel\x07\x1b]8;;https://witty.sh\x1b\\link\x1b]8;;\x07\r\n' +
		'A'.repeat(120)).bytes()

	run_chunked_vs_byte_parity(12, 48, payload, [1, 2, 3, 5, 7, 13, 31, 32, 33, 64, 512, 4096])!
}

fn test_stream_malformed_utf8_before_escape_does_not_panic() ! {
	mut t := Terminal.init(Options{ cols: 32, rows: 4 })!
	defer { t.deinit() }
	mut s := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut t))
	defer { s.deinit() }

	for payload in [
		[u8(0xff), 0x1b, `[`, `3`, `1`, `m`, `O`, `K`],
		[u8(`A`), 0xc2, 0x1b, `[`, `3`, `2`, `m`, `B`],
		[u8(`A`), 0xe0, 0xa0, 0x1b, `[`, `0`, `m`, `C`],
		[u8(`A`), 0xf0, 0x90, 0x80, 0x1b, `[`, `1`, `m`, `D`],
	] {
		s.next_slice(payload)!
	}
	assert t.plain_string()!.contains('OK')
	assert t.plain_string()!.contains('D')
}

fn diff_stream_prng(state u64) u64 {
	mut x := state
	x ^= x << 13
	x ^= x >> 7
	x ^= x << 17
	return x
}

fn test_stream_differential_fuzz_valid_vt_streams() ! {
	snippets := [
		'hello '.bytes(),
		'X'.bytes(),
		'café '.bytes(),
		'日本語'.bytes(),
		'🚀'.bytes(),
		'\r\n'.bytes(),
		'\x1b[0m'.bytes(),
		'\x1b[1;31;44m'.bytes(),
		'\x1b[38;2;200;100;50m'.bytes(),
		'\x1b[38:2::40:80:120m'.bytes(),
		'\x1b[48;5;214m'.bytes(),
		'\x1b[4:3m'.bytes(),
		'\x1b[2;5H'.bytes(),
		'\x1b[K'.bytes(),
		'\x1b[1P'.bytes(),
		'\x1b[?25l'.bytes(),
		'\x1b[?25h'.bytes(),
	]

	mut rng := u64(0xdeadbeef12345678)
	for _ in 0 .. 25 {
		mut payload := []u8{cap: 1024}
		for payload.len < 900 {
			rng = diff_stream_prng(rng)
			payload << snippets[int(rng % u64(snippets.len))]
		}
		run_chunked_vs_byte_parity(16, 40, payload, [1, 3, 17, 63, 1024])!
	}
}

fn test_parser_ground_fast_path_matches_table_for_all_256_bytes() {
	for b in 0 .. 256 {
		mut fast_p := Parser{}
		fast_actions := fast_p.next(u8(b))

		// Compare against table_lookup result for ground state.
		effect := table_lookup(u8(b), .ground)
		assert fast_p.state == effect.state
		match effect.action {
			.ta_none, .ta_ignore {
				assert fast_actions.transition_action == none
			}
			.ta_print {
				t := fast_actions.transition_action or {
					assert false, 'expected print for byte ${b}'
					return
				}
				assert t is ParserPrint
				if t is ParserPrint {
					assert t.cp == u32(b)
				}
			}
			.ta_execute {
				t := fast_actions.transition_action or {
					assert false, 'expected execute for byte ${b}'
					return
				}
				assert t is ParserExecute
				if t is ParserExecute {
					assert t.code == u8(b)
				}
			}
			else {
				assert false, 'unexpected ground action for byte ${b}'
			}
		}
	}
}

fn test_csi_256_digit_param_saturation_differential() ! {
	for digits in [255, 256, 257] {
		mut p := Parser.init()
		p.next(0x1b)
		p.next(u8(`[`))
		for _ in 0 .. digits {
			p.next(u8(`1`))
		}
		assert p.param_acc_idx == 255
		actions := p.next(u8(`C`))
		t := actions.transition_action or {
			assert false, 'missing CSI action for ${digits} digits'
			return
		}
		assert t is CSIAction
		if t is CSIAction {
			assert t.params == [u16(65535)]
		}

		payload := ('\x1b[' + '1'.repeat(digits) + 'mX\x1b[' + '9'.repeat(digits) + 'C').bytes()
		run_chunked_vs_byte_parity(4, 20, payload, [1, 7, 64, 512])!
	}
}
