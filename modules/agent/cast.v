module agent

import json2
import strings
import terminal

pub struct CastHeader {
pub:
	version   int = 2
	width     u16 = default_agent_cols
	height    u16 = default_agent_rows
	timestamp i64
	title     string
}

pub struct CastEvent {
pub:
	time f64
	kind string
	data string
}

pub struct CastReplayResult {
pub:
	header      CastHeader
	event_count int
	text        string
	cursor_x    u16
	cursor_y    u16
}

// encode_cast_v2 serializes a recording in standard asciinema v2 NDJSON format
// (absolute timestamps in seconds).
pub fn encode_cast_v2(header CastHeader, events []CastEvent) string {
	mut sb := strings.new_builder(256 + events.len * 32)
	mut hdr := map[string]json2.Any{}
	hdr['version'] = json2.Any(2)
	hdr['width'] = json2.Any(int(header.width))
	hdr['height'] = json2.Any(int(header.height))
	if header.timestamp > 0 {
		hdr['timestamp'] = json2.Any(header.timestamp)
	}
	if header.title.len > 0 {
		hdr['title'] = json2.Any(header.title)
	}
	sb.writeln(json2.encode(json2.Any(hdr), escape_unicode: true, time_as_unix: true))
	for ev in events {
		arr := [json2.Any(ev.time), json2.Any(ev.kind), json2.Any(ev.data)]
		sb.writeln(json2.encode(json2.Any(arr), escape_unicode: true, time_as_unix: true))
	}
	return sb.str()
}

// encode_cast_v3 serializes a recording in standard asciinema v3 NDJSON format
// (relative delta timestamps in seconds).
pub fn encode_cast_v3(header CastHeader, events []CastEvent) string {
	mut sb := strings.new_builder(256 + events.len * 32)
	mut hdr := map[string]json2.Any{}
	hdr['version'] = json2.Any(3)
	hdr['term'] = json2.Any({
		'cols': json2.Any(int(header.width))
		'rows': json2.Any(int(header.height))
	})
	if header.timestamp > 0 {
		hdr['timestamp'] = json2.Any(header.timestamp)
	}
	if header.title.len > 0 {
		hdr['title'] = json2.Any(header.title)
	}
	sb.writeln(json2.encode(json2.Any(hdr), escape_unicode: true, time_as_unix: true))
	mut prev := 0.0
	for ev in events {
		delta := if ev.time >= prev { ev.time - prev } else { 0.0 }
		prev = ev.time
		arr := [json2.Any(delta), json2.Any(ev.kind), json2.Any(ev.data)]
		sb.writeln(json2.encode(json2.Any(arr), escape_unicode: true, time_as_unix: true))
	}
	return sb.str()
}

// parse_cast parses an asciinema v2 or v3 `.cast` NDJSON document, normalizing
// event timestamps to absolute seconds.
pub fn parse_cast(raw string) !(CastHeader, []CastEvent) {
	lines := raw.split_into_lines()
	mut have_header := false
	mut hdr := CastHeader{}
	mut events := []CastEvent{}
	mut abs_time := 0.0

	for line in lines {
		trimmed := line.trim_space()
		if trimmed.len == 0 || trimmed.starts_with('#') {
			continue
		}
		if !have_header {
			decoded := json2.decode[json2.Any](trimmed)!
			m := decoded.as_map()
			ver := (m['version'] or { json2.Any(0) }).int()
			if ver != 2 && ver != 3 {
				return error('unsupported asciinema cast version: ${ver} (expected 2 or 3)')
			}
			mut w := default_agent_cols
			mut h := default_agent_rows
			if ver == 3 {
				if term_val := m['term'] {
					tm := term_val.as_map()
					cols := (tm['cols'] or { json2.Any(int(default_agent_cols)) }).int()
					rows := (tm['rows'] or { json2.Any(int(default_agent_rows)) }).int()
					if cols > 0 {
						w = u16(cols)
					}
					if rows > 0 {
						h = u16(rows)
					}
				}
			} else {
				cols := (m['width'] or { json2.Any(int(default_agent_cols)) }).int()
				rows := (m['height'] or { json2.Any(int(default_agent_rows)) }).int()
				if cols > 0 {
					w = u16(cols)
				}
				if rows > 0 {
					h = u16(rows)
				}
			}
			hdr = CastHeader{
				version:   ver
				width:     w
				height:    h
				timestamp: (m['timestamp'] or { json2.Any(i64(0)) }).i64()
				title:     (m['title'] or { json2.Any('') }).str()
			}
			have_header = true
			continue
		}
		decoded := json2.decode[json2.Any](trimmed)!
		arr := decoded.as_array()
		if arr.len < 3 {
			return error('malformed cast event line: expected 3-element array')
		}
		t := arr[0].f64()
		kind := arr[1].str()
		data := arr[2].str()
		if hdr.version == 3 {
			abs_time += if t >= 0.0 { t } else { 0.0 }
			events << CastEvent{
				time: abs_time
				kind: kind
				data: data
			}
		} else {
			events << CastEvent{
				time: t
				kind: kind
				data: data
			}
		}
	}
	if !have_header {
		return error('empty asciinema cast document')
	}
	return hdr, events
}

// replay_cast_to_terminal deterministically replays every output ('o') event
// from an asciinema v2 or v3 recording into a fresh terminal.Terminal.
pub fn replay_cast_to_terminal(raw string) !CastReplayResult {
	hdr, events := parse_cast(raw)!
	mut term := terminal.Terminal.init(terminal.Options{
		cols: hdr.width
		rows: hdr.height
	})!
	defer {
		term.deinit()
	}
	mut stream := term.vt_stream()
	defer {
		stream.deinit()
	}
	for ev in events {
		if ev.kind == 'o' && ev.data.len > 0 {
			stream.next_slice(ev.data.bytes())!
		}
	}
	snap := capture_observation_snapshot(&term, SessionMetaSnapshot{
		session_id: 'cast-replay'
	}, SnapshotOptions{
		include_text: true
	})!
	return CastReplayResult{
		header:      hdr
		event_count: events.len
		text:        snap.text
		cursor_x:    snap.cursor.col
		cursor_y:    snap.cursor.row
	}
}
