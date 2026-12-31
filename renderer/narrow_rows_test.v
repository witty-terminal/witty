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
	slot := cache.lookup(row, &colors, false, none)
	assert slot >= 0
	assert !cache.restore(slot, mut cells, 0, colors.background)
	cache.store(slot, [CellText{ grid_pos: [u16(1), 0]! }])
	assert cache.lookup(row, &colors, false, none) == slot
	assert cache.restore(slot, mut cells, 2, colors.background)
	assert cells.fg_rows.lists[3].len == 1
	assert cells.fg_rows.lists[3][0].grid_pos == [u16(1), 2]!
	assert cache.entries[slot].glyphs[0].grid_pos[1] == 0
	assert cells.bg_cells[81] == [u8(1), 2, 3, 0]!

	// Force a slot collision. The original cache entry must stay untouched.
	colors.palette[2] = terminal.RGB{ r: 255 }
	_ = cache.lookup(row, &colors, false, none)
	assert !cache.restore(slot, mut cells, 1, colors.background)
	colors.palette[2] = terminal.RGB{}
	row[1].raw.codepoint = `B`
	_ = cache.lookup(row, &colors, false, none)
	assert !cache.restore(slot, mut cells, 1, colors.background)
	row[1].style.flags.set_inverse(true)
	assert cache.lookup(row, &colors, false, none) == -1
	row[1].style.flags.set_inverse(false)
	row[1].raw.content_tag = .codepoint_grapheme
	assert cache.lookup(row, &colors, false, none) == -1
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
	slot := cache.lookup(row, &colors, true, none)
	assert slot >= 0
	cache.store(slot, [CellText{ grid_pos: [u16(1), 0]! }])

	// Simulate another row hashing to the same bucket.
	row[1].raw.codepoint = `│`
	_ = cache.lookup(row, &colors, true, none)
	assert !cache.restore(slot, mut cells, 0, colors.background)
	cache.store(slot, [CellText{ grid_pos: [u16(2), 0]! }])
	assert cache.restore(slot, mut cells, 0, colors.background)
	assert cells.fg_rows.lists[1][0].grid_pos == [u16(2), 0]!

	row[1].raw.codepoint = `─`
	assert cache.lookup(row, &colors, true, none) == slot
	assert cache.restore(slot, mut cells, 1, colors.background)
	assert cells.fg_rows.lists[2][0].grid_pos == [u16(1), 1]!
	colors.palette[10] = terminal.RGB{ b: 255 }
	_ = cache.lookup(row, &colors, true, none)
	assert !cache.restore(slot, mut cells, 0, colors.background)
	colors.palette[10] = terminal.RGB{ g: 255 }
	row[1].style.flags.set_bold(false)
	_ = cache.lookup(row, &colors, true, none)
	assert !cache.restore(slot, mut cells, 0, colors.background)
	row[1].raw.wide = .wide
	assert cache.lookup(row, &colors, true, none) == -1
}

fn test_narrow_cache_distinguishes_cursor_shaping_breaks() ! {
	mut cache := NarrowRows{}
	colors := terminal.RenderColors{}
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 40, rows: 2 })!
	mut row := []terminal.RenderCell{len: 40}
	row[0].raw = terminal.CellData.init(`=`)
	row[1].raw = terminal.CellData.init(`>`)
	slot := cache.lookup(row, &colors, false, u16(0))
	assert slot >= 0
	cache.store(slot, [CellText{ grid_pos: [u16(0), 0]! }])
	original_hash := cache.hash
	// Probe the same bucket to verify exact key comparisons even on collisions.
	_ = cache.lookup(row, &colors, false, none)
	cache.hash = original_hash
	assert !cache.restore(slot, mut cells, 1, colors.background)
	_ = cache.lookup(row, &colors, false, u16(1))
	cache.hash = original_hash
	assert !cache.restore(slot, mut cells, 1, colors.background)
	assert cache.lookup(row, &colors, false, u16(0)) == slot
	assert cache.restore(slot, mut cells, 1, colors.background)
	assert cells.fg_rows.lists[2][0].grid_pos == [u16(0), 1]!
}

fn test_narrow_cache_preserves_rows_in_a_crowded_bucket() ! {
	mut cache := NarrowRows{}
	colors := terminal.RenderColors{}
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 40, rows: 1 })!
	mut row := []terminal.RenderCell{len: 40}
	// Force all entries into one bucket, then wrap its eviction index.
	for i in 0 .. rows_per_bucket + 1 {
		row[0].raw = terminal.CellData.init(u32(`A` + i))
		_ = cache.lookup(row, &colors, false, none)
		cache.store(0, [CellText{ grid_pos: [u16(i), 0]! }])
	}
	assert cache.entries.len == 128
	for i in 0 .. rows_per_bucket + 1 {
		row[0].raw = terminal.CellData.init(u32(`A` + i))
		_ = cache.lookup(row, &colors, false, none)
		cells.reset()
		assert cache.restore(0, mut cells, 0, colors.background) == (i != 0)
		if i != 0 {
			assert cells.fg_rows.lists[1][0].grid_pos[0] == u16(i)
		}
	}
}
