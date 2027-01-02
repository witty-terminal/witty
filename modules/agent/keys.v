module agent

import input

// encode_agent_key translates a named key plus modifier list (for example
// key="c", mods=["ctrl"] or key="tab", mods=["shift"]) into VT/xterm input
// bytes suitable for writing to a terminal session PTY.
pub fn encode_agent_key(key_name string, mods []string, action string) ![]u8 {
	act := action.trim_space().to_lower()
	if act.len > 0 && act !in ['press', 'repeat'] {
		return error('unsupported key action: ${action} (expected press or repeat)')
	}
	mut ctrl := false
	mut alt := false
	mut shift := false
	for raw_mod in mods {
		m := raw_mod.trim_space().to_lower()
		match m {
			'ctrl', 'control' { ctrl = true }
			'alt', 'meta', 'opt', 'option' { alt = true }
			'shift' { shift = true }
			'' {}
			else { return error('unsupported modifier: ${raw_mod}') }
		}
	}

	k := key_name.trim_space().to_lower()
	if k.len == 0 {
		return error('key name cannot be empty')
	}

	mut seq := []u8{}
	match k {
		'enter', 'return' {
			seq = [u8(0x0d)]
		}
		'tab' {
			seq = if shift { [u8(0x1b), `[`, `Z`] } else { [u8(0x09)] }
		}
		'escape', 'esc' {
			seq = [u8(0x1b)]
		}
		'backspace' {
			seq = [u8(0x7f)]
		}
		'space' {
			seq = if ctrl { [u8(0x00)] } else { [u8(` `)] }
		}
		'up', 'arrow_up' {
			seq = encode_csi_modified_cursor(`A`, shift, alt, ctrl)
		}
		'down', 'arrow_down' {
			seq = encode_csi_modified_cursor(`B`, shift, alt, ctrl)
		}
		'right', 'arrow_right' {
			seq = encode_csi_modified_cursor(`C`, shift, alt, ctrl)
		}
		'left', 'arrow_left' {
			seq = encode_csi_modified_cursor(`D`, shift, alt, ctrl)
		}
		'home' {
			seq = encode_csi_modified_cursor(`H`, shift, alt, ctrl)
		}
		'end' {
			seq = encode_csi_modified_cursor(`F`, shift, alt, ctrl)
		}
		'insert' {
			seq = encode_csi_tilde(2, shift, alt, ctrl)
		}
		'delete', 'del' {
			seq = encode_csi_tilde(3, shift, alt, ctrl)
		}
		'page_up', 'pageup', 'pgup' {
			seq = encode_csi_tilde(5, shift, alt, ctrl)
		}
		'page_down', 'pagedown', 'pgdn' {
			seq = encode_csi_tilde(6, shift, alt, ctrl)
		}
		'f1' { seq = [u8(0x1b), `O`, `P`] }
		'f2' { seq = [u8(0x1b), `O`, `Q`] }
		'f3' { seq = [u8(0x1b), `O`, `R`] }
		'f4' { seq = [u8(0x1b), `O`, `S`] }
		'f5' { seq = encode_csi_tilde(15, shift, alt, ctrl) }
		'f6' { seq = encode_csi_tilde(17, shift, alt, ctrl) }
		'f7' { seq = encode_csi_tilde(18, shift, alt, ctrl) }
		'f8' { seq = encode_csi_tilde(19, shift, alt, ctrl) }
		'f9' { seq = encode_csi_tilde(20, shift, alt, ctrl) }
		'f10' { seq = encode_csi_tilde(21, shift, alt, ctrl) }
		'f11' { seq = encode_csi_tilde(23, shift, alt, ctrl) }
		'f12' { seq = encode_csi_tilde(24, shift, alt, ctrl) }
		else {
			if k.len == 1 {
				ch := k[0]
				if ctrl && ch >= `a` && ch <= `z` {
					seq = [ch - `a` + 1]
				} else if ctrl && ch == `[` {
					seq = [u8(0x1b)]
				} else if ctrl && ch == `\\` {
					seq = [u8(0x1c)]
				} else if ctrl && ch == `]` {
					seq = [u8(0x1d)]
				} else if shift && ch >= `a` && ch <= `z` {
					seq = [ch - (`a` - `A`)]
				} else {
					seq = [ch]
				}
			} else {
				// Validate against input.Key names for clear diagnostics.
				_ = input.key_from_name(k) or {
					return error('unknown key name: ${key_name}')
				}
				return error('key not supported by agent encoder: ${key_name}')
			}
		}
	}

	// Prefix ESC for Alt+<key> on non-CSI sequences.
	if alt && (seq.len == 0 || seq[0] != 0x1b) {
		mut prefixed := []u8{cap: 1 + seq.len}
		prefixed << 0x1b
		prefixed << seq
		return prefixed
	}
	return seq
}

fn xterm_mod_param(shift bool, alt bool, ctrl bool) u8 {
	mut m := u8(1)
	if shift {
		m += 1
	}
	if alt {
		m += 2
	}
	if ctrl {
		m += 4
	}
	return m
}

fn encode_csi_modified_cursor(final_byte u8, shift bool, alt bool, ctrl bool) []u8 {
	m := xterm_mod_param(shift, alt, ctrl)
	if m == 1 {
		return [u8(0x1b), `[`, final_byte]
	}
	return [u8(0x1b), `[`, `1`, `;`, `0` + m, final_byte]
}

fn encode_csi_tilde(code int, shift bool, alt bool, ctrl bool) []u8 {
	m := xterm_mod_param(shift, alt, ctrl)
	if m == 1 {
		return '\x1b[${code}~'.bytes()
	}
	return '\x1b[${code};${m}~'.bytes()
}
