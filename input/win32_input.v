// Copyright 2026 The Witty Terminal Authors
// SPDX-License-Identifier: MIT

module input

import io

// win32_encode_writer encodes a KeyEvent in Win32-Input-Mode (CSI ?9001h):
// ESC [ <Vk> ; <Sc> ; <Uc> ; <Kd> ; <Cs> ; <Rc> _
// See: https://github.com/microsoft/terminal/blob/main/doc/specs/%234999%20-%20Improved%20keyboard%20handling%20in%20Conpty.md
fn win32_encode_writer(mut writer io.Writer, event KeyEvent, _opts Options) ! {
	if event.composing {
		return
	}

	vk, enhanced := win32_virtual_key(event.key)
	kd := if event.action == .release { u64(0) } else { u64(1) }
	cs := win32_control_key_state(event.mods, enhanced)
	rc := u64(1)

	mut unicode_val := u32(0)
	if event.utf8.len > 0 && source_utf8_validate(event.utf8) {
		runes := event.utf8.runes()
		if runes.len > 1 && vk == 0 {
			for r in runes {
				win32_write_sequence(mut writer, 0, 0, u32(r), kd, cs, rc)!
			}
			return
		}
		if runes.len == 1 {
			unicode_val = u32(runes[0])
		}
	}
	if unicode_val == 0 {
		unicode_val = win32_fallback_unicode(event)
	}

	if vk == 0 && unicode_val == 0 {
		return
	}
	win32_write_sequence(mut writer, vk, 0, unicode_val, kd, cs, rc)!
}

fn win32_write_sequence(mut writer io.Writer, vk u16, sc u16, uc u32, kd u64, cs u32, rc u64) ! {
	key_write_all(mut writer, '\x1b[')!
	key_write_decimal(mut writer, u64(vk))!
	key_write_byte(mut writer, `;`)!
	key_write_decimal(mut writer, u64(sc))!
	key_write_byte(mut writer, `;`)!
	key_write_decimal(mut writer, u64(uc))!
	key_write_byte(mut writer, `;`)!
	key_write_decimal(mut writer, kd)!
	key_write_byte(mut writer, `;`)!
	key_write_decimal(mut writer, u64(cs))!
	key_write_byte(mut writer, `;`)!
	key_write_decimal(mut writer, rc)!
	key_write_byte(mut writer, `_`)!
}

fn win32_control_key_state(mods Mods, enhanced bool) u32 {
	mut state := u32(0)
	sides := mods.sides()
	if mods.alt() {
		state |= if sides.alt() == .right { u32(0x0001) } else { u32(0x0002) }
	}
	if mods.ctrl() {
		state |= if sides.ctrl() == .right { u32(0x0004) } else { u32(0x0008) }
	}
	if mods.shift() {
		state |= u32(0x0010)
	}
	if mods.num_lock() {
		state |= u32(0x0020)
	}
	if mods.caps_lock() {
		state |= u32(0x0080)
	}
	if enhanced {
		state |= u32(0x0100)
	}
	return state
}

fn win32_fallback_unicode(event KeyEvent) u32 {
	match event.key {
		.enter, .numpad_enter { return u32(0x0D) }
		.backspace { return u32(0x08) }
		.tab { return u32(0x09) }
		.escape { return u32(0x1B) }
		.space { return u32(` `) }
		else {}
	}
	if event.unshifted_codepoint != 0 {
		cp := event.unshifted_codepoint
		if event.mods.ctrl() && !event.mods.alt() && !event.mods.super_() {
			if cp >= u32(`a`) && cp <= u32(`z`) {
				return cp - u32(`a`) + 1
			}
			if cp >= u32(`A`) && cp <= u32(`Z`) {
				return cp - u32(`A`) + 1
			}
		}
		if event.mods.empty() && cp >= 0x20 && cp < 0x7F {
			return cp
		}
	}
	return 0
}

pub fn win32_virtual_key(key Key) (u16, bool) {
	return match key {
		.key_a { u16(0x41), false }
		.key_b { u16(0x42), false }
		.key_c { u16(0x43), false }
		.key_d { u16(0x44), false }
		.key_e { u16(0x45), false }
		.key_f { u16(0x46), false }
		.key_g { u16(0x47), false }
		.key_h { u16(0x48), false }
		.key_i { u16(0x49), false }
		.key_j { u16(0x4A), false }
		.key_k { u16(0x4B), false }
		.key_l { u16(0x4C), false }
		.key_m { u16(0x4D), false }
		.key_n { u16(0x4E), false }
		.key_o { u16(0x4F), false }
		.key_p { u16(0x50), false }
		.key_q { u16(0x51), false }
		.key_r { u16(0x52), false }
		.key_s { u16(0x53), false }
		.key_t { u16(0x54), false }
		.key_u { u16(0x55), false }
		.key_v { u16(0x56), false }
		.key_w { u16(0x57), false }
		.key_x { u16(0x58), false }
		.key_y { u16(0x59), false }
		.key_z { u16(0x5A), false }
		.digit_0 { u16(0x30), false }
		.digit_1 { u16(0x31), false }
		.digit_2 { u16(0x32), false }
		.digit_3 { u16(0x33), false }
		.digit_4 { u16(0x34), false }
		.digit_5 { u16(0x35), false }
		.digit_6 { u16(0x36), false }
		.digit_7 { u16(0x37), false }
		.digit_8 { u16(0x38), false }
		.digit_9 { u16(0x39), false }
		.backspace { u16(0x08), false }
		.tab { u16(0x09), false }
		.enter { u16(0x0D), false }
		.shift_left, .shift_right { u16(0x10), false }
		.control_left { u16(0x11), false }
		.control_right { u16(0x11), true }
		.alt_left { u16(0x12), false }
		.alt_right { u16(0x12), true }
		.pause { u16(0x13), false }
		.caps_lock { u16(0x14), false }
		.escape { u16(0x1B), false }
		.space { u16(0x20), false }
		.page_up { u16(0x21), true }
		.page_down { u16(0x22), true }
		.end { u16(0x23), true }
		.home { u16(0x24), true }
		.arrow_left { u16(0x25), true }
		.arrow_up { u16(0x26), true }
		.arrow_right { u16(0x27), true }
		.arrow_down { u16(0x28), true }
		.print_screen { u16(0x2C), true }
		.insert { u16(0x2D), true }
		.delete { u16(0x2E), true }
		.meta_left { u16(0x5B), false }
		.meta_right { u16(0x5C), false }
		.context_menu { u16(0x5D), false }
		.numpad_0 { u16(0x60), false }
		.numpad_1 { u16(0x61), false }
		.numpad_2 { u16(0x62), false }
		.numpad_3 { u16(0x63), false }
		.numpad_4 { u16(0x64), false }
		.numpad_5 { u16(0x65), false }
		.numpad_6 { u16(0x66), false }
		.numpad_7 { u16(0x67), false }
		.numpad_8 { u16(0x68), false }
		.numpad_9 { u16(0x69), false }
		.numpad_multiply { u16(0x6A), false }
		.numpad_add { u16(0x6B), false }
		.numpad_separator { u16(0x6C), false }
		.numpad_subtract { u16(0x6D), false }
		.numpad_decimal { u16(0x6E), false }
		.numpad_divide { u16(0x6F), true }
		.numpad_enter { u16(0x0D), true }
		.f1 { u16(0x70), false }
		.f2 { u16(0x71), false }
		.f3 { u16(0x72), false }
		.f4 { u16(0x73), false }
		.f5 { u16(0x74), false }
		.f6 { u16(0x75), false }
		.f7 { u16(0x76), false }
		.f8 { u16(0x77), false }
		.f9 { u16(0x78), false }
		.f10 { u16(0x79), false }
		.f11 { u16(0x7A), false }
		.f12 { u16(0x7B), false }
		.f13 { u16(0x7C), false }
		.f14 { u16(0x7D), false }
		.f15 { u16(0x7E), false }
		.f16 { u16(0x7F), false }
		.f17 { u16(0x80), false }
		.f18 { u16(0x81), false }
		.f19 { u16(0x82), false }
		.f20 { u16(0x83), false }
		.f21 { u16(0x84), false }
		.f22 { u16(0x85), false }
		.f23 { u16(0x86), false }
		.f24 { u16(0x87), false }
		.num_lock { u16(0x90), false }
		.scroll_lock { u16(0x91), false }
		.semicolon { u16(0xBA), false }
		.equal { u16(0xBB), false }
		.comma { u16(0xBC), false }
		.minus { u16(0xBD), false }
		.period { u16(0xBE), false }
		.slash { u16(0xBF), false }
		.backquote { u16(0xC0), false }
		.bracket_left { u16(0xDB), false }
		.backslash { u16(0xDC), false }
		.bracket_right { u16(0xDD), false }
		.quote { u16(0xDE), false }
		else { u16(0), false }
	}
}
