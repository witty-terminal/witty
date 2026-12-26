module terminal

import lib_allocator

// Tiered cold scrollback compression and LRU warm-page cache.
//
// Cold scrollback pages store lossless, compact row/cell streams compressed
// with an LZ4-style hash compressor into C-heap buffers (zero Boehm GC
// pressure). Pages are warmed on demand into a bounded LRU buffer pool so
// deep scrollback (up to 10M+ lines) stays within tight per-line memory
// budgets while preserving full Page/Pin/PageIterator semantics.

const hot_pages_limit = 6
const cold_warm_cache_cap = 4
const cold_lz_hash_size = 4096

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

@[heap]
pub struct ColdWarmCache {
pub mut:
	page_alloc       lib_allocator.Allocator
	slots            [4]&PageNode
	lru              [4]u64
	rows_pool        [4][]RowData
	warm_bufs        [4]&u8
	warm_buf_count   int
	pinned_node      voidptr = unsafe { nil }
	cold_bytes_delta i64
	tick             u64
	scratch          []u8
	decomp           []u8
	lz_hash          []u32
	grapheme_tmp     []u32
	style_remap      []u16
	hl_remap         []u16
}

struct ArchiveHotResult {
pub:
	recycled ?&u8
}

fn ColdWarmCache.init(page_alloc lib_allocator.Allocator) &ColdWarmCache {
	return &ColdWarmCache{
		page_alloc:   page_alloc
		scratch:      []u8{cap: 65536}
		decomp:       []u8{cap: 65536}
		lz_hash:      []u32{len: cold_lz_hash_size}
		grapheme_tmp: []u32{cap: 16}
		style_remap:  []u16{len: 256}
		hl_remap:     []u16{len: 256}
	}
}

fn (mut self ColdWarmCache) alloc_warm_buffer(need_len uint, pooled bool) &u8 {
	if pooled && self.warm_buf_count > 0 {
		self.warm_buf_count--
		buf := self.warm_bufs[self.warm_buf_count]
		self.warm_bufs[self.warm_buf_count] = unsafe { nil }
		return buf
	}
	buf := self.page_alloc.alloc_bytes(need_len, page_pool_alignment_log(), 0)
	if isnil(buf) {
		panic('cold warm cache failed to allocate warm page buffer (${need_len} bytes)')
	}
	return buf
}

fn (mut self ColdWarmCache) free_or_cache_warm_buffer(buf &u8, mem_len uint) {
	if isnil(buf) {
		return
	}
	if mem_len == standard_page_size() && self.warm_buf_count < cold_warm_cache_cap {
		self.warm_bufs[self.warm_buf_count] = unsafe { buf }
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
		self.rows_pool[i] = []
	}
	for i in 0 .. self.warm_buf_count {
		buf := self.warm_bufs[i]
		if !isnil(buf) {
			self.page_alloc.free_bytes(buf, standard_page_size(), page_pool_alignment_log(), 0)
			self.warm_bufs[i] = unsafe { nil }
		}
	}
	self.warm_buf_count = 0
	self.pinned_node = unsafe { nil }
	self.cold_bytes_delta = 0
	self.scratch = []
	self.decomp = []
	self.lz_hash = []
	self.grapheme_tmp = []
	self.style_remap = []
	self.hl_remap = []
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
			self.rows_pool[slot_idx] = node.data.rows
		}
		self.free_or_cache_warm_buffer(node.data.memory.data, uint(node.data.memory.len))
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

fn free_cold_data(mut node PageNode) uint {
	if isnil(node.cold) {
		return 0
	}
	cold := node.cold
	freed := cold.blob_len
	if !isnil(cold.blob) {
		unsafe { free(cold.blob) }
		unsafe { cold.blob = nil }
	}
	unsafe { free(cold) }
	node.cold = unsafe { nil }
	return freed
}

fn (mut self ColdWarmCache) recompress_node(mut node PageNode) {
	if isnil(node.cold) || node.data.rows.len == 0 {
		node.warm_dirty = false
		return
	}
	old_len := node.cold.blob_len
	new_cold := self.compress_page(&node.data, node.data.size.cols) or {
		node.warm_dirty = false
		return
	}
	if !isnil(node.cold.blob) {
		unsafe { free(node.cold.blob) }
	}
	unsafe {
		*node.cold = *new_cold
		free(new_cold)
	}
	self.cold_bytes_delta += i64(node.cold.blob_len) - i64(old_len)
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

	layout := Page.layout(node.cold.capacity)
	pooled := layout.total_size <= standard_page_size()
	need_len := if pooled { standard_page_size() } else { layout.total_size }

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

	if isnil(reused_buf) {
		reused_buf = self.alloc_warm_buffer(need_len, pooled)
		reused_len = need_len
	}
	unsafe { vmemset(reused_buf, 0, int(reused_len)) }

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
// if it was standard-sized so the caller can immediately reuse it without mmap.
fn (mut self ColdWarmCache) archive_hot_node(mut node PageNode) ?ArchiveHotResult {
	if !isnil(node.cold) || node.data.rows.len == 0 {
		return none
	}
	cold := self.compress_page(&node.data, node.data.size.cols) or { return none }
	node.cold = cold
	node.warm_dirty = false

	old_mem := node.data.memory
	mut recycled := ?&u8(none)
	if !isnil(old_mem.data) {
		if uint(old_mem.len) <= standard_page_size() {
			recycled = old_mem.data
		} else {
			self.page_alloc.free_bytes(old_mem.data, uint(old_mem.len),
				page_pool_alignment_log(), 0)
		}
	}

	// Keep size/capacity/dirty metadata on PageNode.data; drop heavy views.
	node.data.memory = []
	node.data.rows = []
	node.data.styles = StyleSet{}
	node.data.grapheme_map = PageOffsetMap[GraphemeAllocation]{}
	node.data.hyperlink_map = PageOffsetMap[u16]{}
	return ArchiveHotResult{
		recycled: recycled
	}
}

// ============================================================
// Stage 1: Compact Row + Page Table Codec
// ============================================================

fn cold_put_u16(mut buf []u8, v u16) {
	buf << u8(v)
	buf << u8(v >> 8)
}

fn cold_put_u32(mut buf []u8, v u32) {
	buf << u8(v)
	buf << u8(v >> 8)
	buf << u8(v >> 16)
	buf << u8(v >> 24)
}

fn cold_put_u64(mut buf []u8, v u64) {
	buf << u8(v)
	buf << u8(v >> 8)
	buf << u8(v >> 16)
	buf << u8(v >> 24)
	buf << u8(v >> 32)
	buf << u8(v >> 40)
	buf << u8(v >> 48)
	buf << u8(v >> 56)
}

fn cold_get_u16(data []u8, pos int) u16 {
	return u16(data[pos]) | (u16(data[pos + 1]) << 8)
}

fn cold_get_u32(data []u8, pos int) u32 {
	return u32(data[pos]) | (u32(data[pos + 1]) << 8) | (u32(data[pos + 2]) << 16) | (u32(data[pos + 3]) << 24)
}

fn cold_get_u64(data []u8, pos int) u64 {
	return u64(data[pos]) | (u64(data[pos + 1]) << 8) | (u64(data[pos + 2]) << 16) | (u64(data[pos + 3]) << 24) | (u64(data[pos + 4]) << 32) | (u64(data[pos + 5]) << 40) | (u64(data[pos + 6]) << 48) | (u64(data[pos + 7]) << 56)
}

fn cold_cell_u64(cell &CellData) u64 {
	return unsafe { *(&u64(cell)) }
}

fn cold_is_plain_ascii(cell &CellData) bool {
	return cell.content_tag == .codepoint && cell.codepoint < 128 && cell.style_id == 0
		&& cell.wide == .narrow && !cell.is_protected && !cell.has_hyperlink
		&& cell.semantic_content == .output
}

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
	return v
}

fn cold_unpack_row_flags(v u16, h &PageRowHeader) {
	mut hp := unsafe { h }
	hp.wrap = (v & (1 << 0)) != 0
	hp.wrap_continuation = (v & (1 << 1)) != 0
	hp.grapheme = (v & (1 << 2)) != 0
	hp.styled = (v & (1 << 3)) != 0
	hp.hyperlink = (v & (1 << 4)) != 0
	hp.semantic_prompt = unsafe { SemanticPromptType(u8((v >> 5) & 0x3)) }
	hp.kitty_virtual_placeholder = (v & (1 << 7)) != 0
	hp.dirty = (v & (1 << 8)) != 0
}

fn cold_put_style_color(mut buf []u8, c StoredStyleColor) {
	buf << c.tag
	if c.tag != 0 {
		cold_put_u32(mut buf, c.payload)
	}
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

fn (mut self ColdWarmCache) serialize_page(page &Page) []u8 {
	mut out := unsafe { self.scratch }
	out.clear()

	has_styles := page.styles.count() > 0
	has_hyperlinks := page.hyperlink_set.count() > 0
	mut flags := u8(0)
	if page.dirty { flags |= 1 << 0 }
	if has_styles { flags |= 1 << 1 }
	if has_hyperlinks { flags |= 1 << 2 }

	// Header
	out << u8(0x57)
	out << u8(0x43)
	out << flags
	cold_put_u16(mut out, page.size.cols)
	cold_put_u16(mut out, page.size.rows)

	// Styles table
	if has_styles {
		count_pos := out.len
		cold_put_u16(mut out, 0)
		mut count := u16(0)
		for id, item in page.styles.set.items_view(page.styles.base) {
			if id > 0 && item.meta.ref_count > 0 {
				cold_put_u16(mut out, u16(id))
				cold_put_u16(mut out, item.meta.ref_count)
				cold_put_u16(mut out, item.value.flags)
				cold_put_style_color(mut out, item.value.fg_color)
				cold_put_style_color(mut out, item.value.bg_color)
				cold_put_style_color(mut out, item.value.underline_color)
				count++
			}
		}
		out[count_pos] = u8(count)
		out[count_pos + 1] = u8(count >> 8)
	}

	// Hyperlinks table
	if has_hyperlinks {
		count_pos := out.len
		cold_put_u16(mut out, 0)
		mut count := u16(0)
		for id, item in page.hyperlink_set.set.items_view(page.hyperlink_set.base) {
			if id > 0 && item.meta.ref_count > 0 {
				cold_put_u16(mut out, u16(id))
				cold_put_u16(mut out, item.meta.ref_count)
				link := item.value.hyperlink(page.hyperlink_set.base)
				match link.id {
					HyperlinkExplicitId {
						out << u8(0)
						cold_put_u16(mut out, u16(link.id.value.len))
						for b in link.id.value.bytes() { out << b }
					}
					HyperlinkImplicitId {
						out << u8(1)
						cold_put_u32(mut out, link.id.offset)
					}
				}
				cold_put_u16(mut out, u16(link.uri.len))
				for b in link.uri.bytes() { out << b }
				count++
			}
		}
		out[count_pos] = u8(count)
		out[count_pos + 1] = u8(count >> 8)
	}

	// Rows
	cols := int(page.size.cols)
	for y in 0 .. int(page.size.rows) {
		row := page.rows[y]
		row_flags := cold_pack_row_flags(row.header)
		mut trimmed := cols
		for trimmed > 0 && row.cells[trimmed - 1].is_zero() {
			trimmed--
		}
		if trimmed == 0 && row_flags == 0 {
			out << u8(0x00)
			continue
		}
		out << u8(0x01)
		cold_put_u16(mut out, row_flags)
		cold_put_u16(mut out, u16(trimmed))

		mut x := 0
		for x < trimmed {
			c := unsafe { &row.cells[x] }
			raw := cold_cell_u64(c)

			// Repeat run of >= 4 identical unmanaged cells.
			if !c.has_grapheme() && !c.has_hyperlink {
				mut rep := 1
				max_rep := if trimmed - x < 67 { trimmed - x } else { 67 }
				for rep < max_rep {
					next_c := unsafe { &row.cells[x + rep] }
					if next_c.has_grapheme() || next_c.has_hyperlink || cold_cell_u64(next_c) != raw {
						break
					}
					rep++
				}
				if rep >= 4 {
					out << u8(0x80 | (rep - 4))
					if cold_is_plain_ascii(c) {
						out << u8(0x01)
						out << u8(c.codepoint)
					} else {
						out << u8(0xC0)
						cold_put_u64(mut out, raw)
					}
					x += rep
					continue
				}
			}

			// Plain unstyled ASCII run (1..127 cells, 1 byte per cell).
			if cold_is_plain_ascii(c) {
				mut run := 1
				max_run := if trimmed - x < 127 { trimmed - x } else { 127 }
				for run < max_run {
					next_c := unsafe { &row.cells[x + run] }
					if !cold_is_plain_ascii(next_c) {
						break
					}
					// Stop if a repeat run of >= 4 starts here to allow RLE.
					if run + 3 < max_run {
						r0 := cold_cell_u64(next_c)
						if cold_cell_u64(unsafe { &row.cells[x + run + 1] }) == r0
							&& cold_cell_u64(unsafe { &row.cells[x + run + 2] }) == r0
							&& cold_cell_u64(unsafe { &row.cells[x + run + 3] }) == r0 {
							break
						}
					}
					run++
				}
				out << u8(run)
				for i in 0 .. run {
					out << u8(row.cells[x + i].codepoint)
				}
				x += run
				continue
			}

			// General cell
			if !c.has_grapheme() && !c.has_hyperlink {
				if c.content_tag == .codepoint && c.codepoint < 0x10000 && c.style_id < 256
					&& !c.is_protected && c.semantic_content == .output {
					out << u8(0xC1)
					cold_put_u16(mut out, u16(c.codepoint))
					out << u8(c.style_id)
					out << u8(c.wide)
				} else {
					out << u8(0xC0)
					cold_put_u64(mut out, raw)
				}
			} else {
				out << u8(0xC2)
				cold_put_u64(mut out, raw)
				if c.has_grapheme() {
					cps := page.lookup_grapheme_at(uint(y), uint(x)) or { []u32{} }
					cold_put_u16(mut out, u16(cps.len))
					for cp in cps {
						cold_put_u32(mut out, cp)
					}
				}
				if c.has_hyperlink {
					hl_id := page.lookup_hyperlink_at(uint(y), uint(x)) or { HyperlinkId(0) }
					cold_put_u16(mut out, u16(hl_id))
				}
			}
			x++
		}
	}

	self.scratch = out
	return out
}

// ============================================================
// Stage 2: Fast LZ4-style Hash Compressor / Decompressor
// ============================================================

fn cold_lz_hash4(data []u8, pos int) u32 {
	v := cold_get_u32(data, pos)
	return ((v * u32(2654435761)) >> 20) & u32(cold_lz_hash_size - 1)
}

fn cold_emit_len(mut dst []u8, extra int) {
	mut rem := extra
	for rem >= 255 {
		dst << u8(255)
		rem -= 255
	}
	dst << u8(rem)
}

fn (mut self ColdWarmCache) lz_compress(src []u8) []u8 {
	mut dst := unsafe { self.decomp }
	dst.clear()
	if src.len < 16 {
		return dst
	}
	if self.lz_hash.len != cold_lz_hash_size {
		self.lz_hash = []u32{len: cold_lz_hash_size}
	}
	unsafe { vmemset(self.lz_hash.data, 0, self.lz_hash.len * int(sizeof(u32))) }

	mut ip := 0
	mut anchor := 0
	limit := src.len - 5

	for ip < limit {
		mut match_pos := 0
		mut found := false
		h := cold_lz_hash4(src, ip)
		cand := int(self.lz_hash[h])
		self.lz_hash[h] = u32(ip + 1) // 1-based so 0 means empty
		if cand > 0 {
			cpos := cand - 1
			if ip > cpos && ip - cpos <= 65535 && cold_get_u32(src, cpos) == cold_get_u32(src, ip) {
				match_pos = cpos
				found = true
			}
		}

		if !found {
			ip++
			continue
		}

		mut mlen := 4
		max_mlen := src.len - ip
		for mlen < max_mlen && src[match_pos + mlen] == src[ip + mlen] {
			mlen++
		}

		lit_len := ip - anchor
		m_extra := mlen - 4
		lit_nib := if lit_len >= 15 { 15 } else { lit_len }
		m_nib := if m_extra >= 15 { 15 } else { m_extra }
		dst << u8((lit_nib << 4) | m_nib)
		if lit_len >= 15 {
			cold_emit_len(mut dst, lit_len - 15)
		}
		for i in 0 .. lit_len {
			dst << src[anchor + i]
		}
		cold_put_u16(mut dst, u16(ip - match_pos))
		if m_extra >= 15 {
			cold_emit_len(mut dst, m_extra - 15)
		}

		ip += mlen
		anchor = ip
		if dst.len >= src.len - 8 {
			dst.clear()
			self.decomp = dst
			return dst
		}
	}

	// Trailing literals
	lit_len := src.len - anchor
	lit_nib := if lit_len >= 15 { 15 } else { lit_len }
	dst << u8(lit_nib << 4)
	if lit_len >= 15 {
		cold_emit_len(mut dst, lit_len - 15)
	}
	for i in 0 .. lit_len {
		dst << src[anchor + i]
	}

	self.decomp = dst
	return dst
}

fn (mut self ColdWarmCache) lz_decompress(src []u8, raw_len int) []u8 {
	mut dst := unsafe { self.decomp }
	dst.clear()
	if dst.cap < raw_len {
		dst = []u8{cap: raw_len}
	}

	mut ip := 0
	for ip < src.len {
		tok := int(src[ip])
		ip++

		mut lit_len := tok >> 4
		if lit_len == 15 {
			for ip < src.len {
				b := int(src[ip])
				ip++
				lit_len += b
				if b < 255 {
					break
				}
			}
		}
		for _ in 0 .. lit_len {
			dst << src[ip]
			ip++
		}
		if ip >= src.len {
			break
		}

		offset := int(cold_get_u16(src, ip))
		ip += 2
		mut mlen := (tok & 0x0F) + 4
		if (tok & 0x0F) == 15 {
			for ip < src.len {
				b := int(src[ip])
				ip++
				mlen += b
				if b < 255 {
					break
				}
			}
		}

		mut ref := dst.len - offset
		for _ in 0 .. mlen {
			dst << dst[ref]
			ref++
		}
	}
	assert dst.len == raw_len
	self.decomp = dst
	return dst
}

fn (mut self ColdWarmCache) compress_page(page &Page, clamped_cols u16) !&ColdPageData {
	raw := self.serialize_page(page)
	raw_len := uint(raw.len)
	compressed_slice := self.lz_compress(raw)
	use_lz := compressed_slice.len > 0 && uint(compressed_slice.len) + 16 < raw_len
	payload := if use_lz { compressed_slice } else { raw }
	blob_len := uint(payload.len)

	blob := unsafe { &u8(malloc(if blob_len > 0 { blob_len } else { 1 })) }
	if isnil(blob) {
		return error('OutOfMemory')
	}
	if blob_len > 0 {
		unsafe { vmemcpy(blob, payload.data, int(blob_len)) }
	}

	cold := unsafe { &ColdPageData(malloc(sizeof(ColdPageData))) }
	if isnil(cold) {
		unsafe { free(blob) }
		return error('OutOfMemory')
	}
	unsafe {
		*cold = ColdPageData{
			blob:         blob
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
	raw_view := if cold.compressed {
		src := lib_allocator.borrowed_array[u8](cold.blob, int(cold.blob_len), int(cold.blob_len))
		self.lz_decompress(src, int(cold.raw_len))
	} else {
		lib_allocator.borrowed_array[u8](cold.blob, int(cold.blob_len), int(cold.blob_len))
	}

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

	// Rows
	for y in 0 .. int(size_rows) {
		kind := raw_view[pos]
		pos++
		if kind == 0x00 {
			continue
		}
		row_flags := cold_get_u16(raw_view, pos)
		pos += 2
		trimmed := int(cold_get_u16(raw_view, pos))
		pos += 2
		cold_unpack_row_flags(row_flags, page.rows[y].header)

		mut x := 0
		for x < trimmed {
			tag := raw_view[pos]
			pos++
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
