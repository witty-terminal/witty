module terminal

import math
import osc

fn test_smooth_scroll_region_clamping() {
	assert clamp_smooth_scroll_region(0, 0, 10, 10, 0, 24) == none
	assert clamp_smooth_scroll_region(0, 0, 10, 10, 80, 0) == none

	x, y, w, h := clamp_smooth_scroll_region(99, 99, 0, 0, 80, 24)?
	assert x == 79
	assert y == 23
	assert w == 1
	assert h == 1

	x2, y2, w2, h2 := clamp_smooth_scroll_region(10, 5, 200, 200, 80, 24)?
	assert x2 == 10
	assert y2 == 5
	assert w2 == 70
	assert h2 == 19

	x3, y3, w3, h3 := clamp_smooth_scroll_region(2, 4, 30, 10, 80, 24)?
	assert x3 == 2
	assert y3 == 4
	assert w3 == 30
	assert h3 == 10
}

fn test_smooth_scroll_define_scroll_remove_and_bounds() {
	mut state := SmoothScrollState{}
	assert state.define_region(1, 2, 1, 20, 10, 80, 24)
	assert state.regions.len == 1
	assert !state.define_region(0, 0, 0, 10, 10, 80, 24)

	// Sub-row accumulation stays strictly within (-cell_h, cell_h).
	assert state.apply_region_delta(1, 7, 16, false)? == 0
	assert math.abs(state.get_region(1)?.offset_px - 7.0) < 0.001
	assert state.apply_region_delta(1, 12, 16, true)? == 1
	r := state.get_region(1)?
	assert math.abs(r.offset_px - 3.0) < 0.001
	assert r.total_scroll_px == 19
	assert r.pending_sync

	// Negative delta wraps cleanly.
	assert state.apply_region_delta(1, -20, 16, false)? == -1
	assert math.abs(state.get_region(1)?.offset_px - (-1.0)) < 0.001

	// Capacity cap.
	for id := u32(2); id <= u32(max_smooth_scroll_regions + 10); id++ {
		_ = state.define_region(id, 0, 0, 10, 5, 80, 24)
	}
	assert state.regions.len == max_smooth_scroll_regions

	assert state.remove_region(1)
	assert state.get_region(1) == none
	assert state.remove_region(0)
	assert state.regions.len == 0
}

fn test_smooth_scroll_edge_row_retention_and_restoration() ! {
	mut t := Terminal.init(cols: 10, rows: 4)!
	defer {
		t.deinit()
	}
	t.smooth_scroll.cell_height_px = 16

	// Write identifiable letters into rows 0..3.
	for row := u16(0); row < 4; row++ {
		t.set_cursor_pos(row + 1, 1)
		t.print(u32(`A` + row))!
	}

	reply := t.handle_smooth_scroll(osc.SmoothScrollCommand{
		action:     .query
		id:         3
		terminator: .st
	})?
	assert reply == '\x1b]2254;a=q:ok=1:v=1:i=3\x1b\\'

	_ = t.handle_smooth_scroll(osc.SmoothScrollCommand{
		action: .define
		id:     3
		x:      0
		y:      0
		width:  10
		height: 4
	})

	// Scroll up by 1 row (+16px) plus 5px sub-row remainder.
	_ = t.handle_smooth_scroll(osc.SmoothScrollCommand{
		action:   .scroll
		id:       3
		delta_px: 21
	})
	assert math.abs(t.smooth_scroll.get_region(3)?.offset_px - 5.0) < 0.001
	assert t.smooth_scroll.get_region(3)?.retained_above.len == 1
	assert t.screens.active.smooth_pin(0).cells(.all)[0].codepoint() == u32(`B`)
	assert t.screens.active.smooth_pin(2).cells(.all)[0].codepoint() == u32(`D`)

	// Scroll back down by -21px: row 'A' must be restored from retained_above.
	_ = t.handle_smooth_scroll(osc.SmoothScrollCommand{
		action:   .scroll
		id:       3
		delta_px: -21
	})
	assert math.abs(t.smooth_scroll.get_region(3)?.offset_px) < 0.001
	assert t.screens.active.smooth_pin(0).cells(.all)[0].codepoint() == u32(`A`)
	assert t.screens.active.smooth_pin(1).cells(.all)[0].codepoint() == u32(`B`)
	assert t.screens.active.smooth_pin(2).cells(.all)[0].codepoint() == u32(`C`)
	assert t.screens.active.smooth_pin(3).cells(.all)[0].codepoint() == u32(`D`)
}

fn test_smooth_scroll_scrollback_clamping_momentum_and_fallback() {
	mut state := SmoothScrollState{}
	// Sub-row scroll accumulates cleanly when not at bounds.
	assert state.accumulate_scrollback_pixels(-6.0, 16.0, false, false) == 0
	assert math.abs(state.render_offset_px() - (-6.0)) < 0.001
	assert state.accumulate_scrollback_pixels(-12.0, 16.0, false, false) == -1
	assert math.abs(state.render_offset_px() - (-2.0)) < 0.001

	// Overscroll clamping zeros residual offset at top and bottom bounds.
	assert state.accumulate_scrollback_pixels(-10.0, 16.0, true, false) == 0
	assert state.render_offset_px() == 0.0
	assert state.accumulate_scrollback_pixels(10.0, 16.0, false, true) == 0
	assert state.render_offset_px() == 0.0

	// Kinetic momentum decelerates smoothly and stops cleanly.
	state.apply_momentum_impulse(400.0)
	mut active := true
	mut total_rows := 0
	for _ in 0 .. 200 {
		rows, still_active := state.step_momentum(0.016, 16.0, false, false)
		total_rows += rows
		active = still_active
		if !active {
			break
		}
	}
	assert !active
	assert total_rows >= 2

	// Disabling smooth scroll clears fractional offset and falls back to integer rows.
	state.set_enabled(false)
	assert state.render_offset_px() == 0.0
	assert state.accumulate_scrollback_pixels(-7.0, 16.0, false, false) == 0
	assert state.render_offset_px() == 0.0
	assert state.accumulate_scrollback_pixels(-33.0, 16.0, false, false) == -2
	assert state.render_offset_px() == 0.0

	assert state.define_region(1, 0, 0, 10, 10, 80, 24)
	assert state.apply_region_delta(1, 25, 16, false)? == 1
	assert state.get_region(1)?.offset_px == 0.0
}

fn test_smooth_scroll_resets_on_resize_switch_and_full_reset() ! {
	mut t := Terminal.init(cols: 40, rows: 12)!
	defer {
		t.deinit()
	}
	assert t.smooth_scroll.define_region(1, 5, 2, 30, 10, t.cols, t.rows)
	t.smooth_scroll.viewport_offset_px = -5.5
	t.smooth_scroll.apply_momentum_impulse(-300.0)

	t.resize(20, 8)!
	assert t.smooth_scroll.render_offset_px() == 0.0
	assert t.smooth_scroll.velocity_px_per_sec == 0.0
	r := t.smooth_scroll.get_region(1)?
	assert r.x == 5
	assert r.y == 2
	assert r.width == 15
	assert r.height == 6

	_ = t.switch_screen(.alternate)!
	assert t.smooth_scroll.regions.len == 0

	assert t.smooth_scroll.define_region(2, 0, 0, 10, 5, t.cols, t.rows)
	t.full_reset()
	assert t.smooth_scroll.regions.len == 0
	assert t.smooth_scroll.render_offset_px() == 0.0
}

fn test_smooth_scroll_managed_edge_and_fractional_snapshot() ! {
	mut t := Terminal.init(cols: 8, rows: 3)!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }
	stream.next_slice('X\x1b[1m\x1b]8;;https://example.org\x1b\\e\u0301\x1b]8;;\x1b\\\x1b[0m'.bytes())!
	assert t.smooth_scroll.define_region(1, 1, 0, 4, 3, 8, 3)
	mut state := RenderState.empty()
	defer { state.deinit() }
	state.update(mut t)
	original := state.row_data[0].cells[1].style
	assert original.flags.bold()
	t.shift_smooth_scroll_region(1, 1)
	assert t.smooth_scroll.apply_region_delta(1, -3, 16, false)? == 0
	state.update(mut t)
	assert state.scroll_slices.len == 1
	slice := state.scroll_slices[0]
	assert slice.x == 1 && slice.width == 4 && slice.offset == -3
	edge := slice.edge?
	assert edge.cells[1].style == original
	assert edge.cells[1].grapheme == [u32(0x301)]
	t.shift_smooth_scroll_region(1, -1)
	t.shift_smooth_scroll_region(1, -1)
	state.update(mut t)
	assert state.row_data[0].cells[0].raw.codepoint() == u32(88)
	restored := state.row_data[1].cells[1]
	assert restored.raw.codepoint() == u32(101)
	assert restored.style == original
	assert restored.grapheme == [u32(0x301)]
	pin := t.screens.active.smooth_pin(1)
	page := &pin.node.data
	id := page.lookup_hyperlink(&page.rows[pin.y].cells[1])?
	assert page.hyperlink_set.get(id).uri == 'https://example.org'
	page.assert_integrity()
}

fn test_smooth_scroll_snapshots_both_history_neighbors() ! {
	mut t := Terminal.init(cols: 6, rows: 2, max_scrollback: 10000)!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }
	stream.next_slice('A\r\nB\r\nC\r\nD'.bytes())!
	t.scroll_viewport(ScrollViewport.from_delta(-1))!
	mut state := RenderState.empty()
	defer { state.deinit() }
	for delta in [-4, 4] {
		t.smooth_scroll.viewport_offset_px = delta
		state.update(mut t)
		assert state.row_data[0].cells[0].raw.codepoint() == u32(66)
		assert state.scroll_slices.len == 1
		edge := state.scroll_slices[0].edge?
		expected := if delta < 0 { u32(65) } else { u32(68) }
		assert edge.cells[0].raw.codepoint() == expected
		state.dirty = .false_
	}
	t.smooth_scroll.reset_viewport_offset()
	state.update(mut t)
	assert state.scroll_slices.len == 0
	assert state.dirty == .full
}

fn test_malformed_scroll_recovers_before_following_text() ! {
	mut t := Terminal.init(cols: 8, rows: 2)!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }
	stream.next_slice('A\x1b]2254;a=d:i=1:x=bad\x07B\x1b]2254;a=s:i=1:d=hi\x1b\\C'.bytes())!
	assert t.smooth_scroll.regions.len == 0
	cells := t.screens.active.smooth_pin(0).cells(.all)
	assert cells[0].codepoint() == `A`
	assert cells[1].codepoint() == `B`
	assert cells[2].codepoint() == `C`
}

fn test_region_cross_page_style_remap_and_edge_restore() ! {
	mut t := Terminal.init(cols: 215, rows: 300)!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }
	screen := t.screens.active
	first := screen.smooth_pin(0)
	mut boundary := 1
	for boundary < int(t.rows) && voidptr(screen.smooth_pin(boundary).node) == voidptr(first.node) {
		boundary++
	}
	assert boundary < int(t.rows)
	// Occupy the same local style slot with different attributes in each page.
	t.set_cursor_pos(u16(boundary), 1)
	stream.next_slice('\x1b[3mX\x1b[0m'.bytes())!
	t.set_cursor_pos(u16(boundary + 1), 1)
	stream.next_slice('\x1b[1m\x1b]8;;https://example.org\x07A\u0301\x1b]8;;\x07\x1b[0m'.bytes())!
	assert t.smooth_scroll.define_region(3, 0, u16(boundary - 1), 2, 2, t.cols, t.rows)
	t.shift_smooth_scroll_region(3, 1)
	mut state := RenderState.empty()
	defer { state.deinit() }
	state.update(mut t)
	shifted := state.row_data[boundary - 1].cells[0]
	assert shifted.style.flags.bold()
	assert shifted.grapheme == [u32(0x301)]
	t.shift_smooth_scroll_region(3, -1)
	state.update(mut t)
	assert state.row_data[boundary - 1].cells[0].style.flags.italic()
	assert state.row_data[boundary].cells[0].style.flags.bold()
	pin := screen.smooth_pin(boundary)
	page := &pin.node.data
	id := page.lookup_hyperlink_at(pin.y, 0)?
	assert page.hyperlink_set.get(id).uri == 'https://example.org'
	page.assert_integrity()
	first.node.data.assert_integrity()
}

fn test_full_width_scroll_moves_wrap_flags_and_clears_new_line() ! {
	mut t := Terminal.init(cols: 4, rows: 3)!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }
	stream.next_slice('ABCDE'.bytes())!
	assert t.smooth_scroll.define_region(8, 0, 0, 4, 3, 4, 3)
	t.shift_smooth_scroll_region(8, -1)
	assert !t.screens.active.smooth_pin(0).row_and_cell().row.header.wrap
	assert t.screens.active.smooth_pin(1).row_and_cell().row.header.wrap
	assert t.screens.active.smooth_pin(2).row_and_cell().row.header.wrap_continuation
	t.shift_smooth_scroll_region(8, 1)
	assert t.screens.active.smooth_pin(0).row_and_cell().row.header.wrap
	assert !t.screens.active.smooth_pin(2).row_and_cell().row.header.wrap_continuation
}

fn test_fractional_neighbor_edit_invalidates_clean_viewport() ! {
	mut t := Terminal.init(cols: 6, rows: 2, max_scrollback: 10000)!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }
	stream.next_slice('A\r\nB\r\nC'.bytes())!
	t.scroll_viewport(ScrollViewport.from_delta(-1))!
	t.smooth_scroll.viewport_offset_px = 4
	mut state := RenderState.empty()
	defer { state.deinit() }
	state.update(mut t)
	state.dirty = .false_
	state.update(mut t)
	assert state.dirty == .false_

	// Only the incoming strip changes. Neither visible row was edited.
	stream.next_slice('\rZ'.bytes())!
	state.update(mut t)
	edge := state.scroll_slices[0].edge?
	assert edge.cells[0].raw.codepoint() == `Z`
	assert state.dirty == .full
	state.dirty = .false_
	state.update(mut t)
	assert state.dirty == .false_
}
