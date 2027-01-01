module terminal

// DECRQCRA (CSI Pi;Pp;Pt;Pl;Pb;Pr * y) and XTCHECKSUM (CSI Ps # y).

pub const xtchecksum_negate = u16(1)
pub const xtchecksum_no_attr = u16(2)
pub const xtchecksum_no_trim = u16(4)
pub const xtchecksum_no_implicit = u16(8)
pub const xtchecksum_8bit = u16(16)
pub const xtchecksum_no_rgb = u16(32)

// ActionDecrqcra carries parameters for a DECRQCRA rectangular checksum query.
pub struct ActionDecrqcra {
pub:
	pid    u16
	page   u16 = 1
	top    u16 = 1
	left   u16 = 1
	bottom u16
	right  u16
}

// rect_checksum computes a deterministic VT420 rectangular area checksum over
// active screen cells (1-based inclusive coordinates, clamped to grid bounds).
pub fn (self &Screen) rect_checksum(top_in u16, left_in u16, bottom_in u16, right_in u16, ext_flags u16) u16 {
	rows := u16(self.pages.rows)
	cols := u16(self.pages.cols)
	if rows == 0 || cols == 0 {
		return 0
	}
	top := if top_in == 0 { u16(1) } else { top_in }
	left := if left_in == 0 { u16(1) } else { left_in }
	bottom := if bottom_in == 0 || bottom_in > rows { rows } else { bottom_in }
	right := if right_in == 0 || right_in > cols { cols } else { right_in }
	if top > bottom || left > right {
		return 0
	}

	mut sum := u32(0)
	include_attr := (ext_flags & xtchecksum_no_attr) == 0
	negate := (ext_flags & xtchecksum_negate) != 0
	eight_bit := (ext_flags & xtchecksum_8bit) != 0

	for y := top - 1; y < bottom; y++ {
		for x := left - 1; x < right; x++ {
			pin := self.pages.pin(Point.new(.active, Coordinate{ x: x, y: u32(y) })) or {
				continue
			}
			rac := pin.row_and_cell()
			cp := rac.cell.codepoint()
			val := if cp == 0 { u32(` `) } else { cp }
			if eight_bit {
				sum += val & 0xFF
			} else {
				sum += val
			}
			if include_attr {
				st := pin.style(rac.cell)
				if st.flags.bold() {
					sum += 1
				}
				if st.flags.underline() != .none {
					sum += 2
				}
				if st.flags.blink() {
					sum += 4
				}
				if st.flags.inverse() {
					sum += 8
				}
			}
		}
	}

	checksum := u16(sum & 0xFFFF)
	return if negate { u16((0 - int(checksum)) & 0xFFFF) } else { checksum }
}

// format_decrqcra_response formats the VT420 DCS reply for DECRQCRA.
pub fn format_decrqcra_response(pid u16, checksum u16) string {
	return '\x1bP${pid}!~${checksum:04X}\x1b\\'
}
