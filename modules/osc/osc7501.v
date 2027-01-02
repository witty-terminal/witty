module osc

// Structured Program Status Protocol (OSC 7501).
// Format: OSC 7501 ; key=val:key=val [; status_text] ST

pub const max_osc7501_payload_length = 1024

// Osc7501ProgramStatus carries structured running-program context updates
// surfaced to desktop tab subtitles and agent session inspection.
pub struct Osc7501ProgramStatus {
pub mut:
	state    string // e.g. idle, running, blocked, error, done
	program  string
	title    string
	message  string
	progress_pct int = -1 // -1 means unset, 0..100 when reported
	clear    bool
}

fn parse_osc7501(mut parser Parser, _ ?u8) ?Command {
	assert parser.state == .s_7501
	data := parser.finish_zero_terminated() or { return none }
	data_str := data.bytestr()
	if data_str.len > max_osc7501_payload_length {
		parser.state = .invalid
		return none
	}
	if data_str.len > 0 && !is_safe_utf8(data_str) {
		parser.state = .invalid
		return none
	}
	if data_str.len == 0 {
		parser.command = Osc7501ProgramStatus{
			clear: true
		}
		return parser.command
	}

	semi := data_str.index_u8(`;`)
	meta := if semi >= 0 { data_str[..semi] } else { data_str }
	tail := if semi >= 0 { data_str[semi + 1..] } else { '' }

	mut status := Osc7501ProgramStatus{
		message: tail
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
					'state' {
						status.state = v
						if v == 'clear' || v == 'idle' {
							status.clear = v == 'clear'
						}
					}
					'program', 'app' {
						status.program = v
					}
					'title' {
						status.title = v
					}
					'msg', 'message' {
						if status.message.len == 0 {
							status.message = v
						}
					}
					'progress' {
						if p := parse_int_unsigned_decimal(v, 100) {
							status.progress_pct = int(p)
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

	parser.command = status
	return parser.command
}
