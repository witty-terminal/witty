module a11y

// UiaTextUnit matches Microsoft UI Automation TextUnit values.
pub enum UiaTextUnit as i32 {
	character = 0
	format    = 1
	word      = 2
	line      = 3
	paragraph = 4
	page      = 5
	document  = 6
}

// UiaTextRangeEndpoint matches Microsoft UI Automation TextPatternRangeEndpoint.
pub enum UiaTextRangeEndpoint as i32 {
	start = 0
	end   = 1
}

// UiaTextRange implements the UTF-16 range semantics behind Windows UI
// Automation ITextRangeProvider so NVDA and JAWS can navigate by character,
// word, line, and document reliably.
pub struct UiaTextRange {
pub mut:
	start_utf16 int
	end_utf16   int
}

pub fn UiaTextRange.document(snap &TextSnapshot) UiaTextRange {
	return UiaTextRange{
		start_utf16: 0
		end_utf16:   snap.utf16_count
	}
}

pub fn UiaTextRange.selection(snap &TextSnapshot) UiaTextRange {
	if sel := snap.selection_utf16 {
		return UiaTextRange{
			start_utf16: sel.start
			end_utf16:   sel.end
		}
	}
	return UiaTextRange{
		start_utf16: snap.caret_utf16
		end_utf16:   snap.caret_utf16
	}
}

pub fn (r UiaTextRange) clone() UiaTextRange {
	return UiaTextRange{
		start_utf16: r.start_utf16
		end_utf16:   r.end_utf16
	}
}

pub fn (r UiaTextRange) compare(other UiaTextRange) bool {
	return r.start_utf16 == other.start_utf16 && r.end_utf16 == other.end_utf16
}

pub fn (r UiaTextRange) compare_endpoints(ep UiaTextRangeEndpoint, other UiaTextRange, other_ep UiaTextRangeEndpoint) int {
	a := if ep == .start { r.start_utf16 } else { r.end_utf16 }
	b := if other_ep == .start { other.start_utf16 } else { other.end_utf16 }
	if a < b {
		return -1
	}
	if a > b {
		return 1
	}
	return 0
}

pub fn (r UiaTextRange) get_text(snap &TextSnapshot, max_length int) string {
	full := snap.substring_utf16(r.start_utf16, r.end_utf16)
	if max_length < 0 {
		return full
	}
	rs := full.runes()
	if rs.len <= max_length {
		return full
	}
	return rs[..max_length].string()
}

pub fn (mut r UiaTextRange) expand_to_enclosing_unit(snap &TextSnapshot, unit UiaTextUnit) {
	if snap.utf16_count == 0 {
		r.start_utf16 = 0
		r.end_utf16 = 0
		return
	}
	match unit {
		.document, .page {
			r.start_utf16 = 0
			r.end_utf16 = snap.utf16_count
		}
		.line, .paragraph, .format {
			c := snap.utf16_to_char(r.start_utf16)
			line := snap.line_at_char(c)
			bounds := snap.line_bounds_utf16(line)
			r.start_utf16 = bounds.start
			r.end_utf16 = bounds.end
		}
		.word {
			c := snap.utf16_to_char(r.start_utf16)
			slice := atspi_get_text_at_offset(snap, c, .word)
			r.start_utf16 = snap.char_to_utf16(slice.start)
			r.end_utf16 = snap.char_to_utf16(slice.end)
		}
		.character {
			c := clamp_int(snap.utf16_to_char(r.start_utf16), 0, snap.char_count)
			r.start_utf16 = snap.char_to_utf16(c)
			r.end_utf16 = if c < snap.char_count {
				snap.char_to_utf16(c + 1)
			} else {
				snap.utf16_count
			}
		}
	}
}

pub fn (mut r UiaTextRange) move_endpoint_by_unit(snap &TextSnapshot, endpoint UiaTextRangeEndpoint, unit UiaTextUnit, count int) int {
	if count == 0 || snap.char_count == 0 {
		return 0
	}
	cur_u16 := if endpoint == .start { r.start_utf16 } else { r.end_utf16 }
	cur_char := snap.utf16_to_char(cur_u16)
	mut new_u16 := cur_u16
	mut moved := 0
	match unit {
		.character {
			target := clamp_int(cur_char + count, 0, snap.char_count)
			moved = target - cur_char
			new_u16 = snap.char_to_utf16(target)
		}
		.line, .paragraph, .format {
			cur_line := snap.line_at_char(cur_char)
			target_line := clamp_int(cur_line + count, 0, snap.line_count() - 1)
			moved = target_line - cur_line
			new_u16 = snap.line_bounds_utf16(target_line).start
		}
		.document, .page {
			if count > 0 {
				new_u16 = snap.utf16_count
				moved = if cur_u16 < snap.utf16_count { 1 } else { 0 }
			} else {
				new_u16 = 0
				moved = if cur_u16 > 0 { -1 } else { 0 }
			}
		}
		.word {
			target := clamp_int(cur_char + count, 0, snap.char_count)
			moved = target - cur_char
			new_u16 = snap.char_to_utf16(target)
		}
	}
	if endpoint == .start {
		r.start_utf16 = new_u16
		if r.start_utf16 > r.end_utf16 {
			r.end_utf16 = r.start_utf16
		}
	} else {
		r.end_utf16 = new_u16
		if r.end_utf16 < r.start_utf16 {
			r.start_utf16 = r.end_utf16
		}
	}
	return moved
}
