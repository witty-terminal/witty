module core

import input
import oniguruma
import renderer as rendererpkg
import terminal

enum HintAction {
	open
	copy
	insert
}

struct HintMatch {
	text string
	row  int
	col  int
mut:
	label string
}

struct HintsState {
mut:
	action   HintAction
	typed    string
	matches  []HintMatch
	snapshot []GridLine
}

const hint_alphabet = 'asdfghjklqwertyuiopzxcvbnm'

// Fixed-width base-26 labels are prefix-free, even on viewports with
// more than 676 matches.
fn generate_hint_labels(count int) []string {
	mut width := 1
	for n := count - 1; n >= hint_alphabet.len; n /= hint_alphabet.len { width++ }
	mut out := []string{}
	for i in 0 .. count {
		mut n := i
		mut bytes := []u8{len: width}
		for j := width - 1; j >= 0; j-- {
			bytes[j] = hint_alphabet[n % hint_alphabet.len]
			n /= hint_alphabet.len
		}
		out << bytes.bytestr()
	}
	return out
}

fn hint_patterns(kind string, custom []string) []string {
	return match kind {
		'url' { [r'(?i)\b(?:https?|file)://[^\s<>"\x27]+'] }
		'hash' { [r'\b[0-9a-fA-F]{7,40}\b'] }
		'path' { [r'(?<![\w:/])(?:[~.\w+-]*/)+[\w.+-]+(?::\d+)*'] }
		'line' { [r'(?<![\w:/])(?:[~.\w+-]*/)*[\w.+-]+:\d+(?::\d+)?\b'] }
		else { custom.clone() }
	}
}

fn trim_url(s string) string {
	mut url := s.trim_right('.,;:!?')
	for url.len > 0 {
		if (url.ends_with(')') && url.count(')') > url.count('('))
			|| (url.ends_with(']') && url.count(']') > url.count('[')) {
			url = url[..url.len - 1]
		} else {
			break
		}
	}
	return url
}

// Map regex byte offsets back to the cells of each soft-wrapped line.
fn (mut h HintsState) activate(p &terminal.PageList, top int, spec string, custom []string) ! {
	kind := spec.all_before(':')
	h = HintsState{
		action: match spec.all_after(':') {
			'insert' { HintAction.insert }
			'open', 'url' { HintAction.open }
			else { HintAction.copy }
		}
	}
	mut links := []input.Link{}
	for pat in hint_patterns(kind, custom) { links << input.Link{ regex: pat } }
	mut set := rendererpkg.LinkSet.from_config(links)!
	defer { set.deinit() }
	mut text := ''
	mut points := []terminal.Coordinate{}
	mut seen := map[u64]bool{}
	for y in 0 .. int(p.rows) {
		l := grid_line(p, top + y)
		h.snapshot << l
		text += l.text
		for i, x in l.cols {
			for _ in l.offset(i) .. l.offset(i + 1) {
				points << terminal.Coordinate{ x: u16(x), y: u32(y) }
			}
		}
		if l.wrap && y + 1 < int(p.rows) { continue }
		for mut link in set.links {
			regex := link.ensure_compiled()!
			mut region := oniguruma.Region{}
			defer { region.deinit() }
			mut offset := 0
			for offset < text.len {
				regex.search_advanced(text, uint(offset), uint(text.len), mut region, oniguruma.Options{}) or {
					if oniguruma.is_error(err, .mismatch) { break }
					return err
				}
				start := int(region.starts()[0])
				end := int(region.ends()[0])
				if end <= start {
					offset = start + 1
					for offset < text.len && text[offset] & 0xc0 == 0x80 { offset++ }
					continue
				}
				offset = end
				value := if kind == 'url' { trim_url(text[start..end]) } else { text[start..end] }
				pt := points[start]
				id := (u64(pt.y) << 16) | pt.x
				if id in seen || value == '' { continue }
				seen[id] = true
				h.matches << HintMatch{ text: value, row: int(pt.y), col: int(pt.x) }
			}
		}
		text = ''
		points.clear()
	}
	labels := generate_hint_labels(h.matches.len)
	for i, mut m in h.matches { m.label = labels[i] }
}

fn (mut h HintsState) feed(key string) ?string {
	if key == 'esc' {
		h.matches = []
		return none
	}
	if key == 'backspace' {
		if h.typed.len > 0 { h.typed = h.typed[..h.typed.len - 1] }
		return none
	}
	h.typed += key.to_lower()
	for m in h.matches {
		if m.label == h.typed {
			h.matches = []
			return m.text
		}
		if m.label.starts_with(h.typed) { return none }
	}
	h.matches = []
	return none
}

fn (h HintsState) decorate(mut o rendererpkg.KeyboardOverlay) {
	for m in h.matches {
		if m.label.starts_with(h.typed) {
			o.labels << rendererpkg.KeyboardLabel{ x: clamp_int(m.col, 0, o.cols - m.label.len), y: m.row, text: m.label }
		}
	}
}

// A PTY can replace a labelled target in place without scrolling.
fn (h HintsState) unchanged(p &terminal.PageList, top int) bool {
	for y, line in h.snapshot {
		current := grid_line(p, top + y)
		if current.text != line.text || current.cols != line.cols || current.wrap != line.wrap {
			return false
		}
	}
	return true
}
