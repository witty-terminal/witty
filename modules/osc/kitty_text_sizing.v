module osc

// Kitty's text sizing protocol (OSC 66)
// Specification: https://sw.kovidgoyal.net/kitty/text-sizing-protocol/

pub const max_payload_length = 4096

// KittyTextSizingVAlign represents vertical alignment for text sizing.
pub enum KittyTextSizingVAlign as i32 {
	top // 0
	bottom // 1
	center // 2
}

// KittyTextSizingHAlign represents horizontal alignment for text sizing.
pub enum KittyTextSizingHAlign as i32 {
	left // 0
	right // 1
	center // 2
}

// KittyTextSizing represents a parsed OSC 66 command.
pub struct KittyTextSizing {
pub mut:
	scale       u8 = 1 // 1 - 7
	width       u8 // 0 - 7 (0 means default)
	numerator   u8 // 0 - 15
	denominator u8 // 0 - 15
	valign      KittyTextSizingVAlign = .top
	halign      KittyTextSizingHAlign = .left
	text        string
}

// update sets a key-value pair on the KittyTextSizing.
fn (mut self KittyTextSizing) update(key u8, value string) bool {
	// All values are numeric, so we can do a small hack here
	v := parse_int_unsigned_decimal(value, 15) or { return false }

	match key {
		`s` {
			if v == 0 || v > 7 {
				return false
			}
			self.scale = u8(v)
		}
		`w` {
			if v > 7 {
				return false
			}
			self.width = u8(v)
		}
		`n` {
			if v > 15 {
				return false
			}
			self.numerator = u8(v)
		}
		`d` {
			if v > 15 {
				return false
			}
			self.denominator = u8(v)
		}
		`v` {
			match v {
				0 {
					self.valign = .top
				}
				1 {
					self.valign = .bottom
				}
				2 {
					self.valign = .center
				}
				else {
					return false
				}
			}
		}
		`h` {
			match v {
				0 {
					self.halign = .left
				}
				1 {
					self.halign = .right
				}
				2 {
					self.halign = .center
				}
				else {
					return false
				}
			}
		}
		else {
			return false
		}
	}
	return true
}

// parse_kitty_text_sizing parses an OSC 66 command.
fn parse_kitty_text_sizing(mut parser Parser, _ ?u8) ?Command {
	assert parser.state == .s_66
	data := parser.finish_zero_terminated() or { return none }
	data_str := data.bytestr()

	// Find the semicolon separating params from payload
	payload_start := data_str.index_u8(`;`)
	if payload_start < 0 {
		parser.state = .invalid
		return none
	}

	payload := data_str[payload_start + 1..]

	// Payload has to be an escape-code-safe UTF-8 string,
	// and be under the size limit.
	if payload.len > max_payload_length {
		parser.state = .invalid
		return none
	}
	if !is_safe_utf8(payload) {
		parser.state = .invalid
		return none
	}

	mut result := KittyTextSizing{
		text: payload
	}

	// Parse any arguments if given without slice allocations.
	if payload_start > 0 {
		mut rem := data_str[..payload_start]
		for {
			colon := rem.index_u8(`:`)
			kv := if colon >= 0 { rem[..colon] } else { rem }
			eq := kv.index_u8(`=`)
			if eq == 1 {
				k := kv[0]
				mut v := kv[eq + 1..]
				extra := v.index_u8(`=`)
				if extra >= 0 {
					v = v[..extra]
				}
				result.update(k, v)
			}
			if colon < 0 {
				break
			}
			rem = rem[colon + 1..]
		}
	}

	parser.command = result
	return parser.command
}
