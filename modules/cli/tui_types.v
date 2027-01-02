module cli

import encoding.base64
import encoding.utf8
import strings
import term
import term.ui as termui
import unicode

pub struct TuiRgb {
pub:
	r u8
	g u8
	b u8
}

pub fn (a TuiRgb) eql(b TuiRgb) bool {
	return a.r == b.r && a.g == b.g && a.b == b.b
}

pub enum TuiUnderline as u8 {
	none_
	single
	double_
	curly
	dotted
	dashed
}

pub struct TuiStyle {
pub:
	fg       ?TuiRgb
	bg       ?TuiRgb
	fg_index ?u8
	bold     bool
	italic   bool
	ul_style TuiUnderline = .none_
}

pub fn (a TuiStyle) eql(b TuiStyle) bool {
	if a.bold != b.bold || a.italic != b.italic || a.ul_style != b.ul_style {
		return false
	}
	if a.fg_index != b.fg_index {
		return false
	}
	afg := a.fg
	bfg := b.fg
	if afg == none && bfg != none {
		return false
	}
	if afg != none && bfg == none {
		return false
	}
	if af := afg {
		if bf := bfg {
			if !af.eql(bf) {
				return false
			}
		}
	}
	abg := a.bg
	bbg := b.bg
	if abg == none && bbg != none {
		return false
	}
	if abg != none && bbg == none {
		return false
	}
	if ab := abg {
		if bb := bbg {
			if !ab.eql(bb) {
				return false
			}
		}
	}
	return true
}

pub struct TuiCell {
pub mut:
	text     string = ' '
	width    u8     = 1
	style    TuiStyle
	link_uri string
}

pub struct TuiSegment {
pub:
	text     string
	style    TuiStyle
	link_uri string
}

pub struct TuiWinsize {
pub:
	cols u16
	rows u16
}

pub fn tui_terminal_size() TuiWinsize {
	cols, rows := term.get_terminal_size()
	return TuiWinsize{
		cols: u16(if cols > 0 { cols } else { 80 })
		rows: u16(if rows > 0 { rows } else { 24 })
	}
}

pub enum TuiColorScheme as u8 {
	light
	dark
}

pub enum TuiKeyKind as u8 {
	char_
	escape
	enter
	backspace
	tab
	up
	down
	left
	right
	home
	end
	page_up
	page_down
	f1
	unknown
}

pub struct TuiKey {
pub:
	kind  TuiKeyKind = .unknown
	ch    rune
	text  string
	ctrl  bool
	shift bool
	alt   bool
}

pub fn (k TuiKey) is_char(expected rune, ctrl bool, shift bool, alt bool) bool {
	return k.kind == .char_ && k.ch == expected && k.ctrl == ctrl && k.shift == shift
		&& k.alt == alt
}

pub fn (k TuiKey) is_kind(expected TuiKeyKind) bool {
	return k.kind == expected && !k.ctrl && !k.shift && !k.alt
}

pub fn TuiKey.from_term_event(ev &termui.Event) TuiKey {
	mut ctrl := ev.modifiers.has(.ctrl)
	mut shift := ev.modifiers.has(.shift)
	alt := ev.modifiers.has(.alt)

	// Normalize common control bytes emitted by Unix/Windows terminals.
	if ev.ascii == 0x03 {
		return TuiKey{
			kind: .char_
			ch:   `c`
			ctrl: true
			alt:  alt
		}
	}
	if ev.ascii == 0x08 && !ctrl {
		if ev.code == .backspace {
			return TuiKey{
				kind: .backspace
				alt:  alt
			}
		}
		return TuiKey{
			kind: .char_
			ch:   `h`
			ctrl: true
			alt:  alt
		}
	}
	if ev.ascii == 0x18 {
		return TuiKey{
			kind: .char_
			ch:   `x`
			ctrl: true
			alt:  alt
		}
	}
	if ev.ascii == 0x1f {
		return TuiKey{
			kind: .char_
			ch:   `/`
			ctrl: true
			alt:  alt
		}
	}

	match ev.code {
		.escape {
			return TuiKey{
				kind:  .escape
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.enter {
			return TuiKey{
				kind:  .enter
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.backspace {
			return TuiKey{
				kind:  .backspace
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.tab {
			return TuiKey{
				kind:  .tab
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.up {
			return TuiKey{
				kind:  .up
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.down {
			return TuiKey{
				kind:  .down
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.left {
			return TuiKey{
				kind:  .left
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.right {
			return TuiKey{
				kind:  .right
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.home {
			return TuiKey{
				kind:  .home
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.end {
			return TuiKey{
				kind:  .end
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.page_up {
			return TuiKey{
				kind:  .page_up
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.page_down {
			return TuiKey{
				kind:  .page_down
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		.f1 {
			return TuiKey{
				kind:  .f1
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		else {}
	}

	if ev.utf8.len > 0 {
		r := ev.utf8.runes()[0]
		if r >= `A` && r <= `Z` {
			shift = true
			return TuiKey{
				kind:  .char_
				ch:    rune(u32(r) + 32)
				text:  ev.utf8
				ctrl:  ctrl
				shift: shift
				alt:   alt
			}
		}
		return TuiKey{
			kind:  .char_
			ch:    r
			text:  ev.utf8
			ctrl:  ctrl
			shift: shift
			alt:   alt
		}
	}

	if ev.ascii >= 0x20 && ev.ascii <= 0x7e {
		mut ch := ev.ascii
		if ch >= `A` && ch <= `Z` {
			shift = true
			ch += 32
		}
		return TuiKey{
			kind:  .char_
			ch:    rune(ch)
			text:  [ev.ascii].bytestr()
			ctrl:  ctrl
			shift: shift
			alt:   alt
		}
	}

	if ctrl && int(ev.code) >= int(termui.KeyCode.a) && int(ev.code) <= int(termui.KeyCode.z) {
		return TuiKey{
			kind:  .char_
			ch:    rune(int(ev.code))
			ctrl:  true
			shift: shift
			alt:   alt
		}
	}

	return TuiKey{
		kind: .unknown
	}
}

pub enum TuiMouseButton as u8 {
	none_
	left
	middle
	right
	wheel_up
	wheel_down
}

pub enum TuiMouseType as u8 {
	press
	release
	motion
}

pub struct TuiMouse {
pub:
	button TuiMouseButton = .none_
	typ    TuiMouseType   = .motion
	col    u16
	row    u16
}

pub fn TuiMouse.from_term_event(ev &termui.Event) ?TuiMouse {
	col := u16(if ev.x > 0 { ev.x - 1 } else { 0 })
	row := u16(if ev.y > 0 { ev.y - 1 } else { 0 })
	return match ev.typ {
		.mouse_scroll {
			btn := if ev.direction == .up {
				TuiMouseButton.wheel_up
			} else {
				TuiMouseButton.wheel_down
			}
			TuiMouse{
				button: btn
				typ:    .press
				col:    col
				row:    row
			}
		}
		.mouse_up {
			btn := match ev.button {
				.left { TuiMouseButton.left }
				.middle { TuiMouseButton.middle }
				.right { TuiMouseButton.right }
				else { TuiMouseButton.none_ }
			}
			TuiMouse{
				button: btn
				typ:    .release
				col:    col
				row:    row
			}
		}
		.mouse_down {
			btn := match ev.button {
				.left { TuiMouseButton.left }
				.middle { TuiMouseButton.middle }
				.right { TuiMouseButton.right }
				else { TuiMouseButton.none_ }
			}
			TuiMouse{
				button: btn
				typ:    .press
				col:    col
				row:    row
			}
		}
		.mouse_move, .mouse_drag {
			TuiMouse{
				button: .none_
				typ:    .motion
				col:    col
				row:    row
			}
		}
		else {
			none
		}
	}
}

pub struct TuiTextInput {
mut:
	buf []rune
}

pub fn TuiTextInput.new() TuiTextInput {
	return TuiTextInput{
		buf: []rune{}
	}
}

pub fn (mut self TuiTextInput) deinit() {
	self.buf.clear()
}

pub fn (self &TuiTextInput) get_text() string {
	return self.buf.string()
}

pub fn (mut self TuiTextInput) clear_retaining_capacity() {
	self.buf.clear()
}

pub fn (mut self TuiTextInput) insert_slice_at_cursor(s string) {
	self.buf << s.runes()
}

pub fn (mut self TuiTextInput) update(key TuiKey) {
	if key.kind == .backspace {
		if self.buf.len > 0 {
			self.buf.delete_last()
		}
		return
	}
	if key.ctrl || key.alt {
		return
	}
	if key.kind == .char_ {
		if key.text.len > 0 {
			self.buf << key.text.runes()
		} else if key.ch >= 0x20 {
			self.buf << key.ch
		}
	}
}

pub fn clipboard_copy_sequence(text string) string {
	return '\x1b]52;c;${base64.encode_str(text)}\x07'
}

struct TuiGrapheme {
	text  string
	width int
}

fn is_grapheme_extend(cp u32) bool {
	if cp == 0x200d || (cp >= 0xfe00 && cp <= 0xfe0f) || (cp >= 0x1f3fb && cp <= 0x1f3ff) {
		return true
	}
	return cp >= 0x0300 && cp <= 0x036f
}

fn utf8_seq_len(b u8) int {
	if b < 0x80 {
		return 1
	}
	if b < 0xe0 {
		return 2
	}
	if b < 0xf0 {
		return 3
	}
	return 4
}

fn split_tui_graphemes(text string) []TuiGrapheme {
	if text.len == 0 {
		return []TuiGrapheme{}
	}
	mut out := []TuiGrapheme{}
	mut i := 0
	for i < text.len {
		start := i
		cp := u32(utf8.get_rune(text, i))
		mut step := utf8_seq_len(text[i])
		if i + step > text.len {
			step = text.len - i
		}
		i += step
		mut w := int(unicode.get(cp).width())
		if w < 0 {
			w = 1
		}
		mut zwj_next := false
		for i < text.len {
			next_cp := u32(utf8.get_rune(text, i))
			mut next_step := utf8_seq_len(text[i])
			if i + next_step > text.len {
				next_step = text.len - i
			}
			if zwj_next {
				zwj_next = false
				i += next_step
				continue
			}
			if next_cp == 0x200d {
				zwj_next = true
				i += next_step
				continue
			}
			if is_grapheme_extend(next_cp) || unicode.get(next_cp).width() == 0 {
				if next_cp == 0xfe0f && w < 2 {
					w = 2
				}
				i += next_step
				continue
			}
			break
		}
		out << TuiGrapheme{
			text:  text[start..i]
			width: if w == 0 { 1 } else { w }
		}
	}
	return out
}

pub struct TuiScreen {
pub mut:
	width      u16
	height     u16
	cells      []TuiCell
	cursor_vis bool
	cursor_row u16
	cursor_col u16
}

pub fn TuiScreen.new(ws TuiWinsize) TuiScreen {
	total := int(ws.cols) * int(ws.rows)
	return TuiScreen{
		width:  ws.cols
		height: ws.rows
		cells:  []TuiCell{len: total}
	}
}

pub fn (mut s TuiScreen) resize(ws TuiWinsize) {
	if s.width == ws.cols && s.height == ws.rows {
		return
	}
	s.width = ws.cols
	s.height = ws.rows
	s.cells = []TuiCell{len: int(ws.cols) * int(ws.rows)}
}

pub fn (mut s TuiScreen) clear() {
	for i in 0 .. s.cells.len {
		s.cells[i] = TuiCell{}
	}
	s.cursor_vis = false
	s.cursor_row = 0
	s.cursor_col = 0
}

pub fn (mut s TuiScreen) deinit() {
	s.cells.clear()
}

pub fn (mut s TuiScreen) write_cell(col u16, row u16, cell TuiCell) {
	if col >= s.width || row >= s.height {
		return
	}
	idx := int(row) * int(s.width) + int(col)
	s.cells[idx] = cell
}

pub fn (s &TuiScreen) read_cell(col u16, row u16) ?TuiCell {
	if col >= s.width || row >= s.height {
		return none
	}
	idx := int(row) * int(s.width) + int(col)
	return s.cells[idx]
}

pub fn (mut s TuiScreen) fill_rect(x int, y int, w int, h int, cell TuiCell) {
	if w <= 0 || h <= 0 {
		return
	}
	x0 := if x < 0 { 0 } else { x }
	y0 := if y < 0 { 0 } else { y }
	x1 := min_int(x + w, int(s.width))
	y1 := min_int(y + h, int(s.height))
	for row := y0; row < y1; row++ {
		base := row * int(s.width)
		for col := x0; col < x1; col++ {
			s.cells[base + col] = cell
		}
	}
}

pub fn (mut s TuiScreen) print_text(x int, y int, max_x int, max_y int, text string, style TuiStyle, link_uri string) {
	if y < 0 || y >= max_y || y >= int(s.height) || x >= max_x || x >= int(s.width) {
		return
	}
	mut col := x
	for g in split_tui_graphemes(text) {
		if col < 0 {
			col += g.width
			continue
		}
		if col + g.width > max_x || col + g.width > int(s.width) {
			break
		}
		s.write_cell(u16(col), u16(y), TuiCell{
			text:     g.text
			width:    u8(g.width)
			style:    style
			link_uri: link_uri
		})
		if g.width > 1 {
			for k in 1 .. g.width {
				s.write_cell(u16(col + k), u16(y), TuiCell{
					text:     ''
					width:    0
					style:    style
					link_uri: link_uri
				})
			}
		}
		col += g.width
	}
}

pub fn (mut s TuiScreen) print_segments_wrapped(min_x int, start_x int, start_y int, max_x int, max_y int, segments []TuiSegment) {
	if min_x >= max_x || start_y < 0 || start_y >= max_y || start_y >= int(s.height) {
		return
	}
	mut col := start_x
	mut row := start_y
	for seg in segments {
		for g in split_tui_graphemes(seg.text) {
			if col + g.width > max_x || col + g.width > int(s.width) {
				row++
				col = min_x
			}
			if row >= max_y || row >= int(s.height) {
				return
			}
			if col >= 0 && col + g.width <= max_x && col + g.width <= int(s.width) {
				s.write_cell(u16(col), u16(row), TuiCell{
					text:     g.text
					width:    u8(g.width)
					style:    seg.style
					link_uri: seg.link_uri
				})
				if g.width > 1 {
					for k in 1 .. g.width {
						s.write_cell(u16(col + k), u16(row), TuiCell{
							text:     ''
							width:    0
							style:    seg.style
							link_uri: seg.link_uri
						})
					}
				}
			}
			col += g.width
		}
	}
}

pub fn (mut s TuiScreen) draw_box(x int, y int, w int, h int, style TuiStyle) {
	if w < 2 || h < 2 {
		return
	}
	s.write_cell(u16(x), u16(y), TuiCell{ text: '┌', style: style })
	s.write_cell(u16(x + w - 1), u16(y), TuiCell{ text: '┐', style: style })
	s.write_cell(u16(x), u16(y + h - 1), TuiCell{ text: '└', style: style })
	s.write_cell(u16(x + w - 1), u16(y + h - 1), TuiCell{ text: '┘', style: style })
	for col in x + 1 .. x + w - 1 {
		s.write_cell(u16(col), u16(y), TuiCell{ text: '─', style: style })
		s.write_cell(u16(col), u16(y + h - 1), TuiCell{ text: '─', style: style })
	}
	for row in y + 1 .. y + h - 1 {
		s.write_cell(u16(x), u16(row), TuiCell{ text: '│', style: style })
		s.write_cell(u16(x + w - 1), u16(row), TuiCell{ text: '│', style: style })
	}
}

pub fn (s &TuiScreen) row_text(row u16) string {
	if row >= s.height {
		return ''
	}
	mut out := strings.new_builder(int(s.width) * 2)
	base := int(row) * int(s.width)
	for col in 0 .. int(s.width) {
		out.write_string(s.cells[base + col].text)
	}
	return out.str()
}

fn write_sgr_style(mut sb strings.Builder, style TuiStyle) {
	sb.write_string('\x1b[0')
	if style.bold {
		sb.write_string(';1')
	}
	if style.italic {
		sb.write_string(';3')
	}
	match style.ul_style {
		.none_ {}
		.single { sb.write_string(';4') }
		.double_ { sb.write_string(';4:2') }
		.curly { sb.write_string(';4:3') }
		.dotted { sb.write_string(';4:4') }
		.dashed { sb.write_string(';4:5') }
	}
	if fg := style.fg {
		sb.write_string(';38;2;${int(fg.r)};${int(fg.g)};${int(fg.b)}')
	} else if idx := style.fg_index {
		sb.write_string(';38;5;${int(idx)}')
	}
	if bg := style.bg {
		sb.write_string(';48;2;${int(bg.r)};${int(bg.g)};${int(bg.b)}')
	}
	sb.write_u8(`m`)
}

pub fn (s &TuiScreen) render_to_ansi() string {
	mut sb := strings.new_builder(int(s.width) * int(s.height) * 3)
	sb.write_string('\x1b[?25l')
	mut has_style := false
	mut last_style := TuiStyle{}
	mut last_link := ''
	for row in 0 .. int(s.height) {
		sb.write_string('\x1b[${row + 1};1H')
		base := row * int(s.width)
		for col in 0 .. int(s.width) {
			cell := s.cells[base + col]
			if cell.width == 0 {
				continue
			}
			if !has_style || !last_style.eql(cell.style) {
				write_sgr_style(mut sb, cell.style)
				last_style = cell.style
				has_style = true
			}
			if cell.link_uri != last_link {
				if cell.link_uri.len > 0 {
					sb.write_string('\x1b]8;;${cell.link_uri}\x07')
				} else {
					sb.write_string('\x1b]8;;\x07')
				}
				last_link = cell.link_uri
			}
			if cell.text.len == 0 {
				sb.write_u8(` `)
			} else {
				sb.write_string(cell.text)
			}
		}
	}
	if last_link.len > 0 {
		sb.write_string('\x1b]8;;\x07')
	}
	sb.write_string('\x1b[0m')
	if s.cursor_vis {
		sb.write_string('\x1b[${int(s.cursor_row) + 1};${int(s.cursor_col) + 1}H\x1b[?25h')
	}
	return sb.str()
}

pub fn (s &TuiScreen) render(mut ctx termui.Context) {
	ctx.write(s.render_to_ansi())
	ctx.flush()
}
