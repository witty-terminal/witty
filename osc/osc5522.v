module osc

import security

// Kitty multi-MIME clipboard protocol (OSC 5522).
// Format: OSC 5522 ; key=val:key=val ; base64_payload ST

pub enum Osc5522Op as u8 {
	write
	read
	wdata
	rdata
	unknown
}

// Osc5522Clipboard represents a parsed OSC 5522 clipboard command.
pub struct Osc5522Clipboard {
pub mut:
	op       Osc5522Op = .unknown
	mime     string    = 'text/plain'
	password string
	location string
	payload  string
}

fn parse_osc5522(mut parser Parser, _ ?u8) ?Command {
	assert parser.state == .s_5522
	data := parser.finish_zero_terminated() or { return none }
	data_str := data.bytestr()
	semi := data_str.index_u8(`;`)
	if semi < 0 {
		parser.state = .invalid
		return none
	}
	meta := data_str[..semi]
	payload := data_str[semi + 1..]
	security.validate_osc_payload(uint(payload.len), true) or {
		parser.state = .invalid
		return none
	}

	mut cmd := Osc5522Clipboard{
		payload: payload
	}
	if meta.len > 0 {
		mut rem := meta
		for {
			colon := rem.index_u8(`:`)
			kv := if colon >= 0 { rem[..colon] } else { rem }
			eq := kv.index_u8(`=`)
			if eq > 0 {
				k := kv[..eq]
				v := kv[eq + 1..]
				match k {
					'type' {
						cmd.op = match v {
							'write' { .write }
							'read' { .read }
							'wdata' { .wdata }
							'rdata' { .rdata }
							else { .unknown }
						}
					}
					'mime' {
						if v.len > 0 && v.len <= 128 && is_safe_utf8(v) {
							cmd.mime = v
						}
					}
					'pw' {
						if v.len <= 128 && is_safe_utf8(v) {
							cmd.password = v
						}
					}
					'loc' {
						if v.len <= 32 && is_safe_utf8(v) {
							cmd.location = v
						}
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

	parser.command = cmd
	return parser.command
}
