module a11y

pub struct TextPosition {
pub:
	row int
	col int
}

pub struct TextRange {
pub:
	start int
	end   int
}

pub struct TextDelta {
pub:
	offset      int
	removed_len int
	inserted    string
	removed     string
}

pub struct TextSnapshot {
pub:
	text              string
	line_starts       []int
	line_char_starts  []int
	line_utf16_starts []int
	char_count        int
	utf16_count       int
	caret_char        int
	caret_utf16       int
	caret_row         int
	caret_col         int
	selection         ?TextRange
	selection_utf16   ?TextRange
	revision          u64
}

fn rune_utf16_len(r rune) int {
	return if u32(r) > 0xFFFF { 2 } else { 1 }
}

fn rune_utf8_len(r rune) int {
	cp := u32(r)
	if cp <= 0x7F {
		return 1
	}
	if cp <= 0x7FF {
		return 2
	}
	if cp <= 0xFFFF {
		return 3
	}
	return 4
}

fn clamp_int(v int, lo int, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

fn pos_to_offsets(line_char_starts []int, line_utf16_starts []int, lines []string, pos TextPosition) (int, int) {
	if lines.len == 0 {
		return 0, 0
	}
	row := clamp_int(pos.row, 0, lines.len - 1)
	target_col := if pos.col < 0 { 0 } else { pos.col }
	mut char_off := line_char_starts[row]
	mut utf16_off := line_utf16_starts[row]
	mut col := 0
	for r in lines[row].runes() {
		if col >= target_col {
			break
		}
		char_off++
		utf16_off += rune_utf16_len(r)
		col++
	}
	return char_off, utf16_off
}

// TextSnapshot.from_lines builds a canonical UTF-8 snapshot with precomputed
// byte, Unicode scalar, and UTF-16 line offsets for AT-SPI2 and UI Automation.
pub fn TextSnapshot.from_lines(lines []string, caret TextPosition, sel_start ?TextPosition, sel_end ?TextPosition, revision u64) TextSnapshot {
	mut total_bytes := 0
	for i, line in lines {
		total_bytes += line.len
		if i + 1 < lines.len {
			total_bytes++
		}
	}
	mut buf := []u8{cap: total_bytes}
	mut line_starts := []int{cap: lines.len}
	mut line_char_starts := []int{cap: lines.len}
	mut line_utf16_starts := []int{cap: lines.len}
	mut char_acc := 0
	mut utf16_acc := 0
	for i, line in lines {
		line_starts << buf.len
		line_char_starts << char_acc
		line_utf16_starts << utf16_acc
		if line.len > 0 {
			buf << line.bytes()
		}
		for r in line.runes() {
			char_acc++
			utf16_acc += rune_utf16_len(r)
		}
		if i + 1 < lines.len {
			buf << `\n`
			char_acc++
			utf16_acc++
		}
	}
	caret_row := if lines.len == 0 { 0 } else { clamp_int(caret.row, 0, lines.len - 1) }
	caret_col := if caret.col < 0 { 0 } else { caret.col }
	caret_char, caret_utf16 := pos_to_offsets(line_char_starts, line_utf16_starts, lines,
		caret)
	mut selection := ?TextRange(none)
	mut selection_utf16 := ?TextRange(none)
	if ss := sel_start {
		if se := sel_end {
			sc, su := pos_to_offsets(line_char_starts, line_utf16_starts, lines, ss)
			ec, eu := pos_to_offsets(line_char_starts, line_utf16_starts, lines, se)
			c_lo, c_hi := if sc <= ec { sc, ec } else { ec, sc }
			u_lo, u_hi := if su <= eu { su, eu } else { eu, su }
			if c_lo != c_hi {
				selection = TextRange{
					start: c_lo
					end:   c_hi
				}
				selection_utf16 = TextRange{
					start: u_lo
					end:   u_hi
				}
			}
		}
	}
	return TextSnapshot{
		text:              buf.bytestr()
		line_starts:       line_starts
		line_char_starts:  line_char_starts
		line_utf16_starts: line_utf16_starts
		char_count:        char_acc
		utf16_count:       utf16_acc
		caret_char:        caret_char
		caret_utf16:       caret_utf16
		caret_row:         caret_row
		caret_col:         caret_col
		selection:         selection
		selection_utf16:   selection_utf16
		revision:          revision
	}
}

pub fn (s &TextSnapshot) char_to_byte(char_offset int) int {
	target := clamp_int(char_offset, 0, s.char_count)
	mut cur_char := 0
	mut cur_byte := 0
	for r in s.text.runes() {
		if cur_char >= target {
			return cur_byte
		}
		cur_char++
		cur_byte += rune_utf8_len(r)
	}
	return s.text.len
}

pub fn (s &TextSnapshot) byte_to_char(byte_offset int) int {
	target := clamp_int(byte_offset, 0, s.text.len)
	mut cur_char := 0
	mut cur_byte := 0
	for r in s.text.runes() {
		if cur_byte >= target {
			return cur_char
		}
		cur_byte += rune_utf8_len(r)
		cur_char++
	}
	return s.char_count
}

pub fn (s &TextSnapshot) utf16_to_byte(utf16_offset int) int {
	target := clamp_int(utf16_offset, 0, s.utf16_count)
	mut cur_utf16 := 0
	mut cur_byte := 0
	for r in s.text.runes() {
		step := rune_utf16_len(r)
		if cur_utf16 + step > target {
			// Round down inside a surrogate pair to preserve valid UTF-8.
			return cur_byte
		}
		cur_utf16 += step
		cur_byte += rune_utf8_len(r)
	}
	return s.text.len
}

pub fn (s &TextSnapshot) byte_to_utf16(byte_offset int) int {
	target := clamp_int(byte_offset, 0, s.text.len)
	mut cur_utf16 := 0
	mut cur_byte := 0
	for r in s.text.runes() {
		if cur_byte >= target {
			return cur_utf16
		}
		cur_byte += rune_utf8_len(r)
		cur_utf16 += rune_utf16_len(r)
	}
	return s.utf16_count
}

pub fn (s &TextSnapshot) char_to_utf16(char_offset int) int {
	return s.byte_to_utf16(s.char_to_byte(char_offset))
}

pub fn (s &TextSnapshot) utf16_to_char(utf16_offset int) int {
	return s.byte_to_char(s.utf16_to_byte(utf16_offset))
}

pub fn (s &TextSnapshot) line_count() int {
	return s.line_starts.len
}

pub fn (s &TextSnapshot) line_at_char(char_offset int) int {
	if s.line_char_starts.len == 0 {
		return 0
	}
	target := clamp_int(char_offset, 0, s.char_count)
	mut line := 0
	for i, start in s.line_char_starts {
		if start <= target {
			line = i
		} else {
			break
		}
	}
	return line
}

pub fn (s &TextSnapshot) line_text(line int) string {
	if s.line_starts.len == 0 || line < 0 || line >= s.line_starts.len {
		return ''
	}
	start := s.line_starts[line]
	end := if line + 1 < s.line_starts.len {
		s.line_starts[line + 1] - 1
	} else {
		s.text.len
	}
	if end <= start {
		return ''
	}
	return s.text[start..end]
}

pub fn (s &TextSnapshot) line_bounds_char(line int) TextRange {
	if s.line_char_starts.len == 0 || line < 0 || line >= s.line_char_starts.len {
		return TextRange{}
	}
	start := s.line_char_starts[line]
	end := if line + 1 < s.line_char_starts.len {
		s.line_char_starts[line + 1]
	} else {
		s.char_count
	}
	return TextRange{
		start: start
		end:   end
	}
}

pub fn (s &TextSnapshot) line_bounds_utf16(line int) TextRange {
	if s.line_utf16_starts.len == 0 || line < 0 || line >= s.line_utf16_starts.len {
		return TextRange{}
	}
	start := s.line_utf16_starts[line]
	end := if line + 1 < s.line_utf16_starts.len {
		s.line_utf16_starts[line + 1]
	} else {
		s.utf16_count
	}
	return TextRange{
		start: start
		end:   end
	}
}

pub fn (s &TextSnapshot) substring_char(start int, end int) string {
	lo := clamp_int(if start <= end { start } else { end }, 0, s.char_count)
	hi := clamp_int(if start <= end { end } else { start }, 0, s.char_count)
	if lo >= hi {
		return ''
	}
	return s.text[s.char_to_byte(lo)..s.char_to_byte(hi)]
}

pub fn (s &TextSnapshot) substring_utf16(start int, end int) string {
	lo := clamp_int(if start <= end { start } else { end }, 0, s.utf16_count)
	hi := clamp_int(if start <= end { end } else { start }, 0, s.utf16_count)
	if lo >= hi {
		return ''
	}
	b_lo := s.utf16_to_byte(lo)
	b_hi := s.utf16_to_byte(hi)
	if b_lo >= b_hi {
		return ''
	}
	return s.text[b_lo..b_hi]
}

// diff_snapshots computes a minimal scalar-space common-prefix/common-suffix
// delta between two viewport snapshots, or none when their text is identical.
pub fn diff_snapshots(prev &TextSnapshot, next &TextSnapshot) ?TextDelta {
	if prev.text == next.text {
		return none
	}
	a := prev.text.runes()
	b := next.text.runes()
	min_len := if a.len < b.len { a.len } else { b.len }
	mut prefix := 0
	for prefix < min_len && a[prefix] == b[prefix] {
		prefix++
	}
	mut a_end := a.len
	mut b_end := b.len
	for a_end > prefix && b_end > prefix && a[a_end - 1] == b[b_end - 1] {
		a_end--
		b_end--
	}
	return TextDelta{
		offset:      prefix
		removed_len: a_end - prefix
		removed:     if a_end > prefix { a[prefix..a_end].string() } else { '' }
		inserted:    if b_end > prefix { b[prefix..b_end].string() } else { '' }
	}
}
