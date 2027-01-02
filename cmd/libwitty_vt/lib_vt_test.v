module main

import osc
import terminal_c

fn test_lib_vt_input_paste_api() ! {
	assert input_is_safe_paste('echo hello')
	assert !input_is_safe_paste('echo hello\n')
	encoded := input_encode_paste('hello', InputPasteOptions{
		bracketed: true
	})!
	assert encoded == ['\x1b[200~', 'hello', '\x1b[201~']!
	input_encode_paste('hello\nworld', InputPasteOptions{}) or {
		assert err.msg() == 'MutableRequired'
		return
	}
	assert false, 'expected MutableRequired'
}

fn test_lib_vt_exports_complete_mouse_shapes() {
	assert VtMouseShape.context_menu != VtMouseShape.default_
	assert VtMouseShape.zoom_out != VtMouseShape.zoom_in
}

fn test_lib_vt_native_key_event_and_encoder_exports() {
	mut event := voidptr(unsafe { nil })
	assert ghostty_key_event_new_export(unsafe { nil }, &event) == .success
	assert !isnil(event)
	defer { ghostty_key_event_free_export(event) }

	ghostty_key_event_set_action_export(event, .press)
	ghostty_key_event_set_key_export(event, .key_a)
	ghostty_key_event_set_mods_export(event, 0x0205)
	ghostty_key_event_set_consumed_mods_export(event, 0x0001)
	ghostty_key_event_set_composing_export(event, true)
	text := 'a'
	ghostty_key_event_set_utf8_export(event, text.str, uint(text.len))
	ghostty_key_event_set_unshifted_codepoint_export(event, u32(`a`))

	assert ghostty_key_event_get_action_export(event) == .press
	assert ghostty_key_event_get_key_export(event) == .key_a
	assert ghostty_key_event_get_mods_export(event) == 0x0205
	assert ghostty_key_event_get_consumed_mods_export(event) == 1
	assert ghostty_key_event_get_composing_export(event)
	mut text_len := uint(0)
	text_ptr := ghostty_key_event_get_utf8_export(event, &text_len)
	assert text_len == 1
	assert unsafe { tos(&u8(text_ptr), int(text_len)) } == 'a'
	assert ghostty_key_event_get_unshifted_codepoint_export(event) == u32(`a`)
	ghostty_key_event_set_mods_export(event, 0)
	ghostty_key_event_set_consumed_mods_export(event, 0)
	ghostty_key_event_set_composing_export(event, false)

	mut encoder := voidptr(unsafe { nil })
	assert ghostty_key_encoder_new_export(unsafe { nil }, &encoder) == .success
	assert !isnil(encoder)
	defer { ghostty_key_encoder_free_export(encoder) }
	mut out := []u8{len: 8}
	mut written := uint(0)
	out_ptr := unsafe { &out[0] }
	assert ghostty_key_encoder_encode_export(encoder, event, out_ptr, uint(out.len), &written) == .success
	assert out[..int(written)].bytestr() == 'a'

	mut application_cursor := true
	ghostty_key_encoder_setopt_export(encoder, .cursor_key_application, voidptr(&application_cursor))
	assert unsafe { &terminal_c.KeyEncoder(encoder) }.opts.cursor_key_application
}

fn test_lib_vt_native_osc_paste_and_color_exports() {
	mut parser := voidptr(unsafe { nil })
	assert ghostty_osc_new_export(unsafe { nil }, &parser) == .success
	assert !isnil(parser)
	defer { ghostty_osc_free_export(parser) }
	for byte in '0;title'.bytes() {
		ghostty_osc_next_export(parser, byte)
	}
	command := ghostty_osc_end_export(parser, 0)
	assert !isnil(command)
	assert ghostty_osc_command_type_export(command) == osc.CommandType.change_window_title
	mut title_ptr := voidptr(unsafe { nil })
	assert ghostty_osc_command_data_export(command, .change_window_title_str, &title_ptr)
	assert unsafe { cstring_to_vstring(&char(title_ptr)) } == 'title'

	safe := 'echo hello'
	unsafe_text := 'echo hello\n'
	assert ghostty_paste_is_safe_export(safe.str, uint(safe.len))
	assert !ghostty_paste_is_safe_export(unsafe_text.str, uint(unsafe_text.len))

	mut red := u8(0)
	mut green := u8(0)
	mut blue := u8(0)
	ghostty_color_rgb_get_export(terminal_c.RGB{ r: 1, g: 2, b: 3 }, &red, &green, &blue)
	assert [red, green, blue] == [u8(1), 2, 3]
}

fn test_lib_vt_native_sgr_exports_and_c_projection() {
	mut parser := voidptr(unsafe { nil })
	assert ghostty_sgr_new_export(unsafe { nil }, &parser) == .success
	assert !isnil(parser)
	defer { ghostty_sgr_free_export(parser) }

	params := [u16(1), 38, 2, 0x12, 0x34, 0x56]
	assert ghostty_sgr_set_params_export(parser, &params[0], unsafe { nil }, uint(params.len)) == .success
	mut attr := terminal_c.SgrAttributeC{}
	assert ghostty_sgr_next_export(parser, &attr)
	assert ghostty_sgr_attribute_tag_export(attr) == terminal_c.SgrAttributeTagC.bold
	assert i32(ghostty_sgr_attribute_tag_export(attr)) == 2
	assert !isnil(ghostty_sgr_attribute_value_export(&attr))
	assert ghostty_sgr_next_export(parser, &attr)
	assert attr.tag == .direct_color_fg
	assert i32(attr.tag) == 22
	unsafe {
		value := &u8(&attr.value)
		assert [value[0], value[1], value[2]] == [u8(0x12), 0x34, 0x56]
	}
	assert !ghostty_sgr_next_export(parser, &attr)
	ghostty_sgr_reset_export(parser)
	assert ghostty_sgr_next_export(parser, &attr)

	unknown_params := [u16(38), 7, 1]
	assert ghostty_sgr_set_params_export(parser, &unknown_params[0], unsafe { nil }, uint(unknown_params.len)) == .success
	assert ghostty_sgr_next_export(parser, &attr)
	assert attr.tag == .unknown
	unknown := unsafe { *(&terminal_c.SgrUnknownC(&attr.value)) }
	mut full_ptr := voidptr(unsafe { nil })
	mut partial_ptr := voidptr(unsafe { nil })
	assert ghostty_sgr_unknown_full_export(unknown, &full_ptr) == 3
	assert ghostty_sgr_unknown_partial_export(unknown, &partial_ptr) == 3
	assert unsafe { (&u16(full_ptr))[0] } == 38
	assert unsafe { (&u16(partial_ptr))[0] } == 38

	fg8_params := [u16(31)]
	assert ghostty_sgr_set_params_export(parser, &fg8_params[0], unsafe { nil }, uint(fg8_params.len)) == .success
	assert ghostty_sgr_next_export(parser, &attr)
	assert attr.tag == .fg_8
	assert i32(ghostty_sgr_attribute_tag_export(attr)) == 25
}

fn test_lib_vt_version_and_terminal_exports() {
	assert witty_vt_abi_version_export() == terminal_c.vt_abi_version
	assert ghostty_vt_abi_version_export() == terminal_c.vt_abi_version
	assert unsafe { cstring_to_vstring(witty_vt_version_string_export()) } == '0.1.0'

	mut term := voidptr(unsafe { nil })
	opts := terminal_c.TerminalOptionsC{
		cols:                 40
		rows:                 6
		max_scrollback_bytes: 512 * 1024
	}
	assert witty_vt_terminal_new_export(unsafe { nil }, &opts, &term) == .success
	assert !isnil(term)
	defer { witty_vt_terminal_free_export(term) }

	seq := '\x1b]0;ExportTitle\x07\x1b[32mHello\x1b[0m'
	assert witty_vt_terminal_feed_export(term, seq.str, uint(seq.len)) == .success
	mut title_len := uint(0)
	title_ptr := witty_vt_terminal_get_title_export(term, &title_len)
	assert title_len == 11
	assert unsafe { cstring_to_vstring(title_ptr) } == 'ExportTitle'

	mut rs := voidptr(unsafe { nil })
	assert witty_vt_render_state_new_export(unsafe { nil }, &rs) == .success
	assert !isnil(rs)
	defer { witty_vt_render_state_free_export(rs) }
	mut info := terminal_c.RenderInfoC{}
	assert witty_vt_terminal_snapshot_export(term, rs, &info) == .success
	assert info.cols == 40 && info.rows == 6
}

fn test_lib_vt_write_until_memory_usage_dirty_iter_and_snapshot() {
	assert sizeof(terminal_c.WriteResultC) == 2 * sizeof(voidptr) + 8
	assert sizeof(terminal_c.MemoryUsageC) == sizeof(voidptr) + 10 * sizeof(u64) + 2 * sizeof(u32)
	assert sizeof(terminal_c.SnapshotOptionsC) == sizeof(voidptr) + 8

	mut term := voidptr(unsafe { nil })
	opts := terminal_c.TerminalOptionsC{
		cols:                 24
		rows:                 4
		max_scrollback_bytes: 512 * 1024
	}
	assert witty_vt_terminal_new_export(unsafe { nil }, &opts, &term) == .success
	assert !isnil(term)
	defer { witty_vt_terminal_free_export(term) }

	// Initial memory usage
	mut mem0 := terminal_c.MemoryUsageC{
		size: sizeof(terminal_c.MemoryUsageC)
	}
	assert witty_vt_memory_usage_export(term, &mem0) == .success
	assert mem0.primary_bytes > 0
	assert mem0.alternate_bytes == 0
	assert mem0.total_bytes == mem0.primary_bytes

	// write_until stops on OSC_END, BEL, LF, GROUND
	stream := '\x1b]0;VTest\x07\aHi\n\x1b[31mR'
	mut off := uint(0)
	mut wr := terminal_c.WriteResultC{
		size: sizeof(terminal_c.WriteResultC)
	}
	assert witty_vt_terminal_write_until_export(term, unsafe { stream.str + off }, uint(stream.len) - off,
		terminal_c.write_boundary_osc_end, &wr) == .success
	assert wr.stopped && (wr.boundary & terminal_c.write_boundary_osc_end) != 0
	off += wr.bytes_consumed

	wr = terminal_c.WriteResultC{
		size: sizeof(terminal_c.WriteResultC)
	}
	assert witty_vt_terminal_write_until_export(term, unsafe { stream.str + off }, uint(stream.len) - off,
		terminal_c.write_boundary_bell, &wr) == .success
	assert wr.stopped && wr.boundary == terminal_c.write_boundary_bell && wr.bytes_consumed == 1
	assert witty_vt_terminal_bell_count_export(term) == 1
	off += wr.bytes_consumed

	wr = terminal_c.WriteResultC{
		size: sizeof(terminal_c.WriteResultC)
	}
	assert witty_vt_terminal_write_until_export(term, unsafe { stream.str + off }, uint(stream.len) - off,
		terminal_c.write_boundary_lf, &wr) == .success
	assert wr.stopped && wr.boundary == terminal_c.write_boundary_lf && wr.bytes_consumed == 3
	off += wr.bytes_consumed

	wr = terminal_c.WriteResultC{
		size: sizeof(terminal_c.WriteResultC)
	}
	assert witty_vt_terminal_write_until_export(term, unsafe { stream.str + off }, uint(stream.len) - off,
		terminal_c.write_boundary_ground, &wr) == .success
	assert wr.stopped && wr.boundary == terminal_c.write_boundary_ground && wr.bytes_consumed == 5
	off += wr.bytes_consumed

	wr = terminal_c.WriteResultC{
		size: sizeof(terminal_c.WriteResultC)
	}
	assert witty_vt_terminal_write_until_export(term, unsafe { stream.str + off }, uint(stream.len) - off,
		terminal_c.write_boundary_none, &wr) == .success
	assert !wr.stopped && wr.bytes_consumed == 1

	// Incremental dirty-row iteration
	mut rs := voidptr(unsafe { nil })
	assert witty_vt_render_state_new_export(unsafe { nil }, &rs) == .success
	defer { witty_vt_render_state_free_export(rs) }
	assert witty_vt_render_state_update_export(rs, term) == .success
	witty_vt_render_state_clear_dirty_export(rs)

	patch := '\x1b[3;1HQ'
	assert witty_vt_terminal_feed_export(term, patch.str, uint(patch.len)) == .success
	assert witty_vt_render_state_update_export(rs, term) == .success
	mut cursor := uint(0)
	mut row_y := u16(0)
	mut row_info := terminal_c.RenderRowInfoC{}
	mut dirty_ys := []u16{}
	for witty_vt_render_state_next_dirty_row_export(rs, &cursor, &row_y, &row_info) {
		dirty_ys << row_y
	}
	assert 2 in dirty_ys

	// Snapshot alloc & verify magic/header
	sopts := terminal_c.SnapshotOptionsC{
		size:                sizeof(terminal_c.SnapshotOptionsC)
		flags:               terminal_c.snapshot_flag_include_scrollback | terminal_c.snapshot_flag_include_palette
		max_scrollback_rows: 10
	}
	mut snap_buf := &u8(unsafe { nil })
	mut snap_len := uint(0)
	assert witty_vt_terminal_snapshot_alloc_export(term, &sopts, unsafe { nil }, &snap_buf, &snap_len) == .success
	assert !isnil(snap_buf) && snap_len > 12
	magic := unsafe {
		u32(snap_buf[0]) | (u32(snap_buf[1]) << 8) | (u32(snap_buf[2]) << 16) | (u32(snap_buf[3]) << 24)
	}
	assert magic == terminal_c.snapshot_magic
	witty_vt_snapshot_free_export(unsafe { nil }, snap_buf, snap_len)
}

fn test_lib_vt_replies_dirty_rows_and_aliases() {
	mut term := voidptr(unsafe { nil })
	opts := terminal_c.TerminalOptionsC{
		cols:                 16
		rows:                 3
		max_scrollback_bytes: 256 * 1024
	}
	assert witty_vt_terminal_new_export(unsafe { nil }, &opts, &term) == .success
	defer { witty_vt_terminal_free_export(term) }

	seq := '\x1b]0;T1\x07\x1b]7;/tmp\x07\x1b[?2004hA\r\nB\r\nC\r\nD'
	assert witty_vt_terminal_feed_export(term, seq.str, uint(seq.len)) == .success

	mut tlen := uint(0)
	assert unsafe { cstring_to_vstring(witty_vt_terminal_title_export(term, &tlen)) } == 'T1'
	assert tlen == 2
	mut clen := uint(0)
	assert unsafe { cstring_to_vstring(witty_vt_terminal_cwd_export(term, &clen)) } == '/tmp'
	assert clen == 4
	mut modes := terminal_c.TerminalModesC{}
	assert witty_vt_terminal_modes_export(term, &modes) == .success && modes.bracketed_paste
	assert witty_vt_terminal_scrollback_export(term) == witty_vt_terminal_scrollback_rows_export(term)
	assert witty_vt_terminal_scrollback_export(term) >= 1

	mut dirty := []bool{len: 3}
	assert witty_vt_terminal_dirty_rows_export(term, unsafe { &dirty[0] }, 3) == .success
	assert dirty[0] && dirty[2]
	witty_vt_terminal_clear_dirty_export(term)
	assert witty_vt_terminal_dirty_rows_export(term, unsafe { &dirty[0] }, 3) == .success
	assert dirty == [false, false, false]

	queries := '\x1b[c\x1b[6n\x1b[?2004$p\x1b[>0q\x1b[?u'
	assert witty_vt_terminal_feed_export(term, queries.str, uint(queries.len)) == .success
	pending := witty_vt_terminal_reply_pending_export(term)
	assert pending > 0
	mut rbuf := []u8{len: int(pending) + 1}
	mut drained := uint(0)
	assert witty_vt_terminal_drain_replies_export(term, unsafe { &rbuf[0] }, pending, &drained) == .success
	assert drained == pending
	reply_str := rbuf[..int(drained)].bytestr()
	assert reply_str.contains('\x1b[?62;22c')
	assert reply_str.contains('\x1b[3;2R')
	assert reply_str.contains('\x1b[?2004;1$y')
	assert reply_str.contains('\x1bP>|witty 0.1.0\x1b\\')
	assert reply_str.contains('\x1b[?0u')
	assert witty_vt_terminal_reply_pending_export(term) == 0
}

fn test_lib_vt_tier3_search_selection_grid_ref_kitty_and_render_lock() {
	assert sizeof(terminal_c.SearchOptionsC) == if sizeof(voidptr) == 8 { uint(16) } else { uint(12) }
	assert sizeof(terminal_c.SearchMatchC) == if sizeof(voidptr) == 8 { uint(24) } else { uint(20) }
	assert sizeof(terminal_c.SelectionRangeC) == if sizeof(voidptr) == 8 { uint(32) } else { uint(24) }
	assert sizeof(terminal_c.GridCoordC) == if sizeof(voidptr) == 8 { uint(16) } else { uint(12) }
	assert sizeof(terminal_c.ImageInfoC) == if sizeof(voidptr) == 8 { uint(48) } else { uint(40) }
	assert sizeof(terminal_c.ImagePlacementC) == if sizeof(voidptr) == 8 { uint(48) } else { uint(44) }

	mut term := voidptr(unsafe { nil })
	opts := terminal_c.TerminalOptionsC{
		cols:                 24
		rows:                 4
		max_scrollback_bytes: 256 * 1024
	}
	assert witty_vt_terminal_new_export(unsafe { nil }, &opts, &term) == .success
	defer { witty_vt_terminal_free_export(term) }

	// Feed multi-line text plus a 1x1 RGB Kitty image (id=42).
	seq := 'Hello world\r\nhello Witty\r\nline three\r\n\x1b_Ga=T,f=24,s=1,v=1,i=42;/wAA\x1b\\'
	assert witty_vt_terminal_feed_export(term, seq.str, uint(seq.len)) == .success

	// Search: case-insensitive finds both "Hello" and "hello"
	mut search := voidptr(unsafe { nil })
	assert witty_vt_search_new_export(unsafe { nil }, term, &search) == .success
	assert !isnil(search)
	defer { witty_vt_search_free_export(search) }

	needle := 'hello'
	sopts_ci := terminal_c.SearchOptionsC{
		size:           sizeof(terminal_c.SearchOptionsC)
		case_sensitive: false
		use_regex:      false
		wrap:           true
	}
	assert witty_vt_search_set_query_export(search, needle.str, uint(needle.len), &sopts_ci) == .success
	assert witty_vt_search_match_count_export(search) == 2
	mut m0 := terminal_c.SearchMatchC{
		size: sizeof(terminal_c.SearchMatchC)
	}
	mut m1 := terminal_c.SearchMatchC{
		size: sizeof(terminal_c.SearchMatchC)
	}
	assert witty_vt_search_get_match_export(search, 0, &m0)
	assert m0.valid && m0.row == 0 && m0.start_col == 0 && m0.end_col == 5
	assert witty_vt_search_get_match_export(search, 1, &m1)
	assert m1.valid && m1.row == 1 && m1.start_col == 0 && m1.end_col == 5
	assert !witty_vt_search_get_match_export(search, 2, &m1)

	// Search: case-sensitive finds only row 1
	sopts_cs := terminal_c.SearchOptionsC{
		size:           sizeof(terminal_c.SearchOptionsC)
		case_sensitive: true
	}
	assert witty_vt_search_set_query_export(search, needle.str, uint(needle.len), &sopts_cs) == .success
	assert witty_vt_search_match_count_export(search) == 1

	// Search: regex mode returns invalid_value in no_oniguruma libwitty-vt builds
	sopts_re := terminal_c.SearchOptionsC{
		size:      sizeof(terminal_c.SearchOptionsC)
		use_regex: true
	}
	assert witty_vt_search_set_query_export(search, needle.str, uint(needle.len), &sopts_re) == .invalid_value

	// Selection: char, word, line, block, clear
	mut sel_out := terminal_c.SelectionRangeC{
		size: sizeof(terminal_c.SelectionRangeC)
	}
	assert witty_vt_selection_get_export(term, &sel_out) == .success && !sel_out.active

	sel_char := terminal_c.SelectionRangeC{
		size:      sizeof(terminal_c.SelectionRangeC)
		start_row: 0
		end_row:   0
		start_col: 0
		end_col:   4
		mode:      .char_
		active:    true
	}
	assert witty_vt_selection_set_export(term, &sel_char) == .success
	assert witty_vt_selection_get_export(term, &sel_out) == .success
	assert sel_out.active && sel_out.mode == .char_ && sel_out.start_row == 0 && sel_out.start_col == 0 && sel_out.end_col == 4

	sel_word := terminal_c.SelectionRangeC{
		size:      sizeof(terminal_c.SelectionRangeC)
		start_row: 1
		end_row:   1
		start_col: 7
		end_col:   7
		mode:      .word
		active:    true
	}
	assert witty_vt_selection_set_export(term, &sel_word) == .success
	assert witty_vt_selection_get_export(term, &sel_out) == .success
	assert sel_out.active && sel_out.mode == .word && sel_out.start_row == 1 && sel_out.start_col == 6 && sel_out.end_col == 10

	witty_vt_selection_clear_export(term)
	assert witty_vt_selection_get_export(term, &sel_out) == .success && !sel_out.active

	// Tracked grid reference survives scrollback append
	mut gref := voidptr(unsafe { nil })
	assert witty_vt_grid_ref_track_export(term, 1, 6, &gref) == .success
	assert !isnil(gref)
	defer { witty_vt_grid_ref_untrack_export(gref) }
	mut coord := terminal_c.GridCoordC{
		size: sizeof(terminal_c.GridCoordC)
	}
	assert witty_vt_grid_ref_resolve_export(gref, &coord) == .success
	assert coord.valid && coord.row == 1 && coord.col == 6

	scroll := '\r\nfour\r\nfive\r\nsix'
	assert witty_vt_terminal_feed_export(term, scroll.str, uint(scroll.len)) == .success
	assert witty_vt_grid_ref_resolve_export(gref, &coord) == .success
	assert coord.valid && coord.row == 1 && coord.col == 6

	// Kitty graphics image metadata & placement iterator
	assert witty_vt_kitty_image_count_export(term) == 1
	mut img_info := terminal_c.ImageInfoC{
		size: sizeof(terminal_c.ImageInfoC)
	}
	assert witty_vt_kitty_image_get_export(term, 42, &img_info) == .success
	assert img_info.image_id == 42 && img_info.width == 1 && img_info.height == 1
	assert !img_info.anonymous
	assert witty_vt_kitty_image_get_export(term, 9999, &img_info) == .invalid_value

	mut pcursor := uint(0)
	mut placement := terminal_c.ImagePlacementC{
		size: sizeof(terminal_c.ImagePlacementC)
	}
	assert witty_vt_kitty_next_placement_export(term, &pcursor, &placement)
	assert placement.image_id == 42 && placement.source_width == 1 && placement.source_height == 1
	assert !witty_vt_kitty_next_placement_export(term, &pcursor, &placement)

	// RenderState lock-split begin_update / end_update
	mut rs := voidptr(unsafe { nil })
	assert witty_vt_render_state_new_export(unsafe { nil }, &rs) == .success
	defer { witty_vt_render_state_free_export(rs) }
	assert witty_vt_render_state_end_update_export(rs) == .invalid_value
	assert witty_vt_render_state_begin_update_export(rs, term) == .success
	assert witty_vt_render_state_begin_update_export(rs, term) == .invalid_value
	mut rinfo := terminal_c.RenderInfoC{}
	assert witty_vt_render_state_get_info_export(rs, &rinfo) == .success
	assert rinfo.cols == 24 && rinfo.rows == 4
	assert witty_vt_render_state_end_update_export(rs) == .success
	assert witty_vt_render_state_end_update_export(rs) == .invalid_value
}
