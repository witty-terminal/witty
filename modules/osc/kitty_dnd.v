module osc

// Clean-room parser and wire encoder for the Kitty Drag-and-Drop protocol (OSC 72).
// Specification: https://sw.kovidgoyal.net/kitty/dnd-protocol/
//
// Format: OSC 72 ; metadata ; payload ST
// metadata is a colon-separated list of key=value pairs.
// payload is at most 4096 bytes per chunk (base64-encoded for binary transfers).

import strconv

pub const max_dnd_payload_bytes = 4096
pub const max_dnd_metadata_bytes = 4096

// KittyDndType identifies the event/command type (`t=`) of an OSC 72 message.
pub enum KittyDndType as u8 {
	accept_drops // a
	stop_accepting_drops // A
	drag_move // m
	drop // M
	read_data // r
	read_error // R
	offer // o
	present_data // p
	present_image_or_start // P
	drag_event // e
	drag_error // E
	uri_list_data // k
	query // q
	query_alt // Q
}

pub fn (t KittyDndType) code() u8 {
	return match t {
		.accept_drops { `a` }
		.stop_accepting_drops { `A` }
		.drag_move { `m` }
		.drop { `M` }
		.read_data { `r` }
		.read_error { `R` }
		.offer { `o` }
		.present_data { `p` }
		.present_image_or_start { `P` }
		.drag_event { `e` }
		.drag_error { `E` }
		.uri_list_data { `k` }
		.query { `q` }
		.query_alt { `Q` }
	}
}

pub fn kitty_dnd_type_from_byte(ch u8) ?KittyDndType {
	return match ch {
		`a` { .accept_drops }
		`A` { .stop_accepting_drops }
		`m` { .drag_move }
		`M` { .drop }
		`r` { .read_data }
		`R` { .read_error }
		`o` { .offer }
		`p` { .present_data }
		`P` { .present_image_or_start }
		`e` { .drag_event }
		`E` { .drag_error }
		`k` { .uri_list_data }
		`q` { .query }
		`Q` { .query_alt }
		else { none }
	}
}

// KittyDnd holds a single parsed OSC 72 command/event frame.
pub struct KittyDnd {
pub mut:
	dnd_type   KittyDndType = .accept_drops
	more       bool
	has_m      bool
	client_id  i32
	has_i      bool
	operation  u32
	has_o      bool
	x          i32
	has_x      bool
	y          i32
	has_y      bool
	big_x      i32
	has_big_x  bool
	big_y      i32
	has_big_y  bool
	payload    string
	terminator Terminator = .st
}

// parse_kitty_dnd_metadata parses colon-separated key=value metadata into d.
fn (mut d KittyDnd) parse_metadata(meta string) bool {
	if meta.len == 0 {
		return true
	}
	if meta.len > max_dnd_metadata_bytes {
		return false
	}
	mut rem := meta
	for {
		colon := rem.index_u8(`:`)
		entry := if colon >= 0 { rem[..colon] } else { rem }
		if entry.len == 0 {
			return false
		}
		eq := entry.index_u8(`=`)
		if eq != 1 {
			return false
		}
		key := entry[0]
		val := entry[2..]
		if val.len == 0 {
			return false
		}
		if !d.apply_kv(key, val) {
			return false
		}
		if colon < 0 {
			break
		}
		rem = rem[colon + 1..]
	}
	return true
}

fn (mut d KittyDnd) apply_kv(key u8, val string) bool {
	match key {
		`t` {
			if val.len != 1 {
				return false
			}
			d.dnd_type = kitty_dnd_type_from_byte(val[0]) or { return false }
		}
		`m` {
			if val == '0' {
				d.more = false
				d.has_m = true
			} else if val == '1' {
				d.more = true
				d.has_m = true
			} else {
				return false
			}
		}
		`i` {
			parsed := parse_dnd_i32(val) or { return false }
			if parsed < 0 {
				return false
			}
			d.client_id = parsed
			d.has_i = true
		}
		`o` {
			parsed := parse_dnd_u32(val) or { return false }
			d.operation = parsed
			d.has_o = true
		}
		`x` {
			parsed := parse_dnd_i32(val) or { return false }
			d.x = parsed
			d.has_x = true
		}
		`y` {
			parsed := parse_dnd_i32(val) or { return false }
			d.y = parsed
			d.has_y = true
		}
		`X` {
			parsed := parse_dnd_i32(val) or { return false }
			d.big_x = parsed
			d.has_big_x = true
		}
		`Y` {
			parsed := parse_dnd_i32(val) or { return false }
			d.big_y = parsed
			d.has_big_y = true
		}
		else {
			return false
		}
	}
	return true
}

fn parse_dnd_u32(s string) ?u32 {
	if s.len == 0 {
		return none
	}
	mut acc := u64(0)
	for ch in s {
		if ch < `0` || ch > `9` {
			return none
		}
		acc = acc * 10 + u64(ch - `0`)
		if acc > 0xffffffff {
			return none
		}
	}
	return u32(acc)
}

fn parse_dnd_i32(s string) ?i32 {
	if s.len == 0 {
		return none
	}
	mut i := 0
	mut neg := false
	if s[0] == `-` {
		neg = true
		i = 1
	} else if s[0] == `+` {
		i = 1
	}
	if i >= s.len {
		return none
	}
	mut acc := u64(0)
	max_mag := if neg { u64(2147483648) } else { u64(2147483647) }
	for j in i .. s.len {
		ch := s[j]
		if ch < `0` || ch > `9` {
			return none
		}
		acc = acc * 10 + u64(ch - `0`)
		if acc > max_mag {
			return none
		}
	}
	if neg {
		if acc == 2147483648 {
			return i32(-2147483648)
		}
		return -i32(acc)
	}
	return i32(acc)
}

// parse_kitty_dnd_str parses the body after `72;` into a KittyDnd value.
pub fn parse_kitty_dnd_str(raw string, terminator Terminator) ?KittyDnd {
	semi := raw.index_u8(`;`)
	meta := if semi >= 0 { raw[..semi] } else { raw }
	payload := if semi >= 0 { raw[semi + 1..] } else { '' }
	if payload.len > max_dnd_payload_bytes {
		return none
	}
	mut d := KittyDnd{
		payload:    payload
		terminator: terminator
	}
	if !d.parse_metadata(meta) {
		return none
	}
	return d
}

// parse_kitty_dnd parses an OSC 72 command from the streaming OSC parser.
fn parse_kitty_dnd(mut parser Parser, terminator_ch ?u8) ?Command {
	assert parser.state == .s_72
	data := parser.finish_zero_terminated() or { return none }
	terminator := Terminator.init(terminator_ch)
	raw := data.bytestr()
	cmd := parse_kitty_dnd_str(raw, terminator) or {
		parser.state = .invalid
		return none
	}
	parser.command = cmd
	return parser.command
}

// format_kitty_dnd_response encodes an OSC 72 message echoing the requested terminator.
pub fn format_kitty_dnd_response(meta string, payload string, terminator Terminator) string {
	term := terminator.string()
	if payload.len == 0 {
		return '\x1b]72;${meta}${term}'
	}
	return '\x1b]72;${meta};${payload}${term}'
}

// encode serializes a KittyDnd frame back to wire format.
pub fn (d KittyDnd) encode() string {
	mut parts := []string{cap: 8}
	parts << 't=${d.dnd_type.code().ascii_str()}'
	if d.has_m {
		parts << 'm=${if d.more { '1' } else { '0' }}'
	}
	if d.has_i && d.client_id > 0 {
		parts << 'i=${d.client_id}'
	}
	if d.has_o {
		parts << 'o=${d.operation}'
	}
	if d.has_x {
		parts << 'x=${d.x}'
	}
	if d.has_y {
		parts << 'y=${d.y}'
	}
	if d.has_big_x {
		parts << 'X=${d.big_x}'
	}
	if d.has_big_y {
		parts << 'Y=${d.big_y}'
	}
	return format_kitty_dnd_response(parts.join(':'), d.payload, d.terminator)
}

// parse_dnd_machine_id parses a Kitty DnD machine id of the form `<version>:<printable-ascii>`.
pub fn parse_dnd_machine_id(id string) ?(int, string) {
	colon := id.index_u8(`:`)
	if colon <= 0 || colon >= id.len - 1 {
		return none
	}
	ver_str := id[..colon]
	for ch in ver_str {
		if ch < `0` || ch > `9` {
			return none
		}
	}
	ver := strconv.atoi(ver_str) or { return none }
	if ver <= 0 {
		return none
	}
	hash_part := id[colon + 1..]
	for ch in hash_part {
		if ch < 0x21 || ch > 0x7e {
			return none
		}
	}
	return ver, hash_part
}

// is_valid_dnd_machine_id reports whether id matches `<version>:<printable-ascii>`.
pub fn is_valid_dnd_machine_id(id string) bool {
	if _, _ := parse_dnd_machine_id(id) {
		return true
	}
	return false
}
