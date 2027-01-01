module renderer

import terminal

pub struct KeyboardLabel {
pub:
	x    int
	y    int
	text string
}

// Overlay coordinates are relative to the frozen viewport. Use the absolute
// row number so eviction can never leave the renderer holding a stale pin.
pub struct KeyboardOverlay {
pub mut:
	active    bool
	list_id   u64
	top       u64
	cols      int
	rows      int
	cursor    ?terminal.ViewportPoint
	labels    []KeyboardLabel
	selection map[int][2]u16
}

pub fn (o &KeyboardOverlay) valid(t &terminal.Terminal) bool {
	p := &t.screens.active.pages
	return p.list_id == o.list_id && int(p.cols) == o.cols && int(p.rows) == o.rows
		&& o.top >= p.row_base && o.top + u64(o.rows) <= p.row_base + u64(p.total_rows)
}

fn (o &KeyboardOverlay) freeze(mut t terminal.Terminal) {
	if !o.valid(t) { return }
	mut p := &t.screens.active.pages
	offset := uint(o.top - p.row_base)
	if p.scrollbar().offset != offset {
		p.scroll(terminal.PageScrollRow{ n: offset })
	}
	// A previous frame may have left labels in the render cache.
	t.screens.active.dirty.set_selection(true)
}

// Decorate the copied render cells before shaping, shared by GPU and wl_shm.
// Never write labels or selection state into the PTY's screen.
fn (o &KeyboardOverlay) paint(mut frame terminal.RenderState, t &terminal.Terminal) {
	if !o.valid(t) { return }
	frame.cursor.visible = o.cursor != none
	frame.cursor.viewport = o.cursor
	if cursor := o.cursor {
		frame.cursor.cell = frame.row_data[cursor.y].cells[cursor.x].raw
		frame.cursor.visual_style = .block_hollow
		frame.cursor.blinking = false
		frame.cursor.password_input = false
		frame.colors.cursor = terminal.RGB{ r: 255, g: 214, b: 70 }
	}
	frame.dirty = .full
	for y, mut row in frame.row_data {
		row.dirty = true
		row.selection = none
		if span := o.selection[y] { row.selection = span }
	}
	for label in o.labels {
		if label.y < 0 || label.y >= frame.row_data.len { continue }
		mut row := &frame.row_data[label.y]
		mut x := label.x
		for cp in label.text.runes() {
			if x < 0 || x >= row.cells.len { break }
			mut raw := terminal.CellData.init(u32(cp))
			raw.style_id = 1
			row.cells[x] = terminal.RenderCell{
				raw:   raw
				style: terminal.CellStyle{
					fg_color: terminal.StyleColorRgb{ rgb: terminal.RGB{ r: 15, g: 20, b: 28 } }
					bg_color: terminal.StyleColorRgb{ rgb: terminal.RGB{ r: 255, g: 214, b: 70 } }
				}
			}
			x++
		}
	}
}
