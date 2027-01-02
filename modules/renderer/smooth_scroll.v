module renderer

import math
import terminal

// Keep logical background cells for text contrast. Only fractional frames
// append a scanline grid, shared by the GPU and software background passes.
fn (mut r Renderer) compose_scroll() ! {
	cols := int(r.cells.size.columns)
	rows := int(r.cells.size.rows)
	h := int(r.size.cell.height)
	w := int(r.size.cell.width)
	if cols == 0 || rows == 0 || h == 0 || w == 0 { return }

	for y in 0 .. rows {
		line := r.cells.bg_cells[y * cols..(y + 1) * cols].clone()
		for _ in 0 .. h { r.cells.bg_cells << line }
	}
	r.uniforms.scroll_backgrounds = true
	r.uniforms.padding_extend = PaddingExtend{}
	for slice in r.terminal_state.scroll_slices {
		mut edge := CellContents{}
		edge.resize(GridSize{ columns: u16(cols), rows: 1 })!
		if row := slice.edge {
			// Shape the incoming row through the normal BiDi, style and glyph path.
			visible := r.cells
			r.cells = edge
			r.rebuild_row(0, &row, none, &terminal.CellSet{}) or {
				r.cells = visible
				return err
			}
			edge = r.cells
			r.cells = visible
			r.uniforms.padding_extend = PaddingExtend{}
		}
		r.cells.scroll_slice(slice, edge, w, h)
	}
}

fn (mut cells CellContents) scroll_slice(slice terminal.ScrollSlice, edge &CellContents, w int, h int) {
	dy := int(math.clamp(math.round(slice.offset), -h, h))
	if dy == 0 { return }
	cols := int(cells.size.columns)
	base := cols * int(cells.size.rows)
	top := slice.y * h
	bottom := top + slice.height * h
	// Copy in scroll order to avoid overwriting source scanlines.
	for i in 0 .. bottom - top {
		y := if dy > 0 { top + i } else { bottom - 1 - i }
		src := y + dy
		for x in slice.x .. slice.x + slice.width {
			dst := base + y * cols + x
			if src >= top && src < bottom {
				cells.bg_cells[dst] = cells.bg_cells[base + src * cols + x]
			} else {
				cells.bg_cells[dst] = edge.bg_cells[x]
			}
		}
	}
	for mut glyphs in cells.fg_rows.lists {
		mut count := 0
		for glyph in glyphs {
			x := int(glyph.grid_pos[0])
			y := int(glyph.grid_pos[1])
			if x >= slice.x && x < slice.x + slice.width && y >= slice.y && y < slice.y + slice.height {
				glyphs[count] = clip_scrolled_glyph(glyph, slice, w, h, dy) or { continue }
			} else {
				glyphs[count] = glyph
			}
			count++
		}
		glyphs.trim(count)
	}
	y := if dy > 0 { slice.y + slice.height - 1 } else { slice.y }
	for glyph in edge.fg_rows.lists[1] {
		x := int(glyph.grid_pos[0])
		if x < slice.x || x >= slice.x + slice.width { continue }
		mut incoming := glyph
		incoming.grid_pos[1] = u16(y)
		// The incoming glyph borrows a visible grid coordinate. Bypass both
		// contrast and cursor overrides tied to the outgoing cell at that coordinate.
		incoming.bools = cell_text_bools(true, true)
		shift := if dy > 0 { dy - h } else { dy + h }
		cells.fg_rows.lists[y + 1] << (clip_scrolled_glyph(incoming, slice, w, h, shift) or { continue })
	}
}

// Crop the atlas rectangle and bearings together. This also clips decorations
// and wide glyphs without requiring a draw pass or scissor per region.
fn clip_scrolled_glyph(glyph CellText, slice terminal.ScrollSlice, w int, h int, dy int) ?CellText {
	mut out := glyph
	x := int(glyph.grid_pos[0]) * w + int(glyph.bearings[0])
	y := (int(glyph.grid_pos[1]) + 1) * h - int(glyph.bearings[1]) - dy
	left := math.max(x, slice.x * w)
	right := math.min(x + int(glyph.glyph_size[0]), (slice.x + slice.width) * w)
	top := math.max(y, slice.y * h)
	bottom := math.min(y + int(glyph.glyph_size[1]), (slice.y + slice.height) * h)
	if left >= right || top >= bottom { return none }
	out.bearings[0] += i16(left - x)
	out.bearings[1] += i16(dy - (top - y))
	out.glyph_pos[0] += u32(left - x)
	out.glyph_pos[1] += u32(top - y)
	out.glyph_size = [u32(right - left), u32(bottom - top)]!
	return out
}
