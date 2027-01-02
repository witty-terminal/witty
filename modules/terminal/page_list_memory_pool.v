module terminal

import memalloc

// PageList.zig MemoryPool: general-allocator nodes/pins and a separately
// aligned, zero-mapped standard-page arena. PageList owns this value.
pub struct MemoryPool {
pub mut:
	alloc memalloc.Allocator
	nodes memalloc.MemoryPool[PageNode]
	pages memalloc.RawMemoryPool
	pins  memalloc.MemoryPool[Pin]
}

pub fn MemoryPool.init(gen_alloc memalloc.Allocator, page_alloc memalloc.Allocator, preheat uint) !MemoryPool {
	return MemoryPool.init_sized(gen_alloc, page_alloc, standard_page_size(), preheat)
}

pub fn MemoryPool.init_sized(gen_alloc memalloc.Allocator, page_alloc memalloc.Allocator, page_bytes uint, preheat uint) !MemoryPool {
	mut nodes := memalloc.MemoryPool.init_preheated[PageNode](gen_alloc, preheat)!
	mut nodes_ready := false
	defer {
		if !nodes_ready { nodes.deinit() }
	}
	mut alignment := u8(0)
	for (uint(1) << alignment) < page_memory_alignment() {
		alignment++
	}
	mut pages := memalloc.RawMemoryPool.init_preheated(page_alloc, page_bytes,
		alignment, true, false, preheat)!
	mut pages_ready := false
	defer {
		if !pages_ready { pages.deinit() }
	}
	pins := memalloc.MemoryPool.init_preheated_noscan[Pin](gen_alloc, 8)!
	nodes_ready = true
	pages_ready = true
	return MemoryPool{
		alloc: gen_alloc
		nodes: nodes
		pages: pages
		pins:  pins
	}
}

pub fn (mut pool MemoryPool) deinit() {
	pool.pages.deinit()
	pool.nodes.deinit()
	pool.pins.deinit()
}

pub fn (mut pool MemoryPool) reset(mode memalloc.ArenaResetMode) {
	pool.pages.reset(mode)
	pool.nodes.reset(mode)
	pool.pins.reset(mode)
}
