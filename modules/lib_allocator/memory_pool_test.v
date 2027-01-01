module lib_allocator

import os

$if linux {
	fn C.mmap(voidptr, uint, int, int, int, i64) voidptr
	fn C.munmap(voidptr, uint) int
	fn C.mprotect(voidptr, uint, int) int
	fn C.mincore(voidptr, uint, &u8) int
}

struct PoolTestState {
mut:
	allocations int
	frees       int
	fail_at     int = -1
}

fn pool_test_alloc(ctx voidptr, len uint, alignment u8, _ uint) voidptr {
	mut state := unsafe { &PoolTestState(ctx) }
	call := state.allocations
	state.allocations++
	if call == state.fail_at { return unsafe { nil } }
	return c_allocator.alloc_bytes(len, alignment, 0)
}

fn pool_test_resize(_ voidptr, _ voidptr, _ uint, _ u8, _ uint, _ uint) bool {
	return false
}

fn pool_test_remap(_ voidptr, _ voidptr, _ uint, _ u8, _ uint, _ uint) voidptr {
	return unsafe { nil }
}

fn pool_test_free(ctx voidptr, ptr voidptr, len uint, alignment u8, _ uint) {
	mut state := unsafe { &PoolTestState(ctx) }
	state.frees++
	c_allocator.free_bytes(ptr, len, alignment, 0)
}

fn pool_test_allocator(state &PoolTestState, vtable &VTable) Allocator {
	return unsafe {
		Allocator{
			ctx:    state
			vtable: vtable
		}
	}
}

fn test_memory_pool_basic_reuses_intrusive_free_slot() ! {
	mut pool := MemoryPool.init_preheated[u32](c_allocator, 4)!
	defer { pool.deinit() }
	p1 := pool.create()!
	p2 := pool.create()!
	p3 := pool.create()!
	assert p1 != p2 && p1 != p3 && p2 != p3
	pool.destroy(p2)
	assert pool.create()! == p2
	pool.destroy(p1)
	pool.destroy(p3)
	assert pool.create()! == p3
	assert pool.create()! == p1
}

fn test_memory_pool_preheat_failure_releases_all_arena_nodes() {
	mut state := PoolTestState{
		fail_at: 1
	}
	vtable := VTable{
		alloc:   pool_test_alloc
		resize:  pool_test_resize
		remap:   pool_test_remap
		free_fn: pool_test_free
	}
	allocator := pool_test_allocator(&state, &vtable)
	RawMemoryPool.init_preheated(allocator, 64, 3, true, true, 100) or {
		assert err.msg() == 'OutOfMemory'
		assert state.allocations == 2
		assert state.frees == 1
		return
	}
	assert false, 'preheat must propagate child allocation failure'
}

fn test_memory_pool_nongrowable_and_aligned_items() ! {
	mut pool := RawMemoryPool.init_preheated(c_allocator, 32, 8, false, false, 4)!
	defer { pool.deinit() }
	for _ in 0 .. 4 {
		ptr := pool.create()!
		assert uint(ptr) % 256 == 0
	}
	pool.create() or {
		assert err.msg() == 'OutOfMemory'
		return
	}
	assert false, 'non-growable pool must not allocate beyond preheated slots'
}

fn test_arena_reset_retains_capacity_and_source_failure_boundary() ! {
	mut state := PoolTestState{}
	vtable := VTable{
		alloc:   pool_test_alloc
		resize:  pool_test_resize
		remap:   pool_test_remap
		free_fn: pool_test_free
	}
	mut arena := ArenaAllocator.init(pool_test_allocator(&state, &vtable), true)
	defer { arena.deinit() }
	assert !isnil(arena.alloc_bytes(1, 0))
	assert !isnil(arena.alloc_bytes(1000, 0))
	assert !isnil(arena.first.next)
	assert arena.query_capacity() == 1621
	state.fail_at = state.allocations
	// The unchanged stdlib returns false but leaves the oldest buffer intact.
	assert !arena.reset(ArenaResetMode{ kind: .retain_capacity })
	assert state.frees == 1
	assert arena.query_capacity() == 35
	assert arena.end_index == 0
	assert !isnil(arena.alloc_bytes(1, 0))
	state.fail_at = -1
	assert arena.reset(ArenaResetMode{ kind: .retain_with_limit, limit: 1 })
	assert arena.query_capacity() == 1
	assert arena.reset(ArenaResetMode{ kind: .free_all })
	assert arena.query_capacity() == 0
}

fn test_arena_last_allocation_resize_and_free() {
	mut arena := ArenaAllocator.init(c_allocator, true)
	defer { arena.deinit() }
	a := arena.alloc_bytes(4, 2)
	b := arena.alloc_bytes(4, 2)
	assert !isnil(a) && !isnil(b)
	assert !arena.resize_bytes(a, 4, 8)
	assert arena.resize_bytes(a, 4, 2)
	assert arena.resize_bytes(b, 4, 5)
	assert arena.remap_bytes(b, 5, 4) == b
	arena.free_bytes(b, 4)
	assert arena.alloc_bytes(4, 2) == b
}

struct PoolValue {
mut:
	data []u8
}

fn test_native_arena_registers_v_descriptor_references() ! {
	mut pool := MemoryPool.init[PoolValue](c_allocator)
	defer { pool.deinit() }
	mut value := pool.create()!
	unsafe {
		*value = PoolValue{
			data: []u8{len: 128, init: u8(index)}
		}
	}
	gc_collect()
	for i, byte in value.data {
		assert byte == u8(i)
	}
}

fn test_memory_pool_stats_noscan_and_large_page_trim_churn() ! {
	mut scalar_pool := MemoryPool.init_preheated[u64](c_allocator, 4)!
	defer { scalar_pool.deinit() }
	assert !scalar_pool.raw.arena.scanned
	s0 := scalar_pool.stats()
	assert s0.free_items == 4 && s0.live_items == 0

	mut arena := ArenaAllocator.init(c_allocator, false)
	defer { arena.deinit() }
	_ = arena.alloc_bytes(64, 3)
	_ = arena.alloc_bytes(128, 3)
	ast := arena.stats()
	assert ast.node_count >= 1
	assert ast.used_bytes == 192
	assert ast.peak_used_bytes == 192
	assert ast.capacity_bytes >= 192

	// Large unscanned page-aligned pool should decommit interior pages beyond hot cache.
	item_bytes := uint(128 * 1024)
	mut large := RawMemoryPool.init(c_allocator, item_bytes, 12, true, false)
	defer { large.deinit() }
	mut held := []voidptr{cap: 16}
	for round in 0 .. 4 {
		held.clear()
		for _ in 0 .. 8 {
			p := large.create()!
			unsafe { vmemset(p, u8(round + 1), int(item_bytes)) }
			held << p
		}
		for p in held {
			large.destroy(p)
		}
	}
	st := large.stats()
	assert st.live_items == 0
	assert st.free_items == 8
	assert st.peak_live_items == 8
	$if linux {
		assert st.decommitted_bytes_total > 0
		assert st.decommit_count > 0
	}
	_ = large.trim(0)
	// Pop again and ensure LIFO slot is writable and reusable cleanly.
	p_reused := large.create()!
	unsafe {
		(&u8(p_reused))[0] = 0x77
		(&u8(p_reused))[item_bytes - 1] = 0x88
		assert (&u8(p_reused))[0] == 0x77
		assert (&u8(p_reused))[item_bytes - 1] == 0x88
	}
	large.destroy(p_reused)
}

fn mmap_test_alloc(_ voidptr, len uint, alignment u8, _ uint) voidptr {
	$if linux {
		align := uint(1) << alignment
		ps := uint(os.page_size())
		eff_align := if align > ps { align } else { ps }
		total := len + eff_align
		raw := C.mmap(unsafe { nil }, total, C.PROT_READ | C.PROT_WRITE, C.MAP_PRIVATE | C.MAP_ANONYMOUS,
			-1, 0)
		if isnil(raw) || raw == unsafe { voidptr(-1) } {
			return unsafe { nil }
		}
		aligned := (uint(raw) + eff_align - 1) & ~(eff_align - 1)
		drop_head := aligned - uint(raw)
		if drop_head > 0 {
			C.munmap(raw, drop_head)
		}
		aligned_len := (len + ps - 1) & ~(ps - 1)
		drop_tail := total - drop_head - aligned_len
		if drop_tail > 0 {
			C.munmap(unsafe { voidptr(aligned + aligned_len) }, drop_tail)
		}
		return unsafe { voidptr(aligned) }
	}
	return unsafe { nil }
}

fn mmap_test_free(_ voidptr, ptr voidptr, len uint, _ u8, _ uint) {
	$if linux {
		ps := uint(os.page_size())
		aligned_len := (len + ps - 1) & ~(ps - 1)
		C.munmap(ptr, aligned_len)
	}
}

fn test_untouched_pool_zero_writes_via_mprotect_and_preheat() ! {
	$if linux {
		vtable := VTable{
			alloc:   mmap_test_alloc
			resize:  pool_test_resize
			remap:   pool_test_remap
			free_fn: mmap_test_free
		}
		alloc := Allocator{
			ctx:    unsafe { nil }
			vtable: &vtable
		}
		item_bytes := uint(64 * 1024)
		mut pool := RawMemoryPool.init_preheated(alloc, item_bytes, 12, true, false, 4)!
		defer { pool.deinit() }

		st0 := pool.stats()
		assert st0.free_items == 4
		assert st0.untouched_free_items == 4
		assert st0.live_items == 0

		ps := os.page_size()
		page_count := int(item_bytes) / ps
		mut vec := []u8{len: page_count}

		// Preheated slots must remain completely non-resident in physical RAM.
		p0 := pool.create()!
		mc0 := C.mincore(p0, item_bytes, vec.data)
		assert mc0 == 0
		for v in vec {
			assert (v & 1) == 0
		}

		// Case A: non-decommitted hot destroy under PROT_READ writes 0 bytes to p0
		// and preserves every sentinel byte intact across destroy + create.
		mut hot_pool := RawMemoryPool.init_preheated(alloc, item_bytes, 12, true, false, 1)!
		defer { hot_pool.deinit() }
		h0 := hot_pool.create()!
		mch := C.mincore(h0, item_bytes, vec.data)
		assert mch == 0
		for v in vec {
			assert (v & 1) == 0
		}
		unsafe { vmemset(h0, 0x5a, int(item_bytes)) }
		mp_ro_h := C.mprotect(h0, item_bytes, C.PROT_READ)
		assert mp_ro_h == 0
		hot_pool.destroy(h0)
		h_reused := hot_pool.create()!
		assert h_reused == h0
		unsafe {
			assert (&u8(h_reused))[0] == 0x5a
			assert (&u8(h_reused))[item_bytes - 1] == 0x5a
		}
		mp_rw_h := C.mprotect(h_reused, item_bytes, C.PROT_READ | C.PROT_WRITE)
		assert mp_rw_h == 0
		hot_pool.destroy(h_reused)

		// Case B: write sentinel pattern under preheat=4 (decommit path active),
		// read-protect the slot, then destroy & recreate. Any userspace write
		// into p0 would SIGSEGV, while full-page decommit returns 0-filled pages.
		unsafe { vmemset(p0, 0x5a, int(item_bytes)) }
		mp_ro_p := C.mprotect(p0, item_bytes, C.PROT_READ)
		assert mp_ro_p == 0
		dec := pool.destroy_and_decommit_bytes(p0)
		assert dec == item_bytes
		p_reused := pool.create()!
		assert p_reused == p0
		mcp := C.mincore(p_reused, item_bytes, vec.data)
		assert mcp == 0
		for v in vec {
			assert (v & 1) == 0
		}
		unsafe {
			assert (&u8(p_reused))[0] == 0
		}
		mp_rw_p := C.mprotect(p_reused, item_bytes, C.PROT_READ | C.PROT_WRITE)
		assert mp_rw_p == 0
		pool.destroy(p_reused)
	}
}

fn test_untouched_pool_decommit_full_pages_zero_rss_including_head_page() ! {
	$if linux {
		vtable := VTable{
			alloc:   mmap_test_alloc
			resize:  pool_test_resize
			remap:   pool_test_remap
			free_fn: mmap_test_free
		}
		alloc := Allocator{
			ctx:    unsafe { nil }
			vtable: &vtable
		}
		item_bytes := uint(128 * 1024)
		mut pool := RawMemoryPool.init(alloc, item_bytes, 12, true, false)
		defer { pool.deinit() }

		mut held := []voidptr{cap: 6}
		for _ in 0 .. 6 {
			p := pool.create()!
			unsafe { vmemset(p, 0x33, int(item_bytes)) }
			held << p
		}
		for p in held {
			pool.destroy(p)
		}
		st_before_trim := pool.stats()
		assert st_before_trim.free_items == 6
		assert st_before_trim.untouched_free_items == 4

		// Remaining 2 hot slots decommit all 128 KiB each (including head page 0).
		trimmed := pool.trim(0)
		assert trimmed == 2 * item_bytes
		// Already untouched slots must not issue redundant madvise calls.
		trimmed_again := pool.trim(0)
		assert trimmed_again == 0

		st_after_trim := pool.stats()
		assert st_after_trim.untouched_free_items == 6
		assert st_after_trim.decommitted_bytes_total == u64(6) * u64(item_bytes)

		ps := os.page_size()
		mut vec := []u8{len: int(item_bytes) / ps}
		p_next := pool.create()!
		mcn := C.mincore(p_next, item_bytes, vec.data)
		assert mcn == 0
		for v in vec {
			assert (v & 1) == 0
		}
		unsafe {
			assert (&u8(p_next))[0] == 0
		}
		pool.destroy(p_next)
	}
}

fn pool_worker(mut pool RawMemoryPool, iters int) {
	for _ in 0 .. iters {
		p := pool.create() or { panic(err) }
		unsafe {
			(&u64(p))[0] = 0x123456789abcdef0
			assert (&u64(p))[0] == 0x123456789abcdef0
		}
		pool.destroy(p)
	}
}

fn test_memory_pool_concurrent_create_destroy_and_reset_retain() ! {
	mut pool := &RawMemoryPool{
		arena:          ArenaAllocator.init(c_allocator, false)
		item_size:      4096
		item_alignment: 12
		growable:       true
	}
	pool.preheat(8)!
	defer { pool.deinit() }

	mut threads := []thread{cap: 4}
	for _ in 0 .. 4 {
		threads << spawn pool_worker(mut pool, 200)
	}
	for t in threads {
		t.wait()
	}
	st := pool.stats()
	assert st.live_items == 0
	assert st.free_items >= 8

	ok_retain := pool.reset(ArenaResetMode{ kind: .retain_capacity })
	assert ok_retain
	assert pool.stats().free_items == 0
	ok_free := pool.reset(ArenaResetMode{ kind: .free_all })
	assert ok_free
}
