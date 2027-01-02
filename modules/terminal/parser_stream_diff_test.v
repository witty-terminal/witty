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
	payload := (
		'\x1b[0mplain\x1b[38;2;255;128;64mrgb\x1b[48:2::10:20:30mcolon-rgb' +
			'\x1b[4:3;38;5;196;58:2:0:12:34:56munderline-all\x1b[0m\r\n' +
			'\x1b[;5H\x1b[2Kcursor-and-erase\x1b[?25l\x1b[?25h\r\n' +
			'UTF8: café € 日本語 🚀✨\x1b[1;2;3;4;7;9mstyles\x1b[22;23;24;27;29mreset\r\n' + 
		// Overflow and invalid CSI cases: colon in csi_entry, >24 params, 256-digit param.
		'\x1b[:38;2;1;2;3mignored-colon-entry' +
			'\x1b[1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1mtoo-many-params' +
			'\x1b[' + '1'.repeat(256) + 'm256-digit-wrap' + 
		// OSC 8 hyperlink + title (BEL and ST)
		'\x1b]0;title-bel\x07\x1b]8;;https://witty.sh\x1b\\link\x1b]8;;\x07\r\n' +
			'A'.repeat(120)
	).bytes()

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

struct DiffBoxedRecorder {
mut:
	actions []Action
}

pub fn (mut self DiffBoxedRecorder) vt(action ActionKey, value ActionValue) ! {
	self.actions << Action{
		key:   action
		value: value
	}
}

pub fn (mut self DiffBoxedRecorder) vt_print(value ActionPrint) ! {
	self.vt(.print, value)!
}

pub fn (mut self DiffBoxedRecorder) deinit() {}

struct UnboxedParityHandler {
mut:
	events  []string
	apc_buf []u8
	dcs_buf []u8
}

pub fn (mut self UnboxedParityHandler) deinit() {}

pub fn (mut self UnboxedParityHandler) vt_print(value ActionPrint) ! {
	self.events << 'print:${value.cp}'
}

pub fn (mut self UnboxedParityHandler) vt_print_ascii_bytes(run []u8) ! {
	for b in run {
		self.events << 'print:${u32(b)}'
	}
}

pub fn (mut self UnboxedParityHandler) vt_set_attributes(attrs []SgrAttribute) ! {
	for attr in attrs {
		self.events << 'sgr:${attr.tag()}'
	}
}

pub fn (mut self UnboxedParityHandler) vt_erase_line(mode EraseLine, protected bool) {
	self.events << 'el:${mode}:${protected}'
}

pub fn (mut self UnboxedParityHandler) vt_erase_display(mode EraseDisplay, protected bool) ! {
	self.events << 'ed:${mode}:${protected}'
}

pub fn (mut self UnboxedParityHandler) vt_cursor_col(col u16) {
	self.events << 'col:${col}'
}

pub fn (mut self UnboxedParityHandler) vt_cursor_row(row u16) {
	self.events << 'row:${row}'
}

pub fn (mut self UnboxedParityHandler) vt_scroll_up(count uint) ! {
	self.events << 'su:${count}'
}

pub fn (mut self UnboxedParityHandler) vt_scroll_down(count uint) ! {
	self.events << 'sd:${count}'
}

pub fn (mut self UnboxedParityHandler) vt_erase_chars(count uint) {
	self.events << 'ech:${count}'
}

pub fn (mut self UnboxedParityHandler) vt_delete_chars(count uint) {
	self.events << 'dch:${count}'
}

pub fn (mut self UnboxedParityHandler) vt_insert_lines(count uint) {
	self.events << 'il:${count}'
}

pub fn (mut self UnboxedParityHandler) vt_delete_lines(count uint) {
	self.events << 'dl:${count}'
}

pub fn (mut self UnboxedParityHandler) vt_insert_blanks(count uint) {
	self.events << 'ich:${count}'
}

pub fn (mut self UnboxedParityHandler) vt_index() ! {
	self.events << 'ind'
}

pub fn (mut self UnboxedParityHandler) vt_reverse_index() ! {
	self.events << 'ri'
}

pub fn (mut self UnboxedParityHandler) vt_next_line() ! {
	self.events << 'nel'
}

pub fn (mut self UnboxedParityHandler) vt_apc_start() {
	self.apc_buf.clear()
	self.events << 'apc_start'
}

pub fn (mut self UnboxedParityHandler) vt_apc_put(byte_val u8) {
	self.apc_buf << byte_val
}

pub fn (mut self UnboxedParityHandler) vt_apc_put_slice(bytes []u8) {
	self.apc_buf << bytes
}

pub fn (mut self UnboxedParityHandler) vt_apc_end() ! {
	self.events << 'apc_data:${self.apc_buf.bytestr()}'
	self.events << 'apc_end'
}

pub fn (mut self UnboxedParityHandler) vt_dcs_put(byte_val u8) ! {
	self.dcs_buf << byte_val
}

pub fn (mut self UnboxedParityHandler) vt_dcs_put_slice(bytes []u8) ! {
	self.dcs_buf << bytes
}

pub fn (mut self UnboxedParityHandler) vt_start_hyperlink(uri string, id string) ! {
	self.events << 'hl_start:${uri}:${id}'
}

pub fn (mut self UnboxedParityHandler) vt_end_hyperlink() ! {
	self.events << 'hl_end'
}

pub fn (mut self UnboxedParityHandler) vt_window_title(title string) ! {
	self.events << 'title:${title}'
}

pub fn (mut self UnboxedParityHandler) vt_report_pwd(url string) ! {
	self.events << 'pwd:${url}'
}

pub fn (mut self UnboxedParityHandler) vt(action ActionKey, value ActionValue) ! {
	match action {
		.dcs_hook {
			self.dcs_buf.clear()
			self.events << 'dcs_hook'
		}
		.dcs_unhook {
			self.events << 'dcs_data:${self.dcs_buf.bytestr()}'
			self.events << 'dcs_unhook'
		}
		else {
			self.events << 'other:${action}'
		}
	}
}

fn boxed_action_to_event(action ActionKey, value ActionValue, mut apc_buf []u8, mut dcs_buf []u8) ?string {
	match action {
		.print {
			if value is ActionPrint {
				return 'print:${value.cp}'
			}
		}
		.set_attribute {
			if value is SgrAttribute {
				return 'sgr:${value.tag()}'
			}
		}
		.erase_line_right {
			if value is bool {
				return 'el:${EraseLine.right}:${value}'
			}
		}
		.erase_line_left {
			if value is bool {
				return 'el:${EraseLine.left}:${value}'
			}
		}
		.erase_line_complete {
			if value is bool {
				return 'el:${EraseLine.complete}:${value}'
			}
		}
		.erase_line_right_unless_pending_wrap {
			if value is bool {
				return 'el:${EraseLine.right_unless_pending_wrap}:${value}'
			}
		}
		.erase_display_below {
			if value is bool {
				return 'ed:${EraseDisplay.below}:${value}'
			}
		}
		.erase_display_above {
			if value is bool {
				return 'ed:${EraseDisplay.above}:${value}'
			}
		}
		.erase_display_complete {
			if value is bool {
				return 'ed:${EraseDisplay.complete}:${value}'
			}
		}
		.erase_display_scrollback {
			if value is bool {
				return 'ed:${EraseDisplay.scrollback}:${value}'
			}
		}
		.erase_display_scroll_complete {
			if value is bool {
				return 'ed:${EraseDisplay.scroll_complete}:${value}'
			}
		}
		.cursor_col {
			if value is ActionCursorMovement {
				return 'col:${value.value}'
			}
		}
		.cursor_row {
			if value is ActionCursorMovement {
				return 'row:${value.value}'
			}
		}
		.scroll_up {
			if value is uint {
				return 'su:${value}'
			}
		}
		.scroll_down {
			if value is uint {
				return 'sd:${value}'
			}
		}
		.erase_chars {
			if value is uint {
				return 'ech:${value}'
			}
		}
		.delete_chars {
			if value is uint {
				return 'dch:${value}'
			}
		}
		.insert_lines {
			if value is uint {
				return 'il:${value}'
			}
		}
		.delete_lines {
			if value is uint {
				return 'dl:${value}'
			}
		}
		.insert_blanks {
			if value is uint {
				return 'ich:${value}'
			}
		}
		.index {
			return 'ind'
		}
		.reverse_index {
			return 'ri'
		}
		.next_line {
			return 'nel'
		}
		.apc_start {
			apc_buf.clear()
			return 'apc_start'
		}
		.apc_put {
			if value is u8 {
				apc_buf << value
			}
			return none
		}
		.apc_end {
			return 'apc_data:${apc_buf.bytestr()}'
		}
		.dcs_hook {
			dcs_buf.clear()
			return 'dcs_hook'
		}
		.dcs_put {
			if value is u8 {
				dcs_buf << value
			}
			return none
		}
		.dcs_unhook {
			return 'dcs_data:${dcs_buf.bytestr()}'
		}
		.start_hyperlink {
			if value is ActionStartHyperlink {
				return 'hl_start:${value.uri}:${value.id or { '' }}'
			}
		}
		.end_hyperlink {
			return 'hl_end'
		}
		.window_title {
			if value is ActionWindowTitle {
				return 'title:${value.title}'
			}
		}
		.report_pwd {
			if value is ActionReportPwd {
				return 'pwd:${value.url}'
			}
		}
		else {
			return 'other:${action}'
		}
	}
	return none
}

fn test_unboxed_hooks_and_bulk_apc_dcs_osc_parity() ! {
	apc_payload := 'Ga=T,f=100;' + 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+/'.repeat(3)
	dcs_payload := '1;2;data_' + '0123456789abcdef'.repeat(4) + '\x7f_after_del'
	osc_title := 'witty_title_' + 'x'.repeat(80) + '_€'
	payload := ('\x1b[m\x1b[0;1;3;4:3;38;2;12;34;56;48;5;200;58:2:0:1:2:3;999m' +
		'Hello_Unboxed_' + 'A'.repeat(40) +
		'\x1b[5G\x1b[7d\x1b[2J\x1b[?1K\x1b[3S\x1b[2T\x1b[4X\x1b[2P\x1b[3L\x1b[1M\x1b[2@' +
		'\x1bD\x1bM\x1bE' +
		'\x1b_${apc_payload}\x1b\\' +
		'\x9fbulk_c1_apc_${'Z'.repeat(32)}\x9c' +
		'\x1bP1;2\$q${dcs_payload}\x1b\\' +
		'\x1b]0;${osc_title}\x07' +
		'\x1b]7;file://host/home/dev/${'sub/'.repeat(16)}\x1b\\' +
		'\x1b]8;id=myid;https://example.org/path\x1b\\link\x1b]8;;\x07').bytes()

	mut ref_stream := Stream.init[DiffBoxedRecorder](DiffBoxedRecorder{})
	defer { ref_stream.deinit() }
	for b in payload {
		ref_stream.next(b)!
	}
	mut expected := []string{}
	mut apc_buf := []u8{}
	mut dcs_buf := []u8{}
	for act in ref_stream.handler.actions {
		if ev := boxed_action_to_event(act.key, act.value, mut apc_buf, mut dcs_buf) {
			expected << ev
			if act.key == .apc_end {
				expected << 'apc_end'
			} else if act.key == .dcs_unhook {
				expected << 'dcs_unhook'
			}
		}
	}

	for chunk_size in [1, 2, 7, 15, 16, 17, 31, 32, 33, 64, 512, 65536] {
		mut s := Stream.init[UnboxedParityHandler](UnboxedParityHandler{})
		mut pos := 0
		for pos < payload.len {
			end := if pos + chunk_size < payload.len { pos + chunk_size } else { payload.len }
			s.next_slice(payload[pos..end])!
			pos = end
		}
		assert s.handler.events == expected
		s.deinit()
	}

	// Also verify ReadonlyHandler state parity across the full mixed stream.
	run_chunked_vs_byte_parity(10, 40, payload, [1, 3, 15, 16, 17, 31, 32, 33, 64, 512])!
}
