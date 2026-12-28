module renderer

import terminal

fn test_ascii_cache_scroll_and_palette_change() ! {
	mut cache := AsciiRows{}
	mut colors := terminal.RenderColors{
		background: terminal.RGB{ r: 1, g: 2, b: 3 }
	}
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 40, rows: 3 })!
	mut row := []terminal.RenderCell{len: 40}
	row[1].raw = terminal.CellData.init(`A`)
	row[1].raw.style_id = 1
	row[1].style.fg_color = terminal.StyleColorPalette{ index: 2 }
	slot := cache.lookup(row, &colors)
	assert slot >= 0
	assert !cache.restore(slot, mut cells, 0, colors.background)
	cache.store(slot, [CellText{ grid_pos: [u16(1), 0]! }])
	assert cache.lookup(row, &colors) == slot
	assert cache.restore(slot, mut cells, 2, colors.background)
	assert cells.fg_rows.lists[3].len == 1
	assert cells.fg_rows.lists[3][0].grid_pos == [u16(1), 2]!
	assert cache.entries[slot].glyphs[0].grid_pos[1] == 0
	assert cells.bg_cells[81] == [u8(1), 2, 3, 0]!

	// Force a slot collision. The original cache entry must stay untouched.
	colors.palette[2] = terminal.RGB{ r: 255 }
	_ = cache.lookup(row, &colors)
	assert !cache.restore(slot, mut cells, 1, colors.background)
	colors.palette[2] = terminal.RGB{}
	row[1].raw.codepoint = `B`
	_ = cache.lookup(row, &colors)
	assert !cache.restore(slot, mut cells, 1, colors.background)
	row[1].style.flags.set_bold(true)
	assert cache.lookup(row, &colors) == -1
	row[1].style.flags.set_bold(false)
	row[1].raw.content_tag = .codepoint_grapheme
	assert cache.lookup(row, &colors) == -1
}
