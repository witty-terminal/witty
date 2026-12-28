module renderer

import internal_hash
import terminal

// Scrolling often moves the same text to another row. Keep a bounded set of
// foreground glyphs for narrow ASCII with default backgrounds. The owning
// renderer drops these entries whenever its grid or configuration changes.
struct AsciiRows {
mut:
	entries []AsciiRow
	key     []u64
}

struct AsciiRow {
mut:
	key    []u64
	glyphs []CellText
}

fn rgb_key(color terminal.RGB) u64 {
	return u64(color.r) | (u64(color.g) << 8) | (u64(color.b) << 16)
}

// Include both the original color identity (run boundaries) and the resolved
// palette value. A hash selects a slot, but only an exact match can reuse it.
fn (mut cache AsciiRows) lookup(cells []terminal.RenderCell, colors &terminal.RenderColors) int {
	if cells.len < 32 || cells.len > 512 {
		return -1
	}
	if cache.key.len != cells.len + 1 {
		cache.key = []u64{len: cells.len + 1}
	}
	cache.key[0] = rgb_key(colors.foreground) | (rgb_key(colors.background) << 24)
	for x, cell in cells {
		if cell.raw.content_tag != .codepoint || cell.raw.wide != .narrow || cell.raw.codepoint > 0x7e
			|| cell.raw.has_hyperlink {
			return -1
		}
		mut key := u64(cell.raw.codepoint)
		if cell.raw.has_styling() {
			if cell.style.flags.int() != 0 || cell.style.bg_color !is terminal.StyleColorNone
				|| cell.style.underline_color !is terminal.StyleColorNone {
				return -1
			}
			match cell.style.fg_color {
				terminal.StyleColorNone {}
				terminal.StyleColorRgb {
					key |= u64(1) << 8 | rgb_key(cell.style.fg_color.rgb) << 16
				}
				terminal.StyleColorPalette {
					idx := cell.style.fg_color.index
					key |= u64(2) << 8 | u64(idx) << 16 | rgb_key(colors.palette[idx]) << 24
				}
			}
		}
		cache.key[x + 1] = key
	}
	if cache.entries.len == 0 {
		cache.entries = []AsciiRow{len: 128}
	}
	return int(internal_hash.wyhash_ptr(cache.key.data, cache.key.len * int(sizeof(u64)), 0) %
		u64(cache.entries.len))
}

fn (cache &AsciiRows) restore(slot int, mut cells CellContents, y u16, background terminal.RGB) bool {
	entry := &cache.entries[slot]
	if entry.key != cache.key {
		return false
	}
	start := int(y) * int(cells.size.columns)
	bg := CellBg([background.r, background.g, background.b, u8(0)]!)
	for x in 0 .. cache.key.len - 1 {
		cells.bg_cells[start + x] = bg
	}
	mut glyphs := &cells.fg_rows.lists[int(y) + 1]
	for glyph in entry.glyphs {
		mut moved := glyph
		moved.grid_pos[1] = y
		glyphs << moved
	}
	return true
}

fn (mut cache AsciiRows) store(slot int, glyphs []CellText) {
	mut entry := &cache.entries[slot]
	entry.key.clear()
	entry.key << cache.key
	entry.glyphs.clear()
	entry.glyphs << glyphs
}
