module x11rgb

// The canonical X.Org rgb.txt data shipped by Ghostty. This module is kept
// dependency-neutral so both the terminal and OSC modules can use the same
// table without introducing a module cycle.
const rgb_data = $embed_file('@VMODROOT/modules/terminal/res/rgb.txt').to_string()

pub struct RGB {
pub:
	r u8
	g u8
	b u8
}

pub struct Entry {
pub:
	name string
	rgb  RGB
}

const cached_entries = parse_entries()
const cached_lookup = build_lookup(cached_entries)

fn parse_u8_field(s string) u8 {
	mut val := 0
	for b in s.bytes() {
		if b == ` ` || b == `\t` {
			continue
		}
		if b < `0` || b > `9` {
			panic('invalid x11rgb channel: ${s}')
		}
		val = val * 10 + int(b - `0`)
	}
	if val > 255 {
		panic('x11rgb channel out of range: ${s}')
	}
	return u8(val)
}

fn ascii_lower(s string) string {
	mut has_upper := false
	for b in s.bytes() {
		if b >= `A` && b <= `Z` {
			has_upper = true
			break
		}
	}
	if !has_upper {
		return s
	}
	mut out := []u8{len: s.len}
	for i, b in s.bytes() {
		out[i] = if b >= `A` && b <= `Z` { b + 32 } else { b }
	}
	return out.bytestr()
}

fn parse_entries() []Entry {
	mut result := []Entry{cap: 800}
	for line in rgb_data.split_into_lines() {
		if line.len < 13 {
			continue
		}
		result << Entry{
			name: line[12..].trim(' \t\n')
			rgb: RGB{
				r: parse_u8_field(line[0..3])
				g: parse_u8_field(line[4..7])
				b: parse_u8_field(line[8..11])
			}
		}
	}
	return result
}

fn build_lookup(list []Entry) map[string]RGB {
	mut m := map[string]RGB{}
	for entry in list {
		key := ascii_lower(entry.name)
		if key !in m {
			m[key] = entry.rgb
		}
	}
	return m
}

pub fn entries() []Entry {
	return cached_entries
}

// get performs the ASCII-insensitive lookup used by Ghostty's static map.
pub fn get(name string) ?RGB {
	if name.len == 0 {
		return none
	}
	key := ascii_lower(name)
	if rgb := cached_lookup[key] {
		return rgb
	}
	return none
}
