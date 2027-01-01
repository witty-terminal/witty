module osc

// Smooth Scrolling Protocol (OSC 2254).
// Clean-room MIT implementation of the public wire format:
//   OSC 2254 ; key=value [: key=value ...] ST (or BEL)
//
// Supported actions (`a=`):
//   - `d`: define (or redefine) a rectangular smooth-scroll region
//          (`i=<id>`, optional `x=<col>`, `y=<row>`, `w=<cols>`, `h=<rows>`)
//   - `s`: scroll a defined region by a signed pixel delta
//          (`i=<id>`, `d=<signed_pixels>`)
//   - `r`: remove a region (`i=<id>`), or all regions when `i` is omitted or 0
//   - `q`: query protocol support / version (optional `i=<id>` echoed in reply)
//
// Unknown `key=value` pairs are ignored cleanly for forward compatibility.
// Malformed tokens or invalid values for known keys discard the command
// without stalling the VT parser.

pub const smooth_scroll_protocol_version = u32(1)
pub const smooth_scroll_max_pixel_delta = i32(1_000_000)

// SmoothScrollAction identifies the operation requested by an OSC 2254 command.
pub enum SmoothScrollAction as u8 {
	invalid
	define
	scroll
	remove
	query
}

// SmoothScrollCommand represents a parsed OSC 2254 smooth scrolling command.
pub struct SmoothScrollCommand {
pub mut:
	action     SmoothScrollAction = .invalid
	id         u32
	x          u16
	y          u16
	width      u16
	height     u16
	delta_px   i32
	terminator Terminator = .st
}

// format_query_reply formats the PTY reply for an OSC 2254 `a=q` request,
// matching the terminator used by the caller.
pub fn (self SmoothScrollCommand) format_query_reply(ok bool) string {
	status := if ok { '1' } else { '0' }
	id_part := if self.id > 0 { ':i=${self.id}' } else { '' }
	return '\x1b]2254;a=q:ok=${status}:v=${smooth_scroll_protocol_version}${id_part}${self.terminator.string()}'
}

fn parse_smooth_scroll_signed(value string) ?i32 {
	if value.len == 0 {
		return none
	}
	mut idx := 0
	mut neg := false
	if value[0] == `-` {
		neg = true
		idx = 1
	} else if value[0] == `+` {
		idx = 1
	}
	if idx >= value.len {
		return none
	}
	limit := i64(smooth_scroll_max_pixel_delta)
	mut acc := i64(0)
	for idx < value.len {
		ch := value[idx]
		if ch < `0` || ch > `9` {
			return none
		}
		acc = acc * 10 + i64(ch - `0`)
		if acc > limit {
			return none
		}
		idx++
	}
	if neg {
		return i32(-acc)
	}
	return i32(acc)
}

fn parse_smooth_scroll_u16(value string) ?u16 {
	v := parse_int_unsigned_decimal(value, 65535) or { return none }
	return u16(v)
}

fn parse_smooth_scroll_u32(value string) ?u32 {
	v := parse_int_unsigned_decimal(value, 0xffff_ffff) or { return none }
	return u32(v)
}

fn (mut self SmoothScrollCommand) apply_kv(key string, value string) bool {
	if key.len == 0 {
		return false
	}
	if key.len != 1 {
		// Unknown multi-character key: ignore cleanly for forward compatibility.
		return true
	}
	match key[0] {
		`a` {
			if value.len != 1 {
				return false
			}
			self.action = match value[0] {
				`d` { SmoothScrollAction.define }
				`s` { SmoothScrollAction.scroll }
				`r` { SmoothScrollAction.remove }
				`q` { SmoothScrollAction.query }
				else { return false }
			}
		}
		`i` {
			self.id = parse_smooth_scroll_u32(value) or { return false }
		}
		`x` {
			self.x = parse_smooth_scroll_u16(value) or { return false }
		}
		`y` {
			self.y = parse_smooth_scroll_u16(value) or { return false }
		}
		`w` {
			self.width = parse_smooth_scroll_u16(value) or { return false }
		}
		`h` {
			self.height = parse_smooth_scroll_u16(value) or { return false }
		}
		`d` {
			self.delta_px = parse_smooth_scroll_signed(value) or { return false }
		}
		else {
			// Unknown single-character key: ignore cleanly.
			return true
		}
	}
	return true
}

// parse_smooth_scroll_payload parses the parameter body after `2254;`.
pub fn parse_smooth_scroll_payload(payload string, terminator Terminator) ?SmoothScrollCommand {
	if payload.len == 0 {
		return none
	}
	mut cmd := SmoothScrollCommand{
		terminator: terminator
	}
	mut has_delta := false
	mut rem := payload
	for {
		colon := rem.index_u8(`:`)
		kv := if colon >= 0 { rem[..colon] } else { rem }
		if kv.len == 0 { return none }
		eq := kv.index_u8(`=`)
		if eq <= 0 {
			return none
		}
		key := kv[..eq]
		value := kv[eq + 1..]
		has_delta = has_delta || key == 'd'
		if !cmd.apply_kv(key, value) {
			return none
		}
		if colon < 0 {
			break
		}
		rem = rem[colon + 1..]
	}
	if cmd.action == .invalid || (cmd.action == .scroll && !has_delta) {
		return none
	}
	if cmd.action in [.define, .scroll] && cmd.id == 0 {
		return none
	}
	return cmd
}

fn parse_smooth_scroll(mut parser Parser, terminator_ch ?u8) ?Command {
	assert parser.state == .s_2254
	data := parser.finish_zero_terminated() or { return none }
	terminator := Terminator.init(terminator_ch)
	cmd := parse_smooth_scroll_payload(data.bytestr(), terminator) or {
		parser.state = .invalid
		return none
	}
	return cmd
}
