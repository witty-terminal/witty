module osc

// Kitty Desktop Notifications protocol (OSC 99).
// Format: OSC 99 ; key=val:key=val ; payload ST

pub const max_osc99_payload_length = 4096

// Osc99Urgency matches the Freedesktop / Kitty urgency scale.
pub enum Osc99Urgency as u8 {
	low    = 0
	normal = 1
	high   = 2
}

// Osc99PayloadType identifies the payload role of an OSC 99 chunk.
pub enum Osc99PayloadType as u8 {
	title
	body
	icon
	close
	query
	unknown
}

// Osc99Notification represents one parsed OSC 99 chunk or command.
pub struct Osc99Notification {
pub mut:
	id             string
	payload_type   Osc99PayloadType = .title
	done           bool = true
	base64_encoded bool
	urgency        Osc99Urgency = .normal
	close_on_focus bool
	timeout_ms     i32 = -1
	occasion       string
	payload        string
}

fn parse_osc99(mut parser Parser, _ ?u8) ?Command {
	assert parser.state == .s_99
	data := parser.finish_zero_terminated() or { return none }
	data_str := data.bytestr()
	semi := data_str.index_u8(`;`)
	if semi < 0 {
		parser.state = .invalid
		return none
	}
	meta := data_str[..semi]
	payload := data_str[semi + 1..]
	if payload.len > max_osc99_payload_length {
		parser.state = .invalid
		return none
	}
	if payload.len > 0 && !is_safe_utf8(payload) {
		parser.state = .invalid
		return none
	}

	mut note := Osc99Notification{
		payload: payload
	}
	if meta.len > 0 {
		mut rem := meta
		for {
			colon := rem.index_u8(`:`)
			kv := if colon >= 0 { rem[..colon] } else { rem }
			eq := kv.index_u8(`=`)
			if eq == 1 {
				k := kv[0]
				v := kv[eq + 1..]
				match k {
					`i` {
						if v.len <= 128 && is_safe_utf8(v) {
							note.id = v
						}
					}
					`p` {
						note.payload_type = match v {
							'title' { .title }
							'body' { .body }
							'icon' { .icon }
							'close' { .close }
							'query' { .query }
							else { .unknown }
						}
					}
					`d` {
						note.done = v != '0'
					}
					`e` {
						note.base64_encoded = v == '1'
					}
					`u` {
						note.urgency = match v {
							'0' { .low }
							'2' { .high }
							else { .normal }
						}
					}
					`c` {
						note.close_on_focus = v == '1'
					}
					`w` {
						if parsed := parse_int_unsigned_decimal(v, 3_600_000) {
							note.timeout_ms = i32(parsed)
						}
					}
					`o` {
						note.occasion = v
					}
					else {}
				}
			}
			if colon < 0 {
				break
			}
			rem = rem[colon + 1..]
		}
	}

	parser.command = note
	return parser.command
}
