module collections

fn test_segmented_pool() {
	mut pool := SegmentedPool.init[u8](2)
	defer { pool.deinit() }
	assert pool.available == 2

	// Get to capacity.
	mut v1 := pool.get()!
	v2 := pool.get()!
	assert v1 != v2
	if _ := pool.get() {
		assert false, 'expected OutOfValues'
	}

	// Test writing for later.
	unsafe {
		*v1 = 42
	}

	// Put a value back.
	pool.put()
	temp := pool.get()!
	assert v1 == temp
	assert *temp == 42
	if _ := pool.get() {
		assert false, 'expected OutOfValues'
	}

	// Grow.
	v3 := pool.get_grow()!
	assert v1 != v3 && v2 != v3
	_ = pool.get()!
	if _ := pool.get() {
		assert false, 'expected OutOfValues'
	}

	// Put a value back.
	pool.put()
	assert v1 == pool.get()!
	if _ := pool.get() {
		assert false, 'expected OutOfValues'
	}
}

fn test_segmented_pool_zero_preallocation() {
	mut pool := SegmentedPool.init[u8](0)
	defer { pool.deinit() }
	assert pool.available == 0
	if _ := pool.get() {
		assert false, 'expected OutOfValues'
	}
	if _ := pool.get_grow() {
		assert false, 'expected OutOfValues'
	}
}

fn test_segmented_pool_index_wraps() {
	mut pool := SegmentedPool.init[u8](2)
	defer { pool.deinit() }
	pool.i = ~uint(0)
	pool.available = 1

	value := pool.get()!
	assert value == pool.values[1]
	assert pool.i == 0
}

struct SegmentedSlabItem {
mut:
	id   u64
	data [64]u8
}

fn test_segmented_pool_slab_growth_preserves_pointers_and_stats() ! {
	mut pool := SegmentedPool.init[SegmentedSlabItem](4)
	defer { pool.deinit() }
	st0 := pool.stats()
	assert st0.total_items == 4 && st0.available_items == 4 && st0.in_use_items == 0 && st0.slab_count == 1

	mut first_ptrs := []&SegmentedSlabItem{}
	for i in 0 .. 4 {
		mut p := pool.get_grow()!
		p.id = u64(100 + i)
		first_ptrs << p
	}
	// Trigger multiple doublings (4 -> 8 -> 16 -> 32) and confirm slab 0 pointers never relocate.
	for i in 4 .. 20 {
		mut p := pool.get_grow()!
		p.id = u64(100 + i)
	}
	for i in 0 .. 4 {
		assert first_ptrs[i].id == u64(100 + i)
	}
	st1 := pool.stats()
	assert st1.total_items == 32 && st1.in_use_items == 20 && st1.available_items == 12 && st1.slab_count == 4
	for _ in 0 .. 20 {
		pool.put()
	}
	st2 := pool.stats()
	assert st2.available_items == 32 && st2.in_use_items == 0
}
