module core

import strings
import terminal
import renderer as rendererpkg

// Keep one byte offset per actual glyph, with its terminal column. A wide
// glyph and its combining marks remain a single navigation and yank unit.
struct GridLine {
mut:
	text    string
	width   int
	offsets []int
	cols    []int
	wrap    bool
	prompt  bool
}

fn grid_line(p &terminal.PageList, y int) GridLine {
	pin := p.pin(terminal.Point.new(.screen, terminal.Coordinate{ y: u32(y) })) or { return GridLine{} }
	header := pin.row_data().header
	mut line := GridLine{ wrap: header.wrap, prompt: header.semantic_prompt == .prompt }
	mut b := strings.new_builder(int(p.cols))
	cells := pin.cells(.all)
	mut end := cells.len
	if !line.wrap {
		for end > 0 && !cells[end - 1].has_text() { end-- }
	}
	for x, cell in cells[..end] {
		if cell.wide in [.spacer_head, .spacer_tail] { continue }
		line.offsets << b.len
		line.cols << x
		line.width = x + cell.grid_width()
		if cell.has_text() { b.write_rune(rune(cell.codepoint())) } else { b.write_u8(32) }
		if cell.has_grapheme() {
			if extra := pin.grapheme(&cells[x]) {
				for cp in extra { b.write_rune(rune(cp)) }
			}
		}
	}
	line.text = b.str()
	return line
}

fn (l GridLine) index_at(x int) int {
	mut i := l.cols.len - 1
	for i > 0 && l.cols[i] > x { i-- }
	return i
}

fn (l GridLine) column(i int) int {
	if l.cols.len == 0 { return 0 }
	return l.cols[clamp_int(i, 0, l.cols.len - 1)]
}

fn (l GridLine) offset(i int) int {
	return if i >= l.offsets.len {
		l.text.len
	} else if i < 0 {
		0
	} else {
		l.offsets[i]
	}
}

fn clamp_int(v int, lo int, hi int) int {
	return if v < lo {
		lo
	} else if v > hi {
		hi
	} else {
		v
	}
}

enum ViSelectionMode {
	none
	char
	line
	block
}

struct ViCursor {
mut:
	active     bool
	row        int
	col        int
	top        int
	base       u64
	anchor_row int
	anchor_col int
	sel_mode   ViSelectionMode
	pending_g  bool
	query      string
	backward   bool
	search     string
}

fn (mut v ViCursor) enter(mut p terminal.PageList, cursor terminal.Pin) {
	bar := p.scrollbar()
	v = ViCursor{ active: true, top: int(bar.offset), row: int(bar.offset), base: p.row_base }
	if pt := p.point_from_pin(.viewport, cursor) {
		v.row += int(pt.coord().y)
		v.col = int(pt.coord().x)
	}
	v.normalize(p)
}

fn (mut v ViCursor) normalize(p &terminal.PageList) {
	v.row = clamp_int(v.row, 0, int(p.total_rows) - 1)
	l := grid_line(p, v.row)
	v.col = l.column(l.index_at(v.col))
	v.top = clamp_int(v.top, v.row - int(p.rows) + 1, v.row)
	v.top = clamp_int(v.top, 0, int(p.total_rows) - int(p.rows))
}

fn (mut v ViCursor) reconcile(p &terminal.PageList) {
	// Rows before row_base have been evicted. Drop a pruned selection
	// rather than silently yanking unrelated replacement content.
	removed := int(p.row_base - v.base)
	v.base = p.row_base
	v.top -= removed
	v.row -= removed
	v.anchor_row -= removed
	if v.row < 0 || v.anchor_row < 0 || v.anchor_row >= int(p.total_rows) { v.sel_mode = .none }
	v.normalize(p)
}

fn (v ViCursor) mode_badge() string {
	if v.search != '' { return v.search }
	return match v.sel_mode {
		.none { '-- COPY --' }
		.char { '-- VISUAL --' }
		.line { '-- V-LINE --' }
		.block { '-- V-BLOCK --' }
	}
}

fn (mut v ViCursor) toggle_selection(mode ViSelectionMode) {
	if v.sel_mode == mode {
		v.sel_mode = .none
		return
	}
	if v.sel_mode == .none {
		v.anchor_row = v.row
		v.anchor_col = v.col
	}
	v.sel_mode = mode
}

fn (v ViCursor) span(y int, width int) ?[2]u16 {
	if v.sel_mode == .none { return none }
	mut a, mut b := v.anchor_row, v.row
	mut x, mut z := v.anchor_col, v.col
	if a > b || (a == b && x > z) {
		a, b = b, a
		x, z = z, x
	}
	if y < a || y > b { return none }
	if v.sel_mode == .block {
		if x > z { x, z = z, x }
	} else {
		if y != a || v.sel_mode == .line { x = 0 }
		if y != b || v.sel_mode == .line { z = width - 1 }
	}
	return [u16(x), u16(z)]!
}

fn (v ViCursor) selected_text(p &terminal.PageList) string {
	if v.sel_mode == .none { return '' }
	mut b := strings.new_builder(128)
	mut a, mut z := v.anchor_row, v.row
	if a > z { a, z = z, a }
	for y in a .. z + 1 {
		span := v.span(y, int(p.cols)) or { continue }
		l := grid_line(p, y)
		if int(span[0]) < l.width {
			b.write_string(l.text[l.offset(l.index_at(int(span[0])))..l.offset(l.index_at(int(span[1])) + 1)])
		}
		if y < z && (!l.wrap || v.sel_mode == .block) { b.write_u8(10) }
	}
	return b.str()
}

fn (v ViCursor) decorate(mut o rendererpkg.KeyboardOverlay, p &terminal.PageList) {
	o.top = p.row_base + u64(v.top)
	for y in 0 .. o.rows {
		if s := v.span(y + v.top, o.cols) { o.selection[y] = s }
	}
	y := v.row - v.top
	o.cursor = terminal.ViewportPoint{ x: u16(v.col), y: u16(y) }
	if o.rows == 1 { return }
	badge := v.mode_badge()
	o.labels << rendererpkg.KeyboardLabel{
		x:    clamp_int(o.cols - badge.len, 0, o.cols)
		y:    if y == o.rows - 1 {
			0
		} else {
			o.rows - 1
		}
		text: badge
	}
}

fn (l GridLine) word_class(i int, big bool) int {
	if i < 0 || i >= l.cols.len { return 0 }
	c := l.text[l.offsets[i]]
	if c in [32, 9] { return 0 }
	if big || c >= 128 || c.is_alnum() || c == 95 { return 1 }
	return 2
}

fn (mut v ViCursor) word(p &terminal.PageList, key string) {
	big := key == key.to_upper()
	back := key in ['b', 'B']
	end := key in ['e', 'E']
	step := if back { -1 } else { 1 }
	mut l := grid_line(p, v.row)
	mut i := l.index_at(v.col)
	mut prev := l.word_class(i, big)
	mut started := false
	for {
		i += step
		if i < 0 || i >= l.cols.len {
			if v.row + step < 0 || v.row + step >= int(p.total_rows) { break }
			wrap := l.wrap
			next := grid_line(p, v.row + step)
			if !(if back { next.wrap } else { wrap }) {
				if started && (back || end) { break }
				prev = 0
			}
			v.row += step
			l = next
			i = if back { l.cols.len - 1 } else { 0 }
		}
		class := l.word_class(i, big)
		if started && (back || end) && class != prev {
			if i - step < 0 || i - step >= l.cols.len { v.row -= step }
			break
		}
		v.col = l.column(i)
		if class != 0 {
			if !back && !end && class != prev { break }
			started = true
		}
		prev = class
	}
}

fn match_wrapped(p &terminal.PageList, y int, l GridLine, i int, query string) bool {
	mut tail := l.text[l.offsets[i]..]
	mut rest := query
	mut wrap := l.wrap
	for row := y + 1; tail.len < rest.len; row++ {
		if !wrap || row >= int(p.total_rows) || !rest.starts_with(tail) { return false }
		rest = rest[tail.len..]
		next := grid_line(p, row)
		tail = next.text
		wrap = next.wrap
	}
	return tail.starts_with(rest)
}

fn (mut v ViCursor) jump_search(p &terminal.PageList, back bool) {
	if v.query == '' { return }
	n := int(p.total_rows)
	for d in 0 .. n + 1 {
		y := (v.row + (if back { -d } else { d }) + n) % n
		l := grid_line(p, y)
		for k in 0 .. l.cols.len {
			i := if back { l.cols.len - 1 - k } else { k }
			if d == 0 && (if back { l.cols[i] >= v.col } else { l.cols[i] <= v.col }) { continue }
			if l.text[l.offsets[i]] != v.query[0] { continue }
			if match_wrapped(p, y, l, i, v.query) {
				v.row = y
				v.col = l.cols[i]
				return
			}
		}
	}
}

fn (mut v ViCursor) handle_key(key string, ctrl bool, p &terminal.PageList) string {
	defer { v.normalize(p) }
	if v.search != '' {
		match key {
			'esc' { v.search = '' }
			'enter' {
				v.backward = v.search[0] == 63
				if v.search.len > 1 { v.query = v.search[1..] }
				v.search = ''
				v.jump_search(p, v.backward)
			}
			'backspace' {
				r := v.search.runes()
				v.search = r[..r.len - 1].string()
			}
			else {
				if !ctrl { v.search += key }
			}
		}
		return ''
	}
	gg := v.pending_g && key == 'g' && !ctrl
	v.pending_g = false
	height := int(p.rows)
	if ctrl {
		half := if height > 1 { height / 2 } else { 1 }
		delta := match key {
			'u' { -half }
			'd' { half }
			'b' { -height }
			'f' { height }
			'v' {
				v.toggle_selection(.block)
				0
			}
			else { 0 }
		}
		v.row += delta
		v.top += delta
		return ''
	}
	l := grid_line(p, v.row)
	match key {
		'esc', 'q', 'enter' { v.active = false }
		'h' { v.col = l.column(l.index_at(v.col) - 1) }
		'l' { v.col = l.column(l.index_at(v.col) + 1) }
		'j' { v.row++ }
		'k' { v.row-- }
		'0' { v.col = 0 }
		'^' {
			v.col = 0
			for i, x in l.cols {
				if l.word_class(i, true) != 0 {
					v.col = x
					break
				}
			}
		}
		'$' { v.col = l.column(l.cols.len - 1) }
		'g' {
			if gg {
				v.row = 0
				v.col = 0
			} else {
				v.pending_g = true
			}
		}
		'G' {
			v.row = int(p.total_rows) - 1
			v.col = 0
		}
		'H' { v.row = v.top }
		'M' { v.row = v.top + height / 2 }
		'L' { v.row = v.top + height - 1 }
		'w', 'W', 'b', 'B', 'e', 'E' { v.word(p, key) }
		'[', ']' {
			step := if key == '[' { -1 } else { 1 }
			for y := v.row + step; y >= 0 && y < int(p.total_rows); y += step {
				if grid_line(p, y).prompt {
					v.row = y
					v.col = 0
					break
				}
			}
		}
		'v' { v.toggle_selection(.char) }
		'V' { v.toggle_selection(.line) }
		'y' {
			text := v.selected_text(p)
			v.sel_mode = .none
			return text
		}
		'/', '?' { v.search = key }
		'n', 'N' { v.jump_search(p, v.backward != (key == 'N')) }
		else {}
	}
	return ''
}
