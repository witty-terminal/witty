module core

// HintKind selects which pattern class keyboard hints mode scans for.
pub enum HintKind as u8 {
	url
	path
	hash
	line
	custom
}

// HintAction specifies what happens when a hint label is selected.
pub enum HintAction as u8 {
	open
	copy
	insert
}

// HintMatch represents one labeled match inside the visible viewport.
pub struct HintMatch {
pub:
	label     string
	kind      HintKind
	text      string
	row       u16
	start_col u16
	end_col   u16
}

// HintStepStatus reports the outcome of feeding one key into HintsState.
pub enum HintStepStatus as u8 {
	pending
	matched
	cancelled
	no_match
}

pub struct HintStepResult {
pub:
	status HintStepStatus
	match_ HintMatch
	action HintAction
}

const hint_alphabet = 'asdfghjklqwertyuiopzxcvbnm'

// generate_hint_labels builds short home-row jump labels for count matches.
pub fn generate_hint_labels(count int) []string {
	if count <= 0 {
		return []string{}
	}
	alpha := hint_alphabet.bytes()
	base := alpha.len
	if count <= base {
		mut out := []string{cap: count}
		for i in 0 .. count {
			out << [alpha[i]].bytestr()
		}
		return out
	}
	mut out := []string{cap: count}
	for i in 0 .. count {
		hi := (i / base) % base
		lo := i % base
		out << [alpha[hi], alpha[lo]].bytestr()
	}
	return out
}

fn is_url_byte(b u8) bool {
	return (b >= `a` && b <= `z`) || (b >= `A` && b <= `Z`) || (b >= `0` && b <= `9`)
		|| b in [`-`, `.`, `_`, `~`, `:`, `/`, `?`, `#`, `[`, `]`, `@`, `!`, `$`, `&`, `'`, `(`,
		`)`, `*`, `+`, `,`, `;`, `=`, `%`]
}

fn trim_url_trailing(s string) string {
	mut end := s.len
	for end > 0 {
		b := s[end - 1]
		if b in [`.`, `,`, `;`, `:`, `)`, `]`, `>`, `'`, `"`] {
			end--
			continue
		}
		break
	}
	return s[..end]
}

fn is_hex_byte(b u8) bool {
	return (b >= `0` && b <= `9`) || (b >= `a` && b <= `f`) || (b >= `A` && b <= `F`)
}

fn is_word_or_hex_boundary(b u8) bool {
	return !((b >= `a` && b <= `z`) || (b >= `A` && b <= `Z`) || (b >= `0` && b <= `9`) || b == `_`)
}

fn is_path_byte(b u8) bool {
	return (b >= `a` && b <= `z`) || (b >= `A` && b <= `Z`) || (b >= `0` && b <= `9`)
		|| b in [`/`, `.`, `_`, `-`, `:`, `+`, `~`]
}

// scan_hints extracts URL, file-path, file:line, or git-hash hint candidates
// from visible viewport lines and assigns home-row jump labels.
pub fn scan_hints(lines []string, kind HintKind) []HintMatch {
	mut raw := []HintMatch{}
	for row_idx, line in lines {
		bytes := line.bytes()
		mut i := 0
		for i < bytes.len {
			match kind {
				.url {
					mut prefix_len := 0
					if i + 8 <= bytes.len && line[i..i + 8] == 'https://' {
						prefix_len = 8
					} else if i + 7 <= bytes.len && line[i..i + 7] == 'http://' {
						prefix_len = 7
					} else if i + 7 <= bytes.len && line[i..i + 7] == 'file://' {
						prefix_len = 7
					}
					if prefix_len > 0 {
						mut j := i + prefix_len
						for j < bytes.len && is_url_byte(bytes[j]) {
							j++
						}
						trimmed := trim_url_trailing(line[i..j])
						if trimmed.len > prefix_len {
							raw << HintMatch{
								kind:      .url
								text:      trimmed
								row:       u16(row_idx)
								start_col: u16(i)
								end_col:   u16(i + trimmed.len - 1)
							}
							i += trimmed.len
							continue
						}
					}
				}
				.hash {
					if is_hex_byte(bytes[i]) && (i == 0 || is_word_or_hex_boundary(bytes[i - 1])) {
						mut j := i
						for j < bytes.len && is_hex_byte(bytes[j]) {
							j++
						}
						hash_len := j - i
						end_ok := j == bytes.len || is_word_or_hex_boundary(bytes[j])
						if end_ok && hash_len >= 7 && hash_len <= 40 {
							raw << HintMatch{
								kind:      .hash
								text:      line[i..j]
								row:       u16(row_idx)
								start_col: u16(i)
								end_col:   u16(j - 1)
							}
						}
						i = j
						continue
					}
				}
				.path, .line {
					starts_path := (bytes[i] == `/` || (bytes[i] == `~` && i + 1 < bytes.len && bytes[i + 1] == `/`)
						|| (bytes[i] == `.` && i + 1 < bytes.len && bytes[i + 1] == `/`))
					if starts_path && (i == 0 || bytes[i - 1] in [` `, `\t`, `(`, `[`, `"`, `'`, `=`]) {
						mut j := i
						for j < bytes.len && is_path_byte(bytes[j]) {
							j++
						}
						if j - i >= 3 {
							text := line[i..j]
							if kind == .path || text.contains(':') {
								raw << HintMatch{
									kind:      kind
									text:      text
									row:       u16(row_idx)
									start_col: u16(i)
									end_col:   u16(j - 1)
								}
							}
						}
						i = j
						continue
					}
				}
				.custom {}
			}
			i++
		}
	}
	labels := generate_hint_labels(raw.len)
	mut out := []HintMatch{cap: raw.len}
	for idx, m in raw {
		out << HintMatch{
			label:     labels[idx]
			kind:      m.kind
			text:      m.text
			row:       m.row
			start_col: m.start_col
			end_col:   m.end_col
		}
	}
	return out
}

// HintsState manages an active keyboard-driven hint selection overlay.
pub struct HintsState {
pub mut:
	active  bool
	action  HintAction = .open
	kind    HintKind   = .url
	typed   string
	matches []HintMatch
}

pub fn (mut self HintsState) activate(lines []string, kind HintKind, action HintAction) int {
	self.kind = kind
	self.action = action
	self.typed = ''
	self.matches = scan_hints(lines, kind)
	self.active = self.matches.len > 0
	return self.matches.len
}

pub fn (mut self HintsState) cancel() {
	self.active = false
	self.typed = ''
	self.matches = []
}

// feed_key advances incremental label selection. Esc cancels immediately.
pub fn (mut self HintsState) feed_key(ch u8) HintStepResult {
	if !self.active {
		return HintStepResult{
			status: .cancelled
		}
	}
	if ch == 0x1B {
		self.cancel()
		return HintStepResult{
			status: .cancelled
		}
	}
	if ch == 0x08 || ch == 0x7F {
		if self.typed.len > 0 {
			self.typed = self.typed[..self.typed.len - 1]
		}
		return HintStepResult{
			status: .pending
		}
	}
	self.typed += [ch].bytestr().to_lower()
	mut prefix_hits := 0
	mut exact := ?HintMatch(none)
	for m in self.matches {
		if m.label == self.typed {
			exact = m
			prefix_hits++
		} else if m.label.starts_with(self.typed) {
			prefix_hits++
		}
	}
	if m := exact {
		if prefix_hits == 1 {
			action := self.action
			self.cancel()
			return HintStepResult{
				status: .matched
				match_: m
				action: action
			}
		}
	}
	if prefix_hits == 0 {
		self.cancel()
		return HintStepResult{
			status: .no_match
		}
	}
	return HintStepResult{
		status: .pending
	}
}
