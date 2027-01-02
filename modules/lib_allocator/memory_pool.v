module lib_allocator

import buildcfg

fn C.witty_pool_meta_create() voidptr
fn C.witty_pool_meta_destroy(voidptr)

@[noalloc]
fn C.witty_pool_lock(voidptr)

@[noalloc]
fn C.witty_pool_unlock(voidptr)

fn C.witty_pool_reserve(voidptr, uint) int

@[noalloc]
fn C.witty_pool_push(voidptr, voidptr, u8)

@[noalloc]
fn C.witty_pool_pop(voidptr) voidptr

@[noalloc]
fn C.witty_pool_destroy_slot(voidptr, voidptr, uint, int, uint) uint

@[noalloc]
fn C.witty_pool_trim(voidptr, uint, uint) uint

@[noalloc]
fn C.witty_pool_reset(voidptr, int)

@[noalloc]
fn C.witty_pool_get_untouched_count(voidptr) uint

@[noalloc]
fn C.witty_pool_get_decommitted_bytes(voidptr) u64

@[noalloc]
fn C.witty_pool_get_decommit_count(voidptr) u64

const raw_pool_decommit_min_bytes = uint(65536)
const raw_pool_hot_free_cap = uint(2)

pub struct MemoryPoolStats {
pub:
	live_items              uint
	free_items              uint
	untouched_free_items    uint
	peak_live_items         uint
	item_size               uint
	live_bytes              u64
	pooled_free_bytes       u64
	peak_live_bytes         u64
	arena_capacity_bytes    uint
	decommitted_bytes_total u64
	decommit_count          u64
}

// Fixed-size pool backed by ArenaAllocator with an out-of-band (untouched)
// side-array free stack so preheated and decommitted OS pages are never faulted
// by intrusive free-list pointers.
pub struct RawMemoryPool {
pub mut:
	arena          ArenaAllocator
	item_size      uint
	item_alignment u8
	growable       bool = true
mut:
	meta            voidptr
	live_items      uint
	free_items      uint
	peak_live_items uint
}

pub fn RawMemoryPool.init(allocator Allocator, item_size uint, alignment u8, growable bool, scanned bool) RawMemoryPool {
	pointer_alignment := alignment_log[voidptr]()
	min_item := uint(sizeof(voidptr))
	return RawMemoryPool{
		arena:          ArenaAllocator.init(allocator, scanned)
		item_size:      if item_size > min_item { item_size } else { min_item }
		item_alignment: if alignment > pointer_alignment { alignment } else { pointer_alignment }
		growable:       growable
	}
}

pub fn RawMemoryPool.init_preheated(allocator Allocator, item_size uint, alignment u8, growable bool, scanned bool, initial_size uint) !RawMemoryPool {
	mut pool := RawMemoryPool.init(allocator, item_size, alignment, growable, scanned)
	mut ready := false
	defer {
		if !ready { pool.deinit() }
	}
	pool.preheat(initial_size)!
	ready = true
	return pool
}

fn (mut pool RawMemoryPool) ensure_meta() !voidptr {
	if !isnil(pool.meta) {
		return pool.meta
	}
	m := C.witty_pool_meta_create()
	if isnil(m) {
		return error('OutOfMemory')
	}
	pool.meta = m
	return m
}

@[inline; noalloc]
fn (pool &RawMemoryPool) is_page_backed() bool {
	return !pool.arena.scanned && pool.item_alignment >= 12
}

pub fn (mut pool RawMemoryPool) deinit() {
	meta := pool.meta
	if !isnil(meta) {
		C.witty_pool_lock(meta)
	}
	pool.meta = unsafe { nil }
	pool.arena.deinit()
	if !isnil(meta) {
		C.witty_pool_unlock(meta)
		C.witty_pool_meta_destroy(meta)
	}
	pool = RawMemoryPool{}
}

pub fn (mut pool RawMemoryPool) preheat(size uint) ! {
	if size == 0 {
		return
	}
	meta := pool.ensure_meta()!
	C.witty_pool_lock(meta)
	defer {
		C.witty_pool_unlock(meta)
	}
	if C.witty_pool_reserve(meta, pool.live_items + pool.free_items + size) == 0 {
		return error('OutOfMemory')
	}
	untouched := if pool.is_page_backed() { u8(1) } else { u8(0) }
	for _ in 0 .. size {
		ptr := pool.alloc_new_locked()!
		C.witty_pool_push(meta, ptr, untouched)
		pool.free_items++
	}
}

pub fn (mut pool RawMemoryPool) reset(mode ArenaResetMode) bool {
	meta := pool.meta
	if !isnil(meta) {
		C.witty_pool_lock(meta)
	}
	ok := pool.arena.reset(mode)
	pool.live_items = 0
	pool.free_items = 0
	if !isnil(meta) {
		C.witty_pool_reset(meta, if mode.kind == .free_all { 1 } else { 0 })
		C.witty_pool_unlock(meta)
	}
	return ok
}

@[inline]
pub fn (mut pool RawMemoryPool) create() !voidptr {
	meta := pool.ensure_meta()!
	C.witty_pool_lock(meta)
	defer {
		C.witty_pool_unlock(meta)
	}
	mut ptr := C.witty_pool_pop(meta)
	if !isnil(ptr) {
		if pool.free_items > 0 {
			pool.free_items--
		}
	} else if pool.growable {
		if C.witty_pool_reserve(meta, pool.live_items + pool.free_items + 1) == 0 {
			return error('OutOfMemory')
		}
		ptr = pool.alloc_new_locked()!
	} else {
		return error('OutOfMemory')
	}
	pool.live_items++
	if pool.live_items > pool.peak_live_items {
		pool.peak_live_items = pool.live_items
	}
	if buildcfg.runtime_safety && !pool.is_page_backed() {
		unsafe { C.witty_memfill(ptr, 0xaa, pool.item_size) }
	}
	return ptr
}

@[noalloc]
fn (pool &RawMemoryPool) can_decommit_free_items() bool {
	return !pool.arena.scanned && pool.item_size >= raw_pool_decommit_min_bytes
		&& pool.item_alignment >= 12
}

@[noalloc]
pub fn (pool &RawMemoryPool) decommit_enabled() bool {
	return pool.can_decommit_free_items()
}

@[inline; noalloc]
pub fn (mut pool RawMemoryPool) destroy(ptr voidptr) {
	_ = pool.destroy_and_decommit_bytes(ptr)
}

@[inline; noalloc]
pub fn (mut pool RawMemoryPool) destroy_and_decommit_bytes(ptr voidptr) uint {
	if isnil(ptr) {
		return 0
	}
	meta := pool.meta
	if !isnil(meta) {
		C.witty_pool_lock(meta)
	}
	if buildcfg.runtime_safety && !pool.is_page_backed() {
		unsafe { C.witty_memfill(ptr, 0xaa, pool.item_size) }
	}
	if pool.live_items > 0 {
		pool.live_items--
	}
	can_dec := if pool.can_decommit_free_items() { 1 } else { 0 }
	decommitted := C.witty_pool_destroy_slot(meta, ptr, pool.item_size, can_dec,
		raw_pool_hot_free_cap)
	if !isnil(meta) {
		pool.free_items++
		C.witty_pool_unlock(meta)
	}
	return decommitted
}

// trim decommits OS pages for pooled free items beyond max_hot_free while
// keeping free-slot metadata strictly out-of-band so idle pages retain zero RSS.
@[noalloc]
pub fn (mut pool RawMemoryPool) trim(max_hot_free uint) uint {
	meta := pool.meta
	if isnil(meta) || !pool.can_decommit_free_items() {
		return 0
	}
	C.witty_pool_lock(meta)
	newly_decommitted := C.witty_pool_trim(meta, max_hot_free, pool.item_size)
	C.witty_pool_unlock(meta)
	return newly_decommitted
}

@[noalloc]
pub fn (pool &RawMemoryPool) stats() MemoryPoolStats {
	meta := pool.meta
	if !isnil(meta) {
		C.witty_pool_lock(meta)
	}
	st := MemoryPoolStats{
		live_items:              pool.live_items
		free_items:              pool.free_items
		untouched_free_items:    C.witty_pool_get_untouched_count(meta)
		peak_live_items:         pool.peak_live_items
		item_size:               pool.item_size
		live_bytes:              u64(pool.live_items) * u64(pool.item_size)
		pooled_free_bytes:       u64(pool.free_items) * u64(pool.item_size)
		peak_live_bytes:         u64(pool.peak_live_items) * u64(pool.item_size)
		arena_capacity_bytes:    pool.arena.query_capacity()
		decommitted_bytes_total: C.witty_pool_get_decommitted_bytes(meta)
		decommit_count:          C.witty_pool_get_decommit_count(meta)
	}
	if !isnil(meta) {
		C.witty_pool_unlock(meta)
	}
	return st
}

fn (mut pool RawMemoryPool) alloc_new_locked() !voidptr {
	ptr := pool.arena.alloc_bytes(pool.item_size, pool.item_alignment)
	if isnil(ptr) { return error('OutOfMemory') }
	return ptr
}

pub struct MemoryPool[T] {
pub mut:
	raw RawMemoryPool
}

pub fn MemoryPool.init[T](allocator Allocator) MemoryPool[T] {
	return MemoryPool[T]{
		raw: RawMemoryPool.init(allocator, sizeof(T), alignment_log[T](), true, !is_pointer_free_scalar[T]())
	}
}

pub fn MemoryPool.init_noscan[T](allocator Allocator) MemoryPool[T] {
	return MemoryPool[T]{
		raw: RawMemoryPool.init(allocator, sizeof(T), alignment_log[T](), true, false)
	}
}

pub fn MemoryPool.init_preheated[T](allocator Allocator, initial_size uint) !MemoryPool[T] {
	return MemoryPool[T]{
		raw: RawMemoryPool.init_preheated(allocator, sizeof(T), alignment_log[T](), true,
			!is_pointer_free_scalar[T](), initial_size)!
	}
}

pub fn MemoryPool.init_preheated_noscan[T](allocator Allocator, initial_size uint) !MemoryPool[T] {
	return MemoryPool[T]{
		raw: RawMemoryPool.init_preheated(allocator, sizeof(T), alignment_log[T](), true, false,
			initial_size)!
	}
}

@[inline]
pub fn (mut pool MemoryPool[T]) create() !&T {
	return unsafe { &T(pool.raw.create()!) }
}

@[inline]
pub fn (mut pool MemoryPool[T]) destroy(ptr &T) {
	pool.raw.destroy(ptr)
}

pub fn (mut pool MemoryPool[T]) deinit() {
	pool.raw.deinit()
}

pub fn (mut pool MemoryPool[T]) reset(mode ArenaResetMode) bool {
	return pool.raw.reset(mode)
}

pub fn (mut pool MemoryPool[T]) trim(max_hot_free uint) uint {
	return pool.raw.trim(max_hot_free)
}

pub fn (pool &MemoryPool[T]) stats() MemoryPoolStats {
	return pool.raw.stats()
}
