module font

import internal_hash
import terminal

fn test_font_style_and_presentation_storage() {
	assert $sizeof(Style) == 1
	assert u8(Style.regular) == 0
	assert u8(Style.bold_italic) == 3
	assert $sizeof(Presentation) == 1
	assert u8(Presentation.text) == 0
	assert u8(Presentation.emoji) == 1
}

// Tests for SharedGrid.
// Translated from ghostty/src/font/SharedGrid.zig tests.

fn make_grid(mode string) !SharedGrid {
	_ = mode
	mut c := Collection.init()
	c.load_options = LoadOptions{
		library: Library.init()!
		size:    DesiredSize{
			points: 12
			xdpi:   96
			ydpi:   96
		}
	}

	load_opts := c.load_options or { return error('missing load options') }
	c.add(Face.init_mem(load_opts.library, embedded_regular, load_opts.face_options())!, AddOptions{
		style:           .regular
		fallback:        false
		size_adjustment: .none_
	})!

	r := CodepointResolver{
		collection: c
	}

	return SharedGrid.init(r)!
}

fn test_shared_grid_get_index() {
	mut grid := make_grid('normal') or { panic(err) }
	defer { grid.deinit() }
	for cp := u32(32); cp < 127; cp++ {
		value := grid.get_index(cp, .regular, none) or { panic(err) }
		assert value.has_value
		assert value.index.style() == .regular
		assert value.index.idx() == 0
		assert grid.has_codepoint(value.index, cp, none)
	}
	// The second pass exercises the cached lookup path.
	for cp := u32(32); cp < 127; cp++ {
		value := grid.get_index(cp, .regular, none) or { panic(err) }
		assert value.has_value && value.index.idx() == 0
	}
}

fn test_graph_runs_reuse_hash_storage_without_mixing_styles() ! {
	mut grid := make_grid('normal')!
	defer { grid.deinit() }
	mut shaper := Shaper.init(ShaperOptions{})!
	defer { shaper.deinit() }

	// Repeated edges with a different foreground in between. A background
	// change inside the first edge must not split the shaping run.
	mut cells := []terminal.RenderCell{len: 7}
	for i, cp in '--mov--'.bytes() {
		cells[i].raw = terminal.CellData.init(cp)
		cells[i].raw.style_id = 1
		cells[i].style.fg_color = terminal.StyleColorPalette{ index: if cp == `-` { u8(4) } else { u8(2) } }
	}
	cells[1].style.bg_color = terminal.StyleColorPalette{ index: 3 }
	mut it := shaper.run_iterator(RunOptions{ grid: &grid, render_cells: cells })
	first := (it.next()!).get() or { return error('missing first edge') }
	label := (it.next()!).get() or { return error('missing label') }
	last := (it.next()!).get() or { return error('missing last edge') }
	assert first.offset == 0 && first.cells == 2
	assert label.offset == 2 && label.cells == 3
	assert last.offset == 5 && last.cells == 2
	assert first.hash == last.hash
	assert first.hash != label.hash
	assert (it.next()!).get() == none

	mut cache := ShaperCache.init()
	defer { cache.deinit() }
	for _ in 0 .. 2 {
		mut cached := shaper.run_iterator(RunOptions{ grid: &grid, render_cells: cells })
		cached.use_cache(mut cache)
		for expected in [first, label, last] {
			actual := (cached.next()!).get() or { return error('missing cached run') }
			assert cached.hasher.data.data == cache.run_bytes.data
			assert actual.hash == expected.hash
			assert actual.offset == expected.offset
			assert actual.font_index == expected.font_index
		}
		assert (cached.next()!).get() == none
	}
	assert cache.ascii_indices[int(Style.regular) * 128 + int(`m`)].has_value
}

fn test_shared_grid_render_glyph_cache() {
	mut grid := make_grid('normal') or { panic(err) }
	defer { grid.deinit() }
	value := grid.get_index(u32(`A`), .regular, none) or { panic(err) }
	face := grid.resolver.collection.get_face(value.index) or { panic(err) }
	glyph_index := face.glyph_id(u32(`A`)) or { panic('missing A') }
	opts := RenderOptions{ grid_metrics: grid.metrics }
	first := grid.render_glyph(value.index, glyph_index, opts) or { panic(err) }
	count := grid.glyphs.len
	second := grid.render_glyph(value.index, glyph_index, opts) or { panic(err) }
	assert first == second
	mut cache := ShaperCache.init()
	defer { cache.deinit() }
	for _ in 0 .. 2 {
		assert cache.render_glyph(mut grid, value.index, glyph_index, opts)! == first
	}
	assert grid.glyphs.len == count
}

fn test_shared_grid_grows_full_sprite_atlas() {
	mut grid := make_grid('normal') or { panic(err) }
	defer { grid.deinit() }
	grid.atlas_grayscale.deinit()
	grid.atlas_grayscale = Atlas.init(32, .grayscale)!
	grid.atlas_grayscale.reserve(30, 30)!
	original_size := grid.atlas_grayscale.size

	result := grid.render_glyph(Index.init_special(.sprite), 0x2500, RenderOptions{
		grid_metrics: grid.metrics
	})!
	assert result.glyph.width > 0
	assert grid.atlas_grayscale.size == original_size * 2
}

fn test_shared_grid_grows_past_first_doubling_for_large_glyph() {
	mut grid := make_grid('normal')!
	defer { grid.deinit() }
	grid.atlas_grayscale.deinit()
	grid.atlas_grayscale = Atlas.init(4, .grayscale)!

	result := grid.render_glyph(Index.init_special(.sprite), 0x2588, RenderOptions{
		grid_metrics: grid.metrics
	})!
	assert result.glyph.width > 0
	assert grid.atlas_grayscale.size > 8
}

fn test_shared_grid_render_codepoint() {
	mut grid := make_grid('normal') or { panic(err) }
	defer { grid.deinit() }
	value := grid.render_codepoint(u32(`A`), .regular, none, RenderOptions{
		grid_metrics: grid.metrics
	}) or { panic(err) }
	assert value.has_value
	assert value.render.glyph.width > 0
	missing := grid.render_codepoint(0x10ffff, .regular, none, RenderOptions{
		grid_metrics: grid.metrics
	}) or { panic(err) }
	assert !missing.has_value
}

fn test_shared_grid_render_glyph_tripwire_rolls_back_cache() {
	mut grid := make_grid('normal') or { panic(err) }
	defer { grid.deinit() }
	value := grid.get_index(u32(`A`), .regular, none) or { panic(err) }
	face := grid.resolver.collection.get_face(value.index) or { panic(err) }
	glyph_index := face.glyph_id(u32(`A`)) or { panic('missing A') }
	opts := RenderOptions{ grid_metrics: grid.metrics }
	key := GlyphKey{value.index, glyph_index, opts}
	hash := key.hash_key()
	assert glyph_cache_get(&grid.glyphs, hash, key) == none

	mut tw := shared_grid_render_glyph_tripwire()
	defer { tw.end(.reset) or {} }
	tw.error_always(.get_presentation, error('tripwire render presentation'))
	grid.render_glyph(value.index, glyph_index, opts) or {
		assert err.msg() == 'tripwire render presentation'
		assert glyph_cache_get(&grid.glyphs, hash, key) == none
		return
	}
	assert false, 'expected render tripwire failure'
}

fn test_shared_grid_tripwire_point_layouts() {
	assert sizeof(SharedGridInitFailPoint) == 1
	assert u8(SharedGridInitFailPoint.codepoints_capacity) == 0
	assert u8(SharedGridInitFailPoint.glyphs_capacity) == 1
	assert u8(SharedGridInitFailPoint.reload_metrics) == 2
	assert sizeof(SharedGridRenderGlyphFailPoint) == 1
	assert u8(SharedGridRenderGlyphFailPoint.get_presentation) == 0
}

fn test_shared_grid_init_tripwires_cleanup() {
	for point in [SharedGridInitFailPoint.codepoints_capacity, .glyphs_capacity, .reload_metrics] {
		mut lib := Library.init() or { panic(err) }
		mut c := Collection.init()
		c.load_options = LoadOptions{
			library: lib
			size:    DesiredSize{ points: 12, xdpi: 96, ydpi: 96 }
		}
		load_opts := c.load_options or { panic('missing load options') }
		c.add(Face.init_mem(load_opts.library, embedded_regular, load_opts.face_options()) or {
			panic(err)
		}, AddOptions{
			style:           .regular
			size_adjustment: .none_
		}) or { panic(err) }
		mut resolver := CodepointResolver{ collection: c }

		mut tw := shared_grid_init_tripwire()
		tw.error_always(point, error('tripwire grid init'))
		SharedGrid.init(resolver) or {
			assert err.msg() == 'tripwire grid init'
			tw.end(.reset) or { panic(err) }
			resolver.deinit()
			lib.deinit()
			continue
		}
		assert false, 'expected init tripwire failure at ${point}'
	}
}

fn test_shared_grid_cell_size() {
	mut grid := make_grid('normal') or { panic(err) }
	defer { grid.deinit() }
	cs := grid.cell_size()
	assert cs.width > 0
	assert cs.height > 0
}

fn test_shared_grid_init_deinit() {
	mut grid := make_grid('normal') or { panic(err) }
	grid.deinit()
}

fn test_codepoint_key_hash_matches_zig_source() {
	assert CodepointKey{
		style:        .regular
		codepoint:    65
		presentation: none
	}.hash_key() == 0xfbefa49ea558c504
	assert CodepointKey{
		style:        .bold
		codepoint:    0x1f600
		presentation: Presentation.emoji
	}.hash_key() == 0x8449aee88adf9900
}

fn test_codepoint_cache_handles_hash_collisions() {
	first_key := CodepointKey{.regular, 65, none}
	second_key := CodepointKey{.bold, 65, Presentation.text}
	first_value := CodepointValue{true, Index.init(.regular, 1)}
	second_value := CodepointValue{true, Index.init(.bold, 2)}
	mut cache := CodepointCache{}
	collision := u64(7)
	codepoint_cache_put(mut cache, collision, first_key, first_value)
	codepoint_cache_put(mut cache, collision, second_key, second_value)
	assert codepoint_cache_get(&cache, collision, first_key) or { panic('missing first key') } == first_value
	assert codepoint_cache_get(&cache, collision, second_key) or { panic('missing second key') } == second_value
	codepoint_cache_delete(mut cache, collision, first_key)
	assert codepoint_cache_get(&cache, collision, first_key) == none
	assert codepoint_cache_get(&cache, collision, second_key) or { panic('missing second key') } == second_value
}

fn test_glyph_key_hash_matches_zig_source() {
	index := Index.init(.bold, 2)
	assert GlyphKey{
		index: index
		glyph: 42
		opts:  RenderOptions{}
	}.hash_key() == 0x4b23988daedd316c
	assert GlyphKey{
		index: index
		glyph: 42
		opts:  RenderOptions{
			cell_width:       2
			thicken:          true
			thicken_strength: 17
			constraint_width: 3
		}
	}.hash_key() == 0xff749c2ed32ca517
}

fn test_glyph_cache_handles_hash_collisions() {
	first_key := GlyphKey{Index.init(.regular, 0), 1, RenderOptions{}}
	second_key := GlyphKey{Index.init(.bold, 2), 42, RenderOptions{ cell_width: 2 }}
	first_value := RenderResult{Glyph{ atlas_x: 1 }, .text}
	second_value := RenderResult{Glyph{ atlas_x: 2 }, .emoji}
	mut cache := GlyphCache{}
	collision := u64(9)
	glyph_cache_put(mut cache, collision, first_key, first_value)
	glyph_cache_put(mut cache, collision, second_key, second_value)
	assert glyph_cache_get(&cache, collision, first_key) or { panic('missing first key') } == first_value
	assert glyph_cache_get(&cache, collision, second_key) or { panic('missing second key') } == second_value
}

fn test_flat_caches_grow_and_rehash() {
	mut cp_cache := CodepointCache{}
	for cp := u32(0x20); cp < 0x100; cp++ {
		key := CodepointKey{.regular, cp, none}
		val := CodepointValue{true, Index.init(.regular, u16(cp & 7))}
		cp_cache.put(internal_hash_test_cp(key), key.packed_key(), val)
	}
	assert cp_cache.len == 224
	for cp := u32(0x20); cp < 0x100; cp += 2 {
		key := CodepointKey{.regular, cp, none}
		cp_cache.delete(internal_hash_test_cp(key), key.packed_key())
	}
	assert cp_cache.len == 112
	for cp := u32(0x20); cp < 0x100; cp++ {
		key := CodepointKey{.regular, cp, none}
		got := cp_cache.get(internal_hash_test_cp(key), key.packed_key())
		if cp % 2 == 0 {
			assert got == none
		} else {
			v := got or { panic('missing odd cp') }
			assert v.index.idx() == u8(cp & 7)
		}
	}

	mut g_cache := GlyphCache{}
	for g := u32(1); g <= 160; g++ {
		key := GlyphKey{Index.init(.regular, 0), g, RenderOptions{}}
		g_cache.put(key.hash_key(), key.packed_key(), RenderResult{Glyph{ atlas_x: g }, .text})
	}
	assert g_cache.len == 160
	for g := u32(1); g <= 160; g++ {
		key := GlyphKey{Index.init(.regular, 0), g, RenderOptions{}}
		got := g_cache.get(key.hash_key(), key.packed_key()) or { panic('missing glyph') }
		assert got.glyph.atlas_x == g
	}
}

fn internal_hash_test_cp(k CodepointKey) u64 {
	return internal_hash.int_u64(k.packed_key())
}

fn codepoint_cache_get(cache &CodepointCache, hash u64, key CodepointKey) ?CodepointValue {
	return cache.get(hash, key.packed_key())
}

fn codepoint_cache_put(mut cache CodepointCache, hash u64, key CodepointKey, value CodepointValue) {
	cache.put(hash, key.packed_key(), value)
}

fn codepoint_cache_delete(mut cache CodepointCache, hash u64, key CodepointKey) {
	cache.delete(hash, key.packed_key())
}

fn glyph_cache_get(cache &GlyphCache, hash u64, key GlyphKey) ?RenderResult {
	return cache.get(hash, key.packed_key())
}

fn glyph_cache_put(mut cache GlyphCache, hash u64, key GlyphKey, value RenderResult) {
	cache.put(hash, key.packed_key(), value)
}

fn test_run_iterator_ascii_fast_path_and_trailing_blank_trim() ! {
	mut grid := make_grid('normal')!
	defer { grid.deinit() }
	mut shaper := Shaper.init(ShaperOptions{})!
	defer { shaper.deinit() }

	// Row: "abfi cdé" followed by 40 trailing bg-only / empty cells.
	text := [u32(`a`), `b`, `f`, `i`, ` `, `c`, `d`, 0x00e9]
	mut cells := []terminal.RenderCell{len: 48}
	for i, cp in text {
		cells[i].raw = terminal.CellData.init(cp)
	}
	for i in text.len .. 24 {
		cells[i].raw = terminal.CellData.from_color_payload(.bg_color_rgb, 0x00ff00)
	}

	// Pass 1 (cold ascii_cp cache) vs Pass 2 (warm ascii_cp fast path) must produce identical runs.
	mut first_runs := []TextRun{}
	mut it1 := shaper.run_iterator(RunOptions{ grid: &grid, render_cells: cells })
	for {
		r := (it1.next()!).get() or { break }
		first_runs << r
	}
	mut second_runs := []TextRun{}
	mut it2 := shaper.run_iterator(RunOptions{ grid: &grid, render_cells: cells })
	for {
		r := (it2.next()!).get() or { break }
		second_runs << r
	}
	assert first_runs.len == 2
	assert first_runs[0].offset == 0 && first_runs[0].cells == 3 // "abf" before "fi" break
	assert first_runs[1].offset == 3 && first_runs[1].cells == 5 // "i cdé" (trimmed before trailing bg cells)
	assert second_runs.len == first_runs.len
	for i in 0 .. first_runs.len {
		assert second_runs[i].offset == first_runs[i].offset
		assert second_runs[i].cells == first_runs[i].cells
		assert second_runs[i].hash == first_runs[i].hash
		assert second_runs[i].font_index.int() == first_runs[i].font_index.int()
	}
}
