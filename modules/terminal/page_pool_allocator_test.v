module terminal

import lib_allocator
import os

fn read_self_resident_bytes() u64 {
	$if linux {
		statm := os.read_file('/proc/self/statm') or { return 0 }
		fields := statm.trim_space().split(' ')
		if fields.len >= 2 {
			pages := fields[1].u64()
			return pages * u64(os.page_size())
		}
	}
	return 0
}

fn test_page_pool_allocator_stats_and_decommit() ! {
	before := page_pool_stats()
	alloc := page_list_page_allocator()
	block_size := uint(512 * 1024)
	ptr := alloc.alloc_bytes(block_size, 12, 0)
	assert !isnil(ptr)
	assert uint(ptr) % 4096 == 0

	mid := page_pool_stats()
	assert mid.map_calls >= before.map_calls + 1
	assert mid.live_bytes >= before.live_bytes + u64(block_size)
	assert mid.peak_bytes >= mid.live_bytes

	// Fault pages into RSS, then decommit and verify zero-fill semantics on Linux.
	unsafe {
		vmemset(ptr, 0x5a, int(block_size))
		assert (&u8(ptr))[4096] == 0x5a
	}
	decommitted := page_pool_decommit(ptr, block_size)
	$if linux {
		assert decommitted >= block_size - 4096
		unsafe {
			assert (&u8(ptr))[4096] == 0
		}
		after_decommit := page_pool_stats()
		assert after_decommit.decommit_calls >= mid.decommit_calls + 1
		assert after_decommit.decommitted_bytes >= mid.decommitted_bytes + u64(decommitted)
	}

	alloc.free_bytes(ptr, block_size, 12, 0)
	after_free := page_pool_stats()
	assert after_free.unmap_calls >= before.unmap_calls + 1
	assert after_free.live_bytes == before.live_bytes
}

fn test_page_pool_raw_memory_pool_churn_bounds_rss() ! {
	alloc := page_list_page_allocator()
	page_size := uint(585728)
	mut pool := lib_allocator.RawMemoryPool.init(alloc, page_size, 12, true, false)
	defer { pool.deinit() }

	mut ptrs := []voidptr{cap: 32}
	for _ in 0 .. 32 {
		p := pool.create()!
		unsafe { vmemset(p, 0x33, int(page_size)) }
		ptrs << p
	}
	stats_peak := pool.stats()
	assert stats_peak.live_items == 32
	assert stats_peak.peak_live_items == 32
	assert stats_peak.free_items == 0

	rss_peak := read_self_resident_bytes()
	for p in ptrs {
		pool.destroy(p)
	}
	trimmed := pool.trim(0)
	stats_idle := pool.stats()
	assert stats_idle.live_items == 0
	assert stats_idle.free_items == 32
	assert stats_idle.peak_live_items == 32

	$if linux {
		assert stats_idle.decommitted_bytes_total > 0
		assert trimmed >= 2 * (page_size - 8192)
		rss_after := read_self_resident_bytes()
		if rss_peak > 0 && rss_after > 0 {
			// At least 12 MiB of the ~18 MiB dirty pool must be reclaimed from RSS.
			assert rss_peak > rss_after + u64(12 * 1024 * 1024)
		}
	}
}
