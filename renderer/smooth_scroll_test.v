module renderer

import terminal

fn test_fractional_scroll_clips_glyphs_and_backgrounds() ! {
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 3, rows: 3 })!
	mut edge := CellContents{}
	edge.resize(GridSize{ columns: 3, rows: 1 })!
	edge.bg_cells[1][0] = 99
	for y in 0 .. 12 {
		for _ in 0 .. 3 { cells.bg_cells << CellBg([u8(y), 0, 0, 255]!) }
	}
	glyph := CellText{ grid_pos: [u16(1), 1]!, glyph_size: [u32(6), 4]!, bearings: [
		i16(-1),
		4,
	]! }
	cells.fg_rows.lists[2] << glyph
	cells.fg_rows.lists[2] << CellText{ ...glyph, grid_pos: [u16(0), 1]! }
	edge.fg_rows.lists[1] << CellText{ ...glyph, grid_pos: [u16(1), 0]! }
	cells.scroll_slice(terminal.ScrollSlice{ x: 1, y: 1, width: 1, height: 2, offset: 2 }, edge, 4, 4)
	shifted := cells.fg_rows.lists[2][0]
	assert shifted.glyph_pos == [u32(1), 2]!
	assert shifted.glyph_size == [u32(4), 2]!
	assert shifted.bearings == [i16(0), 4]!
	assert cells.fg_rows.lists[2][1].bearings == glyph.bearings
	assert cells.fg_rows.lists[3][0].bools.is_cursor_glyph()
	assert cells.fg_rows.lists[3][0].bools.no_min_contrast()
	assert cells.fg_rows.lists[3][0].glyph_size[1] == 2
	assert cells.fg_rows.lists[3][0].bearings[1] == 2
	assert cells.bg_cells[9 + 4 * 3 + 1][0] == 6
	assert cells.bg_cells[9 + 10 * 3 + 1][0] == 99
	assert cells.bg_cells[9 + 10 * 3][0] == 10
	assert cells.bg_cells[9 + 3 * 3 + 1][0] == 3
}

fn test_scroll_composition_down_clips_at_viewport_bottom() ! {
	mut r := Renderer{}
	r.size.cell = CellSize{ width: 4, height: 4 }
	r.cells.resize(GridSize{ columns: 1, rows: 2 })!
	r.cells.bg_cells[0][0] = 17
	r.cells.bg_cells[1][0] = 19
	r.cells.fg_rows.lists[2] << CellText{ grid_pos: [u16(0), 1]!, glyph_size: [u32(4), 4]!, bearings: [
		i16(0),
		4,
	]! }
	r.terminal_state.scroll_slices << terminal.ScrollSlice{ width: 1, height: 2, offset: -1 }
	r.compose_scroll()!
	assert r.uniforms.scroll_backgrounds
	assert r.cells.bg_cells.len == 10
	assert r.cells.bg_cells[2][0] == 0
	assert r.cells.bg_cells[6][0] == 17
	assert r.cells.bg_cells[7][0] == 19
	assert r.cells.fg_rows.lists[2][0].glyph_size[1] == 3
	assert r.cells.fg_rows.lists[2][0].bearings[1] == 3
}
