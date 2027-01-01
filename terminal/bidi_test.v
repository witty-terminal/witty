module terminal

fn run_visual(s string, base_level ?u8) (string, BidiRow) {
	cps := s.runes().map(u32(it))
	bidi := resolve_bidi_codepoints(cps, base_level)
	mut out := []rune{len: cps.len}
	for vx in 0 .. cps.len {
		lx := int(bidi.logical_col(u16(vx)))
		out[vx] = rune(cps[lx])
	}
	return out.string(), bidi
}

fn assert_bidi_bijection(bidi &BidiRow, n int) {
	assert bidi.active
	assert bidi.v2l.len == n
	assert bidi.l2v.len == n
	assert bidi.levels.len == n
	for vx in 0 .. n {
		lx := bidi.logical_col(u16(vx))
		assert int(lx) < n
		assert bidi.visual_col(lx) == u16(vx)
	}
}

fn test_bidi_ltr_fast_path_zero_allocations() {
	for sample in [
		'hello world 123',
		'fn main() { println("ok") }',
		'héllo wörld — café π Σ Привет',
		'日本語テスト 한국어 👍',
		'',
	] {
		vis, bidi := run_visual(sample, none)
		assert vis == sample
		assert !bidi.active
		assert bidi.levels.len == 0
		assert bidi.v2l.len == 0
		assert bidi.l2v.len == 0
		assert bidi.logical_col(3) == 3
		assert bidi.visual_col(3) == 3
		assert !bidi.is_rtl_at(0)
	}
	assert !bidi_codepoint_may_reorder(u32(`A`))
	assert !bidi_codepoint_may_reorder(u32(` `))
	assert !bidi_codepoint_may_reorder(0x00e9) // é
	assert !bidi_codepoint_may_reorder(0x0416) // Cyrillic
	assert !bidi_codepoint_may_reorder(0x4e2d) // CJK
	assert !bidi_codepoint_may_reorder(0x1f600) // emoji
	assert bidi_codepoint_may_reorder(0x05d0) // Hebrew Alef
	assert bidi_codepoint_may_reorder(0x0639) // Arabic Ain
	assert bidi_codepoint_may_reorder(0x2067) // RLI
	assert bidi_codepoint_may_reorder(0x202e) // RLO
	assert bidi_codepoint_may_reorder(0xfe70) // Arabic Presentation Forms-B
}

fn test_bidi_render_cell_fast_path_skips_allocations() {
	mut cells := []RenderCell{len: 8}
	for i, ch in 'ABCDEFGH'.bytes() {
		cells[i] = RenderCell{
			raw: CellData{ codepoint: u32(ch), content_tag: .codepoint }
		}
	}
	assert !bidi_row_may_reorder(cells, none)
	mut row_bidi := BidiRow{}
	resolve_bidi_cells(cells, none, mut row_bidi)
	assert !row_bidi.active
	assert row_bidi.v2l.len == 0
	assert row_bidi.l2v.len == 0
	assert row_bidi.levels.len == 0

	// Explicit RTL base level overrides fast-path bypass.
	assert bidi_row_may_reorder(cells, u8(1))
	resolve_bidi_cells(cells, u8(1), mut row_bidi)
	assert row_bidi.active
	assert_bidi_bijection(&row_bidi, 8)
	// Pure LTR run inside RTL paragraph remains level 2 (visual LTR order).
	for i in 0 .. 8 {
		assert row_bidi.level_at(u16(i)) == 2
		assert row_bidi.visual_col(u16(i)) == u16(i)
	}
}

fn test_bidi_pure_hebrew_rtl() {
	// 'שלום' (shin, lamed, vav, mem-sofit) -> visual order 'םולש'.
	vis, bidi := run_visual('שלום', none)
	assert_bidi_bijection(&bidi, 4)
	assert bidi.base_level == 1
	assert vis == 'םולש'
	assert bidi.logical_col(0) == 3
	assert bidi.logical_col(3) == 0
	assert bidi.visual_col(0) == 3
	assert bidi.visual_col(3) == 0
	assert bidi.is_rtl_at(0)
	assert bidi.level_at(0) == 1
}

fn test_bidi_pure_arabic_rtl_and_joining_types() {
	// 'عربي' -> visual order 'يبرع'.
	vis, bidi := run_visual('عربي', none)
	assert_bidi_bijection(&bidi, 4)
	assert bidi.base_level == 1
	assert vis == 'يبرع'
	for i in 0 .. 4 {
		assert bidi.level_at(u16(i)) == 1
	}

	assert bidi_class(0x0639) == .al
	assert bidi_class(0x0661) == .an // Arabic-Indic digit 1
	assert bidi_class(0x06f1) == .en // Extended Arabic-Indic digit 1
	assert bidi_class(0x064b) == .nsm // Fathatan

	assert arabic_joining_type(0x0628) == .dual_joining // Beh
	assert arabic_joining_type(0x0627) == .right_joining // Alef
	assert arabic_joining_type(0x0640) == .join_causing // Tatweel
	assert arabic_joining_type(0x200d) == .join_causing // ZWJ
	assert arabic_joining_type(0x064b) == .transparent // Fathatan
	assert arabic_joining_type(0x200c) == .non_joining // ZWNJ
}

fn test_bidi_mixed_ltr_rtl_and_numbers() {
	// LTR base paragraph with embedded Hebrew word.
	vis1, bidi1 := run_visual('hi שלום ok', none)
	assert_bidi_bijection(&bidi1, 10)
	assert bidi1.base_level == 0
	assert vis1 == 'hi םולש ok'
	assert bidi1.level_at(0) == 0 // h
	assert bidi1.level_at(3) == 1 // ש
	assert bidi1.level_at(8) == 0 // o

	// RTL base paragraph with embedded Latin word and European number.
	vis2, bidi2 := run_visual('שלום abc 123', none)
	assert_bidi_bijection(&bidi2, 12)
	assert bidi2.base_level == 1
	// Visual RTL: numbers/latin run on the left (LTR inside RTL), Hebrew on right.
	assert vis2 == 'abc 123 םולש'

	// Arabic-Indic numbers keep LTR digit order inside Arabic (AN -> level 2).
	arabic_with_num := 'مرحبا ١٢٣'
	vis3, bidi3 := run_visual(arabic_with_num, none)
	assert_bidi_bijection(&bidi3, arabic_with_num.runes().len)
	assert bidi3.base_level == 1
	assert vis3 == '١٢٣ ابحرم'
	assert bidi3.level_at(6) == 2 // ١
	assert bidi3.level_at(7) == 2 // ٢
	assert bidi3.level_at(8) == 2 // ٣
}

fn test_bidi_number_separators_and_terminators() {
	// W4/W5: '$12.34' inside RTL stays intact as a single level-2 LTR run.
	vis, bidi := run_visual('שלום \$12.34', none)
	assert_bidi_bijection(&bidi, 11)
	assert bidi.base_level == 1
	assert vis == '\$12.34 םולש'
	assert bidi.level_at(5) == 2 // $
	assert bidi.level_at(8) == 2 // .
}

fn test_bidi_paired_brackets_and_mirroring() {
	// L4 mirroring table.
	assert bidi_mirror(u32(`(`)) == u32(`)`)
	assert bidi_mirror(u32(`)`)) == u32(`(`)
	assert bidi_mirror(u32(`[`)) == u32(`]`)
	assert bidi_mirror(u32(`]`)) == u32(`[`)
	assert bidi_mirror(u32(`{`)) == u32(`}`)
	assert bidi_mirror(u32(`}`)) == u32(`{`)
	assert bidi_mirror(u32(`<`)) == u32(`>`)
	assert bidi_mirror(0x00ab) == 0x00bb
	assert bidi_mirror(u32(`A`)) == u32(`A`)

	// N0 paired brackets enclosing RTL inside LTR resolve to enclosing LTR level.
	vis, bidi := run_visual('(שלום)', none)
	assert_bidi_bijection(&bidi, 6)
	assert bidi.base_level == 1
	// Paragraph is RTL (first strong char is ש), so parens resolve to level 1
	// and reverse position around the RTL word.
	assert bidi.level_at(0) == 1
	assert bidi.level_at(5) == 1
	assert vis == ')םולש('

	// Explicit LTR base: '(שלום)' with LTR context around it resolves parens to L (level 0).
	vis_ltr, bidi_ltr := run_visual('a (שלום) b', u8(0))
	assert_bidi_bijection(&bidi_ltr, 10)
	assert bidi_ltr.level_at(2) == 0
	assert bidi_ltr.level_at(7) == 0
	assert vis_ltr == 'a (םולש) b'
}

fn test_bidi_explicit_overrides_and_isolates() {
	// RLO forces ASCII 'abc' into RTL order.
	rlo_str := '\u202eabc\u202c'
	vis_rlo, bidi_rlo := run_visual(rlo_str, u8(0))
	assert_bidi_bijection(&bidi_rlo, 5)
	assert bidi_rlo.is_rtl_at(1)
	assert vis_rlo.contains('cba')

	// LRO inside RTL forces Hebrew word into LTR order.
	lro_str := 'א\u202dשלום\u202cב'
	vis_lro, bidi_lro := run_visual(lro_str, u8(1))
	assert_bidi_bijection(&bidi_lro, lro_str.runes().len)
	assert bidi_lro.level_at(2) == 2 // ש forced LTR
	assert vis_lro.contains('שלום')

	// FSI auto-detects RTL inside LTR paragraph without spilling out.
	fsi_rtl := 'a \u2068שלום\u2069 b'
	vis_fsi, bidi_fsi := run_visual(fsi_rtl, u8(0))
	assert_bidi_bijection(&bidi_fsi, fsi_rtl.runes().len)
	assert bidi_fsi.level_at(0) == 0
	assert bidi_fsi.level_at(3) == 1
	assert bidi_fsi.level_at(u16(fsi_rtl.runes().len - 1)) == 0
	assert vis_fsi.contains('םולש')

	// RLI isolates RTL run cleanly inside LTR paragraph.
	rli_str := 'hi \u2067שלום\u2069!'
	vis_rli, bidi_rli := run_visual(rli_str, u8(0))
	assert_bidi_bijection(&bidi_rli, rli_str.runes().len)
	assert bidi_rli.level_at(0) == 0
	assert bidi_rli.level_at(4) == 1
	assert bidi_rli.level_at(u16(rli_str.runes().len - 1)) == 0
	assert vis_rli.contains('םולש')
}

fn test_bidi_wide_character_pair_not_split() {
	// Hebrew + wide CJK char (head + spacer_tail) + Hebrew.
	mut cells := []RenderCell{len: 6}
	cells[0] = RenderCell{ raw: CellData{ codepoint: 0x05d0, content_tag: .codepoint } } // א
	cells[1] = RenderCell{ raw: CellData{ codepoint: 0x05d1, content_tag: .codepoint } } // ב
	mut wide_head := CellData{ codepoint: 0x4e2d, content_tag: .codepoint, wide: .wide } // 中
	mut wide_tail := CellData{ codepoint: 0, content_tag: .codepoint, wide: .spacer_tail }
	cells[2] = RenderCell{ raw: wide_head }
	cells[3] = RenderCell{ raw: wide_tail }
	cells[4] = RenderCell{ raw: CellData{ codepoint: 0x05d2, content_tag: .codepoint } } // ג
	cells[5] = RenderCell{ raw: CellData{ codepoint: 0x05d3, content_tag: .codepoint } } // ד

	mut bidi := BidiRow{}
	resolve_bidi_cells(cells, none, mut bidi)
	assert_bidi_bijection(&bidi, 6)

	// Locate visual positions of wide head (logical 2) and tail (logical 3).
	v_head := int(bidi.visual_col(2))
	v_tail := int(bidi.visual_col(3))
	assert v_tail == v_head + 1
}

fn test_bidi_ecma48_modes_and_render_state_mapping() ! {
	// Mode table sanity for ANSI SM/RM 8 (BDSM).
	m := mode_from_int(8, true) or {
		assert false, 'expected ANSI mode 8 (bidi)'
		return
	}
	assert m == .bidi
	assert mode_is_ansi(.bidi)
	assert mode_value(.bidi) == 8
	dec8 := mode_from_int(8, false) or {
		assert false, 'expected DEC mode 8 (autorepeat)'
		return
	}
	assert dec8 == .autorepeat

	mut t := Terminal.init(Options{ cols: 20, rows: 4 }) or { panic(err) }
	defer { t.deinit() }
	mut st := t.vt_stream()
	defer { st.deinit() }

	// Default: BDSM reset (implicit BiDi enabled).
	assert !t.modes.get(.bidi)
	st.next_slice('שלום'.bytes())!

	mut rs := RenderState.empty()
	defer { rs.deinit() }
	rs.update(mut t)
	assert rs.bidi_implicit
	assert rs.row_data[0].bidi.active
	assert rs.row_data[0].bidi.base_level == 1
	// Trailing blank cells (cols 4..19) stay at paragraph level (L1), while
	// 'שלום' (logical 0..3) reverses to visual 3..0.
	assert rs.logical_to_visual(0, 0) == 3
	assert rs.logical_to_visual(0, 3) == 0
	assert rs.visual_to_logical(0, 0) == 3
	assert rs.visual_to_logical(0, 3) == 0

	// Cursor sits at logical col 4 (right after 'שלום').
	cvp := rs.cursor.viewport or {
		assert false, 'expected cursor viewport'
		return
	}
	assert rs.cursor_visual_col() == rs.logical_to_visual(0, cvp.x)

	// Visual selection bounds helper covers logical [0..1] -> visual [2..3].
	bounds := rs.row_data[0].bidi.visual_selection_bounds(0, 1)
	assert bounds == [u16(2), 3]!

	// SM 8 (CSI 8 h) switches to EXPLICIT mode -> disables implicit reordering.
	st.next_slice('\x1b[8h'.bytes())!
	assert t.modes.get(.bidi)
	rs.update(mut t)
	assert !rs.bidi_implicit
	assert !rs.row_data[0].bidi.active
	assert rs.logical_to_visual(0, 0) == 0

	// RM 8 (CSI 8 l) re-enables IMPLICIT mode.
	st.next_slice('\x1b[8l'.bytes())!
	assert !t.modes.get(.bidi)
	rs.update(mut t)
	assert rs.bidi_implicit
	assert rs.row_data[0].bidi.active
	assert rs.logical_to_visual(0, 0) == 3

	// ECMA-48 SCP (CSI 2 SP k), SPD (CSI 3 SP S), SDS (CSI 2 ]).
	st.next_slice('\x1b[2 k'.bytes())!
	assert t.bidi.character_path == .rtl
	st.next_slice('\x1b[3 S'.bytes())!
	assert t.bidi.presentation_direction == .rtl
	st.next_slice('\x1b[1]'.bytes())!
	assert t.bidi.directed_string == .ltr
	assert t.bidi.base_level() == ?u8(0)
	st.next_slice('\x1b[0]'.bytes())!
	assert t.bidi.directed_string == .auto
	assert t.bidi.base_level() == ?u8(1)

	// full_reset clears BiDi state and mode.
	t.full_reset()
	assert !t.modes.get(.bidi)
	assert t.bidi.base_level() == none
}

fn test_bidi_page_cells_helper_matches_render_cells() ! {
	mut t := Terminal.init(Options{ cols: 16, rows: 2 }) or { panic(err) }
	defer { t.deinit() }
	mut st := t.vt_stream()
	defer { st.deinit() }
	st.next_slice('שלום hi'.bytes())!

	pin := t.screens.active.pages.pin(Point.new(.viewport, Coordinate{ x: 0, y: 0 })) or {
		assert false, 'missing viewport row 0'
		return
	}
	page_cells := pin.node.data.get_cells(pin.row_and_cell().row)
	bidi := resolve_bidi_page_cells(page_cells, none)
	assert bidi.active
	assert_bidi_bijection(&bidi, 16)
	assert bidi.logical_col(0) == 5 // 'h'
	assert bidi.logical_col(1) == 6 // 'i'
	assert bidi.logical_col(2) == 4 // ' '
	assert bidi.logical_col(3) == 3 // 'ם'
	assert bidi.logical_col(6) == 0 // 'ש'
}
