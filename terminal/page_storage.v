module terminal

import lib_allocator
import fastmem

fn C.witty_page_mmap(uint) voidptr
fn C.witty_page_munmap(voidptr, uint)

// Inline tagged colors retain source Style.Color's 4-byte payload alignment
// and 8-byte storage, without V sum-type pointers in the page buffer.
struct StoredStyleColor {
mut:
	payload u32
	tag     u8
	padding [3]u8
}

struct StoredStyle {
mut:
	fg_color        StoredStyleColor
	bg_color        StoredStyleColor
	underline_color StoredStyleColor
	flags           u16
}

@[inline]
fn store_color(color StyleColor) StoredStyleColor {
	return match color {
		StyleColorNone {
			StoredStyleColor{}
		}
		StyleColorPalette {
			StoredStyleColor{
				payload: u32((color as StyleColorPalette).index)
				tag:     1
			}
		}
		StyleColorRgb {
			rgb := (color as StyleColorRgb).rgb
			StoredStyleColor{
				payload: u32(rgb.r) | (u32(rgb.g) << 8) | (u32(rgb.b) << 16)
				tag:     2
			}
		}
	}
}

@[inline]
fn (color StoredStyleColor) color() StyleColor {
	return match color.tag {
		1 { StyleColor(StyleColorPalette{ index: u8(color.payload) }) }
		2 {
			StyleColor(StyleColorRgb{ rgb: RGB{ r: u8(color.payload), g: u8(color.payload >> 8), b: u8(color.payload >> 16) } })
		}
		else { StyleColor(StyleColorNone{}) }
	}
}

@[inline]
fn store_style(style CellStyle) StoredStyle {
	return StoredStyle{
		fg_color:        store_color(style.fg_color)
		bg_color:        store_color(style.bg_color)
		underline_color: store_color(style.underline_color)
		flags:           style.flags.int()
	}
}

@[inline]
fn (style StoredStyle) style() CellStyle {
	return CellStyle{
		fg_color:        style.fg_color.color()
		bg_color:        style.bg_color.color()
		underline_color: style.underline_color.color()
		flags:           StyleFlags{
			value: style.flags
		}
	}
}

struct StoredStyleContext {}

@[inline]
fn (_ StoredStyleContext) hash(value StoredStyle) u64 {
	return value.hash()
}

@[inline; noalloc]
fn stored_style_eql(a &StoredStyle, b &StoredStyle) bool {
	return a.flags == b.flags && a.fg_color.payload == b.fg_color.payload
		&& a.fg_color.tag == b.fg_color.tag && a.bg_color.payload == b.bg_color.payload
		&& a.bg_color.tag == b.bg_color.tag
		&& a.underline_color.payload == b.underline_color.payload
		&& a.underline_color.tag == b.underline_color.tag
}

@[inline; noalloc]
fn (_ StoredStyleContext) eql(a StoredStyle, b StoredStyle) bool {
	return a.flags == b.flags && a.fg_color.payload == b.fg_color.payload
		&& a.fg_color.tag == b.fg_color.tag && a.bg_color.payload == b.bg_color.payload
		&& a.bg_color.tag == b.bg_color.tag
		&& a.underline_color.payload == b.underline_color.payload
		&& a.underline_color.tag == b.underline_color.tag
}

// Page map descriptors contain the source offset map and a transient true-base
// pointer. clone_buf rebinds that pointer; all entries remain inside the mapping.
struct PageOffsetMap[V] {
mut:
	offset GenericOffsetHashMap[u32, V, AutoHashContext[u32]]
	base   &u8 = unsafe { nil }
}

fn page_offset_map_init[V](buf OffsetBuf, layout HashMapLayout) PageOffsetMap[V] {
	return PageOffsetMap[V]{ offset: auto_offset_hash_map_init[u32, V](buf, layout), base: buf.base }
}

@[inline]
fn (self &PageOffsetMap[V]) contains(key u32) bool {
	return self.offset.map(self.base, AutoHashContext[u32]{}).contains(key)
}

@[inline]
fn (self &PageOffsetMap[V]) get(key u32) ?V {
	return self.offset.map(self.base, AutoHashContext[u32]{}).get(key)
}

@[inline]
fn (self &PageOffsetMap[V]) get_ptr(key u32) ?&V {
	return self.offset.map(self.base, AutoHashContext[u32]{}).get_ptr(key)
}

@[inline]
fn (mut self PageOffsetMap[V]) put(key u32, value V) {
	mut view := self.offset.map(self.base, AutoHashContext[u32]{})
	view.put_assume_capacity(key, value)
}

@[inline]
fn (mut self PageOffsetMap[V]) put_no_clobber(key u32, value V) {
	mut view := self.offset.map(self.base, AutoHashContext[u32]{})
	view.put_assume_capacity_no_clobber(key, value)
}

@[inline]
fn (mut self PageOffsetMap[V]) delete(key u32) {
	mut view := self.offset.map(self.base, AutoHashContext[u32]{})
	view.remove(key)
}

@[inline]
fn (self &PageOffsetMap[V]) count() uint {
	return uint(self.offset.map(self.base, AutoHashContext[u32]{}).count())
}

@[inline]
fn (self &PageOffsetMap[V]) capacity() uint {
	return uint(self.offset.capacity_at(self.base))
}

// Rotate packed headers using the original fastmem algorithm, then rebind the
// transient cell slices. Row view addresses stay stable for cached cursor rows.
fn rotate_row_views(mut rows []RowData, reverse bool) {
	if rows.len < 2 { return }
	base := unsafe { &u8(uint(rows[0].cells.data) - uint(rows[0].header.cells_offset)) }
	mut headers := lib_allocator.borrowed_array[PageRowHeader](rows[0].header, rows.len, rows.len)
	if reverse { fastmem.rotate_once_r(mut headers) } else { fastmem.rotate_once(mut headers) }
	for mut row in rows {
		// The row views all borrow equal-sized spans of the same page.
		// Only the start address changes when their headers rotate.
		unsafe { row.cells.data = base + row.header.cells_offset }
	}
}

fn (mut self Page) swap_rows(a int, b int) {
	value := *self.rows[a].header
	unsafe {
		*self.rows[a].header = *self.rows[b].header
		*self.rows[b].header = value
	}
	cells := self.rows[a].cells
	self.rows[a].cells = self.rows[b].cells
	self.rows[b].cells = cells
}
