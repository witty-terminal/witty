module renderer

import internal_hash
import terminal

// Wider buckets reduce eviction when scrolling a viewport of related rows.
// Keep the total capacity at 128 rows.
const rows_per_bucket = 16

// Scrolling often moves the same text to another row. Keep a bounded set of
// foreground glyphs for narrow codepoints with default backgrounds. The owning
// renderer drops these entries whenever its grid or configuration changes.
struct NarrowRows {
mut:
	entries []NarrowRow
	next    [8]u8
	hash    u64
	key     []u64
}

struct NarrowRow {
mut:
	hash   u64
	key    []u64
	glyphs []CellText
}

fn rgb_key(color terminal.RGB) u64 {
	return u64(color.r) | (u64(color.g) << 8) | (u64(color.b) << 16)
}

// Include both the original color identity (run boundaries) and the resolved
// palette value. A hash selects a slot, but only an exact match can reuse it.
@[direct_array_access]
fn (mut cache NarrowRows) lookup(cells []terminal.RenderCell, colors &terminal.RenderColors, bold_is_bright bool, cursor_x ?u16) int {
	if cells.len < 32 || cells.len > 512 {
		return -1
	}
	if cache.key.len != cells.len + 1 {
		cache.key = []u64{len: cells.len + 1}
	}
	cache.key[0] = rgb_key(colors.foreground) | (rgb_key(colors.background) << 24)
	// The cursor can split a ligature. Reserve zero for rows with no
	// shaping break and encode the column above the two 24-bit colors.
	if x := cursor_x {
		if int(x) >= cells.len {
			return -1
		}
		cache.key[0] |= (u64(x) + 1) << 48
	}
	// Mix each packed cell as we build the key to avoid rereading the row.
	mut fingerprint := cache.key[0]
	for x in 0 .. cells.len {
		cell := &cells[x]
		if cell.raw.content_tag != .codepoint || cell.raw.wide != .narrow
			|| cell.raw.has_hyperlink {
			return -1
		}
		// Pack the 21-bit codepoint, bold/italic/faint, color tag,
		// palette index and resolved RGB into disjoint fields.
		mut key := u64(cell.raw.codepoint)
		if cell.raw.has_styling() {
			flags := cell.style.flags.int()
			if flags > 7 || cell.style.bg_color !is terminal.StyleColorNone
				|| cell.style.underline_color !is terminal.StyleColorNone {
				return -1
			}
			key |= u64(flags) << 21
			match cell.style.fg_color {
				terminal.StyleColorNone {}
				terminal.StyleColorRgb {
					key |= u64(1) << 24 | rgb_key(cell.style.fg_color.rgb) << 40
				}
				terminal.StyleColorPalette {
					idx := cell.style.fg_color.index
					// Bold can use the bright counterpart of a low palette
					// index. Keep the source index for run boundaries.
					resolved := if bold_is_bright && idx < 8 && cell.style.flags.bold() {
						idx + 8
					} else {
						idx
					}
					key |= u64(2) << 24 | u64(idx) << 32 | rgb_key(colors.palette[resolved]) << 40
				}
			}
		}
		cache.key[x + 1] = key
		fingerprint = (fingerprint ^ key) * u64(0x9e3779b97f4a7c15)
	}
	if cache.entries.len == 0 {
		cache.entries = []NarrowRow{len: cache.next.len * rows_per_bucket}
	}
	cache.hash = internal_hash.auto_hash_u64(fingerprint)
	return int(cache.hash % u64(cache.next.len)) * rows_per_bucket
}

fn (cache &NarrowRows) restore(slot int, mut cells CellContents, y u16, background terminal.RGB) bool {
	// Filter with the full hash before comparing potentially long keys.
	mut index := slot
	for index < slot + rows_per_bucket {
		candidate := &cache.entries[index]
		if candidate.hash == cache.hash && candidate.key == cache.key {
			break
		}
		index++
	}
	if index == slot + rows_per_bucket {
		return false
	}
	entry := &cache.entries[index]
	start := int(y) * int(cells.size.columns)
	bg := CellBg([background.r, background.g, background.b, u8(0)]!)
	// Borrow the destination row. An ordinary mutable slice copies it.
	assert cache.key.len - 1 <= int(cells.size.columns) && y < cells.size.rows
	mut backgrounds := unsafe { cells.bg_cells[start..start + cache.key.len - 1] }
	for mut pixel in backgrounds {
		pixel = bg
	}
	mut glyphs := &cells.fg_rows.lists[int(y) + 1]
	glyphs << entry.glyphs
	for mut glyph in glyphs {
		glyph.grid_pos[1] = y
	}
	return true
}

fn (mut cache NarrowRows) store(slot int, glyphs []CellText) {
	bucket := slot / rows_per_bucket
	mut entry := &cache.entries[slot + int(cache.next[bucket])]
	cache.next[bucket] = (cache.next[bucket] + 1) % rows_per_bucket
	entry.hash = cache.hash
	entry.key.clear()
	entry.key << cache.key
	entry.glyphs.clear()
	entry.glyphs << glyphs
}
