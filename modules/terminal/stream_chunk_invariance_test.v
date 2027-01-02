module terminal

import crypto.sha256
import hash.fnv1a
import osc
import os
import simd
import strings

struct InvarianceHandler {
mut:
	readonly ReadonlyHandler
	events   []string
	apc_buf  []u8
	dcs_buf  []u8
}

fn InvarianceHandler.init(mut term Terminal) InvarianceHandler {
	return InvarianceHandler{
		readonly: ReadonlyHandler.init(mut term)
	}
}

fn (mut self InvarianceHandler) deinit() {
	self.readonly.deinit()
}

@[inline]
fn (mut self InvarianceHandler) vt_print(value ActionPrint) ! {
	self.readonly.vt_print(value)!
}

@[inline]
fn (mut self InvarianceHandler) vt_print_run(run []u32) ! {
	self.readonly.vt_print_run(run)!
}

@[inline]
fn (mut self InvarianceHandler) vt_print_ascii_bytes(run []u8) ! {
	self.readonly.vt_print_ascii_bytes(run)!
}

@[inline]
fn (mut self InvarianceHandler) vt_linefeed() ! {
	self.readonly.vt_linefeed()!
}

@[inline]
fn (mut self InvarianceHandler) vt_carriage_return() {
	self.readonly.vt_carriage_return()
}

@[inline]
fn (mut self InvarianceHandler) vt_backspace() {
	self.readonly.vt_backspace()
}

@[inline]
fn (mut self InvarianceHandler) vt_horizontal_tab(count u16) {
	self.readonly.vt_horizontal_tab(count)
}

@[inline]
fn (mut self InvarianceHandler) vt_cursor_up(value u16) {
	self.readonly.vt_cursor_up(value)
}

@[inline]
fn (mut self InvarianceHandler) vt_cursor_down(value u16) {
	self.readonly.vt_cursor_down(value)
}

@[inline]
fn (mut self InvarianceHandler) vt_cursor_left(value u16) {
	self.readonly.vt_cursor_left(value)
}

@[inline]
fn (mut self InvarianceHandler) vt_cursor_right(value u16) {
	self.readonly.vt_cursor_right(value)
}

@[inline]
fn (mut self InvarianceHandler) vt_cursor_pos(row u16, col u16) {
	self.readonly.vt_cursor_pos(row, col)
}

@[inline]
fn (mut self InvarianceHandler) vt_cursor_col(col u16) {
	self.readonly.vt_cursor_col(col)
}

@[inline]
fn (mut self InvarianceHandler) vt_cursor_row(row u16) {
	self.readonly.vt_cursor_row(row)
}

@[inline]
fn (mut self InvarianceHandler) vt_erase_line(mode EraseLine, protected bool) {
	self.readonly.vt_erase_line(mode, protected)
}

@[inline]
fn (mut self InvarianceHandler) vt_erase_display(mode EraseDisplay, protected bool) ! {
	self.readonly.vt_erase_display(mode, protected)!
}

@[inline]
fn (mut self InvarianceHandler) vt_scroll_up(count uint) ! {
	self.readonly.vt_scroll_up(count)!
}

@[inline]
fn (mut self InvarianceHandler) vt_scroll_down(count uint) ! {
	self.readonly.vt_scroll_down(count)!
}

@[inline]
fn (mut self InvarianceHandler) vt_erase_chars(count uint) {
	self.readonly.vt_erase_chars(count)
}

@[inline]
fn (mut self InvarianceHandler) vt_delete_chars(count uint) {
	self.readonly.vt_delete_chars(count)
}

@[inline]
fn (mut self InvarianceHandler) vt_insert_lines(count uint) {
	self.readonly.vt_insert_lines(count)
}

@[inline]
fn (mut self InvarianceHandler) vt_delete_lines(count uint) {
	self.readonly.vt_delete_lines(count)
}

@[inline]
fn (mut self InvarianceHandler) vt_insert_blanks(count uint) {
	self.readonly.vt_insert_blanks(count)
}

@[inline]
fn (mut self InvarianceHandler) vt_index() ! {
	self.readonly.vt_index()!
}

@[inline]
fn (mut self InvarianceHandler) vt_reverse_index() ! {
	self.readonly.vt_reverse_index()!
}

@[inline]
fn (mut self InvarianceHandler) vt_next_line() ! {
	self.readonly.vt_next_line()!
}

@[inline]
fn (mut self InvarianceHandler) vt_set_attribute(attr SgrAttribute) ! {
	self.readonly.vt_set_attribute(attr)!
}

@[inline]
fn (mut self InvarianceHandler) vt_set_attributes(attrs []SgrAttribute) ! {
	self.readonly.vt_set_attributes(attrs)!
}

fn (mut self InvarianceHandler) vt_apc_start() {
	self.apc_buf.clear()
}

fn (mut self InvarianceHandler) vt_apc_put(byte_val u8) {
	self.apc_buf << byte_val
}

fn (mut self InvarianceHandler) vt_apc_put_slice(bytes []u8) {
	self.apc_buf << bytes
}

fn (mut self InvarianceHandler) vt_apc_end() ! {
	self.events << 'apc:${self.apc_buf.bytestr()}'
	self.apc_buf.clear()
}

fn (mut self InvarianceHandler) vt_dcs_put(byte_val u8) ! {
	self.dcs_buf << byte_val
}

fn (mut self InvarianceHandler) vt_dcs_put_slice(bytes []u8) ! {
	self.dcs_buf << bytes
}

fn (mut self InvarianceHandler) vt_start_hyperlink(uri string, id string) ! {
	self.events << 'link_start:${id}:${uri}'
	self.readonly.vt_start_hyperlink(uri, id)!
}

fn (mut self InvarianceHandler) vt_end_hyperlink() ! {
	self.events << 'link_end'
	self.readonly.vt_end_hyperlink()!
}

fn (mut self InvarianceHandler) vt_window_title(title string) ! {
	self.events << 'title:${title}'
	self.readonly.vt_window_title(title)!
}

fn (mut self InvarianceHandler) vt_report_pwd(url string) ! {
	self.events << 'pwd:${url}'
	self.readonly.vt_report_pwd(url)!
}

fn format_color_operation(value ActionColorOperation) string {
	mut parts := []string{}
	for idx in 0 .. value.requests.len {
		req := value.requests.at(idx)
		match req {
			osc.ColorRequestQuery {
				parts << 'q:${req.target}'
			}
			osc.ColorRequestSet {
				parts << 's:${req.target}:${req.color.r},${req.color.g},${req.color.b}'
			}
			osc.ColorRequestReset {
				parts << 'r:${req.target}'
			}
			osc.ColorRequestResetPalette {
				parts << 'rp'
			}
			osc.ColorRequestResetSpecial {
				parts << 'rs'
			}
		}
	}
	return 'color_op:${value.op}:${value.terminator}:[${parts.join(',')}]'
}

fn (mut self InvarianceHandler) vt(action ActionKey, value ActionValue) ! {
	match action {
		.bell {
			self.events << 'bell'
		}
		.enquiry {
			self.events << 'enquiry'
		}
		.request_mode {
			if value is ActionMode {
				self.events << 'request_mode:${value.mode}'
			}
		}
		.request_mode_unknown {
			if value is ActionRawMode {
				self.events << 'request_mode_unknown:${value.mode}:${value.ansi}'
			}
		}
		.size_report {
			if value is SizeReportStyle {
				self.events << 'size_report:${value}'
			}
		}
		.xtversion {
			self.events << 'xtversion'
		}
		.device_attributes {
			if value is DeviceAttributeReq {
				self.events << 'da:${value}'
			}
		}
		.device_status {
			if value is ActionDeviceStatus {
				self.events << 'dsr:${value.request}'
			}
		}
		.kitty_keyboard_query {
			self.events << 'kitty_kbd_query'
		}
		.title_push {
			self.events << 'title_push:${value}'
		}
		.title_pop {
			self.events << 'title_pop:${value}'
		}
		.show_desktop_notification {
			if value is ActionShowDesktopNotification {
				self.events << 'notify:${value.title}:${value.body}'
			}
		}
		.progress_report {
			if value is osc.ProgressReport {
				self.events << 'progress:${value.state}'
			}
		}
		.clipboard_contents {
			if value is ActionClipboardContents {
				self.events << 'clipboard:${value.kind}:${value.data}'
			}
		}
		.dcs_hook {
			self.dcs_buf.clear()
			if value is DCSAction {
				self.events << 'dcs_hook:${value.intermediates.hex()}:${value.params}:${value.final_byte}'
			}
		}
		.dcs_unhook {
			self.events << 'dcs:${self.dcs_buf.bytestr()}'
			self.dcs_buf.clear()
		}
		.semantic_prompt {
			if value is osc.SemanticPrompt {
				self.events << 'semantic:${value.action}'
			}
		}
		.color_operation {
			if value is ActionColorOperation {
				self.events << format_color_operation(value)
			}
		}
		.kitty_color_report {
			self.events << 'kitty_color:${value}'
		}
		else {}
	}
	self.readonly.vt(action, value)!
}

// BoxedOnlyHandler intentionally omits unboxed vt_* hooks so boxed Stream.vt
// dispatch can be cross-checked against unboxed SIMD/batch dispatch.
struct BoxedOnlyHandler {
mut:
	inner InvarianceHandler
}

fn BoxedOnlyHandler.init(mut term Terminal) BoxedOnlyHandler {
	return BoxedOnlyHandler{
		inner: InvarianceHandler.init(mut term)
	}
}

fn (mut self BoxedOnlyHandler) deinit() {
	self.inner.deinit()
}

@[inline]
fn (mut self BoxedOnlyHandler) vt_print(value ActionPrint) ! {
	self.inner.vt_print(value)!
}

fn (mut self BoxedOnlyHandler) vt(action ActionKey, value ActionValue) ! {
	match action {
		.apc_start {
			self.inner.vt_apc_start()
			return
		}
		.apc_put {
			if value is u8 {
				self.inner.vt_apc_put(value)
			}
			return
		}
		.apc_end {
			self.inner.vt_apc_end()!
			return
		}
		.dcs_put {
			if value is u8 {
				self.inner.vt_dcs_put(value)!
			}
			return
		}
		.start_hyperlink {
			if value is ActionStartHyperlink {
				id := value.id or { '' }
				self.inner.vt_start_hyperlink(value.uri, id)!
			}
			return
		}
		.end_hyperlink {
			self.inner.vt_end_hyperlink()!
			return
		}
		.window_title {
			if value is ActionWindowTitle {
				self.inner.vt_window_title(value.title)!
			}
			return
		}
		.report_pwd {
			if value is ActionReportPwd {
				self.inner.vt_report_pwd(value.url)!
			}
			return
		}
		else {}
	}
	self.inner.vt(action, value)!
}

struct StreamRunResult {
mut:
	term   Terminal
	events []string
}

fn (mut self StreamRunResult) deinit() {
	self.term.deinit()
}

fn run_stream_chunks(rows u16, cols u16, payload []u8, chunk_lens []int) !StreamRunResult {
	mut term := Terminal.init(Options{
		rows: rows
		cols: cols
	})!
	mut stream := Stream.init_alloc[InvarianceHandler](voidptr(1), InvarianceHandler.init(mut term))
	defer {
		stream.deinit()
	}
	mut pos := 0
	for chunk_len in chunk_lens {
		if pos >= payload.len {
			break
		}
		end := if pos + chunk_len < payload.len { pos + chunk_len } else { payload.len }
		stream.next_slice(payload[pos..end])!
		pos = end
	}
	if pos < payload.len {
		stream.next_slice(payload[pos..])!
	}
	return StreamRunResult{
		term:   term
		events: stream.handler.events.clone()
	}
}

fn run_stream_bytewise(rows u16, cols u16, payload []u8) !StreamRunResult {
	mut term := Terminal.init(Options{
		rows: rows
		cols: cols
	})!
	mut stream := Stream.init_alloc[InvarianceHandler](voidptr(1), InvarianceHandler.init(mut term))
	defer {
		stream.deinit()
	}
	for b in payload {
		stream.next(b)!
	}
	return StreamRunResult{
		term:   term
		events: stream.handler.events.clone()
	}
}

fn run_stream_boxed_whole(rows u16, cols u16, payload []u8) !StreamRunResult {
	mut term := Terminal.init(Options{
		rows: rows
		cols: cols
	})!
	mut stream := Stream.init_alloc[BoxedOnlyHandler](voidptr(1), BoxedOnlyHandler.init(mut term))
	defer {
		stream.deinit()
	}
	stream.next_slice(payload)!
	return StreamRunResult{
		term:   term
		events: stream.handler.inner.events.clone()
	}
}

fn compare_screen_state(label string, a &Screen, b &Screen, rows u16, cols u16) ![]string {
	mut diffs := []string{}
	if a.cursor.x != b.cursor.x || a.cursor.y != b.cursor.y {
		diffs << '${label}.cursor pos (${a.cursor.x},${a.cursor.y}) != (${b.cursor.x},${b.cursor.y})'
	}
	if a.cursor.pending_wrap != b.cursor.pending_wrap {
		diffs << '${label}.cursor.pending_wrap ${a.cursor.pending_wrap} != ${b.cursor.pending_wrap}'
	}
	if a.cursor.cursor_style != b.cursor.cursor_style {
		diffs << '${label}.cursor.cursor_style ${a.cursor.cursor_style} != ${b.cursor.cursor_style}'
	}
	if a.cursor.is_protected != b.cursor.is_protected {
		diffs << '${label}.cursor.is_protected ${a.cursor.is_protected} != ${b.cursor.is_protected}'
	}
	if !a.cursor.style.eql(&b.cursor.style) {
		diffs << '${label}.cursor.style mismatch: ${a.cursor.style} != ${b.cursor.style}'
	}
	if a.cursor.semantic_content != b.cursor.semantic_content {
		diffs << '${label}.cursor.semantic_content ${a.cursor.semantic_content} != ${b.cursor.semantic_content}'
	}
	if a.cursor.hyperlink_state != b.cursor.hyperlink_state {
		diffs << '${label}.cursor.hyperlink_state ${a.cursor.hyperlink_state} != ${b.cursor.hyperlink_state}'
	}
	if a.protected_mode != b.protected_mode {
		diffs << '${label}.protected_mode ${a.protected_mode} != ${b.protected_mode}'
	}
	if a.charset != b.charset {
		diffs << '${label}.charset ${a.charset} != ${b.charset}'
	}
	if a.kitty_keyboard != b.kitty_keyboard {
		diffs << '${label}.kitty_keyboard mismatch'
	}
	if a.saved_cursor != b.saved_cursor {
		diffs << '${label}.saved_cursor mismatch'
	}

	a_dump := a.dump_string_alloc(.screen)!
	b_dump := b.dump_string_alloc(.screen)!
	if a_dump != b_dump {
		diffs << '${label}.dump_string mismatch'
	}

	for y in u32(0) .. u32(rows) {
		a_row_pin := a.pages.pin(Point.new(.active, Coordinate{
			x: 0
			y: y
		})) or { continue }
		b_row_pin := b.pages.pin(Point.new(.active, Coordinate{
			x: 0
			y: y
		})) or { continue }
		ar := a_row_pin.row_and_cell().row
		br := b_row_pin.row_and_cell().row
		if ar.header.wrap != br.header.wrap || ar.header.styled != br.header.styled
			|| ar.header.grapheme != br.header.grapheme
			|| ar.header.hyperlink != br.header.hyperlink
			|| ar.header.semantic_prompt != br.header.semantic_prompt {
			diffs << '${label}.row[${y}].header mismatch'
			break
		}
		for x in u16(0) .. cols {
			ap := a.pages.pin(Point.new(.active, Coordinate{
				x: x
				y: y
			})) or { continue }
			bp := b.pages.pin(Point.new(.active, Coordinate{
				x: x
				y: y
			})) or { continue }
			ac := ap.row_and_cell().cell
			bc := bp.row_and_cell().cell
			if ac.content_tag != bc.content_tag || ac.codepoint != bc.codepoint
				|| ac.wide != bc.wide || ac.is_protected != bc.is_protected
				|| ac.has_hyperlink != bc.has_hyperlink
				|| ac.semantic_content != bc.semantic_content {
				diffs << '${label}.cell(${x},${y}) fields differ: (${ac.content_tag}, cp=0x${ac.codepoint:x}, wide=${ac.wide}) != (${bc.content_tag}, cp=0x${bc.codepoint:x}, wide=${bc.wide})'
				return diffs
			}
			if ac.content_tag == .bg_color_palette
				&& ac.color_palette() != bc.color_palette() {
				diffs << '${label}.cell(${x},${y}) bg_palette ${ac.color_palette()} != ${bc.color_palette()}'
				return diffs
			}
			if ac.content_tag == .bg_color_rgb && (ac.color_rgb_r() != bc.color_rgb_r()
				|| ac.color_rgb_g() != bc.color_rgb_g()
				|| ac.color_rgb_b() != bc.color_rgb_b()) {
				diffs << '${label}.cell(${x},${y}) bg_rgb differs'
				return diffs
			}
			as_style := ap.style(ac)
			bs_style := bp.style(bc)
			if !as_style.eql(&bs_style) {
				diffs << '${label}.cell(${x},${y}) style mismatch'
				return diffs
			}
			if ac.has_grapheme() {
				ag := ap.grapheme(ac) or { []u32{} }
				bg := bp.grapheme(bc) or { []u32{} }
				if ag != bg {
					diffs << '${label}.cell(${x},${y}) grapheme ${ag} != ${bg}'
					return diffs
				}
			}
			if ac.has_hyperlink {
				a_hid := ap.node.data.lookup_hyperlink(ac)
				b_hid := bp.node.data.lookup_hyperlink(bc)
				a_hl := if hid := a_hid { ap.node.data.hyperlink_set.get(hid) } else { Hyperlink{} }
				b_hl := if hid := b_hid { bp.node.data.hyperlink_set.get(hid) } else { Hyperlink{} }
				if a_hl != b_hl {
					diffs << '${label}.cell(${x},${y}) hyperlink ${a_hl} != ${b_hl}'
					return diffs
				}
			}
		}
	}
	return diffs
}

fn compare_terminal_states(a &Terminal, a_events []string, b &Terminal, b_events []string) ![]string {
	mut diffs := []string{}
	if a.rows != b.rows || a.cols != b.cols {
		diffs << 'dims (${a.rows}x${a.cols}) != (${b.rows}x${b.cols})'
		return diffs
	}
	if a.screens.active_key != b.screens.active_key {
		diffs << 'active_screen ${a.screens.active_key} != ${b.screens.active_key}'
	}
	if a.modes.values.data != b.modes.values.data || a.modes.saved.data != b.modes.saved.data
		|| a.modes.default.data != b.modes.default.data {
		diffs << 'modes values/saved/default differ: (0x${a.modes.values.data:x}, 0x${a.modes.saved.data:x}) != (0x${b.modes.values.data:x}, 0x${b.modes.saved.data:x})'
	}
	if a.scrolling_region != b.scrolling_region {
		diffs << 'scrolling_region ${a.scrolling_region} != ${b.scrolling_region}'
	}
	if a.colors != b.colors {
		diffs << 'colors differ'
	}
	if a.mouse_shape != b.mouse_shape {
		diffs << 'mouse_shape ${a.mouse_shape} != ${b.mouse_shape}'
	}
	if a.status_display != b.status_display {
		diffs << 'status_display ${a.status_display} != ${b.status_display}'
	}
	if a.previous_char != b.previous_char {
		diffs << 'previous_char ${a.previous_char} != ${b.previous_char}'
	}
	if a.flags.mouse_event() != b.flags.mouse_event()
		|| a.flags.mouse_format() != b.flags.mouse_format()
		|| a.flags.mouse_shift_capture() != b.flags.mouse_shift_capture()
		|| a.flags.modify_other_keys_2() != b.flags.modify_other_keys_2()
		|| a.flags.dirty() != b.flags.dirty() {
		diffs << 'flags differ'
	}
	if a.tabstops.cols != b.tabstops.cols
		|| a.tabstops.prealloc_stops != b.tabstops.prealloc_stops
		|| a.tabstops.dynamic_stops != b.tabstops.dynamic_stops {
		diffs << 'tabstops differ'
	}
	if a_events != b_events {
		diffs << 'events differ: len ${a_events.len} != ${b_events.len} (${a_events} != ${b_events})'
	}
	if a_primary := a.screens.get(.primary) {
		if b_primary := b.screens.get(.primary) {
			diffs << compare_screen_state('primary', a_primary, b_primary, a.rows, a.cols)!
		} else {
			diffs << 'primary screen missing on target'
		}
	}
	a_alt := a.screens.get(.alternate)
	b_alt := b.screens.get(.alternate)
	if a_alt != none || b_alt != none {
		if a_s := a_alt {
			if b_s := b_alt {
				diffs << compare_screen_state('alternate', a_s, b_s, a.rows, a.cols)!
			} else {
				diffs << 'alternate screen missing on target'
			}
		} else {
			diffs << 'alternate screen missing on reference'
		}
	}
	return diffs
}

fn simd_mode_label() string {
	$if !js && !wasm32 && !no_simd ? {
		return 'simd_enabled'
	}
	return 'no_simd'
}

fn run_stream_chunks_with_fault(rows u16, cols u16, payload []u8, chunk_lens []int, fault_offset int) !StreamRunResult {
	if fault_offset < 0 || fault_offset >= payload.len {
		return run_stream_chunks(rows, cols, payload, chunk_lens)
	}
	mut mutated := payload.clone()
	mutated[fault_offset] = mutated[fault_offset] ^ 0x01
	return run_stream_chunks(rows, cols, mutated, chunk_lens)
}

fn find_first_divergent_offset_with_fault(rows u16, cols u16, payload []u8, chunk_lens []int, fault_offset int) !int {
	mut pos := 0
	for chunk_len in chunk_lens {
		if pos >= payload.len {
			break
		}
		next_pos := if pos + chunk_len < payload.len { pos + chunk_len } else { payload.len }
		// Check prefix at chunk boundary next_pos vs bytewise prefix payload[..next_pos].
		mut ref_res := run_stream_bytewise(rows, cols, payload[..next_pos])!
		mut got_res := run_stream_chunks_with_fault(rows, cols, payload[..next_pos],
			chunk_lens, fault_offset)!
		diffs := compare_terminal_states(&ref_res.term, ref_res.events, &got_res.term, got_res.events)!
		ref_res.deinit()
		got_res.deinit()
		if diffs.len > 0 {
			// Refine earliest offset inside [pos+1 .. next_pos] where prefix diverges.
			for k in pos + 1 .. next_pos + 1 {
				mut r_k := run_stream_bytewise(rows, cols, payload[..k])!
				mut g_k := run_stream_chunks_with_fault(rows, cols, payload[..k], chunk_lens,
					fault_offset)!
				d_k := compare_terminal_states(&r_k.term, r_k.events, &g_k.term, g_k.events)!
				r_k.deinit()
				g_k.deinit()
				if d_k.len > 0 {
					return k - 1
				}
			}
			return pos
		}
		pos = next_pos
	}
	return payload.len
}

fn find_first_divergent_offset(rows u16, cols u16, payload []u8, chunk_lens []int) !int {
	return find_first_divergent_offset_with_fault(rows, cols, payload, chunk_lens, -1)
}

fn format_failure_fixture(name string, rows u16, cols u16, first_offset int, payload []u8, chunk_lens []int, diffs []string) string {
	replay_end := if first_offset + 16 < payload.len { first_offset + 16 } else { payload.len }
	mut sb := strings.new_builder(256)
	sb.writeln('name=${name}')
	sb.writeln('simd_mode=${simd_mode_label()}')
	sb.writeln('grid=${rows}x${cols}')
	sb.writeln('first_divergent_offset=${first_offset}')
	sb.writeln('chunk_splits=${chunk_lens}')
	sb.writeln('diffs=${diffs.join('; ')}')
	sb.writeln('bytes_hex=${payload.hex()}')
	sb.writeln('minimal_replay_hex=${payload[..replay_end].hex()}')
	return sb.str()
}

fn write_invariance_failure_fixture(name string, rows u16, cols u16, first_offset int, payload []u8, chunk_lens []int, diffs []string) string {
	fixture_text := format_failure_fixture(name, rows, cols, first_offset, payload, chunk_lens,
		diffs)
	mut safe_name := name.replace(' ', '_').replace('/', '_')
	if safe_name.len > 48 {
		safe_name = safe_name[..48]
	}
	out_path := os.join_path(os.temp_dir(), 'witty_vt_invariance_failure_${safe_name}.txt')
	os.write_file(out_path, fixture_text) or {}
	return out_path
}

fn fail_with_invariance_fixture(name string, rows u16, cols u16, payload []u8, chunk_lens []int, diffs []string) ! {
	first_offset := find_first_divergent_offset(rows, cols, payload, chunk_lens) or { 0 }
	fixture_text := format_failure_fixture(name, rows, cols, first_offset, payload, chunk_lens,
		diffs)
	out_path := write_invariance_failure_fixture(name, rows, cols, first_offset, payload,
		chunk_lens, diffs)
	assert false, 'VT parser chunk invariance mismatch (fixture written to ${out_path}):\n${fixture_text}'
}

fn assert_run_matches_ref(name string, rows u16, cols u16, payload []u8, chunk_lens []int, ref_res &StreamRunResult) ! {
	mut got_res := run_stream_chunks(rows, cols, payload, chunk_lens)!
	defer {
		got_res.deinit()
	}
	diffs := compare_terminal_states(&ref_res.term, ref_res.events, &got_res.term, got_res.events)!
	if diffs.len > 0 {
		fail_with_invariance_fixture(name, rows, cols, payload, chunk_lens, diffs)!
	}
}

struct CorpusEntry {
	name    string
	rows    u16
	cols    u16
	payload []u8
}

fn build_short_corpus() []CorpusEntry {
	return [
		CorpusEntry{
			name:    'utf8_multibyte_and_malformed'
			rows:    8
			cols:    32
			payload: ('Aé€漢🚀🦀𝄞\r\n' +
				'\xff\x1b[31mR\xc2\x1b[0mZ\xe0\xa0\x1b[1mB\xf0\x90\x80\x1b[0mE').bytes()
		},
		CorpusEntry{
			name:    'grapheme_zwj_variation'
			rows:    8
			cols:    32
			payload: ('\x1b[?2027hcafe\u0301 a\u0308\u0323 ' +
				'\U0001f469\u200d\U0001f4bb ' +
				'\u2764\ufe0f \U0001f1fa\U0001f1f8').bytes()
		},
		CorpusEntry{
			name:    'osc_terminators_and_commands'
			rows:    8
			cols:    40
			payload: ('\x1b]0;bel-title\x07\x1b]2;st-title\x1b\\' +
				'\x1b]7;file://host/work\x07' +
				'\x1b]8;id=k1;https://witty.sh/a\x1b\\L1\x1b]8;;\x07' +
				'\x1b]133;A\x07>\x1b]133;B\x07cmd\x1b]133;C\x1b\\out\x1b]133;D;0\x07' +
				'\x1b]4;1;rgb:ff/10/20\x07\x1b]10;?\x1b\\\x1b]52;c;?\x07').bytes()
		},
		CorpusEntry{
			name:    'csi_private_subparams_long'
			rows:    10
			cols:    40
			payload: ('\x1b[?25l\x1b[>4;2m\x1b[5 q\x1b[;5HXY\x1b[2K' +
				'\x1b[4:3;38:2::10:20:30;58:2:0:12:34:56mS' +
				'\x1b[1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1;1mM' +
				'\x1b[' + '9'.repeat(256) + 'm\x1b[?25h').bytes()
		},
		CorpusEntry{
			name:    'sgr_attributes_resets'
			rows:    8
			cols:    40
			payload: ('\x1b[31;44mA\x1b[92;103mB\x1b[39;49mC' +
				'\x1b[38;5;196;48;5;27mD' +
				'\x1b[38;2;1;20;255mF\x1b[48;2;30;4;5;1mB\x1b[58;2;6;7;8mU\x1b[0m' +
				'\x1b[38;2;200;100;50;48;2;10;20;30mE' +
				'\x1b[1;2;3;4;5;7;8;9;53mF' +
				'\x1b[22;23;24;25;27;28;29;55;59mG\x1b[0mH').bytes()
		},
		CorpusEntry{
			name:    'alt_screen_transitions'
			rows:    8
			cols:    32
			payload: ('PRI\x1b[32m1\x1b7\x1b[?1049h' +
				'\x1b[2;3H\x1b[41mALT\x1b[1S\x1b[?1049l' +
				'\x1b8!\x1b[?47hB\x1b[?47lC').bytes()
		},
		CorpusEntry{
			name:    'replies_dcs_apc_charsets'
			rows:    8
			cols:    32
			payload: ('\x05\x07\x1b[c\x1b[>c\x1b[5n\x1b[6n\x1b[?25$p\x1b[>q\x1b[?u' +
				'\x1b[>1u\x1b[<1u\x1b_Gi=1,a=q;\x1b\\\x1bP1\$r0 q\x1b\\' +
				'\x1b(0lqqk\x1b(B').bytes()
		},
	]
}

fn inv_prng(state u64) u64 {
	mut x := state
	x ^= x << 13
	x ^= x >> 7
	x ^= x << 17
	return x
}

fn build_seeded_long_stream(seed u64, target_bytes int) []u8 {
	snippets := [
		'ascii_run_0123456789_ABCDEFGHIJKLMNOPQRSTUVWXYZ '.bytes(),
		'café € 日本語 🚀✨ '.bytes(),
		'\x1b[?2027he\u0301 \U0001f469\u200d\U0001f4bb \u2764\ufe0f '.bytes(),
		'\x1b[38;2;240;120;60;48:2::12:24:36;4:3mRGB\x1b[0m '.bytes(),
		'\x1b[38;5;208;1;3m256\x1b[22;23;39m '.bytes(),
		'\x1b[2;4H\x1b[K\x1b[1;1H'.bytes(),
		'\x1b]0;win-title\x07\x1b]2;win-st\x1b\\\x1b]7;file://host/p\x07'.bytes(),
		'\x1b]8;id=l1;https://witty.sh\x1b\\link\x1b]8;;\x07'.bytes(),
		'\x1b]133;A\x07$\x1b]133;B\x07ls\x1b]133;C\x1b\\ok\x1b]133;D;0\x07'.bytes(),
		'\x1b[?1049h\x1b[1;1HALT\x1b[2K\x1b[?1049l'.bytes(),
		'\x1b[c\x1b[6n\x1b[?25$p\x1b_Gi=7,a=q;\x1b\\\x1bP1\$r0 q\x1b\\\r\n'.bytes(),
		[u8(0xff), 0x1b, `[`, `0`, `m`, `X`],
	]
	mut out := []u8{cap: target_bytes + 128}
	mut rng := seed
	for out.len < target_bytes {
		rng = inv_prng(rng)
		out << snippets[int(rng % u64(snippets.len))]
	}
	return out
}

fn boundary_cut_plan(total_len int, seed u64, base_sizes []int) []int {
	mut cuts := []int{}
	mut pos := 0
	mut rng := seed
	for pos < total_len {
		rng = inv_prng(rng)
		chunk := base_sizes[int(rng % u64(base_sizes.len))]
		cuts << chunk
		pos += chunk
	}
	return cuts
}

fn serialize_style_canonical(mut sb strings.Builder, st CellStyle) {
	sb.write_string('${st.flags.int():x}:${st.fg_color}:${st.bg_color}:${st.underline_color}')
}

fn serialize_screen_canonical(mut sb strings.Builder, label string, s &Screen, rows u16, cols u16) ! {
	sb.write_string('[${label}:')
	sb.write_string('cur=${s.cursor.x},${s.cursor.y},${s.cursor.pending_wrap},${s.cursor.cursor_style},${s.cursor.is_protected},${s.cursor.semantic_content},${s.cursor.hyperlink_state},')
	serialize_style_canonical(mut sb, s.cursor.style)
	sb.write_string(';saved=${s.saved_cursor};prot=${s.protected_mode};cs=${s.charset};kbd=${s.kitty_keyboard};')
	sb.write_string('dump=${s.dump_string_alloc(.screen)!};')
	for y in u32(0) .. u32(rows) {
		row_pin := s.pages.pin(Point.new(.active, Coordinate{
			x: 0
			y: y
		})) or { continue }
		rh := row_pin.row_and_cell().row.header
		sb.write_string('r${y}:${u8(rh.wrap)},${u8(rh.styled)},${u8(rh.grapheme)},${u8(rh.hyperlink)},${u8(rh.semantic_prompt)}|')
		for x in u16(0) .. cols {
			cp_pin := s.pages.pin(Point.new(.active, Coordinate{
				x: x
				y: y
			})) or { continue }
			cell := cp_pin.row_and_cell().cell
			sb.write_string('${x}=${u8(cell.content_tag)}:${cell.codepoint:x}:${u8(cell.wide)}:${u8(cell.is_protected)}:${u8(cell.has_hyperlink)}:${u8(cell.semantic_content)}:')
			if cell.content_tag == .bg_color_palette {
				sb.write_string('bp${cell.color_palette()}:')
			} else if cell.content_tag == .bg_color_rgb {
				sb.write_string('br${cell.color_rgb_r()},${cell.color_rgb_g()},${cell.color_rgb_b()}:')
			}
			serialize_style_canonical(mut sb, cp_pin.style(cell))
			if cell.has_grapheme() {
				g := cp_pin.grapheme(cell) or { []u32{} }
				sb.write_string(':g${g}')
			}
			if cell.has_hyperlink {
				hid := cp_pin.node.data.lookup_hyperlink(cell)
				hl := if id := hid { cp_pin.node.data.hyperlink_set.get(id) } else { Hyperlink{} }
				sb.write_string(':hl(${hl.id},${hl.uri})')
			}
			sb.write_u8(`;`)
		}
	}
	sb.write_u8(`]`)
}

fn canonical_state_digest(res &StreamRunResult) !string {
	primary := res.term.screens.get(.primary) or { return error('missing primary screen') }
	mut sb := strings.new_builder(2048)
	sb.write_string('dims=${res.term.rows}x${res.term.cols};')
	sb.write_string('active=${res.term.screens.active_key};')
	sb.write_string('modes=${res.term.modes.values.data}:${res.term.modes.saved.data}:${res.term.modes.default.data};')
	sb.write_string('scroll=${res.term.scrolling_region.top},${res.term.scrolling_region.bottom},${res.term.scrolling_region.left},${res.term.scrolling_region.right};')
	sb.write_string('colors=${res.term.colors};')
	sb.write_string('mouse=${res.term.mouse_shape};status=${res.term.status_display};prev=${res.term.previous_char};')
	sb.write_string('flags=${res.term.flags.mouse_event()},${res.term.flags.mouse_format()},${res.term.flags.mouse_shift_capture()},${res.term.flags.modify_other_keys_2()},${res.term.flags.dirty().int()};')
	sb.write_string('tabstops=${res.term.tabstops.cols}:${res.term.tabstops.prealloc_stops}:${res.term.tabstops.dynamic_stops};')
	sb.write_string('events=${res.events.join('|')};')
	serialize_screen_canonical(mut sb, 'primary', primary, res.term.rows, res.term.cols)!
	if alt := res.term.screens.get(.alternate) {
		serialize_screen_canonical(mut sb, 'alternate', alt, res.term.rows, res.term.cols)!
	}
	raw := sb.str()
	digest := sha256.sum(raw.bytes())
	h := fnv1a.sum64(raw.bytes())
	return '${digest.hex()}:${h:016x}'
}

fn test_corpus_every_split_point_and_bytewise() ! {
	corpus := build_short_corpus()
	for entry in corpus {
		mut byte_res := run_stream_bytewise(entry.rows, entry.cols, entry.payload)!
		defer {
			byte_res.deinit()
		}
		// Whole single-slice feed vs bytewise scalar feed
		assert_run_matches_ref('${entry.name}_whole', entry.rows, entry.cols, entry.payload,
			[entry.payload.len], &byte_res)!

		// Every single split point 0..len
		for split in 0 .. entry.payload.len + 1 {
			assert_run_matches_ref('${entry.name}_split_${split}', entry.rows, entry.cols,
				entry.payload, [split, entry.payload.len - split], &byte_res)!
		}
	}
}

fn test_long_seeded_streams_boundary_cuts_16_32_64() ! {
	seeds := [u64(0x13579bdf2468ace1), u64(0x9e3779b97f4a7c15), u64(0xfeedfacecafebeef)]
	fixed_boundaries := [15, 16, 17, 31, 32, 33, 63, 64, 65]
	for idx, seed in seeds {
		payload := build_seeded_long_stream(seed, 3072)
		mut byte_res := run_stream_bytewise(24, 80, payload)!
		defer {
			byte_res.deinit()
		}
		assert_run_matches_ref('long_${idx}_whole', 24, 80, payload, [payload.len], &byte_res)!

		for sz in fixed_boundaries {
			mut cuts := []int{}
			mut pos := 0
			for pos < payload.len {
				cuts << sz
				pos += sz
			}
			assert_run_matches_ref('long_${idx}_fixed_${sz}', 24, 80, payload, cuts, &byte_res)!
		}

		// Variable cuts specifically crossing 16/32/64-byte boundaries and single bytes
		cut_sets := [
			[1, 15, 16, 17, 31, 32, 33, 63, 64, 65],
			[14, 15, 16, 17, 18],
			[30, 31, 32, 33, 34],
			[62, 63, 64, 65, 66],
			[1, 2, 3, 4, 5, 7, 11, 19, 37, 73],
		]
		for c_idx, base in cut_sets {
			cuts := boundary_cut_plan(payload.len, seed ^ u64(c_idx + 1), base)
			assert_run_matches_ref('long_${idx}_cuts_${c_idx}', 24, 80, payload, cuts,
				&byte_res)!
		}
	}
}

fn test_unboxed_simd_vs_boxed_scalar_handler_parity() ! {
	for entry in build_short_corpus() {
		mut unboxed := run_stream_chunks(entry.rows, entry.cols, entry.payload, [entry.payload.len])!
		mut boxed := run_stream_boxed_whole(entry.rows, entry.cols, entry.payload)!
		diffs := compare_terminal_states(&unboxed.term, unboxed.events, &boxed.term,
			boxed.events)!
		unboxed.deinit()
		boxed.deinit()
		assert diffs.len == 0, '${entry.name} unboxed vs boxed parity failed: ${diffs}'
	}

	payload := build_seeded_long_stream(u64(0xabcdef0123456789), 2048)
	mut unboxed := run_stream_chunks(24, 80, payload, [payload.len])!
	mut boxed := run_stream_boxed_whole(24, 80, payload)!
	diffs := compare_terminal_states(&unboxed.term, unboxed.events, &boxed.term, boxed.events)!
	unboxed.deinit()
	boxed.deinit()
	assert diffs.len == 0, 'long unboxed vs boxed parity failed: ${diffs}'
}

fn test_invariance_diagnostic_locator_and_fixture() ! {
	// Inject a synthetic divergence at byte offset 10 ('W' -> 'V') inside a multi-chunk stream
	// and verify find_first_divergent_offset + fixture output pinpoint offset 10 accurately.
	payload := 'Hello\x1b[31mWorld!'.bytes()
	cuts := [4, 4, 4, 4]
	fault_offset := 10
	found := find_first_divergent_offset_with_fault(4, 16, payload, cuts, fault_offset)!
	assert found == fault_offset

	mut ref_res := run_stream_bytewise(4, 16, payload)!
	mut bad_res := run_stream_chunks_with_fault(4, 16, payload, cuts, fault_offset)!
	diffs := compare_terminal_states(&ref_res.term, ref_res.events, &bad_res.term, bad_res.events)!
	ref_res.deinit()
	bad_res.deinit()
	assert diffs.len > 0

	out_path := write_invariance_failure_fixture('diag_smoke_test', 4, 16, found, payload,
		cuts, diffs)
	defer {
		os.rm(out_path) or {}
	}
	fixture := os.read_file(out_path)!
	assert fixture.contains('first_divergent_offset=${fault_offset}')
	assert fixture.contains('chunk_splits=${cuts}')
	assert fixture.contains('bytes_hex=${payload.hex()}')
	assert fixture.contains('minimal_replay_hex=')
}

fn assert_simd_vs_scalar_primitives(payload []u8) {
	offsets := [0, 1, 7, 15, 16, 17, 31, 32, 33, 63, 64, 65]
	mut simd_out := []u32{len: payload.len}
	mut scalar_out := []u32{len: payload.len}
	for off in offsets {
		if off >= payload.len {
			break
		}
		slice := payload[off..]
		assert simd.scan_ascii_printable_len(slice) == simd.scan_ascii_printable_len_scalar(slice)
		assert simd.scan_ascii_0x20_0x7f_len(slice) == simd.scan_ascii_0x20_0x7f_len_scalar(slice)
		s_res := simd.utf8_decode_until_control_seq(slice, mut simd_out)
		c_res := simd.utf8_decode_until_control_seq_scalar(slice, mut scalar_out)
		assert s_res.consumed == c_res.consumed
		assert s_res.decoded == c_res.decoded
		assert simd_out[..int(s_res.decoded)] == scalar_out[..int(c_res.decoded)]
	}
}

fn test_cross_mode_snapshot_parity() ! {
	// Always verify in-process SIMD vs pure-V scalar primitives AND full canonical state
	// digest parity (covering styles, colors, graphemes, hyperlinks, cursor, and modes).
	mut lines := []string{}
	for entry in build_short_corpus() {
		assert_simd_vs_scalar_primitives(entry.payload)
		mut whole_res := run_stream_chunks(entry.rows, entry.cols, entry.payload, [entry.payload.len])!
		mut byte_res := run_stream_bytewise(entry.rows, entry.cols, entry.payload)!
		whole_digest := canonical_state_digest(&whole_res)!
		byte_digest := canonical_state_digest(&byte_res)!
		whole_res.deinit()
		byte_res.deinit()
		assert whole_digest == byte_digest, '${entry.name} canonical digest mismatch: ${whole_digest} != ${byte_digest}'
		lines << '${entry.name}=${whole_digest}'
	}

	// Verify canonical_state_digest distinguishes pure SGR style changes on identical plain text.
	mut sgr_a := run_stream_chunks(4, 16, '\x1b[31mABC'.bytes(), [8])!
	mut sgr_b := run_stream_chunks(4, 16, '\x1b[32mABC'.bytes(), [8])!
	assert canonical_state_digest(&sgr_a)! != canonical_state_digest(&sgr_b)!
	sgr_a.deinit()
	sgr_b.deinit()

	long_payload := build_seeded_long_stream(u64(0x13579bdf2468ace1), 3072)
	assert_simd_vs_scalar_primitives(long_payload)
	mut long_whole := run_stream_chunks(24, 80, long_payload, [long_payload.len])!
	mut long_byte := run_stream_bytewise(24, 80, long_payload)!
	long_digest := canonical_state_digest(&long_whole)!
	long_byte_digest := canonical_state_digest(&long_byte)!
	long_whole.deinit()
	long_byte.deinit()
	assert long_digest == long_byte_digest
	lines << 'long_0=${long_digest}'
	encoded := lines.join('\n') + '\n'

	spec := os.getenv('WITTY_VT_SNAPSHOT_FILE')
	if spec.starts_with('write:') {
		path := spec.all_after('write:')
		os.write_file(path, encoded)!
	} else if spec.starts_with('verify:') {
		path := spec.all_after('verify:')
		expected := os.read_file(path)!
		assert encoded == expected, 'SIMD vs no_simd snapshot mismatch:\nEXPECTED:\n${expected}\nACTUAL:\n${encoded}'
	}
}
