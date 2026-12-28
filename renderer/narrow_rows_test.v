module renderer

import terminal

fn test_narrow_cache_scroll_and_palette_change() ! {
	mut cache := NarrowRows{}
	mut colors := terminal.RenderColors{
		background: terminal.RGB{ r: 1, g: 2, b: 3 }
	}
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 40, rows: 3 })!
	mut row := []terminal.RenderCell{len: 40}
	row[1].raw = terminal.CellData.init(`A`)
	row[1].raw.style_id = 1
	row[1].style.fg_color = terminal.StyleColorPalette{ index: 2 }
	slot := cache.lookup(row, &colors, false)
	assert slot >= 0
	assert !cache.restore(slot, mut cells, 0, colors.background)
	cache.store(slot, [CellText{ grid_pos: [u16(1), 0]! }])
	assert cache.lookup(row, &colors, false) == slot
	assert cache.restore(slot, mut cells, 2, colors.background)
	assert cells.fg_rows.lists[3].len == 1
	assert cells.fg_rows.lists[3][0].grid_pos == [u16(1), 2]!
	assert cache.entries[slot].glyphs[0].grid_pos[1] == 0
	assert cells.bg_cells[81] == [u8(1), 2, 3, 0]!

	// Force a slot collision. The original cache entry must stay untouched.
	colors.palette[2] = terminal.RGB{ r: 255 }
	_ = cache.lookup(row, &colors, false)
	assert !cache.restore(slot, mut cells, 1, colors.background)
	colors.palette[2] = terminal.RGB{}
	row[1].raw.codepoint = `B`
	_ = cache.lookup(row, &colors, false)
	assert !cache.restore(slot, mut cells, 1, colors.background)
	row[1].style.flags.set_inverse(true)
	assert cache.lookup(row, &colors, false) == -1
	row[1].style.flags.set_inverse(false)
	row[1].raw.content_tag = .codepoint_grapheme
	assert cache.lookup(row, &colors, false) == -1
}

fn test_row_cache_keeps_colliding_unicode_and_bold_rows_separate() ! {
	mut cache := NarrowRows{}
	mut colors := terminal.RenderColors{}
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 40, rows: 2 })!
	mut row := []terminal.RenderCell{len: 40}
	row[1].raw = terminal.CellData.init(`─`)
	row[1].raw.style_id = 1
	row[1].style.fg_color = terminal.StyleColorPalette{ index: 2 }
	row[1].style.flags.set_bold(true)
	colors.palette[10] = terminal.RGB{ g: 255 }
	slot := cache.lookup(row, &colors, true)
	assert slot >= 0
	cache.store(slot, [CellText{ grid_pos: [u16(1), 0]! }])

	// Simulate another row hashing to the same bucket.
	row[1].raw.codepoint = `│`
	_ = cache.lookup(row, &colors, true)
	assert !cache.restore(slot, mut cells, 0, colors.background)
	cache.store(slot, [CellText{ grid_pos: [u16(2), 0]! }])
	assert cache.restore(slot, mut cells, 0, colors.background)
	assert cells.fg_rows.lists[1][0].grid_pos == [u16(2), 0]!

	row[1].raw.codepoint = `─`
	assert cache.lookup(row, &colors, true) == slot
	assert cache.restore(slot, mut cells, 1, colors.background)
	assert cells.fg_rows.lists[2][0].grid_pos == [u16(1), 1]!
	colors.palette[10] = terminal.RGB{ b: 255 }
	_ = cache.lookup(row, &colors, true)
	assert !cache.restore(slot, mut cells, 0, colors.background)
	colors.palette[10] = terminal.RGB{ g: 255 }
	row[1].style.flags.set_bold(false)
	_ = cache.lookup(row, &colors, true)
	assert !cache.restore(slot, mut cells, 0, colors.background)
	row[1].raw.wide = .wide
	assert cache.lookup(row, &colors, true) == -1
}
