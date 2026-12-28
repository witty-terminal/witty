module lib_allocator

import buildcfg

@[noalloc]
fn C.witty_decommit_interior_pages(voidptr, uint) uint

const raw_pool_decommit_min_bytes = uint(65536)
const raw_pool_hot_free_cap = uint(2)

pub struct MemoryPoolStats {
pub:
	live_items              uint
	free_items              uint
	peak_live_items         uint
	item_size               uint
	live_bytes              u64
	pooled_free_bytes       u64
	peak_live_bytes         u64
	arena_capacity_bytes    uint
	decommitted_bytes_total u64
	decommit_count          u64
}

// Zig 0.15.2 std.heap.MemoryPoolExtra's fixed-size allocator and intrusive
// free list. item_size/alignment are the source's comptime specialization
// parameters; RawMemoryPool also represents PagePool's [std_size]u8 items.
pub struct RawMemoryPool {
pub mut:
	arena          ArenaAllocator
	item_size      uint
	item_alignment u8
	growable       bool = true
mut:
	free_list               voidptr
	live_items              uint
	free_items              uint
	peak_live_items         uint
	decommitted_bytes_total u64
	decommit_count          u64
}

struct MemoryPoolFreeNode {
mut:
	next voidptr
}

pub fn RawMemoryPool.init(allocator Allocator, item_size uint, alignment u8, growable bool, scanned bool) RawMemoryPool {
	pointer_alignment := alignment_log[voidptr]()
	return RawMemoryPool{
		arena:          ArenaAllocator.init(allocator, scanned)
		item_size:      if item_size > sizeof(MemoryPoolFreeNode) {
			item_size
		} else {
			sizeof(MemoryPoolFreeNode)
		}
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

pub fn (mut pool RawMemoryPool) deinit() {
	pool.arena.deinit()
	pool = RawMemoryPool{}
}

pub fn (mut pool RawMemoryPool) preheat(size uint) ! {
	for _ in 0 .. size {
		ptr := pool.alloc_new()!
		mut node := unsafe { &MemoryPoolFreeNode(ptr) }
		unsafe {
			*node = MemoryPoolFreeNode{
				next: pool.free_list
			}
		}
		pool.free_list = node
		pool.free_items++
	}
}

pub fn (mut pool RawMemoryPool) reset(mode ArenaResetMode) bool {
	ok := pool.arena.reset(mode)
	pool.free_list = unsafe { nil }
	pool.live_items = 0
	pool.free_items = 0
	return ok
}

@[inline]
pub fn (mut pool RawMemoryPool) create() !voidptr {
	mut ptr := pool.free_list
	if !isnil(ptr) {
		pool.free_list = unsafe { (&MemoryPoolFreeNode(ptr)).next }
		if pool.free_items > 0 {
			pool.free_items--
		}
	} else if pool.growable {
		ptr = pool.alloc_new()!
	} else {
		return error('OutOfMemory')
	}
	pool.live_items++
	if pool.live_items > pool.peak_live_items {
		pool.peak_live_items = pool.live_items
	}
	if buildcfg.runtime_safety { unsafe { C.witty_memfill(ptr, 0xaa, pool.item_size) } }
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
	if buildcfg.runtime_safety { unsafe { C.witty_memfill(ptr, 0xaa, pool.item_size) } }
	if pool.live_items > 0 {
		pool.live_items--
	}
	mut decommitted := uint(0)
	if pool.can_decommit_free_items() && pool.free_items >= raw_pool_hot_free_cap {
		decommitted = C.witty_decommit_interior_pages(ptr, pool.item_size)
		if decommitted > 0 {
			pool.decommitted_bytes_total = pool.decommitted_bytes_total + u64(decommitted)
			pool.decommit_count++
		}
	}
	mut node := unsafe { &MemoryPoolFreeNode(ptr) }
	unsafe {
		*node = MemoryPoolFreeNode{
			next: pool.free_list
		}
	}
	pool.free_list = node
	pool.free_items++
	return decommitted
}

// trim decommits OS interior pages for pooled free items beyond max_hot_free
// while keeping the intrusive LIFO free list intact for zero-alloc reuse.
@[noalloc]
pub fn (mut pool RawMemoryPool) trim(max_hot_free uint) uint {
	if !pool.can_decommit_free_items() {
		return 0
	}
	mut newly_decommitted := uint(0)
	mut kept := uint(0)
	mut cur := pool.free_list
	for !isnil(cur) {
		next := unsafe { (&MemoryPoolFreeNode(cur)).next }
		if kept < max_hot_free {
			kept++
		} else {
			decommitted := C.witty_decommit_interior_pages(cur, pool.item_size)
			if decommitted > 0 {
				newly_decommitted = newly_decommitted + decommitted
				pool.decommitted_bytes_total = pool.decommitted_bytes_total + u64(decommitted)
				pool.decommit_count++
			}
		}
		cur = next
	}
	return newly_decommitted
}

@[noalloc]
pub fn (pool &RawMemoryPool) stats() MemoryPoolStats {
	return MemoryPoolStats{
		live_items:              pool.live_items
		free_items:              pool.free_items
		peak_live_items:         pool.peak_live_items
		item_size:               pool.item_size
		live_bytes:              u64(pool.live_items) * u64(pool.item_size)
		pooled_free_bytes:       u64(pool.free_items) * u64(pool.item_size)
		peak_live_bytes:         u64(pool.peak_live_items) * u64(pool.item_size)
		arena_capacity_bytes:    pool.arena.query_capacity()
		decommitted_bytes_total: pool.decommitted_bytes_total
		decommit_count:          pool.decommit_count
	}
}

fn (mut pool RawMemoryPool) alloc_new() !voidptr {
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
