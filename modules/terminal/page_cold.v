module terminal

import lib_allocator

// Tiered cold scrollback compression and LRU warm-page cache.
//
// Cold scrollback pages store lossless, compact row/cell streams compressed
// with a pointer-based LZ4-style hash compressor into single C-heap blocks
// (zero Boehm GC pressure). Pages are warmed on demand into a bounded LRU
// buffer pool so deep scrollback (up to 10M+ lines) stays within tight
// per-line memory budgets while preserving full Page/Pin/PageIterator semantics.

#include "@VMODROOT/modules/terminal/page_cold_fast.h"

fn C.witty_cold_pack_rows_batch(base &u8, rows_offset u32, grapheme_meta_offset u32, mem_len u32, start_y u16, size_rows u16, size_cols u16, dst &u8, dst_pos u32, dst_cap u32, out_next_y &u16) u32
fn C.witty_cold_unpack_rows_batch(src &u8, src_len u32, io_pos &u32, base &u8, rows_offset u32, io_y &u16, size_rows u16, has_styles int, style_remap &u16, style_remap_len u32, out_x &u16, out_trimmed &u16) int
fn C.witty_lz4_compress_fast(src &u8, src_len u32, dst &u8, dst_cap u32, hash_buf &u32) u32
fn C.witty_lz4_decompress_fast(src &u8, src_len u32, dst &u8, raw_len u32) u32

const hot_pages_limit = 6
const cold_warm_cache_cap = 4
const cold_lz_hash_size = 8192
const cold_initial_scratch_cap = 65536

pub struct ColdPageData {
pub mut:
	blob         &u8 = unsafe { nil }
	blob_len     uint
	raw_len      uint
	compressed   bool
	clamped_cols u16
	capacity     PageCapacity
	dirty        bool
}

struct ColdWarmBufEntry {
mut:
	ptr               &u8 = unsafe { nil }
	fully_decommitted bool
}

struct ColdWarmAllocResult {
mut:
	ptr               &u8 = unsafe { nil }
	from_pool         bool
	fully_decommitted bool
}

@[heap; nocopy]
pub struct ColdWarmCache {
pub mut:
	page_alloc       lib_allocator.Allocator
	pool_page_size   uint
	slots            [4]&PageNode
	lru              [4]u64
	rows_pool        [4][]RowData
	warm_bufs        [4]ColdWarmBufEntry
	warm_buf_count   int
	pinned_node      voidptr = unsafe { nil }
	cold_bytes_delta i64
	tick             u64
	scratch_ptr      &u8  = unsafe { nil }
	scratch_cap      uint
	decomp_ptr       &u8  = unsafe { nil }
	decomp_cap       uint
	lz_hash_ptr      &u32 = unsafe { nil }
	grapheme_tmp     []u32
	style_remap      []u16
	hl_remap         []u16
}

struct ArchiveHotResult {
pub mut:
	recycled     ?&u8
	recycled_len uint
	rows         []RowData
}

fn ColdWarmCache.init(page_alloc lib_allocator.Allocator, pool_page_size uint) &ColdWarmCache {
	return &ColdWarmCache{
		page_alloc:     page_alloc
		pool_page_size: pool_page_size
	}
}

@[inline]
fn (self &ColdWarmCache) cached_buf_size() uint {
	return if self.pool_page_size > 0 { self.pool_page_size } else { standard_page_size() }
}

fn (mut self ColdWarmCache) ensure_lz_hash() {
	if !isnil(self.lz_hash_ptr) {
		return
	}
	self.lz_hash_ptr = unsafe { &u32(malloc(cold_lz_hash_size * int(sizeof(u32)))) }
	if isnil(self.lz_hash_ptr) {
		panic('cold warm cache failed to allocate LZ hash table')
	}
}

fn (mut self ColdWarmCache) ensure_scratch_cap(needed uint) {
	if needed <= self.scratch_cap {
		return
	}
	mut new_cap := self.scratch_cap
	if new_cap == 0 {
		new_cap = cold_initial_scratch_cap
	}
	for new_cap < needed {
		new_cap *= 2
	}
	new_ptr := unsafe { &u8(realloc(self.scratch_ptr, new_cap)) }
	if isnil(new_ptr) {
		panic('cold warm cache failed to grow scratch buffer to ${new_cap} bytes')
	}
	self.scratch_ptr = new_ptr
	self.scratch_cap = new_cap
}

fn (mut self ColdWarmCache) ensure_decomp_cap(needed uint) {
	if needed <= self.decomp_cap {
		return
	}
	if needed > uint(64 * 1024 * 1024) {
		panic('cold warm cache invalid decomp request: needed=${needed} decomp_cap=${self.decomp_cap} scratch_cap=${self.scratch_cap}')
	}
	mut new_cap := self.decomp_cap
	if new_cap == 0 {
		new_cap = cold_initial_scratch_cap
	}
	for new_cap < needed {
		new_cap *= 2
	}
	new_ptr := unsafe { &u8(realloc(self.decomp_ptr, new_cap)) }
	if isnil(new_ptr) {
		panic('cold warm cache failed to grow decomp buffer to ${new_cap} bytes')
	}
	self.decomp_ptr = new_ptr
	self.decomp_cap = new_cap
}

fn (mut self ColdWarmCache) alloc_warm_buffer(need_len uint, pooled bool) ColdWarmAllocResult {
	if pooled && self.warm_buf_count > 0 {
		self.warm_buf_count--
		entry := self.warm_bufs[self.warm_buf_count]
		self.warm_bufs[self.warm_buf_count] = ColdWarmBufEntry{}
		return ColdWarmAllocResult{
			ptr:               entry.ptr
			from_pool:         true
			fully_decommitted: entry.fully_decommitted
		}
	}
	buf := self.page_alloc.alloc_bytes(need_len, page_pool_alignment_log(), 0)
	if isnil(buf) {
		panic('cold warm cache failed to allocate warm page buffer (${need_len} bytes)')
	}
	return ColdWarmAllocResult{
		ptr: buf
	}
}

fn (mut self ColdWarmCache) free_or_cache_warm_buffer(buf &u8, mem_len uint) {
	if isnil(buf) {
		return
	}
	cached_sz := self.cached_buf_size()
	if mem_len == cached_sz && self.warm_buf_count < cold_warm_cache_cap {
		mut fully_decommitted := false
		$if linux {
			decommitted := page_pool_decommit(buf, mem_len)
			fully_decommitted = decommitted == mem_len
				&& voidptr(self.page_alloc.vtable) == voidptr(&page_pool_vtable)
		} $else {
			unsafe { vmemset(buf, 0, int(mem_len)) }
			_ = page_pool_decommit(buf, mem_len)
		}
		self.warm_bufs[self.warm_buf_count] = ColdWarmBufEntry{
			ptr:               unsafe { buf }
			fully_decommitted: fully_decommitted
		}
		self.warm_buf_count++
		return
	}
	self.page_alloc.free_bytes(buf, mem_len, page_pool_alignment_log(), 0)
}

fn (mut self ColdWarmCache) deinit() {
	for i in 0 .. cold_warm_cache_cap {
		node := self.slots[i]
		if !isnil(node) {
			self.release_slot(i)
		}
		self.slots[i] = unsafe { nil }
		self.lru[i] = 0
		free_unmanaged_rows(mut self.rows_pool[i])
	}
	cached_sz := self.cached_buf_size()
	for i in 0 .. self.warm_buf_count {
		buf := self.warm_bufs[i].ptr
		if !isnil(buf) {
			self.page_alloc.free_bytes(buf, cached_sz, page_pool_alignment_log(), 0)
			self.warm_bufs[i] = ColdWarmBufEntry{}
		}
	}
	self.warm_buf_count = 0
	self.pinned_node = unsafe { nil }
	self.cold_bytes_delta = 0
	if !isnil(self.scratch_ptr) {
		unsafe { free(self.scratch_ptr) }
		self.scratch_ptr = unsafe { nil }
		self.scratch_cap = 0
	}
	if !isnil(self.decomp_ptr) {
		unsafe { free(self.decomp_ptr) }
		self.decomp_ptr = unsafe { nil }
		self.decomp_cap = 0
	}
	if !isnil(self.lz_hash_ptr) {
		unsafe { free(self.lz_hash_ptr) }
		self.lz_hash_ptr = unsafe { nil }
	}
	self.grapheme_tmp = []
	self.style_remap = []
	self.hl_remap = []
}

fn (self &ColdWarmCache) active_warm_slots() uint {
	mut count := uint(0)
	for i in 0 .. cold_warm_cache_cap {
		if !isnil(self.slots[i]) {
			count++
		}
	}
	return count
}

fn (mut self ColdWarmCache) release_idle_slots(keep_node voidptr, budget uint) uint {
	if budget == 0 {
		return 0
	}
	mut released := uint(0)
	for i in 0 .. cold_warm_cache_cap {
		node := self.slots[i]
		if isnil(node) {
			continue
		}
		if (!isnil(keep_node) && voidptr(node) == keep_node)
			|| (!isnil(self.pinned_node) && voidptr(node) == self.pinned_node) {
			continue
		}
		self.release_slot(i)
		released++
		if released >= budget {
			break
		}
	}
	return released
}

fn (mut self ColdWarmCache) trim_idle() {
	cached_sz := self.cached_buf_size()
	for i in 0 .. self.warm_buf_count {
		buf := self.warm_bufs[i].ptr
		if !isnil(buf) {
			self.page_alloc.free_bytes(buf, cached_sz, page_pool_alignment_log(), 0)
			self.warm_bufs[i] = ColdWarmBufEntry{}
		}
	}
	self.warm_buf_count = 0
	for i in 0 .. cold_warm_cache_cap {
		if isnil(self.slots[i]) {
			free_unmanaged_rows(mut self.rows_pool[i])
		}
	}
	if !isnil(self.scratch_ptr) {
		unsafe { free(self.scratch_ptr) }
		self.scratch_ptr = unsafe { nil }
		self.scratch_cap = 0
	}
	if !isnil(self.decomp_ptr) {
		unsafe { free(self.decomp_ptr) }
		self.decomp_ptr = unsafe { nil }
		self.decomp_cap = 0
	}
	if !isnil(self.lz_hash_ptr) {
		unsafe { free(self.lz_hash_ptr) }
		self.lz_hash_ptr = unsafe { nil }
	}
}

fn (mut self ColdWarmCache) release_slot(idx int) {
	mut node := self.slots[idx]
	if isnil(node) {
		return
	}
	if node.warm_dirty && !isnil(node.cold) {
		self.recompress_node(mut node)
	}
	self.detach_page_memory(mut node, idx)
	self.slots[idx] = unsafe { nil }
	self.lru[idx] = 0
}

fn (mut self ColdWarmCache) detach_page_memory(mut node PageNode, slot_idx int) {
	if !isnil(node.data.memory.data) {
		if slot_idx >= 0 && slot_idx < cold_warm_cache_cap {
			free_unmanaged_rows(mut self.rows_pool[slot_idx])
			self.rows_pool[slot_idx] = node.data.rows
		} else {
			free_unmanaged_rows(mut node.data.rows)
		}
		self.free_or_cache_warm_buffer(node.data.memory.data, uint(node.data.memory.len))
	} else {
		free_unmanaged_rows(mut node.data.rows)
	}
	node.data.memory = []
	node.data.rows = []
	node.data.styles = StyleSet{}
	node.data.grapheme_map = PageOffsetMap[GraphemeAllocation]{}
	node.data.hyperlink_map = PageOffsetMap[u16]{}
	node.warm_dirty = false
}

fn (mut self ColdWarmCache) release_node(node &PageNode) {
	for i in 0 .. cold_warm_cache_cap {
		if voidptr(self.slots[i]) == voidptr(node) {
			mut n := unsafe { node }
			self.detach_page_memory(mut n, i)
			self.slots[i] = unsafe { nil }
			self.lru[i] = 0
			return
		}
	}
}

@[inline]
fn free_cold_data(mut node PageNode) uint {
	if isnil(node.cold) {
		return 0
	}
	cold := node.cold
	freed := cold.blob_len
	unsafe { free(cold) }
	node.cold = unsafe { nil }
	return freed
}

fn (mut self ColdWarmCache) recompress_node(mut node PageNode) {
	if isnil(node.cold) || node.data.rows.len == 0 {
		node.warm_dirty = false
		return
	}
	old_cold := node.cold
	old_len := old_cold.blob_len
	new_cold := self.compress_page(&node.data, node.data.size.cols) or {
		node.warm_dirty = false
		return
	}
	unsafe { free(old_cold) }
	node.cold = new_cold
	self.cold_bytes_delta += i64(new_cold.blob_len) - i64(old_len)
	node.warm_dirty = false
}

fn (mut self ColdWarmCache) pick_slot() int {
	for i in 0 .. cold_warm_cache_cap {
		if isnil(self.slots[i]) {
			return i
		}
	}
	mut best := -1
	mut best_lru := ~u64(0)
	vp_node := self.pinned_node
	for i in 0 .. cold_warm_cache_cap {
		if !isnil(vp_node) && voidptr(self.slots[i]) == vp_node {
			continue
		}
		if self.lru[i] < best_lru {
			best_lru = self.lru[i]
			best = i
		}
	}
	if best < 0 {
		best = 0
	}
	return best
}

fn (mut self ColdWarmCache) warm_node(mut node PageNode) {
	if isnil(node.cold) || node.data.rows.len > 0 {
		// Bump LRU if already cached.
		for i in 0 .. cold_warm_cache_cap {
			if voidptr(self.slots[i]) == voidptr(&node) {
				self.tick++
				self.lru[i] = self.tick
				break
			}
		}
		return
	}

	target_cols := node.data.size.cols
	slot := self.pick_slot()
	mut reused_buf := &u8(unsafe { nil })
	mut reused_len := uint(0)
	mut reused_rows := self.rows_pool[slot]
	self.rows_pool[slot] = []

	cached_sz := self.cached_buf_size()
	layout := Page.layout(node.cold.capacity)
	pooled := layout.total_size <= cached_sz
	need_len := if pooled { cached_sz } else { layout.total_size }

	if !isnil(self.slots[slot]) {
		mut victim := self.slots[slot]
		if victim.warm_dirty && !isnil(victim.cold) {
			self.recompress_node(mut victim)
		}
		if !isnil(victim.data.memory.data) && uint(victim.data.memory.len) == need_len {
			reused_buf = victim.data.memory.data
			reused_len = uint(victim.data.memory.len)
			reused_rows = victim.data.rows
			victim.data.memory = []
			victim.data.rows = []
			victim.data.styles = StyleSet{}
			victim.data.grapheme_map = PageOffsetMap[GraphemeAllocation]{}
			victim.data.hyperlink_map = PageOffsetMap[u16]{}
			victim.warm_dirty = false
		} else {
			self.detach_page_memory(mut victim, slot)
			reused_rows = self.rows_pool[slot]
			self.rows_pool[slot] = []
		}
		self.slots[slot] = unsafe { nil }
	}

	mut needs_zero := true
	if isnil(reused_buf) {
		alloc_res := self.alloc_warm_buffer(need_len, pooled)
		reused_buf = alloc_res.ptr
		reused_len = need_len
		$if linux {
			if pooled && alloc_res.from_pool && alloc_res.fully_decommitted {
				needs_zero = false
			}
		}
	}
	if needs_zero {
		unsafe { vmemset(reused_buf, 0, int(reused_len)) }
	}

	buf := OffsetBuf.init(reused_buf)
	mut page := Page.init_buf_with_rows(buf, layout, mut reused_rows)
	page.memory = lib_allocator.borrowed_array[u8](reused_buf, int(reused_len), int(reused_len))
	self.decompress_into_page(node.cold, target_cols, mut page)
	node.data = page
	node.warm_dirty = false
	self.slots[slot] = unsafe { &node }
	self.tick++
	self.lru[slot] = self.tick
}

// Archive a hot page into ColdPageData, returning its freed backing buffer
// (when standard-sized) and recycled []RowData view so the caller can reuse
// both immediately with zero Boehm-GC allocation.
fn (mut self ColdWarmCache) archive_hot_node(mut node PageNode) ?ArchiveHotResult {
	return self.archive_hot_node_for_len(mut node, 0)
}

fn (mut self ColdWarmCache) archive_hot_node_for_len(mut node PageNode, recycle_len uint) ?ArchiveHotResult {
	if !isnil(node.cold) || node.data.rows.len == 0 {
		return none
	}
	cold := self.compress_page(&node.data, node.data.size.cols) or { return none }
	node.cold = cold
	node.warm_dirty = false

	cached_sz := self.cached_buf_size()
	old_mem := node.data.memory
	mut recycled := ?&u8(none)
	mut recycled_len := uint(0)
	if !isnil(old_mem.data) {
		if uint(old_mem.len) == cached_sz || (recycle_len > 0 && uint(old_mem.len) == recycle_len) {
			recycled = old_mem.data
			recycled_len = uint(old_mem.len)
		} else {
			self.page_alloc.free_bytes(old_mem.data, uint(old_mem.len),
				page_pool_alignment_log(), 0)
		}
	}

	recycled_rows := node.data.rows
	node.data.memory = []
	node.data.rows = []
	node.data.styles = StyleSet{}
	node.data.grapheme_map = PageOffsetMap[GraphemeAllocation]{}
	node.data.hyperlink_map = PageOffsetMap[u16]{}
	return ArchiveHotResult{
		recycled:     recycled
		recycled_len: recycled_len
		rows:         recycled_rows
	}
}

// ============================================================
// Stage 1: Compact Row + Page Table Codec (C-accelerated)
// ============================================================

@[inline]
fn cold_get_u16(data []u8, pos int) u16 {
	return u16(data[pos]) | (u16(data[pos + 1]) << 8)
}

@[inline]
fn cold_get_u32(data []u8, pos int) u32 {
	return u32(data[pos]) | (u32(data[pos + 1]) << 8) | (u32(data[pos + 2]) << 16) | (u32(data[pos + 3]) << 24)
}

@[inline]
fn cold_get_u64(data []u8, pos int) u64 {
	return u64(data[pos]) | (u64(data[pos + 1]) << 8) | (u64(data[pos + 2]) << 16) | (u64(data[pos + 3]) << 24) | (u64(data[pos + 4]) << 32) | (u64(data[pos + 5]) << 40) | (u64(data[pos + 6]) << 48) | (u64(data[pos + 7]) << 56)
}

@[inline]
fn cold_cell_u64(cell &CellData) u64 {
	return unsafe { *(&u64(cell)) }
}

@[inline]
fn cold_is_plain_ascii(cell &CellData) bool {
	return cell.content_tag == .codepoint && cell.codepoint < 128 && cell.style_id == 0
		&& cell.wide == .narrow && !cell.is_protected && !cell.has_hyperlink
		&& cell.semantic_content == .output
}

@[inline]
fn cold_pack_row_flags(h &PageRowHeader) u16 {
	mut v := u16(0)
	if h.wrap { v |= 1 << 0 }
	if h.wrap_continuation { v |= 1 << 1 }
	if h.grapheme { v |= 1 << 2 }
	if h.styled { v |= 1 << 3 }
	if h.hyperlink { v |= 1 << 4 }
	v |= (u16(h.semantic_prompt) & 0x3) << 5
	if h.kitty_virtual_placeholder { v |= 1 << 7 }
	if h.dirty { v |= 1 << 8 }
	if h.blank { v |= 1 << 9 }
	return v
}

@[inline]
fn (mut self ColdWarmCache) buf_write_u8(pos uint, v u8) uint {
	self.ensure_scratch_cap(pos + 1)
	unsafe { self.scratch_ptr[pos] = v }
	return pos + 1
}

@[inline]
fn (mut self ColdWarmCache) buf_write_u16(pos uint, v u16) uint {
	self.ensure_scratch_cap(pos + 2)
	unsafe {
		self.scratch_ptr[pos] = u8(v)
		self.scratch_ptr[pos + 1] = u8(v >> 8)
	}
	return pos + 2
}

@[inline]
fn (mut self ColdWarmCache) buf_write_u32(pos uint, v u32) uint {
	self.ensure_scratch_cap(pos + 4)
	unsafe {
		self.scratch_ptr[pos] = u8(v)
		self.scratch_ptr[pos + 1] = u8(v >> 8)
		self.scratch_ptr[pos + 2] = u8(v >> 16)
		self.scratch_ptr[pos + 3] = u8(v >> 24)
	}
	return pos + 4
}

@[inline]
fn (mut self ColdWarmCache) buf_write_u64(pos uint, v u64) uint {
	self.ensure_scratch_cap(pos + 8)
	unsafe {
		vmemcpy(&self.scratch_ptr[pos], &v, 8)
	}
	return pos + 8
}

@[inline]
fn (mut self ColdWarmCache) buf_write_bytes(pos uint, bytes []u8) uint {
	if bytes.len == 0 {
		return pos
	}
	self.ensure_scratch_cap(pos + uint(bytes.len))
	unsafe {
		vmemcpy(&self.scratch_ptr[pos], bytes.data, bytes.len)
	}
	return pos + uint(bytes.len)
}

fn (mut self ColdWarmCache) buf_write_style_color(pos uint, c StoredStyleColor) uint {
	mut p := self.buf_write_u8(pos, c.tag)
	if c.tag != 0 {
		p = self.buf_write_u32(p, c.payload)
	}
	return p
}

fn cold_get_style_color(data []u8, pos &int) StyleColor {
	tag := data[unsafe { *pos }]
	unsafe { *pos += 1 }
	if tag == 0 {
		return StyleColor(StyleColorNone{})
	}
	payload := cold_get_u32(data, unsafe { *pos })
	unsafe { *pos += 4 }
	return match tag {
		1 { StyleColor(StyleColorPalette{ index: u8(payload) }) }
		2 {
			StyleColor(StyleColorRgb{
				rgb: RGB{
					r: u8(payload)
					g: u8(payload >> 8)
					b: u8(payload >> 16)
				}
			})
		}
		else { StyleColor(StyleColorNone{}) }
	}
}

fn (mut self ColdWarmCache) serialize_page(page &Page) uint {
	has_styles := page.styles.count() > 0
	has_hyperlinks := page.hyperlink_set.count() > 0
	mut flags := u8(0)
	if page.dirty { flags |= 1 << 0 }
	if has_styles { flags |= 1 << 1 }
	if has_hyperlinks { flags |= 1 << 2 }

	// Pre-reserve worst-case simple payload so the C batch packer can stream
	// without per-byte bounds/reallocation checks.
	worst_rows_bytes := uint(page.size.rows) * (5 + uint(page.size.cols) * 9) + 64
	self.ensure_scratch_cap(worst_rows_bytes)

	mut pos := uint(0)
	pos = self.buf_write_u8(pos, u8(0x57))
	pos = self.buf_write_u8(pos, u8(0x43))
	pos = self.buf_write_u8(pos, flags)
	pos = self.buf_write_u16(pos, page.size.cols)
	pos = self.buf_write_u16(pos, page.size.rows)

	if has_styles {
		count_pos := pos
		pos = self.buf_write_u16(pos, 0)
		mut count := u16(0)
		for id, item in page.styles.set.items_view(page.styles.base) {
			if id > 0 && item.meta.ref_count > 0 {
				pos = self.buf_write_u16(pos, u16(id))
				pos = self.buf_write_u16(pos, item.meta.ref_count)
				pos = self.buf_write_u16(pos, item.value.flags)
				pos = self.buf_write_style_color(pos, item.value.fg_color)
				pos = self.buf_write_style_color(pos, item.value.bg_color)
				pos = self.buf_write_style_color(pos, item.value.underline_color)
				count++
			}
		}
		unsafe {
			self.scratch_ptr[count_pos] = u8(count)
			self.scratch_ptr[count_pos + 1] = u8(count >> 8)
		}
	}

	if has_hyperlinks {
		count_pos := pos
		pos = self.buf_write_u16(pos, 0)
		mut count := u16(0)
		for id, item in page.hyperlink_set.set.items_view(page.hyperlink_set.base) {
			if id > 0 && item.meta.ref_count > 0 {
				pos = self.buf_write_u16(pos, u16(id))
				pos = self.buf_write_u16(pos, item.meta.ref_count)
				link := item.value.hyperlink(page.hyperlink_set.base)
				match link.id {
					HyperlinkExplicitId {
						pos = self.buf_write_u8(pos, u8(0))
						pos = self.buf_write_u16(pos, u16(link.id.value.len))
						pos = self.buf_write_bytes(pos, link.id.value.bytes())
					}
					HyperlinkImplicitId {
						pos = self.buf_write_u8(pos, u8(1))
						pos = self.buf_write_u32(pos, link.id.offset)
					}
				}
				pos = self.buf_write_u16(pos, u16(link.uri.len))
				pos = self.buf_write_bytes(pos, link.uri.bytes())
				count++
			}
		}
		unsafe {
			self.scratch_ptr[count_pos] = u8(count)
			self.scratch_ptr[count_pos + 1] = u8(count >> 8)
		}
	}

	// Ensure C batch packer has full worst-case room from the current `pos`.
	remaining_worst := uint(page.size.rows) * (5 + uint(page.size.cols) * 9) + 16
	self.ensure_scratch_cap(pos + remaining_worst)

	cols := int(page.size.cols)
	layout := Page.layout(page.capacity)
	mut y := u16(0)
	for y < page.size.rows {
		mut next_y := y
		pos = uint(C.witty_cold_pack_rows_batch(page.memory.data, u32(layout.rows_start),
			u32(page.grapheme_map.offset.metadata_offset.offset), u32(page.memory.len),
			y, page.size.rows, page.size.cols, self.scratch_ptr, u32(pos), u32(self.scratch_cap),
			&next_y))
		y = next_y
		if y >= page.size.rows {
			break
		}

		// Slow path for a row containing graphemes and/or hyperlinks.
		// Reserve the worst-case non-grapheme row bytes once so cell writes
		// stay unchecked direct pointer stores instead of per-byte capacity checks.
		row := page.rows[int(y)]
		row_flags := cold_pack_row_flags(row.header)
		mut trimmed := cols
		for trimmed > 0 && row.cells[trimmed - 1].is_zero() {
			trimmed--
		}
		if trimmed == 0 && (row_flags & u16(~(u16(1) << 9))) == 0 {
			self.ensure_scratch_cap(pos + 1)
			unsafe {
				self.scratch_ptr[pos] = if (row_flags & (u16(1) << 9)) != 0 {
					u8(0x02)
				} else {
					u8(0x00)
				}
			}
			pos++
			y++
			continue
		}
		self.ensure_scratch_cap(pos + 5 + uint(trimmed) * 9 + 16)
		mut sp := unsafe { self.scratch_ptr + pos }
		unsafe {
			sp[0] = 0x01
			sp[1] = u8(row_flags)
			sp[2] = u8(row_flags >> 8)
			sp[3] = u8(trimmed)
			sp[4] = u8(trimmed >> 8)
			sp += 5
		}
		pos += 5

		mut x := 0
		for x < trimmed {
			c := unsafe { &row.cells[x] }
			if cold_is_plain_ascii(c) {
				mut run := 1
				max_run := if trimmed - x < 127 { trimmed - x } else { 127 }
				for run < max_run {
					next_c := unsafe { &row.cells[x + run] }
					if !cold_is_plain_ascii(next_c) {
						break
					}
					run++
				}
				unsafe {
					*sp = u8(run)
					sp++
					for i in 0 .. run {
						sp[i] = u8(row.cells[x + i].codepoint)
					}
					sp += run
				}
				pos += uint(1 + run)
				x += run
				continue
			}

			if !c.has_grapheme() && !c.has_hyperlink {
				if c.content_tag == .codepoint && c.codepoint < 0x10000 && c.style_id < 256
					&& !c.is_protected && c.semantic_content == .output {
					unsafe {
						sp[0] = 0xC1
						sp[1] = u8(c.codepoint)
						sp[2] = u8(c.codepoint >> 8)
						sp[3] = u8(c.style_id)
						sp[4] = u8(c.wide)
						sp += 5
					}
					pos += 5
				} else {
					raw := cold_cell_u64(c)
					unsafe {
						sp[0] = 0xC0
						vmemcpy(sp + 1, &raw, 8)
						sp += 9
					}
					pos += 9
				}
			} else {
				raw := cold_cell_u64(c)
				has_g := c.has_grapheme()
				has_h := c.has_hyperlink
				if has_g {
					key := page.cell_key_at(uint(y), uint(x))
					if alloc := page.grapheme_map.get(key) {
						cps_len := int(alloc.len)
						// Ensure room for 0xC2 cell + grapheme payload + remaining row cells.
						extra := uint(9 + 2 + cps_len * 4 + 2 + (trimmed - x) * 9)
						if pos + extra > self.scratch_cap {
							self.ensure_scratch_cap(pos + extra)
							sp = unsafe { self.scratch_ptr + pos }
						}
						unsafe {
							sp[0] = 0xC2
							vmemcpy(sp + 1, &raw, 8)
							sp[9] = u8(cps_len)
							sp[10] = u8(cps_len >> 8)
							vmemcpy(sp + 11, &page.memory[int(alloc.offset)], cps_len * 4)
							sp += 11 + cps_len * 4
						}
						pos += uint(11 + cps_len * 4)
					} else {
						unsafe {
							sp[0] = 0xC2
							vmemcpy(sp + 1, &raw, 8)
							sp[9] = 0
							sp[10] = 0
							sp += 11
						}
						pos += 11
					}
				} else {
					unsafe {
						sp[0] = 0xC2
						vmemcpy(sp + 1, &raw, 8)
						sp += 9
					}
					pos += 9
				}
				if has_h {
					extra_hl := uint(2 + (trimmed - x) * 9)
					if pos + extra_hl > self.scratch_cap {
						self.ensure_scratch_cap(pos + extra_hl)
						sp = unsafe { self.scratch_ptr + pos }
					}
					hl_id := page.lookup_hyperlink_at(uint(y), uint(x)) or { HyperlinkId(0) }
					unsafe {
						sp[0] = u8(hl_id)
						sp[1] = u8(hl_id >> 8)
						sp += 2
					}
					pos += 2
				}
			}
			x++
		}
		y++
		rem_worst := uint(int(page.size.rows) - int(y)) * (5 + uint(cols) * 9) + 16
		if pos + rem_worst > self.scratch_cap {
			self.ensure_scratch_cap(pos + rem_worst)
		}
	}

	return pos
}

fn (mut self ColdWarmCache) compress_page(page &Page, clamped_cols u16) !&ColdPageData {
	raw_len := self.serialize_page(page)
	self.ensure_decomp_cap(raw_len + 64)
	self.ensure_lz_hash()
	lz_len := uint(C.witty_lz4_compress_fast(self.scratch_ptr, u32(raw_len),
		self.decomp_ptr, u32(self.decomp_cap), self.lz_hash_ptr))

	use_lz := lz_len > 0
	payload_ptr := if use_lz { self.decomp_ptr } else { self.scratch_ptr }
	blob_len := if use_lz { lz_len } else { raw_len }

	// Single C-heap allocation for ColdPageData + compressed blob.
	alloc_size := uint(sizeof(ColdPageData)) + if blob_len > 0 { blob_len } else { 1 }
	raw_alloc := unsafe { malloc(alloc_size) }
	if isnil(raw_alloc) {
		return error('OutOfMemory')
	}
	blob_dst := unsafe { &u8(uint(raw_alloc) + sizeof(ColdPageData)) }
	if blob_len > 0 {
		unsafe { vmemcpy(blob_dst, payload_ptr, int(blob_len)) }
	}

	cold := unsafe { &ColdPageData(raw_alloc) }
	unsafe {
		*cold = ColdPageData{
			blob:         blob_dst
			blob_len:     blob_len
			raw_len:      raw_len
			compressed:   use_lz
			clamped_cols: clamped_cols
			capacity:     page.capacity
			dirty:        page.dirty
		}
	}
	return cold
}

fn (mut self ColdWarmCache) ensure_style_remap_cap(id int) {
	if id >= self.style_remap.len {
		old_len := self.style_remap.len
		for _ in old_len .. id + 1 {
			self.style_remap << u16(0)
		}
	}
}

fn (mut self ColdWarmCache) ensure_hl_remap_cap(id int) {
	if id >= self.hl_remap.len {
		old_len := self.hl_remap.len
		for _ in old_len .. id + 1 {
			self.hl_remap << u16(0)
		}
	}
}

fn (mut self ColdWarmCache) decompress_into_page(cold &ColdPageData, target_cols u16, mut page Page) {
	raw_ptr := if cold.compressed {
		self.ensure_decomp_cap(cold.raw_len)
		got := C.witty_lz4_decompress_fast(cold.blob, u32(cold.blob_len), self.decomp_ptr,
			u32(cold.raw_len))
		assert got == u32(cold.raw_len)
		self.decomp_ptr
	} else {
		cold.blob
	}
	raw_view := lib_allocator.borrowed_array[u8](raw_ptr, int(cold.raw_len), int(cold.raw_len))

	mut pos := 0
	assert raw_view[0] == u8(0x57) && raw_view[1] == u8(0x43)
	flags := raw_view[2]
	pos = 3
	size_cols := cold_get_u16(raw_view, pos)
	pos += 2
	size_rows := cold_get_u16(raw_view, pos)
	pos += 2

	page.dirty = (flags & (1 << 0)) != 0 || cold.dirty
	has_styles := (flags & (1 << 1)) != 0
	has_hyperlinks := (flags & (1 << 2)) != 0
	page.size.cols = size_cols
	page.size.rows = size_rows

	// Styles
	if has_styles {
		scount := int(cold_get_u16(raw_view, pos))
		pos += 2
		for _ in 0 .. scount {
			old_id := cold_get_u16(raw_view, pos)
			pos += 2
			ref_count := cold_get_u16(raw_view, pos)
			pos += 2
			sflags := cold_get_u16(raw_view, pos)
			pos += 2
			fg := cold_get_style_color(raw_view, &pos)
			bg := cold_get_style_color(raw_view, &pos)
			ul := cold_get_style_color(raw_view, &pos)
			style := CellStyle{
				flags:           StyleFlags{ value: sflags }
				fg_color:        fg
				bg_color:        bg
				underline_color: ul
			}
			new_id := page.styles.add(style) or { default_style_id }
			if new_id != default_style_id && ref_count > 1 {
				page.styles.use_multiple(new_id, ref_count - 1)
			}
			self.ensure_style_remap_cap(int(old_id))
			self.style_remap[int(old_id)] = u16(new_id)
		}
	}

	// Hyperlinks
	if has_hyperlinks {
		hcount := int(cold_get_u16(raw_view, pos))
		pos += 2
		for _ in 0 .. hcount {
			old_id := cold_get_u16(raw_view, pos)
			pos += 2
			ref_count := cold_get_u16(raw_view, pos)
			pos += 2
			id_tag := raw_view[pos]
			pos++
			id_kind := if id_tag == 0 {
				vlen := int(cold_get_u16(raw_view, pos))
				pos += 2
				val := unsafe { tos(&raw_view[pos], vlen) }.clone()
				pos += vlen
				HyperlinkIdKind(HyperlinkExplicitId{ value: val })
			} else {
				off := cold_get_u32(raw_view, pos)
				pos += 4
				HyperlinkIdKind(HyperlinkImplicitId{ offset: off })
			}
			ulen := int(cold_get_u16(raw_view, pos))
			pos += 2
			uri := unsafe { tos(&raw_view[pos], ulen) }.clone()
			pos += ulen
			new_id := page.insert_hyperlink(Hyperlink{ id: id_kind, uri: uri }) or {
				HyperlinkId(0)
			}
			if new_id != 0 && ref_count > 1 {
				page.hyperlink_set.set.use_multiple(page.hyperlink_set.base, u16(new_id),
					ref_count - 1)
			}
			self.ensure_hl_remap_cap(int(old_id))
			self.hl_remap[int(old_id)] = u16(new_id)
		}
	}

	// Rows: stream via fast C decoder and finish only 0xC2 rows in V.
	layout := Page.layout(page.capacity)
	mut cur_y := u16(0)
	mut cur_pos := u32(pos)
	mut pause_x := u16(0)
	mut pause_trimmed := u16(0)
	for cur_y < size_rows {
		hit_slow := C.witty_cold_unpack_rows_batch(raw_ptr, u32(cold.raw_len), &cur_pos,
			page.memory.data, u32(layout.rows_start), &cur_y, size_rows,
			if has_styles { 1 } else { 0 }, self.style_remap.data, u32(self.style_remap.len),
			&pause_x, &pause_trimmed)
		if hit_slow == 0 {
			break
		}

		// Finish row `y := int(cur_y)` from `x := int(pause_x)` (`tag == 0xC2` first).
		y := int(cur_y)
		mut x := int(pause_x)
		trimmed := int(pause_trimmed)
		pos = int(cur_pos)
		mut first_tag_c2 := true
		for x < trimmed {
			tag := if first_tag_c2 {
				first_tag_c2 = false
				u8(0xC2)
			} else {
				t := raw_view[pos]
				pos++
				t
			}
			if tag >= 1 && tag <= 0x7F {
				run := int(tag)
				for i in 0 .. run {
					page.rows[y].cells[x + i] = CellData{
						content_tag: .codepoint
						codepoint:   u32(raw_view[pos + i])
					}
				}
				pos += run
				x += run
				continue
			}
			if tag >= 0x80 && tag <= 0xBF {
				rep := int(tag & 0x3F) + 4
				sub := raw_view[pos]
				pos++
				mut cell := CellData{}
				if sub == 0x01 {
					cell = CellData{
						content_tag: .codepoint
						codepoint:   u32(raw_view[pos])
					}
					pos++
				} else {
					raw := cold_get_u64(raw_view, pos)
					pos += 8
					unsafe {
						*(&u64(&cell)) = raw
					}
					if has_styles && cell.style_id != 0 {
						cell.style_id = u32(self.style_remap[int(cell.style_id)])
					}
				}
				for i in 0 .. rep {
					page.rows[y].cells[x + i] = cell
				}
				x += rep
				continue
			}
			if tag == 0xC1 {
				cp := cold_get_u16(raw_view, pos)
				pos += 2
				sid := raw_view[pos]
				pos++
				w := unsafe { CellWide(raw_view[pos]) }
				pos++
				mapped_sid := if has_styles && sid != 0 {
					u32(self.style_remap[int(sid)])
				} else {
					u32(0)
				}
				page.rows[y].cells[x] = CellData{
					content_tag: .codepoint
					codepoint:   u32(cp)
					style_id:    mapped_sid
					wide:        w
				}
				x++
				continue
			}
			if tag == 0xC0 {
				raw := cold_get_u64(raw_view, pos)
				pos += 8
				mut cell := CellData{}
				unsafe {
					*(&u64(&cell)) = raw
				}
				if has_styles && cell.style_id != 0 {
					cell.style_id = u32(self.style_remap[int(cell.style_id)])
				}
				page.rows[y].cells[x] = cell
				x++
				continue
			}
			// 0xC2: cell with grapheme and/or hyperlink
			raw := cold_get_u64(raw_view, pos)
			pos += 8
			mut cell := CellData{}
			unsafe {
				*(&u64(&cell)) = raw
			}
			if has_styles && cell.style_id != 0 {
				cell.style_id = u32(self.style_remap[int(cell.style_id)])
			}
			has_g := cell.has_grapheme()
			has_h := cell.has_hyperlink
			cell.content_tag = if has_g { ContentTag.codepoint } else { cell.content_tag }
			cell.has_hyperlink = false
			page.rows[y].cells[x] = cell

			if has_g {
				glen := int(cold_get_u16(raw_view, pos))
				pos += 2
				self.grapheme_tmp.clear()
				for _ in 0 .. glen {
					self.grapheme_tmp << cold_get_u32(raw_view, pos)
					pos += 4
				}
				if self.grapheme_tmp.len > 0 {
					page.set_graphemes(uint(y), uint(x), self.grapheme_tmp) or {}
				}
			}
			if has_h {
				old_hl := cold_get_u16(raw_view, pos)
				pos += 2
				if has_hyperlinks && old_hl != 0 {
					new_hl := HyperlinkId(self.hl_remap[int(old_hl)])
					if new_hl != 0 {
						page.set_hyperlink(uint(y), uint(x), new_hl) or {}
					}
				}
			}
			x++
		}
		cur_pos = u32(pos)
		cur_y++
	}

	// Apply any pending non-reflow column shrink that occurred while cold,
	// then restore the cold node's current logical column count (which may
	// have grown back after shrinking while staying within capacity.cols).
	if cold.clamped_cols < size_cols {
		for y in 0 .. int(page.size.rows) {
			page.clear_cells(uint(y), uint(cold.clamped_cols), uint(size_cols))
		}
	}
	page.size.cols = target_cols
}
