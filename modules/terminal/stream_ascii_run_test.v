module terminal

fn run_stream_slice_vs_byte(rows u16, cols u16, payload []u8) ! {
	mut slice_term := Terminal.init(Options{
		rows: rows
		cols: cols
	})!
	defer { slice_term.deinit() }

	mut byte_term := Terminal.init(Options{
		rows: rows
		cols: cols
	})!
	defer { byte_term.deinit() }

	mut slice_stream := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut slice_term))
	defer { slice_stream.deinit() }
	mut byte_stream := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut byte_term))
	defer { byte_stream.deinit() }

	slice_stream.next_slice(payload)!
	for b in payload {
		byte_stream.next(b)!
	}

	assert slice_term.plain_string()! == byte_term.plain_string()!
	assert slice_term.screens.active.dump_string_alloc(.screen)! == byte_term.screens.active.dump_string_alloc(.screen)!
	assert slice_term.screens.active.cursor.x == byte_term.screens.active.cursor.x
	assert slice_term.screens.active.cursor.y == byte_term.screens.active.cursor.y
	assert slice_term.screens.active.cursor.pending_wrap == byte_term.screens.active.cursor.pending_wrap
	assert slice_term.previous_char == byte_term.previous_char

	for y in u32(0) .. u32(rows) {
		slice_pin := slice_term.screens.active.pages.pin(Point.new(.active, Coordinate{
			x: 0
			y: y
		})) or { continue }
		byte_pin := byte_term.screens.active.pages.pin(Point.new(.active, Coordinate{
			x: 0
			y: y
		})) or { continue }
		slice_row := slice_pin.row_and_cell().row
		byte_row := byte_pin.row_and_cell().row
		assert slice_row.header.wrap == byte_row.header.wrap
		assert slice_row.header.styled == byte_row.header.styled
		assert slice_row.header.grapheme == byte_row.header.grapheme
		assert slice_row.header.hyperlink == byte_row.header.hyperlink
		for x in u16(0) .. cols {
			sc_pin := slice_term.screens.active.pages.pin(Point.new(.active, Coordinate{
				x: x
				y: y
			})) or { continue }
			bc_pin := byte_term.screens.active.pages.pin(Point.new(.active, Coordinate{
				x: x
				y: y
			})) or { continue }
			sc := sc_pin.row_and_cell().cell
			bc := bc_pin.row_and_cell().cell
			assert sc.content_tag == bc.content_tag
			assert sc.codepoint == bc.codepoint
			assert sc.wide == bc.wide
			assert sc.is_protected == bc.is_protected
			assert sc.semantic_content == bc.semantic_content
			assert sc.has_hyperlink == bc.has_hyperlink
			assert sc_pin.style(sc) == bc_pin.style(bc)
		}
	}
}

fn test_print_ascii_run_parity_wrap_sgr_margins_wide_grapheme_hyperlink_charset() ! {
	// 1. Wraparound, pending_wrap, and long multi-line ASCII runs.
	run_stream_slice_vs_byte(6, 12,
		'0123456789abcdef0123456789abcdef\r\nABCDEFGHIJKLmnop'.bytes())!

	// 2. SGR style transitions and overwriting styled/unstyled cells.
	run_stream_slice_vs_byte(5, 20,
		'\x1b[38;2;200;100;50mStyledRun12345\x1b[0m\x1b[1;1HOverwrittenRun\x1b[1;5H\x1b[48;5;42mColored'.bytes())!

	// 3. Left/right scrolling margins (DECSLRM).
	run_stream_slice_vs_byte(5, 16,
		'\x1b[?69h\x1b[3;10s\x1b[1;3Hmargin-wrap-test-run'.bytes())!

	// 4. Overwriting wide CJK chars and combining grapheme clusters.
	run_stream_slice_vs_byte(4, 16,
		'中文字体e\u0301rest\x1b[1;2HAsciiOverWideAndCluster'.bytes())!

	// 5. Active OSC 8 hyperlink and overwriting existing hyperlink row.
	run_stream_slice_vs_byte(4, 24,
		'\x1b]8;;https://example.com\x07LinkTextRun\x1b]8;;\x07\x1b[1;1HPlainOverwrite'.bytes())!

	// 6. DEC Special Graphics charset fallback.
	run_stream_slice_vs_byte(4, 16,
		'\x1b(0lqqqqqqqqk\x1b(Babcdef'.bytes())!
}

fn test_print_ascii_run_parity_graph_redraw() ! {
	frame := '\x1b[0m\x1b[2J\x1b[H\x1b[38;2;32;180;220m┌── main ──┐\x1b[0m\r\n' +
		'│ \x1b[1;32mcmp\x1b[0m eax\x1b[32m, \x1b[33m1\x1b[0m │\r\n\x1b[48;5;42mbranch\x1b[K\x1b[0m'
	run_stream_slice_vs_byte(5, 24, frame.repeat(4).bytes())!
}

fn test_long_ascii_runs_on_partially_styled_rows() ! {
	for n in [15, 16, 17, 64] {
		text := 'x'.repeat(n)
		// Plain suffix of a styled row, styled overwrite, and a wide cell
		// inside an otherwise plain destination.
		run_stream_slice_vs_byte(4, 80, ('\x1b[32m|\x1b[0m' + text +
			'\r\x1b[31m' + text + '\x1b[0m\r' + text + '\r\n12345678界\r' + text).bytes())!
	}
	mut t := Terminal.init(Options{ rows: 2, cols: 80 })!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }
	stream.next_slice(('\x1b[32m' + 'a'.repeat(64) + '\x1b[0m').bytes())!
	page := &t.screens.active.cursor.page_pin.node.data
	id := page.styles.live_ids()[0]
	assert page.styles.ref_count(id) == 64
	stream.next_slice(('\r' + 'b'.repeat(32)).bytes())!
	assert page.styles.ref_count(id) == 32
	stream.next_slice('\x1b[2J'.bytes())!
	assert page.styles.count() == 0
}

fn test_short_ascii_spans_and_partial_style_release() ! {
	run_stream_slice_vs_byte(4, 12, ('\x1b[38;2;0;1;255mABC\x1b[0m|\x1b[48;2;1;2;3mDE' +
		'\x1b[0mxxxxx!\x1b[32mxx\x1b[2;1H\x1b[K').bytes())!
	mut t := Terminal.init(Options{ rows: 2, cols: 16 })!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }
	stream.next_slice('\x1b[32mAAAA\x1b[0m..\x1b[32mBBBB\x1b[0m'.bytes())!
	page := &t.screens.active.cursor.page_pin.node.data
	id := page.styles.live_ids()[0]
	assert page.styles.ref_count(id) == 8
	stream.next_slice('\x1b[1;3H\x1b[K'.bytes())!
	assert page.styles.ref_count(id) == 2
	stream.next_slice('\x1b[2J'.bytes())!
	assert page.styles.count() == 0
}

fn test_print_ascii_word_boundaries() ! {
	for i in 1 .. 9 {
		prefix := 'a'.repeat(i)
		run_stream_slice_vs_byte(5, 32, ('~~~~~~~~' + prefix + '\x1b[31mABCDEFGH' +
			prefix + '\r123456789' + prefix + '中abcdefgh' + prefix + '\nend').bytes())!
	}
}

struct ShortSpanRecorder {
mut:
	lengths []int
}

pub fn (mut h ShortSpanRecorder) vt(action ActionKey, _ ActionValue) ! {
	assert action != .print
}

pub fn (mut h ShortSpanRecorder) vt_print(_ ActionPrint) ! {
	assert false, 'printable runs should reach the ASCII byte handler'
}

pub fn (mut h ShortSpanRecorder) vt_print_ascii_bytes(run []u8) ! {
	h.lengths << run.len
}

pub fn (mut h ShortSpanRecorder) deinit() {}

fn test_short_colored_spans_use_byte_handler() ! {
	mut stream := Stream.init[ShortSpanRecorder](ShortSpanRecorder{})
	defer { stream.deinit() }
	stream.next_slice('|\x1b[32m->\x1b[0mcmp\x1b[1mjump'.bytes())!
	assert stream.handler.lengths == [1, 2, 3, 4]
}

fn test_clear_sparse_styles_across_default_cell_groups() ! {
	mut t := Terminal.init(Options{ rows: 2, cols: 24 })!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }
	for gap in 0 .. 14 {
		stream.next_slice(('\x1b[H\x1b[32mA\x1b[0m' + ' '.repeat(gap) +
			'\x1b[31mBB\x1b[0m   \x1b[32mC\x1b[0m').bytes())!
		page := &t.screens.active.cursor.page_pin.node.data
		assert page.styles.count() == 2
		// Clear everything after A, including the second green span.
		stream.next_slice('\x1b[1;2H\x1b[K'.bytes())!
		assert page.styles.count() == 1
		assert page.styles.ref_count(page.styles.live_ids()[0]) == 1
		stream.next_slice('\x1b[2J'.bytes())!
		assert page.styles.count() == 0
	}
}
