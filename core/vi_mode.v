module core

import strings

// ViSelectionMode identifies the active selection shape in Vi copy-mode.
pub enum ViSelectionMode as u8 {
	none
	char
	line
	block
}

// ViKeyAction describes any side effect requested by a Vi copy-mode keypress.
pub enum ViKeyAction as u8 {
	none
	moved
	yank
	exit
}

pub struct ViKeyResult {
pub:
	action ViKeyAction
	yanked string
}

// ViCursor holds the decoupled modal copy-mode cursor and selection anchor.
pub struct ViCursor {
pub mut:
	active          bool
	row             int
	col             int
	anchor_row      int
	anchor_col      int
	sel_mode        ViSelectionMode = .none
	pending_g       bool
	search_query    string
	search_backward bool
}

pub fn (mut self ViCursor) enter(row int, col int) {
	self.active = true
	self.row = row
	self.col = col
	self.anchor_row = row
	self.anchor_col = col
	self.sel_mode = .none
	self.pending_g = false
}

pub fn (mut self ViCursor) exit() {
	self.active = false
	self.sel_mode = .none
	self.pending_g = false
}

// mode_badge returns the subtle mode label rendered in copy-mode UI.
pub fn (self &ViCursor) mode_badge() string {
	if !self.active {
		return ''
	}
	return match self.sel_mode {
		.none { '-- COPY --' }
		.char { '-- VISUAL --' }
		.line { '-- V-LINE --' }
		.block { '-- V-BLOCK --' }
	}
}

fn is_vi_word_char(b u8, big_word bool) bool {
	if big_word {
		return b != ` ` && b != `\t`
	}
	return (b >= `a` && b <= `z`) || (b >= `A` && b <= `Z`) || (b >= `0` && b <= `9`) || b == `_`
}

fn clamp_int(v int, lo int, hi int) int {
	if hi < lo {
		return lo
	}
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

// selected_text extracts the active char/line/block selection from lines.
pub fn (self &ViCursor) selected_text(lines []string) string {
	if !self.active || lines.len == 0 || self.sel_mode == .none {
		return ''
	}
	mut r0 := clamp_int(self.anchor_row, 0, lines.len - 1)
	mut c0 := self.anchor_col
	mut r1 := clamp_int(self.row, 0, lines.len - 1)
	mut c1 := self.col
	if r0 > r1 || (r0 == r1 && c0 > c1) {
		r0, r1 = r1, r0
		c0, c1 = c1, c0
	}

	mut sb := strings.new_builder(128)
	match self.sel_mode {
		.none {
			return ''
		}
		.line {
			for r in r0 .. r1 + 1 {
				if r > r0 {
					sb.write_u8(`\n`)
				}
				sb.write_string(lines[r])
			}
		}
		.block {
			lo_c := if self.anchor_col < self.col { self.anchor_col } else { self.col }
			hi_c := if self.anchor_col > self.col { self.anchor_col } else { self.col }
			for r in r0 .. r1 + 1 {
				if r > r0 {
					sb.write_u8(`\n`)
				}
				line := lines[r]
				if lo_c < line.len {
					end := if hi_c + 1 < line.len { hi_c + 1 } else { line.len }
					sb.write_string(line[lo_c..end])
				}
			}
		}
		.char {
			for r in r0 .. r1 + 1 {
				if r > r0 {
					sb.write_u8(`\n`)
				}
				line := lines[r]
				start := if r == r0 { clamp_int(c0, 0, line.len) } else { 0 }
				end := if r == r1 { clamp_int(c1 + 1, start, line.len) } else { line.len }
				if start < end {
					sb.write_string(line[start..end])
				}
			}
		}
	}
	return sb.str()
}

// handle_key applies a Vi copy-mode motion/selection/yank command over lines.
pub fn (mut self ViCursor) handle_key(key u8, ctrl bool, lines []string, viewport_rows int) ViKeyResult {
	if !self.active || lines.len == 0 {
		return ViKeyResult{ action: .exit }
	}
	max_row := lines.len - 1
	half_page := if viewport_rows > 1 { viewport_rows / 2 } else { 1 }
	full_page := if viewport_rows > 0 { viewport_rows } else { 1 }

	if self.pending_g {
		self.pending_g = false
		if key == `g` {
			self.row = 0
			self.col = 0
			return ViKeyResult{ action: .moved }
		}
	}

	if ctrl {
		match key {
			`u` {
				self.row = clamp_int(self.row - half_page, 0, max_row)
				return ViKeyResult{ action: .moved }
			}
			`d` {
				self.row = clamp_int(self.row + half_page, 0, max_row)
				return ViKeyResult{ action: .moved }
			}
			`b` {
				self.row = clamp_int(self.row - full_page, 0, max_row)
				return ViKeyResult{ action: .moved }
			}
			`f` {
				self.row = clamp_int(self.row + full_page, 0, max_row)
				return ViKeyResult{ action: .moved }
			}
			`v` {
				self.toggle_selection(.block)
				return ViKeyResult{ action: .moved }
			}
			else {
				return ViKeyResult{ action: .none }
			}
		}
	}

	line := lines[clamp_int(self.row, 0, max_row)]
	max_col := if line.len > 0 { line.len - 1 } else { 0 }
	match key {
		0x1B, `q` {
			self.exit()
			return ViKeyResult{ action: .exit }
		}
		`h` {
			self.col = clamp_int(self.col - 1, 0, max_col)
		}
		`l` {
			self.col = clamp_int(self.col + 1, 0, max_col)
		}
		`j` {
			self.row = clamp_int(self.row + 1, 0, max_row)
		}
		`k` {
			self.row = clamp_int(self.row - 1, 0, max_row)
		}
		`0` {
			self.col = 0
		}
		`^` {
			mut c := 0
			for c < line.len && (line[c] == ` ` || line[c] == `\t`) {
				c++
			}
			self.col = if c < line.len { c } else { 0 }
		}
		`$` {
			self.col = max_col
		}
		`g` {
			self.pending_g = true
			return ViKeyResult{ action: .none }
		}
		`G` {
			self.row = max_row
			self.col = 0
		}
		`H` {
			self.row = clamp_int(max_row - full_page + 1, 0, max_row)
		}
		`M` {
			top := clamp_int(max_row - full_page + 1, 0, max_row)
			self.row = clamp_int(top + half_page, 0, max_row)
		}
		`L` {
			self.row = max_row
		}
		`w`, `W` {
			big := key == `W`
			mut c := clamp_int(self.col, 0, max_col)
			for c < line.len && is_vi_word_char(line[c], big) {
				c++
			}
			for c < line.len && !is_vi_word_char(line[c], big) {
				c++
			}
			self.col = if c < line.len { c } else { max_col }
		}
		`b`, `B` {
			big := key == `B`
			mut c := clamp_int(self.col, 0, max_col)
			if c > 0 {
				c--
			}
			for c > 0 && !is_vi_word_char(line[c], big) {
				c--
			}
			for c > 0 && is_vi_word_char(line[c - 1], big) {
				c--
			}
			self.col = c
		}
		`e`, `E` {
			big := key == `E`
			mut c := clamp_int(self.col, 0, max_col)
			if c + 1 < line.len {
				c++
			}
			for c < line.len && !is_vi_word_char(line[c], big) {
				c++
			}
			for c + 1 < line.len && is_vi_word_char(line[c + 1], big) {
				c++
			}
			self.col = if c < line.len { c } else { max_col }
		}
		`v` {
			self.toggle_selection(.char)
		}
		`V` {
			self.toggle_selection(.line)
		}
		`y` {
			yanked := self.selected_text(lines)
			self.sel_mode = .none
			return ViKeyResult{
				action: .yank
				yanked: yanked
			}
		}
		`n` {
			self.jump_search(lines, self.search_backward)
		}
		`N` {
			self.jump_search(lines, !self.search_backward)
		}
		else {
			return ViKeyResult{ action: .none }
		}
	}
	return ViKeyResult{ action: .moved }
}

fn (mut self ViCursor) toggle_selection(mode ViSelectionMode) {
	if self.sel_mode == mode {
		self.sel_mode = .none
		return
	}
	if self.sel_mode == .none {
		self.anchor_row = self.row
		self.anchor_col = self.col
	}
	self.sel_mode = mode
}

fn (mut self ViCursor) jump_search(lines []string, backward bool) {
	if self.search_query.len == 0 || lines.len == 0 {
		return
	}
	step := if backward { -1 } else { 1 }
	mut r := self.row + step
	for _ in 0 .. lines.len {
		if r < 0 {
			r = lines.len - 1
		} else if r >= lines.len {
			r = 0
		}
		if idx := lines[r].index(self.search_query) {
			self.row = r
			self.col = idx
			return
		}
		r += step
	}
}
