module font

fn test_shared_grid_id_monotonic_and_cache_sync_invalidation() ! {
	id1 := next_shared_grid_id()
	id2 := next_shared_grid_id()
	id3 := next_shared_grid_id()
	assert id1 > 0
	assert id2 > id1
	assert id3 > id2

	mut cache := ShaperCache.init()
	defer { cache.deinit() }

	cache.sync_grid(id1)
	assert cache.grid_id == id1
	run := TextRun{ hash: 0xdeadbeef }
	cache.put(run, [ShapeCell{ x: 0, glyph_index: 42 }])!
	cache.glyphs[0] = GlyphL1Entry{ valid: true, packed_key: 7 }
	cache.ascii_indices[65] = CodepointValue{ has_value: true }
	assert cache.get(run) != none

	// Same grid ID preserves cached entries.
	cache.sync_grid(id1)
	assert cache.get(run) != none
	assert cache.glyphs[0].valid
	assert cache.ascii_indices[65].has_value

	// Different grid ID invalidates all cached state.
	cache.sync_grid(id2)
	assert cache.grid_id == id2
	assert cache.get(run) == none
	assert !cache.glyphs[0].valid
	assert !cache.ascii_indices[65].has_value
}
