module renderer

import font
import input

// Premultiplied ARGB, shared by the overlay and software framebuffer.
fn overlay_over(src u32, dst u32) u32 {
	inv := 255 - (src >> 24)
	return src + (((dst >> 24) * inv / 255) << 24) +
		(((dst >> 16 & 255) * inv / 255) << 16) +
		(((dst >> 8 & 255) * inv / 255) << 8) + (dst & 255) * inv / 255
}

// Anchor the popup inside the lower right of the terminal, excluding padding.
// Use the surface's actual font and cell metrics, including high-DPI scaling.
fn (mut ov Overlay) draw_key_hints(hints input.KeyHintSnapshot, mut grid font.SharedGrid, metrics font.Metrics) {
	cw := int(ov.cell_size.width)
	ch := int(ov.cell_size.height)
	if cw <= 0 || ch <= 0 || hints.entries.len == 0 || !hints.visible { return }
	cols := ov.surface.width / cw
	rows := ov.surface.height / ch
	if cols == 0 || rows == 0 { return }
	header := hints.prefix_label != '' || hints.table_name != ''
	mut limit := rows - int(header)
	if hints.entries.len > limit { limit-- }
	if limit > 10 { limit = 10 }
	lines := hints.format_overlay_lines(if limit > 0 { limit } else { 1 })
	start := if lines.len > rows && header { 1 } else { 0 }
	count := if lines.len - start > rows { rows } else { lines.len - start }
	mut width := 0
	for line in lines[start..start + count] {
		if line.len_utf8() > width { width = line.len_utf8() }
	}
	if width > cols { width = cols }
	left := ov.surface.width - width * cw
	top := ov.surface.height - count * ch
	x0 := if left >= cw { left - cw / 2 } else { left }
	y0 := if top >= ch { top - ch / 2 } else { top }
	ov.composite_rect(x0 - cw / 2, y0 - ch / 4, ov.surface.width, ov.surface.height,
		OverlayPixel{ r: 18, g: 23, b: 33, a: 230 })
	if isnil(grid) || isnil(grid.lock) { return }
	for row in 0 .. count {
		for col, cp in lines[start + row].runes() {
			if col >= cols { break }
			if cp <= 32 { continue }
			value := grid.render_codepoint(u32(cp), .regular, .text, font.RenderOptions{
				grid_metrics: metrics
			}) or { continue }
			if !value.has_value || value.render.presentation != .text { continue }
			g := value.render.glyph
			x := x0 + col * cw + int(g.offset_x)
			y := y0 + (row + 1) * ch - int(g.offset_y)
			grid.lock.rlock()
			atlas := &grid.atlas_grayscale
			for dy in 0 .. int(g.height) {
				if y + dy < 0 || y + dy >= ov.surface.height { continue }
				for dx in 0 .. int(g.width) {
					if x + dx < 0 || x + dx >= ov.surface.width { continue }
					alpha := u32(atlas.data[(int(g.atlas_y) + dy) * int(atlas.size) + int(g.atlas_x) + dx])
					idx := (y + dy) * ov.surface.width + x + dx
					ov.surface.pixels[idx] = overlay_over(alpha * 0x01010101, ov.surface.pixels[idx])
				}
			}
			grid.lock.runlock()
		}
	}
}
