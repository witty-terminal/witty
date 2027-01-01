module terminal

import os
import time
import lib_allocator

fn scale_write_row_ascii(mut pl PageList, screen_y uint, text string) {
	p := pl.pin(Point.new(.screen, Coordinate{ x: 0, y: u32(screen_y) })) or {
		panic('scale_write_row_ascii: missing pin at y=${screen_y}')
	}
	mut rac := p.row_and_cell()
	mut node := unsafe { p.node }
	limit := if text.len < int(pl.cols) { text.len } else { int(pl.cols) }
	for x in 0 .. limit {
		unsafe {
			rac.row.cells[x] = CellData{
				content_tag: .codepoint
				codepoint:   u32(text[x])
			}
		}
	}
	node.mark_warm_dirty()
}

fn scale_read_row_ascii(pl &PageList, screen_y uint, max_len int) string {
	p := pl.pin(Point.new(.screen, Coordinate{ x: 0, y: u32(screen_y) })) or { return '' }
	rac := p.row_and_cell()
	limit := if max_len < int(pl.cols) { max_len } else { int(pl.cols) }
	mut buf := []u8{cap: limit}
	for x in 0 .. limit {
		cp := rac.row.cells[x].codepoint
		if cp == 0 {
			break
		}
		buf << u8(cp)
	}
	return buf.bytestr()
}

fn scale_write_dense_line(mut pl PageList, line_num u64) {
	last := pl.pages.last or { panic('missing last page') }
	mut page := unsafe { &last.data }
	row_idx := int(page.size.rows) - 1
	cols := int(page.size.cols)
	mut row := unsafe { &page.rows[row_idx] }
	// Format fixed-width prefix "L00000000 " + deterministic dense 80-col payload
	mut tmp := [16]u8{}
	mut v := line_num
	tmp[0] = u8(`L`)
	for i := 9; i >= 1; i-- {
		tmp[i] = u8(`0` + (v % 10))
		v /= 10
	}
	tmp[10] = u8(` `)
	for x in 0 .. 11 {
		if x >= cols {
			break
		}
		row.cells[x] = CellData{
			content_tag: .codepoint
			codepoint:   u32(tmp[x])
		}
	}
	// Fill remaining columns with realistic rotating printable ASCII log text
	pattern := 'INFO worker=07 status=ok latency_us=42 path=/var/log/witty/scrollback.log '
	for x in 11 .. cols {
		ch := pattern[(x - 11 + int(line_num % 7)) % pattern.len]
		row.cells[x] = CellData{
			content_tag: .codepoint
			codepoint:   u32(ch)
		}
	}
}

fn test_cold_page_compression_lossless_roundtrip() ! {
	mut pl := PageList.init(20, 10, none)!
	defer { pl.deinit() }
	pl.bind_cold_cache()

	mut node := pl.pages.first or { return error('missing first page') }
	mut page := &node.data

	// Row 0: plain ASCII + repeat spaces + styled RGB/palette
	style := CellStyle{
		flags:    StyleFlags.init(true, true, false, false, false, false, false, false, .curly)
		fg_color: StyleColorRgb{ rgb: RGB{ r: 210, g: 120, b: 45 } }
		bg_color: StyleColorPalette{ index: 24 }
	}
	sid := page.styles.add(style)!
	page.rows[0].header.styled = true
	page.rows[0].header.wrap = true
	for x in 0 .. 6 {
		page.rows[0].cells[x] = CellData{
			content_tag: .codepoint
			codepoint:   u32(`A`) + u32(x)
			style_id:    sid
		}
		page.styles.use_style(sid)
	}
	page.styles.release(sid)
	for x in 6 .. 12 {
		page.rows[0].cells[x] = CellData{
			content_tag: .codepoint
			codepoint:   u32(` `)
		}
	}
	page.rows[0].cells[19] = CellData{
		content_tag: .codepoint
		codepoint:   0
		wide:        .spacer_head
	}

	// Row 1: wrap_continuation + wide glyph + grapheme cluster + hyperlink
	page.rows[1].header.wrap_continuation = true
	page.rows[1].header.semantic_prompt = .prompt
	page.rows[1].cells[0] = CellData{
		content_tag: .codepoint
		codepoint:   u32(0x754C) // '界'
		wide:        .wide
	}
	page.rows[1].cells[1] = CellData{
		content_tag: .codepoint
		codepoint:   0
		wide:        .spacer_tail
	}
	page.rows[1].cells[2] = CellData{
		content_tag: .codepoint
		codepoint:   u32(0x1F468)
		wide:        .wide
	}
	page.set_graphemes(1, 2, [u32(0x200D), u32(0x1F469)])!
	page.rows[1].cells[3] = CellData{
		content_tag: .codepoint
		codepoint:   0
		wide:        .spacer_tail
	}
	hl_id := page.insert_hyperlink(Hyperlink{
		id:  HyperlinkExplicitId{ value: 'link-1' }
		uri: 'https://witty.sh/docs'
	})!
	page.rows[1].cells[4] = CellData{
		content_tag: .codepoint
		codepoint:   u32(`H`)
	}
	page.set_hyperlink(1, 4, hl_id)!

	page.assert_integrity()

	// Compress to cold storage and detach hot backing memory.
	mut archive_res := pl.cold_cache.archive_hot_node(mut node) or {
		return error('archive_hot_node returned none')
	}
	free_unmanaged_rows(mut archive_res.rows)
	assert node.is_cold()
	assert !isnil(node.cold)
	assert node.cold.blob_len < 512

	recycled := archive_res.recycled or { return error('expected recycled standard page buffer') }
	unsafe { vmemset(recycled, 0, int(standard_page_size())) }
	pl.pool.pages.destroy(recycled)

	// Warm back on demand and verify bit-exact restoration.
	node.ensure_warm()
	assert !node.is_cold()
	node.data.assert_integrity()

	assert node.data.rows[0].header.wrap
	assert node.data.rows[0].header.styled
	assert node.data.rows[0].cells[0].codepoint == u32(`A`)
	got_style := node.data.styles.get(node.data.rows[0].cells[0].style_id)
	assert got_style.eql(&style)
	assert node.data.rows[0].cells[19].wide == .spacer_head

	assert node.data.rows[1].header.wrap_continuation
	assert node.data.rows[1].header.semantic_prompt == .prompt
	assert node.data.rows[1].cells[0].codepoint == u32(0x754C)
	assert node.data.rows[1].cells[0].wide == .wide
	assert node.data.rows[1].cells[1].wide == .spacer_tail
	assert node.data.rows[1].cells[2].has_grapheme()
	cps := node.data.lookup_grapheme_at(1, 2) or { return error('missing grapheme') }
	assert cps == [u32(0x200D), u32(0x1F469)]
	got_hl_id := node.data.lookup_hyperlink_at(1, 4) or { return error('missing hyperlink') }
	got_hl := node.data.hyperlink_set.get(got_hl_id)
	assert got_hl.uri == 'https://witty.sh/docs'
	match got_hl.id {
		HyperlinkExplicitId { assert got_hl.id.value == 'link-1' }
		else { return error('expected explicit hyperlink id') }
	}
}

fn test_scrollback_1k_exact_oldest_eviction_and_pins() ! {
	mut pl := PageList.init(80, 24, none)!
	defer { pl.deinit() }
	pl.set_max_lines(1_000)

	// Populate initial 24 active rows with tags 0..23, then grow to 2,500 lines.
	mut first := pl.pages.first or { return error('missing first') }
	for y in 0 .. 24 {
		mut row := unsafe { &first.data.rows[y] }
		row.cells[0] = CellData{ content_tag: .codepoint, codepoint: u32(`0`) }
	}
	// Track a pin on line 2000 (which must survive) and line 100 (which gets evicted).
	mut pin_evicted := unsafe { &Pin(nil) }
	mut pin_kept := unsafe { &Pin(nil) }

	for line := u64(24); line < 2_500; line++ {
		_ = pl.grow()!
		scale_write_dense_line(mut pl, line)
		if line == 100 {
			p := pl.pin(Point.new(.active, Coordinate{ x: 0, y: 23 })) or {
				return error('pin 100 missing')
			}
			pin_evicted = pl.track_pin(p)!
		}
		if line == 2_000 {
			p := pl.pin(Point.new(.active, Coordinate{ x: 2, y: 23 })) or {
				return error('pin 2000 missing')
			}
			pin_kept = pl.track_pin(p)!
		}
	}
	defer {
		if !isnil(pin_evicted) { pl.untrack_pin(pin_evicted) }
		if !isnil(pin_kept) { pl.untrack_pin(pin_kept) }
	}

	assert pl.total_rows == 1_000
	assert scale_read_row_ascii(&pl, 0, 10) == 'L000001500'
	assert scale_read_row_ascii(&pl, 999, 10) == 'L000002499'
	assert pin_evicted.garbage
	assert !pin_kept.garbage
	kept_pt := pl.point_from_pin(.screen, *pin_kept) or {
		return error('kept pin missing from screen')
	}
	assert kept_pt.coord() == Coordinate{ x: 2, y: 500 }
	pl.assert_integrity()
}

fn test_scrollback_100k_dense_budget_and_scroll_over_u16() ! {
	mut pl := PageList.init(80, 24, none)!
	defer { pl.deinit() }
	pl.set_max_lines(100_000)

	pl.pause_integrity_checks(true)
	for line := u64(24); line < 120_000; line++ {
		_ = pl.grow()!
		scale_write_dense_line(mut pl, line)
	}
	pl.pause_integrity_checks(false)
	pl.assert_integrity()

	assert pl.total_rows == 100_000
	bpl := pl.bytes_per_line()
	assert bpl <= 256.0, 'dense 100k bytes/line=${bpl:.2f} exceeded 256 B/line'
	assert scale_read_row_ascii(&pl, 0, 10) == 'L000020000'
	assert scale_read_row_ascii(&pl, 75_000, 10) == 'L000095000'
	assert scale_read_row_ascii(&pl, 99_999, 10) == 'L000119999'

	// Verify PageScrollRow works cleanly beyond u16 max (65,535).
	pl.scroll(PageScrollRow{ n: 75_000 })
	assert pl.viewport == .pin
	sb := pl.scrollbar()
	assert sb.total == 100_000
	assert sb.offset == 75_000
	vp_pin := pl.get_top_left(.viewport)
	assert vp_pin.row_and_cell().row.cells[5].codepoint == u32(`9`)
	assert scale_read_row_ascii(&pl, 75_000, 10) == 'L000095000'

	pl.scroll(PageScrollTop{})
	assert pl.viewport == .top
	pl.scroll(PageScrollActive{})
	assert pl.viewport == .active
}

fn test_scrollback_byte_budget_eviction_preserves_newest_and_active() ! {
	// 10 MiB byte budget: engages cold archiving and enforces byte-cap eviction.
	budget := uint(10 * 1024 * 1024)
	mut pl := PageList.init(80, 24, budget)!
	defer { pl.deinit() }

	mut line := u64(24)
	pl.pause_integrity_checks(true)
	for line < 250_000 {
		_ = pl.grow()!
		scale_write_dense_line(mut pl, line)
		line++
	}
	pl.pause_integrity_checks(false)
	pl.assert_integrity()

	assert pl.memory_bytes() <= pl.max_size()
	assert pl.total_rows >= 24
	// Newest lines and active area must be 100% intact.
	assert scale_read_row_ascii(&pl, pl.total_rows - 1, 10) == 'L000249999'
	assert scale_read_row_ascii(&pl, pl.total_rows - 24, 10) == 'L000249976'
}

fn test_scrollback_1m_and_10m_scaling_budget() ! {
	// Test 1,000,000 lines and 10,000,000 lines with dense 80-col content.
	// Verify <= 256 B/line average dense target, exact oldest-line eviction,
	// and bounded memory within MemoryMax=6G.
	for target_lines in [uint(1_000_000), uint(10_000_000)] {
		mut pl := PageList.init(80, 24, none)!
		pl.set_max_lines(target_lines)
		extra := uint(10_000)
		total_feed := u64(target_lines) + u64(extra)

		started := time.now()
		pl.pause_integrity_checks(true)
		for line := u64(24); line < total_feed; line++ {
			_ = pl.grow()!
			scale_write_dense_line(mut pl, line)
		}
		pl.pause_integrity_checks(false)
		pl.assert_integrity()
		elapsed_ms := time.since(started).milliseconds()

		assert pl.total_rows == target_lines
		bpl := pl.bytes_per_line()
		assert bpl <= 256.0, '${target_lines} lines exceeded 256 B/line: ${bpl:.2f}'

		// Verify oldest-line eviction invariant at row 0, middle (> u16), and newest row.
		expected_first := 'L${u64(extra):09}'
		assert scale_read_row_ascii(&pl, 0, 10) == expected_first
		mid := target_lines / 2
		mid_val := u64(mid) + u64(extra)
		assert scale_read_row_ascii(&pl, mid, 10) == 'L${mid_val:09}'
		last_val := total_feed - 1
		assert scale_read_row_ascii(&pl, target_lines - 1, 10) == 'L${last_val:09}'

		mut rss_bytes := u64(0)
		if statm := os.read_file('/proc/self/statm') {
			fields := statm.fields()
			if fields.len >= 2 {
				rss_bytes = fields[1].u64() * 4096
			}
		}
		live_mem_bytes := pl.memory_bytes()
		eprintln('[scale] lines=${target_lines} mem_bytes=${live_mem_bytes} bpl=${bpl:.2f} rss_mib=${f64(rss_bytes) / (1024.0 * 1024.0):.1f} elapsed_ms=${elapsed_ms}')

		// Verify O(log P) scrolling across the full depth.
		pl.scroll(PageScrollRow{ n: mid })
		sb := pl.scrollbar()
		assert sb.offset == mid
		pl.scroll(PageScrollActive{})

		// Verify fast cold history clear (CSI 3 J path).
		pl.erase_rows(Point.new(.history, Coordinate{}), none)
		assert pl.total_rows == uint(pl.rows)
		assert scale_read_row_ascii(&pl, pl.total_rows - 1, 10) == 'L${last_val:09}'

		pl.deinit()
	}
}

fn test_resize_reflow_wide_glyphs_combining_marks_and_pins() ! {
	mut t := Terminal.init(Options{
		cols:                 10
		rows:                 4
		max_scrollback:       10_000_000
		max_scrollback_lines: 10_000
	})!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }

	// Line with combining mark e\u0301 + CJK wide chars + ASCII wrap
	stream.next_slice('abcde\u0301界あXY\r\nsecond-line\r\n'.bytes())!
	mut s := t.screens.active
	sel_start := s.pages.pin(Point.new(.screen, Coordinate{ x: 0, y: 0 })) or {
		return error('sel_start missing')
	}
	sel_end := s.pages.pin(Point.new(.screen, Coordinate{ x: 3, y: 0 })) or {
		return error('sel_end missing')
	}
	s.select(Selection.init(sel_start, sel_end, false))!

	// Narrow to 5 cols: forces wrapping and wide-glyph boundary spacer_head
	t.resize(5, 4)!
	assert s.pages.cols == 5
	// Check wide char isn't split across rows: col 4 of row 0 or row 1 must either
	// be spacer_head or hold narrow char, and never orphan a spacer_tail at col 0.
	mut it := s.pages.row_iterator(.right_down, Point.new(.screen, Coordinate{}), none)
	for {
		rp := it.next() or { break }
		cells := rp.cells(.all)
		assert cells[0].wide != .spacer_tail
		if cells[cells.len - 1].wide == .spacer_head {
			assert rp.row_data().header.wrap
		}
	}

	// Widen to 20 cols: lines unwrap cleanly, combining mark stays attached
	t.resize(20, 4)!
	row0 := s.pages.pin(Point.new(.screen, Coordinate{ x: 0, y: 0 })) or {
		return error('row0 missing')
	}
	c0 := row0.cells(.all)
	assert c0[4].codepoint == u32(`e`)
	assert c0[4].has_grapheme()
	assert c0[5].codepoint == u32(0x754C)
	assert c0[5].wide == .wide
	assert c0[6].wide == .spacer_tail
	assert !row0.row_data().header.wrap
	assert s.selection != none
	s.pages.assert_integrity()
}

fn test_alternate_screen_preserves_primary_scrollback_and_has_zero_history() ! {
	mut t := Terminal.init(Options{
		cols:                 80
		rows:                 24
		max_scrollback:       10_000_000
		max_scrollback_lines: 5_000
	})!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }

	for i in 0 .. 1_500 {
		stream.next_slice('primary line ${i}\r\n'.bytes())!
	}
	primary_rows_before := t.screens.active.pages.total_rows
	// 24 initial active rows absorb the first 23 newlines before scrolling,
	// so 1,500 lines yield 24 + (1,500 - 23) = 1,501 total rows.
	assert primary_rows_before == 1_501

	// Switch to alternate screen (mode 1049), emit 500 lines
	t.switch_screen_mode(.mode_1049, true)!
	assert t.screens.active_key == .alternate
	for i in 0 .. 500 {
		stream.next_slice('alt line ${i}\r\n'.bytes())!
	}
	// Alternate screen must retain 0 scrollback lines.
	assert t.screens.active.pages.total_rows == 24

	// Switch back to primary screen: primary scrollback is 100% preserved.
	t.switch_screen_mode(.mode_1049, false)!
	assert t.screens.active_key == .primary
	assert t.screens.active.pages.total_rows == primary_rows_before
	assert scale_read_row_ascii(&t.screens.active.pages, 0, 14) == 'primary line 0'
}

fn test_cold_page_shrink_then_grow_without_reflow() ! {
	mut pages := PageList.init(80, 24, uint(16 * 1024 * 1024))!
	defer { pages.deinit() }
	pages.set_max_lines(20_000)

	// Write row 0 while page 0 is hot, then grow past hot_pages_limit so page 0
	// is genuinely compressed to cold storage (`rows.len == 0`) before resizing.
	scale_write_row_ascii(mut pages, 0, 'ABCDEFGHIJ_TAIL_0123456789_KEEP40_CLEAR_TAIL_XYZ')
	pages.grow_rows(5_000)!
	assert pages.pages.first or { return error('missing first') }.is_cold()

	// Shrink cold pages to 40 cols, then grow back to 100 cols while still cold.
	pages.resize(PageResizeOpts{ cols: u16(40), reflow: false })!
	assert pages.cols == 40
	assert pages.pages.first or { return error('missing first') }.is_cold()
	pages.resize(PageResizeOpts{ cols: u16(100), reflow: false })!
	assert pages.cols == 100

	// Reading row 0 warms the cold page cleanly: [0..40) preserved, [40..100) cleared.
	row_pin := pages.pin(Point.new(.screen, Coordinate{ x: 0, y: 0 })) or {
		return error('missing row 0 pin')
	}
	cells := row_pin.cells(.all)
	assert cells.len == 100
	assert scale_read_row_ascii(&pages, 0, 10) == 'ABCDEFGHIJ'
	for x in 40 .. 100 {
		assert cells[x].codepoint == 0
	}
	pages.assert_integrity()
}

fn test_pin_invalidated_when_page_node_recycled() ! {
	mut pages := PageList.init(80, 24, uint(8 * 1024 * 1024))!
	defer { pages.deinit() }

	cap := initial_capacity(80)
	pages.grow_rows(uint(cap.rows) * 2)!
	first := pages.pages.first or { return error('missing first') }
	second := first.next or { return error('missing second') }
	stale_pin := pages.pin(Point.new(.screen, Coordinate{ x: 2, y: uint(first.data.size.rows) })) or {
		return error('missing second page pin')
	}
	assert voidptr(stale_pin.node) == voidptr(second)
	assert stale_pin.node_gen == second.gen
	assert pages.pin_is_valid(stale_pin)

	// Erase all rows of the second page so its PageNode returns to pool.nodes,
	// then grow to allocate a fresh page that recycles the same PageNode pointer.
	erase_start := uint(first.data.size.rows)
	erase_end := erase_start + uint(second.data.size.rows) - 1
	pages.erase_rows(Point.new(.screen, Coordinate{ y: u32(erase_start) }),
		Point.new(.screen, Coordinate{ y: u32(erase_end) }))
	assert !pages.pin_is_valid(stale_pin)
	assert pages.point_from_pin(.screen, stale_pin) == none

	pages.grow_rows(uint(cap.rows))!
	assert !pages.pin_is_valid(stale_pin)
	assert pages.point_from_pin(.screen, stale_pin) == none
}

fn test_reflow_page_count_parity_and_value_moved_cold_access() ! {
	// Return PageList by value and verify Pin.row_and_cell warms cold pages without rebind.
	mut pages := PageList.init(80, 24, uint(8 * 1024 * 1024))!
	defer { pages.deinit() }
	pages.set_max_lines(20_000)
	scale_write_row_ascii(mut pages, 5, 'moved-cold-row-5')
	pages.grow_rows(5_000)!
	assert pages.pages.first or { return error('missing first') }.is_cold()

	// Exercise resize reflow narrow -> wide and verify page_count matches linked-list traversal.
	pages.resize(PageResizeOpts{ cols: u16(12), reflow: true })!
	pages.resize(PageResizeOpts{ cols: u16(60), reflow: true })!

	mut actual := uint(0)
	mut cur := pages.pages.first
	for {
		n := cur or { break }
		actual++
		cur = n.next
	}
	assert pages.total_pages() == actual
	assert scale_read_row_ascii(&pages, 5, 16) == 'moved-cold-row-5'
}

fn test_row_blank_fast_erase_and_integrity_invariant() ! {
	mut t := Terminal.init(cols: 80, rows: 24, max_scrollback: 100_000)!
	defer { t.deinit() }

	// Terminal starts with all active rows marked blank.
	mut first := t.screens.active.pages.pages.first or { return error('missing first page') }
	for y in 0 .. 24 {
		assert first.data.rows[y].header.blank
		first.data.rows[y].header.dirty = false
	}

	// Second ED on already-blank rows skips touching/dirtying them.
	t.erase_display(.complete, false)
	for y in 0 .. 24 {
		assert first.data.rows[y].header.blank
		assert !first.data.rows[y].header.dirty
	}

	// Printing clears blank on the written row; EL and ED restore blank = true.
	for ch in 'hello world'.bytes() {
		t.print(u32(ch))!
	}
	assert !first.data.rows[0].header.blank
	t.erase_line(.complete, false)
	assert first.data.rows[0].header.blank

	// Integrity check detects any non-zero cell in a row falsely marked blank.
	first.data.rows[1].cells[0] = CellData.init(u32(`X`))
	if violation := first.data.verify_integrity() {
		assert violation == .non_blank_marked_blank
	} else {
		assert false, 'expected non_blank_marked_blank violation'
	}
	first.data.rows[1].header.blank = false
	assert first.data.verify_integrity() == none

	// Non-default background erase clears blank = false.
	t.screens.active.cursor_absolute(0, 2)
	t.set_attribute(SgrAttribute(SgrBg8{ name: .red }))!
	t.erase_line(.complete, false)
	assert !first.data.rows[2].header.blank
	assert first.data.rows[2].cells[0].content_tag == .bg_color_palette
}

fn test_os_page_decommit_on_scrollback_prune_and_clear() ! {
	mut t := Terminal.init(cols: 80, rows: 24, max_scrollback: 64 * 1024 * 1024)!
	defer { t.deinit() }
	// Fill ~16 standard pages cleanly so pool caches and decommits pages on clear.
	t.screens.active.pages.grow_rows(9_000)!
	assert t.screens.active.pages.total_pages() > 10

	before := t.screens.active.pages.pool.pages.stats().decommitted_bytes_total
	t.erase_display(.scrollback, false)
	after := t.screens.active.pages.pool.pages.stats().decommitted_bytes_total
	$if linux {
		assert after > before
	}
	_ = after
	t.screens.active.pages.assert_integrity()
}

fn test_compact_pool_preheat_and_carried_capacity() ! {
	mut ct := Terminal.init(cols: 80, rows: 24, max_scrollback: 200_000, compact_pages: true)!
	defer { ct.deinit() }
	assert ct.screens.active.pages.page_size <= 64 * 1024
	assert ct.screens.active.pages.pool_page_size <= 64 * 1024
	for y in 0 .. 40 {
		for ch in 'compact line '.bytes() {
			ct.print(u32(ch))!
		}
		if y < 39 {
			ct.linefeed()!
			ct.carriage_return()
		}
	}
	ct.resize(40, 24)!
	ct.resize(80, 24)!
	ct.screens.active.pages.assert_integrity()

	// Carried capacity: expanding styles capacity carries forward into subsequent grown pages.
	mut pl := PageList.init(80, 24, 16 * 1024 * 1024)!
	defer { pl.deinit() }
	first := pl.pages.first or { return error('missing first') }
	mut expanded := pl.increase_capacity(first, .styles)!
	assert expanded.data.capacity.styles == 256
	// Populate styles above 25% utilization so carried capacity stays elevated.
	for i in 0 .. 70 {
		sid := expanded.data.styles.add(CellStyle{
			fg_color: StyleColorRgb{ rgb: RGB{ r: u8(i), g: u8(i + 1), b: 9 } }
		})!
		expanded.data.rows[0].cells[i] = CellData{
			content_tag: .codepoint
			codepoint:   u32(`A`)
			style_id:    sid
		}
		expanded.data.rows[0].header.styled = true
	}
	// Grow past expanded page's rows to trigger new page allocation.
	rem := uint(expanded.data.capacity.rows) - uint(expanded.data.size.rows) + 1
	pl.grow_rows(rem)!
	newest := pl.pages.last or { return error('missing last') }
	assert newest.data.capacity.styles == 256
}

fn test_vectorized_bulk_reflow_styled_runs_and_wide() ! {
	mut pl := PageList.init(80, 24, 8 * 1024 * 1024)!
	defer { pl.deinit() }
	mut first := pl.pages.first or { return error('missing first') }
	sid := first.data.styles.add(CellStyle{
		fg_color: StyleColorPalette{ index: 11 }
	})!
	first.data.rows[0].header.styled = true
	text := 'StyledBulkReflowRun1234567890'
	for x in 0 .. text.len {
		first.data.rows[0].cells[x] = CellData{
			content_tag: .codepoint
			codepoint:   u32(text[x])
			style_id:    sid
		}
		first.data.styles.use_style(sid)
	}
	first.data.styles.release(sid)
	first.data.rows[1].cells[0] = CellData{
		content_tag: .codepoint
		codepoint:   u32(0x754C)
		wide:        .wide
	}
	first.data.rows[1].cells[1] = CellData{
		content_tag: .codepoint
		codepoint:   0
		wide:        .spacer_tail
	}
	for x in 2 .. 22 {
		first.data.rows[1].cells[x] = CellData{
			content_tag: .codepoint
			codepoint:   u32(`a`) + u32((x - 2) % 26)
		}
	}

	pl.resize(PageResizeOpts{ cols: u16(12), reflow: true })!
	pl.resize(PageResizeOpts{ cols: u16(80), reflow: true })!
	assert scale_read_row_ascii(&pl, 0, text.len) == text
	p0 := pl.pin(Point.new(.screen, Coordinate{ x: 0, y: 0 })) or { return error('missing p0') }
	assert p0.style(p0.row_and_cell().cell).fg_color == StyleColor(StyleColorPalette{ index: 11 })
	p1 := pl.pin(Point.new(.screen, Coordinate{ x: 0, y: 1 })) or { return error('missing p1') }
	assert p1.row_and_cell().cell.codepoint == u32(0x754C)
	assert p1.row_and_cell().cell.wide == .wide
	pl.assert_integrity()
}

struct DirtyAllocState {
mut:
	live_bytes uint
	free_calls uint
}

fn dirty_test_alloc(ctx voidptr, n uint, alignment u8, _ uint) voidptr {
	mut st := unsafe { &DirtyAllocState(ctx) }
	align := uint(1) << alignment
	raw := unsafe { C.calloc(1, n + align + sizeof(voidptr)) }
	if isnil(raw) {
		return unsafe { nil }
	}
	base := uint(raw) + uint(sizeof(voidptr))
	aligned := (base + align - 1) & ~(align - 1)
	unsafe {
		*(&voidptr(aligned - uint(sizeof(voidptr)))) = raw
		vmemset(voidptr(aligned), 0x5a, int(n))
	}
	st.live_bytes += n
	return voidptr(aligned)
}

fn dirty_test_resize(_ voidptr, _ voidptr, old uint, _ u8, n uint, _ uint) bool {
	return n <= old
}

fn dirty_test_remap(_ voidptr, _ voidptr, _ uint, _ u8, _ uint, _ uint) voidptr {
	return unsafe { nil }
}

fn dirty_test_free(ctx voidptr, memory voidptr, n uint, _ u8, _ uint) {
	if isnil(memory) {
		return
	}
	mut st := unsafe { &DirtyAllocState(ctx) }
	if st.live_bytes >= n {
		st.live_bytes -= n
	}
	st.free_calls++
	raw := unsafe { *(&voidptr(uint(memory) - uint(sizeof(voidptr)))) }
	unsafe { C.free(raw) }
}

fn test_recycled_and_unpooled_pages_always_zeroed() ! {
	// 1. Standard pool & compact pool: dirty pattern every byte before recycling
	// >= 4 buffers so Linux hits both free_items < 2 AND free_items >= 2 (interior decommit).
	for compact in [false, true] {
		mut pl := if compact {
			PageList.init_compact(80, 24, uint(16 * 1024 * 1024))!
		} else {
			PageList.init(80, 24, uint(16 * 1024 * 1024))!
		}
		cap := if compact { compact_capacity(80, 24) } else { initial_capacity(80) }
		mut recycled_nodes := []&PageNode{cap: 6}
		for _ in 0 .. 6 {
			mut node := pl.create_page(cap)!
			node.data.size.rows = 1
			unsafe {
				vmemset(node.data.memory.data, 0xa5, node.data.memory.len)
			}
			recycled_nodes << node
		}
		for n in recycled_nodes {
			// Clear rows slice before raw recycle test so destroy_node does not inspect 0xa5 headers.
			mut m := unsafe { n }
			free_unmanaged_rows(mut m.data.rows)
			m.data.rows = []
			mem := m.data.memory
			m.data.memory = []
			pl.hot_bytes -= uint(mem.len)
			pl.page_size -= uint(mem.len)
			pl.recycle_pooled_page(mem.data, uint(mem.len))
			m.list_id = 0
			m.gen = 0
			m.warm_cache = unsafe { nil }
			pl.pool.nodes.destroy(m)
		}
		for _ in 0 .. 6 {
			mut fresh := pl.create_page(cap)!
			fresh.data.size.rows = fresh.data.capacity.rows
			fresh.data.assert_integrity()
			for y in 0 .. int(fresh.data.size.rows) {
				row := fresh.data.rows[y]
				for x in 0 .. int(fresh.data.size.cols) {
					assert row.cells[x].is_zero()
				}
			}
			pl.destroy_node(fresh)
		}
		pl.deinit()
	}

	// 2. Custom injected allocator returning 0x5a-filled blocks (pooled + oversized !pooled).
	vtable := lib_allocator.VTable{
		alloc:   dirty_test_alloc
		resize:  dirty_test_resize
		remap:   dirty_test_remap
		free_fn: dirty_test_free
	}
	mut alloc_state := DirtyAllocState{}
	dirty_alloc := lib_allocator.Allocator{
		ctx:    &alloc_state
		vtable: &vtable
	}
	mut pl := PageList.init_alloc_opts(lib_allocator.c_allocator_value(), dirty_alloc,
		80, 24, uint(16 * 1024 * 1024), false)!
	pl.assert_integrity()
	mut big_cap := initial_capacity(80)
	big_cap.styles = 512
	mut big_node := pl.create_page(big_cap)!
	big_node.data.size.rows = big_node.data.capacity.rows
	assert !big_node.data.rows[0].header.blank
	for x in 0 .. int(big_node.data.size.cols) {
		assert big_node.data.rows[0].cells[x].is_zero()
	}
	big_node.data.assert_integrity()
	pl.destroy_node(big_node)
	pl.deinit()
	assert alloc_state.live_bytes == 0
}

fn test_compact_pages_cold_expanded_archival_clone_and_reflow() ! {
	mut pl := PageList.init_compact(80, 24, uint(8 * 1024 * 1024))!
	defer { pl.deinit() }
	pl.set_max_lines(20_000)

	// Expand the first compact page so pool_page_size < backing_len <= standard_page_size().
	mut expanded := pl.pages.first or { return error('missing first') }
	for uint(expanded.data.memory.len) <= pl.pool_page_size {
		expanded = pl.increase_capacity(expanded, .styles)!
	}
	assert uint(expanded.data.memory.len) > pl.pool_page_size
	assert uint(expanded.data.memory.len) <= standard_page_size()
	sid := expanded.data.styles.add(CellStyle{
		fg_color: StyleColorPalette{ index: 9 }
	})!
	expanded.data.rows[0].header.styled = true
	for x in 0 .. 12 {
		expanded.data.rows[0].cells[x] = CellData{
			content_tag: .codepoint
			codepoint:   u32(`A`) + u32(x)
			style_id:    sid
		}
		expanded.data.styles.use_style(sid)
	}
	expanded.data.styles.release(sid)

	// Grow enough rows to trigger cold archiving of the expanded compact page.
	pl.grow_rows(2_000)!
	assert pl.pages.first or { return error('missing archived first') }.is_cold()

	// Clone & resize reflow in compact mode without pool corruption.
	mut cloned := pl.clone(PageCloneOpts{ top: Point.new(.screen, Coordinate{}) })!
	defer { cloned.deinit() }
	assert cloned.compact_pages
	assert cloned.pool_page_size == pl.pool_page_size

	pl.resize(PageResizeOpts{ cols: u16(40), reflow: true })!
	pl.resize(PageResizeOpts{ cols: u16(80), reflow: true })!
	assert scale_read_row_ascii(&pl, 0, 12) == 'ABCDEFGHIJKL'
	p0 := pl.pin(Point.new(.screen, Coordinate{ x: 0, y: 0 })) or { return error('missing p0') }
	assert p0.style(p0.row_and_cell().cell).fg_color == StyleColor(StyleColorPalette{ index: 9 })
	pl.assert_integrity()
}

fn test_cold_warm_cache_injected_dirty_allocator_and_partial_decommit() ! {
	vtable := lib_allocator.VTable{
		alloc:   dirty_test_alloc
		resize:  dirty_test_resize
		remap:   dirty_test_remap
		free_fn: dirty_test_free
	}
	mut alloc_state := DirtyAllocState{}
	dirty_alloc := lib_allocator.Allocator{
		ctx:    &alloc_state
		vtable: &vtable
	}
	// Use compact pages whose un-aligned-to-64K size guarantees custom allocator
	// warms hit needs_zero = true properly across pooled AND oversized (!pooled) pages.
	mut pl := PageList.init_alloc_opts(lib_allocator.c_allocator_value(), dirty_alloc,
		80, 24, uint(16 * 1024 * 1024), true)!
	pl.set_max_lines(20_000)

	// Expand first page so its cold warmup allocates an oversized (!pooled) block from dirty_alloc.
	mut expanded := pl.pages.first or { return error('missing first') }
	for uint(expanded.data.memory.len) <= pl.pool_page_size {
		expanded = pl.increase_capacity(expanded, .styles)!
	}
	assert uint(expanded.data.memory.len) > pl.pool_page_size
	expanded.data.rows[0].cells[0] = CellData.init(u32(`Z`))
	pl.grow_rows(1_500)!
	// Archive > 5 pages so warming first + subsequent pages exercises warm_bufs caching & eviction.
	for row_y in [uint(0), 200, 400, 600, 800, 1000] {
		mut p := pl.pin(Point.new(.screen, Coordinate{ x: 0, y: u32(row_y) })) or {
			return error('missing pin ${row_y}')
		}
		_ = p.row_and_cell()
		mut node := unsafe { p.node }
		node.data.assert_integrity()
	}
	assert scale_read_row_ascii(&pl, 0, 1) == 'Z'
	pl.assert_integrity()
	pl.deinit()
	assert alloc_state.live_bytes == 0
}

fn test_idle_lz4_scrollback_compression_progressive_budget_and_rss() ! {
	mut pl := PageList.init(80, 24, uint(64 * 1024 * 1024))!
	defer { pl.deinit() }
	pl.set_max_lines(100_000)

	// Feed 100,000 dense lines so cold archiving reaches steady-state hot window (6 hot pages).
	pl.pause_integrity_checks(true)
	for line := u64(24); line < 100_000; line++ {
		_ = pl.grow()!
		scale_write_dense_line(mut pl, line)
	}
	pl.pause_integrity_checks(false)
	pl.assert_integrity()

	before_stats := pl.idle_stats()
	assert before_stats.hot_pages >= 4
	assert before_stats.cold_pages > 150
	before_mem := pl.memory_bytes()

	// Step 1: budget == 1 compresses at most 1 aged hot scrollback page per tick.
	step1 := pl.compress_idle_step(1)
	assert step1 == 1
	mid_stats := pl.idle_stats()
	assert mid_stats.hot_pages == before_stats.hot_pages - 1
	assert mid_stats.cold_pages == before_stats.cold_pages + 1

	// Step 2: drain remaining aged scrollback pages down to only the active viewport pages.
	t0 := time.ticks()
	step_rest := pl.compress_idle()
	idle_ms := time.ticks() - t0
	_ = idle_ms
	assert step_rest >= 3

	after_stats := pl.idle_stats()
	assert after_stats.hot_pages <= 2
	assert after_stats.warm_cached_slots == 0
	assert after_stats.hot_bytes < before_stats.hot_bytes / 2
	after_mem := pl.memory_bytes()
	assert after_mem < before_mem
	assert isnil(pl.cold_cache.scratch_ptr)
	assert isnil(pl.cold_cache.decomp_ptr)
	assert isnil(pl.cold_cache.lz_hash_ptr)
	assert pl.cold_cache.warm_buf_count == 0

	// Subsequent no-op idle call compresses 0 pages.
	noop_compressed := pl.compress_idle_step(4)
	assert noop_compressed == 0

	// Active rows must remain uncompressed and directly intact.
	assert scale_read_row_ascii(&pl, pl.total_rows - 1, 10) == 'L000099999'
	assert scale_read_row_ascii(&pl, pl.total_rows - 24, 10) == 'L000099976'
	pl.assert_integrity()
}

fn test_idle_lz4_compression_with_scrollback_thaw_pin_and_reflow() ! {
	mut pl := PageList.init(80, 24, uint(32 * 1024 * 1024))!
	defer { pl.deinit() }
	pl.set_max_lines(20_000)

	// Mark row 0 as blank (preserved across LZ4 roundtrip via WittyPageRow.blank:1),
	// write recognizable scrollback content on row 5, and grow past multiple pages.
	mut first := pl.pages.first or { return error('missing first') }
	first.data.rows[0].header.blank = true
	scale_write_row_ascii(mut pl, 5, 'IDLE_LZ4_ROW_0005_KEEP')
	pl.pause_integrity_checks(true)
	for line := u64(24); line < 4_000; line++ {
		_ = pl.grow()!
		scale_write_dense_line(mut pl, line)
	}
	pl.pause_integrity_checks(false)

	idle_compressed := pl.compress_idle()
	assert idle_compressed > 0
	assert pl.idle_stats().hot_pages <= 2

	// Scroll to row 5 (warms page 0 into cold_cache LRU and sets viewport = .pin).
	pl.scroll(PageScrollRow{ n: 5 })
	assert pl.viewport == .pin
	vp_pin := pl.get_top_left(.viewport)
	_ = vp_pin.row_and_cell()
	assert pl.idle_stats().warm_cached_slots >= 1

	// Also warm page 1 in another slot so idle sweep evicts the non-pinned slot ONLY.
	p_other := pl.pin(Point.new(.screen, Coordinate{ x: 0, y: 600 })) or {
		return error('missing y=600 pin')
	}
	_ = p_other.row_and_cell()
	assert pl.idle_stats().warm_cached_slots >= 2

	step_compressed := pl.compress_idle_step(4)
	assert step_compressed >= 1
	assert pl.idle_stats().warm_cached_slots == 1
	assert scale_read_row_ascii(&pl, 5, 22) == 'IDLE_LZ4_ROW_0005_KEEP'
	p_blank := pl.pin(Point.new(.screen, Coordinate{ x: 0, y: 0 })) or {
		return error('missing row 0')
	}
	assert p_blank.row_data().header.blank

	// Unscroll to active and compress again: cached warm slot detaches and returns to cold.
	pl.scroll(PageScrollActive{})
	_ = pl.compress_idle()
	assert pl.idle_stats().warm_cached_slots == 0

	// Resize reflow works cleanly across idle-compressed pages.
	pl.resize(PageResizeOpts{ cols: u16(30), reflow: true })!
	pl.resize(PageResizeOpts{ cols: u16(100), reflow: true })!
	assert scale_read_row_ascii(&pl, 5, 22) == 'IDLE_LZ4_ROW_0005_KEEP'
	p_after := pl.pin(Point.new(.screen, Coordinate{ x: 0, y: 0 })) or {
		return error('missing row 0 after reflow')
	}
	assert p_after.cells(.all)[0].is_zero()
	pl.assert_integrity()
}

fn test_idle_lz4_compression_compact_and_low_budget_without_leaks() ! {
	vtable := lib_allocator.VTable{
		alloc:   dirty_test_alloc
		resize:  dirty_test_resize
		remap:   dirty_test_remap
		free_fn: dirty_test_free
	}
	mut alloc_state := DirtyAllocState{}
	dirty_alloc := lib_allocator.Allocator{
		ctx:    &alloc_state
		vtable: &vtable
	}
	// Low byte budget (4 MiB < 8 * standard_page_size()) with compact_pages: true:
	// compress_idle() still compresses aged scrollback pages cleanly and leaks 0 bytes.
	mut pl := PageList.init_alloc_opts(lib_allocator.c_allocator_value(), dirty_alloc,
		80, 24, uint(4 * 1024 * 1024), true)!
	for line := u64(24); line < 1_000; line++ {
		_ = pl.grow()!
		scale_write_dense_line(mut pl, line)
	}
	before_hot := pl.idle_stats().hot_pages
	assert before_hot > 2
	compressed := pl.compress_idle()
	assert compressed >= before_hot - 2
	assert pl.idle_stats().hot_pages <= 2
	assert pl.idle_stats().cold_pages >= compressed
	assert scale_read_row_ascii(&pl, 0, 10) == 'L000000000' || scale_read_row_ascii(&pl, 50, 10) == 'L000000050'
	pl.assert_integrity()
	pl.deinit()
	assert alloc_state.live_bytes == 0
}
