// Native C ABI exported by libwitty-vt.
//
// These wrappers keep opaque handles as void pointers at the V/C boundary.
// Their exported signatures match the public witty/vt headers; all behavior
// delegates to the terminal_c implementation.

module main

import input
import memalloc
import osc
import terminal_c

fn lib_vt_allocator(raw &memalloc.Allocator) ?&memalloc.Allocator {
	if isnil(raw) {
		return none
	}
	unsafe {
		return raw
	}
}

// ============================================================
// ABI versioning
// ============================================================

@[export: 'witty_vt_abi_version']
fn witty_vt_abi_version_export() u32 {
	return terminal_c.vt_abi_version
}

@[export: 'ghostty_vt_abi_version']
fn ghostty_vt_abi_version_export() u32 {
	return terminal_c.vt_abi_version
}

@[export: 'witty_vt_version_string']
fn witty_vt_version_string_export() &char {
	return &char(terminal_c.vt_version_str.str)
}

// ============================================================
// Key event
// ============================================================

@[export: 'ghostty_key_event_new']
fn ghostty_key_event_new_export(allocator &memalloc.Allocator, out &voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(out) {
		return .invalid_value
	}
	status, event := unsafe { terminal_c.key_event_new_alloc(lib_vt_allocator(allocator)) }
	unsafe {
		*out = voidptr(event)
	}
	return status
}

@[export: 'witty_key_event_new']
fn witty_key_event_new_export(allocator &memalloc.Allocator, out &voidptr) terminal_c.Result {
	return ghostty_key_event_new_export(allocator, out)
}

@[export: 'ghostty_key_event_free']
fn ghostty_key_event_free_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut event := unsafe { &terminal_c.KeyEvent(raw) }
	terminal_c.key_event_free(mut event)
}

@[export: 'witty_key_event_free']
fn witty_key_event_free_export(raw voidptr) {
	ghostty_key_event_free_export(raw)
}

@[export: 'ghostty_key_event_set_action']
fn ghostty_key_event_set_action_export(raw voidptr, action input.KeyAction) {
	if isnil(raw) {
		return
	}
	mut event := unsafe { &terminal_c.KeyEvent(raw) }
	event.set_action(action)
}

@[export: 'witty_key_event_set_action']
fn witty_key_event_set_action_export(raw voidptr, action input.KeyAction) {
	ghostty_key_event_set_action_export(raw, action)
}

@[export: 'ghostty_key_event_get_action']
fn ghostty_key_event_get_action_export(raw voidptr) input.KeyAction {
	if isnil(raw) {
		return .release
	}
	event := unsafe { &terminal_c.KeyEvent(raw) }
	return event.get_action()
}

@[export: 'witty_key_event_get_action']
fn witty_key_event_get_action_export(raw voidptr) input.KeyAction {
	return ghostty_key_event_get_action_export(raw)
}

@[export: 'ghostty_key_event_set_key']
fn ghostty_key_event_set_key_export(raw voidptr, key input.Key) {
	if isnil(raw) {
		return
	}
	mut event := unsafe { &terminal_c.KeyEvent(raw) }
	event.set_key(key)
}

@[export: 'witty_key_event_set_key']
fn witty_key_event_set_key_export(raw voidptr, key input.Key) {
	ghostty_key_event_set_key_export(raw, key)
}

@[export: 'ghostty_key_event_get_key']
fn ghostty_key_event_get_key_export(raw voidptr) input.Key {
	if isnil(raw) {
		return .unidentified
	}
	event := unsafe { &terminal_c.KeyEvent(raw) }
	return event.get_key()
}

@[export: 'witty_key_event_get_key']
fn witty_key_event_get_key_export(raw voidptr) input.Key {
	return ghostty_key_event_get_key_export(raw)
}

@[export: 'ghostty_key_event_set_mods']
fn ghostty_key_event_set_mods_export(raw voidptr, mods u16) {
	if isnil(raw) {
		return
	}
	mut event := unsafe { &terminal_c.KeyEvent(raw) }
	event.set_mods(input.Mods.from_int(mods))
}

@[export: 'witty_key_event_set_mods']
fn witty_key_event_set_mods_export(raw voidptr, mods u16) {
	ghostty_key_event_set_mods_export(raw, mods)
}

@[export: 'ghostty_key_event_get_mods']
fn ghostty_key_event_get_mods_export(raw voidptr) u16 {
	if isnil(raw) {
		return 0
	}
	event := unsafe { &terminal_c.KeyEvent(raw) }
	return event.get_mods().int()
}

@[export: 'witty_key_event_get_mods']
fn witty_key_event_get_mods_export(raw voidptr) u16 {
	return ghostty_key_event_get_mods_export(raw)
}

@[export: 'ghostty_key_event_set_consumed_mods']
fn ghostty_key_event_set_consumed_mods_export(raw voidptr, mods u16) {
	if isnil(raw) {
		return
	}
	mut event := unsafe { &terminal_c.KeyEvent(raw) }
	event.set_consumed_mods(input.Mods.from_int(mods))
}

@[export: 'witty_key_event_set_consumed_mods']
fn witty_key_event_set_consumed_mods_export(raw voidptr, mods u16) {
	ghostty_key_event_set_consumed_mods_export(raw, mods)
}

@[export: 'ghostty_key_event_get_consumed_mods']
fn ghostty_key_event_get_consumed_mods_export(raw voidptr) u16 {
	if isnil(raw) {
		return 0
	}
	event := unsafe { &terminal_c.KeyEvent(raw) }
	return event.get_consumed_mods().int()
}

@[export: 'witty_key_event_get_consumed_mods']
fn witty_key_event_get_consumed_mods_export(raw voidptr) u16 {
	return ghostty_key_event_get_consumed_mods_export(raw)
}

@[export: 'ghostty_key_event_set_composing']
fn ghostty_key_event_set_composing_export(raw voidptr, composing bool) {
	if isnil(raw) {
		return
	}
	mut event := unsafe { &terminal_c.KeyEvent(raw) }
	event.set_composing(composing)
}

@[export: 'witty_key_event_set_composing']
fn witty_key_event_set_composing_export(raw voidptr, composing bool) {
	ghostty_key_event_set_composing_export(raw, composing)
}

@[export: 'ghostty_key_event_get_composing']
fn ghostty_key_event_get_composing_export(raw voidptr) bool {
	if isnil(raw) {
		return false
	}
	event := unsafe { &terminal_c.KeyEvent(raw) }
	return event.get_composing()
}

@[export: 'witty_key_event_get_composing']
fn witty_key_event_get_composing_export(raw voidptr) bool {
	return ghostty_key_event_get_composing_export(raw)
}

@[export: 'ghostty_key_event_set_utf8']
fn ghostty_key_event_set_utf8_export(raw voidptr, utf8 &char, len uint) {
	if isnil(raw) {
		return
	}
	mut event := unsafe { &terminal_c.KeyEvent(raw) }
	// The C API borrows this buffer. `tos` constructs the matching non-owning V
	// string view; callers must keep it alive for the event's lifetime.
	event.event.utf8 = if isnil(utf8) { '' } else { unsafe { tos(&u8(utf8), int(len)) } }
}

@[export: 'witty_key_event_set_utf8']
fn witty_key_event_set_utf8_export(raw voidptr, utf8 &char, len uint) {
	ghostty_key_event_set_utf8_export(raw, utf8, len)
}

@[export: 'ghostty_key_event_get_utf8']
fn ghostty_key_event_get_utf8_export(raw voidptr, len &uint) &char {
	if isnil(raw) {
		if !isnil(len) {
			unsafe {
				*len = 0
			}
		}
		return &char(unsafe { nil })
	}
	event := unsafe { &terminal_c.KeyEvent(raw) }
	if !isnil(len) {
		unsafe {
			*len = uint(event.event.utf8.len)
		}
	}
	if event.event.utf8.len == 0 {
		return &char(unsafe { nil })
	}
	return event.event.utf8.str
}

@[export: 'witty_key_event_get_utf8']
fn witty_key_event_get_utf8_export(raw voidptr, len &uint) &char {
	return ghostty_key_event_get_utf8_export(raw, len)
}

@[export: 'ghostty_key_event_set_unshifted_codepoint']
fn ghostty_key_event_set_unshifted_codepoint_export(raw voidptr, codepoint u32) {
	if isnil(raw) {
		return
	}
	mut event := unsafe { &terminal_c.KeyEvent(raw) }
	event.set_unshifted_codepoint(codepoint)
}

@[export: 'witty_key_event_set_unshifted_codepoint']
fn witty_key_event_set_unshifted_codepoint_export(raw voidptr, codepoint u32) {
	ghostty_key_event_set_unshifted_codepoint_export(raw, codepoint)
}

@[export: 'ghostty_key_event_get_unshifted_codepoint']
fn ghostty_key_event_get_unshifted_codepoint_export(raw voidptr) u32 {
	if isnil(raw) {
		return 0
	}
	event := unsafe { &terminal_c.KeyEvent(raw) }
	return event.get_unshifted_codepoint()
}

@[export: 'witty_key_event_get_unshifted_codepoint']
fn witty_key_event_get_unshifted_codepoint_export(raw voidptr) u32 {
	return ghostty_key_event_get_unshifted_codepoint_export(raw)
}

// ============================================================
// Key encoder
// ============================================================

@[export: 'ghostty_key_encoder_new']
fn ghostty_key_encoder_new_export(allocator &memalloc.Allocator, out &voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(out) {
		return .invalid_value
	}
	status, encoder := unsafe { terminal_c.key_encoder_new_alloc(lib_vt_allocator(allocator)) }
	unsafe {
		*out = voidptr(encoder)
	}
	return status
}

@[export: 'witty_key_encoder_new']
fn witty_key_encoder_new_export(allocator &memalloc.Allocator, out &voidptr) terminal_c.Result {
	return ghostty_key_encoder_new_export(allocator, out)
}

@[export: 'ghostty_key_encoder_free']
fn ghostty_key_encoder_free_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut encoder := unsafe { &terminal_c.KeyEncoder(raw) }
	terminal_c.key_encoder_free(mut encoder)
}

@[export: 'witty_key_encoder_free']
fn witty_key_encoder_free_export(raw voidptr) {
	ghostty_key_encoder_free_export(raw)
}

@[export: 'ghostty_key_encoder_setopt']
fn ghostty_key_encoder_setopt_export(raw voidptr, option terminal_c.KeyEncoderOption, value voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) || isnil(value) {
		return
	}
	if !terminal_c.key_encoder_option_valid(option) { return }
	mut encoder := unsafe { &terminal_c.KeyEncoder(raw) }
	match option {
		.cursor_key_application, .keypad_key_application, .ignore_keypad_with_numlock, .alt_esc_prefix, .modify_other_keys_state_2 {
			encoder.setopt(option, terminal_c.KeyEncoderOptionValue(unsafe { *(&bool(value)) }))
		}
		.kitty_flags {
			encoder.setopt(option, terminal_c.KeyEncoderOptionValue(unsafe { *(&u8(value)) }))
		}
		.macos_option_as_alt {
			encoder.setopt(option, terminal_c.KeyEncoderOptionValue(unsafe {
				*(&input.OptionAsAlt(value))
			}))
		}
	}
}

@[export: 'witty_key_encoder_setopt']
fn witty_key_encoder_setopt_export(raw voidptr, option terminal_c.KeyEncoderOption, value voidptr) {
	ghostty_key_encoder_setopt_export(raw, option, value)
}

@[export: 'ghostty_key_encoder_encode']
fn ghostty_key_encoder_encode_export(encoder_raw voidptr, event_raw voidptr, out &u8, out_len uint, written &uint) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(encoder_raw) || isnil(event_raw) || isnil(written) {
		return .invalid_value
	}
	encoder := unsafe { &terminal_c.KeyEncoder(encoder_raw) }
	event := unsafe { &terminal_c.KeyEvent(event_raw) }
	mut output := if isnil(out) || out_len == 0 {
		[]u8{}
	} else {
		unsafe { out.vbytes(int(out_len)) }
	}
	status, required := encoder.encode(event, mut output)
	unsafe {
		*written = required
	}
	return status
}

@[export: 'witty_key_encoder_encode']
fn witty_key_encoder_encode_export(encoder_raw voidptr, event_raw voidptr, out &u8, out_len uint, written &uint) terminal_c.Result {
	return ghostty_key_encoder_encode_export(encoder_raw, event_raw, out, out_len, written)
}

// ============================================================
// OSC parser
// ============================================================

@[export: 'ghostty_osc_new']
fn ghostty_osc_new_export(allocator &memalloc.Allocator, out &voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(out) {
		return .invalid_value
	}
	status, parser := unsafe { terminal_c.osc_new_alloc(lib_vt_allocator(allocator)) }
	unsafe {
		*out = voidptr(parser)
	}
	return status
}

@[export: 'witty_osc_new']
fn witty_osc_new_export(allocator &memalloc.Allocator, out &voidptr) terminal_c.Result {
	return ghostty_osc_new_export(allocator, out)
}

@[export: 'ghostty_osc_free']
fn ghostty_osc_free_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut parser := unsafe { &terminal_c.OscParser(raw) }
	terminal_c.osc_free_alloc(mut parser)
}

@[export: 'witty_osc_free']
fn witty_osc_free_export(raw voidptr) {
	ghostty_osc_free_export(raw)
}

@[export: 'ghostty_osc_reset']
fn ghostty_osc_reset_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut parser := unsafe { &terminal_c.OscParser(raw) }
	parser.reset()
}

@[export: 'witty_osc_reset']
fn witty_osc_reset_export(raw voidptr) {
	ghostty_osc_reset_export(raw)
}

@[export: 'ghostty_osc_next']
fn ghostty_osc_next_export(raw voidptr, byte u8) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut parser := unsafe { &terminal_c.OscParser(raw) }
	parser.next(byte)
}

@[export: 'witty_osc_next']
fn witty_osc_next_export(raw voidptr, byte u8) {
	ghostty_osc_next_export(raw, byte)
}

@[export: 'ghostty_osc_end']
fn ghostty_osc_end_export(raw voidptr, terminator u8) voidptr {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return unsafe { nil }
	}
	mut parser := unsafe { &terminal_c.OscParser(raw) }
	command := parser.end_ptr(terminator) or { return unsafe { nil } }
	return voidptr(command)
}

@[export: 'witty_osc_end']
fn witty_osc_end_export(raw voidptr, terminator u8) voidptr {
	return ghostty_osc_end_export(raw, terminator)
}

@[export: 'ghostty_osc_command_type']
fn ghostty_osc_command_type_export(raw voidptr) osc.CommandType {
	if isnil(raw) {
		return .invalid
	}
	command := unsafe { &osc.Command(raw) }
	return command.key()
}

@[export: 'witty_osc_command_type']
fn witty_osc_command_type_export(raw voidptr) osc.CommandType {
	return ghostty_osc_command_type_export(raw)
}

@[export: 'ghostty_osc_command_data']
fn ghostty_osc_command_data_export(raw voidptr, data terminal_c.CommandData, out voidptr) bool {
	if isnil(raw) || isnil(out) || data != .change_window_title_str {
		return false
	}
	command := unsafe { &osc.Command(raw) }
	match command {
		osc.ChangeWindowTitle {
			unsafe {
				*(&voidptr(out)) = voidptr(command.value.str)
			}
		}
		else {
			return false
		}
	}
	return true
}

@[export: 'witty_osc_command_data']
fn witty_osc_command_data_export(raw voidptr, data terminal_c.CommandData, out voidptr) bool {
	return ghostty_osc_command_data_export(raw, data, out)
}

// ============================================================
// Paste and color utilities
// ============================================================

@[export: 'ghostty_paste_is_safe']
fn ghostty_paste_is_safe_export(data &char, len uint) bool {
	value := if isnil(data) { '' } else { unsafe { tos(&u8(data), int(len)) } }
	return terminal_c.paste_is_safe(value)
}

@[export: 'witty_paste_is_safe']
fn witty_paste_is_safe_export(data &char, len uint) bool {
	return ghostty_paste_is_safe_export(data, len)
}

@[export: 'ghostty_color_rgb_get']
fn ghostty_color_rgb_get_export(color terminal_c.RGB, r &u8, g &u8, b &u8) {
	red, green, blue := terminal_c.rgb_get(color)
	if !isnil(r) {
		unsafe {
			*r = red
		}
	}
	if !isnil(g) {
		unsafe {
			*g = green
		}
	}
	if !isnil(b) {
		unsafe {
			*b = blue
		}
	}
}

@[export: 'witty_color_rgb_get']
fn witty_color_rgb_get_export(color terminal_c.RGB, r &u8, g &u8, b &u8) {
	ghostty_color_rgb_get_export(color, r, g, b)
}

// ============================================================
// SGR parser
// ============================================================

@[export: 'ghostty_sgr_new']
fn ghostty_sgr_new_export(allocator &memalloc.Allocator, out &voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(out) {
		return .invalid_value
	}
	status, parser := unsafe { terminal_c.sgr_new_alloc(lib_vt_allocator(allocator)) }
	unsafe {
		*out = voidptr(parser)
	}
	return status
}

@[export: 'witty_sgr_new']
fn witty_sgr_new_export(allocator &memalloc.Allocator, out &voidptr) terminal_c.Result {
	return ghostty_sgr_new_export(allocator, out)
}

@[export: 'ghostty_sgr_free']
fn ghostty_sgr_free_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut parser := unsafe { &terminal_c.SgrParser(raw) }
	terminal_c.sgr_free(mut parser)
}

@[export: 'witty_sgr_free']
fn witty_sgr_free_export(raw voidptr) {
	ghostty_sgr_free_export(raw)
}

@[export: 'ghostty_sgr_reset']
fn ghostty_sgr_reset_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut parser := unsafe { &terminal_c.SgrParser(raw) }
	parser.reset()
}

@[export: 'witty_sgr_reset']
fn witty_sgr_reset_export(raw voidptr) {
	ghostty_sgr_reset_export(raw)
}

@[export: 'ghostty_sgr_set_params']
fn ghostty_sgr_set_params_export(raw voidptr, params &u16, separators &u8, len uint) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) || (isnil(params) && len > 0) {
		return .invalid_value
	}
	mut parser := unsafe { &terminal_c.SgrParser(raw) }
	return parser.set_params_raw(params, separators, len)
}

@[export: 'witty_sgr_set_params']
fn witty_sgr_set_params_export(raw voidptr, params &u16, separators &u8, len uint) terminal_c.Result {
	return ghostty_sgr_set_params_export(raw, params, separators, len)
}

@[export: 'ghostty_sgr_next']
fn ghostty_sgr_next_export(raw voidptr, out &terminal_c.SgrAttributeC) bool {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) || isnil(out) {
		return false
	}
	mut parser := unsafe { &terminal_c.SgrParser(raw) }
	attr := parser.next() or { return false }
	unsafe {
		*out = terminal_c.sgr_attribute_cval(attr)
	}
	return true
}

@[export: 'witty_sgr_next']
fn witty_sgr_next_export(raw voidptr, out &terminal_c.SgrAttributeC) bool {
	return ghostty_sgr_next_export(raw, out)
}

@[export: 'ghostty_sgr_unknown_full']
fn ghostty_sgr_unknown_full_export(unknown terminal_c.SgrUnknownC, out &voidptr) uint {
	ptr, len := terminal_c.sgr_unknown_full(unknown)
	if !isnil(out) {
		unsafe {
			*out = voidptr(ptr)
		}
	}
	return len
}

@[export: 'witty_sgr_unknown_full']
fn witty_sgr_unknown_full_export(unknown terminal_c.SgrUnknownC, out &voidptr) uint {
	return ghostty_sgr_unknown_full_export(unknown, out)
}

@[export: 'ghostty_sgr_unknown_partial']
fn ghostty_sgr_unknown_partial_export(unknown terminal_c.SgrUnknownC, out &voidptr) uint {
	ptr, len := terminal_c.sgr_unknown_partial(unknown)
	if !isnil(out) {
		unsafe {
			*out = voidptr(ptr)
		}
	}
	return len
}

@[export: 'witty_sgr_unknown_partial']
fn witty_sgr_unknown_partial_export(unknown terminal_c.SgrUnknownC, out &voidptr) uint {
	return ghostty_sgr_unknown_partial_export(unknown, out)
}

@[export: 'ghostty_sgr_attribute_tag']
fn ghostty_sgr_attribute_tag_export(attr terminal_c.SgrAttributeC) terminal_c.SgrAttributeTagC {
	return attr.tag
}

@[export: 'witty_sgr_attribute_tag']
fn witty_sgr_attribute_tag_export(attr terminal_c.SgrAttributeC) terminal_c.SgrAttributeTagC {
	return attr.tag
}

@[export: 'ghostty_sgr_attribute_value']
fn ghostty_sgr_attribute_value_export(attr &terminal_c.SgrAttributeC) voidptr {
	if isnil(attr) {
		return unsafe { nil }
	}
	return voidptr(&attr.value)
}

@[export: 'witty_sgr_attribute_value']
fn witty_sgr_attribute_value_export(attr &terminal_c.SgrAttributeC) voidptr {
	return ghostty_sgr_attribute_value_export(attr)
}

// ============================================================
// Terminal engine
// ============================================================

@[export: 'witty_vt_terminal_new']
fn witty_vt_terminal_new_export(allocator &memalloc.Allocator, opts &terminal_c.TerminalOptionsC, out &voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(out) {
		return .invalid_value
	}
	opt_val := if isnil(opts) {
		?(&terminal_c.TerminalOptionsC)(none)
	} else {
		?(&terminal_c.TerminalOptionsC)(unsafe { opts })
	}
	status, handle := unsafe { terminal_c.terminal_new_alloc(lib_vt_allocator(allocator), opt_val) }
	unsafe {
		*out = voidptr(handle)
	}
	return status
}

@[export: 'witty_vt_terminal_free']
fn witty_vt_terminal_free_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	terminal_c.terminal_free(mut handle)
}

@[export: 'witty_vt_terminal_reset']
fn witty_vt_terminal_reset_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	handle.reset()
}

@[export: 'witty_vt_terminal_feed']
fn witty_vt_terminal_feed_export(raw voidptr, bytes &u8, len uint) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.feed(bytes, len)
}

@[export: 'witty_vt_terminal_write_until']
fn witty_vt_terminal_write_until_export(raw voidptr, bytes &u8, len uint, boundary_mask u32, out &terminal_c.WriteResultC) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.write_until(bytes, len, boundary_mask, out)
}

@[export: 'witty_vt_memory_usage']
fn witty_vt_memory_usage_export(raw voidptr, out &terminal_c.MemoryUsageC) terminal_c.Result {
	if isnil(raw) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.memory_usage(out)
}

@[export: 'witty_vt_terminal_set_reply_callback']
fn witty_vt_terminal_set_reply_callback_export(raw voidptr, cb terminal_c.TerminalReplyFn, ctx voidptr) {
	if isnil(raw) {
		return
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	handle.set_reply_callback(cb, ctx)
}

@[export: 'witty_vt_terminal_reply_pending']
fn witty_vt_terminal_reply_pending_export(raw voidptr) uint {
	if isnil(raw) {
		return 0
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.reply_len
}

@[export: 'witty_vt_terminal_drain_replies']
fn witty_vt_terminal_drain_replies_export(raw voidptr, out_buf &u8, out_buf_size uint, out_len &uint) terminal_c.Result {
	if isnil(raw) {
		return .invalid_value
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.drain_replies(out_buf, out_buf_size, out_len)
}

@[export: 'witty_vt_terminal_dirty_rows']
fn witty_vt_terminal_dirty_rows_export(raw voidptr, out_dirty_flags &bool, len uint) terminal_c.Result {
	if isnil(raw) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.dirty_rows(out_dirty_flags, len)
}

@[export: 'witty_vt_terminal_clear_dirty']
fn witty_vt_terminal_clear_dirty_export(raw voidptr) {
	if isnil(raw) {
		return
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	handle.clear_dirty()
}

@[export: 'witty_vt_terminal_resize']
fn witty_vt_terminal_resize_export(raw voidptr, cols u16, rows u16) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.resize(cols, rows)
}

@[export: 'witty_vt_terminal_get_size']
fn witty_vt_terminal_get_size_export(raw voidptr, cols &u16, rows &u16) {
	if isnil(raw) {
		return
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	if !isnil(cols) {
		unsafe {
			*cols = handle.term.cols
		}
	}
	if !isnil(rows) {
		unsafe {
			*rows = handle.term.rows
		}
	}
}

@[export: 'witty_vt_terminal_active_screen']
fn witty_vt_terminal_active_screen_export(raw voidptr) terminal_c.ScreenKeyC {
	if isnil(raw) {
		return .primary
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.active_screen()
}

@[export: 'witty_vt_terminal_get_cursor']
fn witty_vt_terminal_get_cursor_export(raw voidptr, out &terminal_c.TerminalCursorC) terminal_c.Result {
	if isnil(raw) || isnil(out) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	unsafe {
		*out = handle.get_cursor()
	}
	return .success
}

@[export: 'witty_vt_terminal_get_title']
fn witty_vt_terminal_get_title_export(raw voidptr, out_len &uint) &char {
	if isnil(raw) {
		if !isnil(out_len) {
			unsafe {
				*out_len = 0
			}
		}
		return &char(unsafe { nil })
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	if !isnil(out_len) {
		unsafe {
			*out_len = handle.title_len
		}
	}
	if isnil(handle.title_ptr) {
		return &char(unsafe { nil })
	}
	return &char(handle.title_ptr)
}

@[export: 'witty_vt_terminal_title']
fn witty_vt_terminal_title_export(raw voidptr, out_len &uint) &char {
	return witty_vt_terminal_get_title_export(raw, out_len)
}

@[export: 'witty_vt_terminal_get_cwd']
fn witty_vt_terminal_get_cwd_export(raw voidptr, out_len &uint) &char {
	if isnil(raw) {
		if !isnil(out_len) {
			unsafe {
				*out_len = 0
			}
		}
		return &char(unsafe { nil })
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	if !isnil(out_len) {
		unsafe {
			*out_len = handle.cwd_len
		}
	}
	if isnil(handle.cwd_ptr) {
		return &char(unsafe { nil })
	}
	return &char(handle.cwd_ptr)
}

@[export: 'witty_vt_terminal_cwd']
fn witty_vt_terminal_cwd_export(raw voidptr, out_len &uint) &char {
	return witty_vt_terminal_get_cwd_export(raw, out_len)
}

@[export: 'witty_vt_terminal_get_mode']
fn witty_vt_terminal_get_mode_export(raw voidptr, mode_num u16, ansi bool, out_enabled &bool) bool {
	if isnil(raw) {
		return false
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.get_mode(mode_num, ansi, out_enabled)
}

@[export: 'witty_vt_terminal_get_modes']
fn witty_vt_terminal_get_modes_export(raw voidptr, out &terminal_c.TerminalModesC) terminal_c.Result {
	if isnil(raw) || isnil(out) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	unsafe {
		*out = handle.get_modes()
	}
	return .success
}

@[export: 'witty_vt_terminal_modes']
fn witty_vt_terminal_modes_export(raw voidptr, out &terminal_c.TerminalModesC) terminal_c.Result {
	return witty_vt_terminal_get_modes_export(raw, out)
}

@[export: 'witty_vt_terminal_scrollback_rows']
fn witty_vt_terminal_scrollback_rows_export(raw voidptr) uint {
	if isnil(raw) {
		return 0
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.scrollback_rows()
}

@[export: 'witty_vt_terminal_scrollback']
fn witty_vt_terminal_scrollback_export(raw voidptr) uint {
	return witty_vt_terminal_scrollback_rows_export(raw)
}

@[export: 'witty_vt_terminal_total_rows']
fn witty_vt_terminal_total_rows_export(raw voidptr) uint {
	if isnil(raw) {
		return 0
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.total_rows()
}

@[export: 'witty_vt_terminal_scroll_viewport']
fn witty_vt_terminal_scroll_viewport_export(raw voidptr, delta i32) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.scroll_viewport(int(delta))
}

@[export: 'witty_vt_terminal_scroll_to_top']
fn witty_vt_terminal_scroll_to_top_export(raw voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.scroll_to_top()
}

@[export: 'witty_vt_terminal_scroll_to_bottom']
fn witty_vt_terminal_scroll_to_bottom_export(raw voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	mut handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.scroll_to_bottom()
}

@[export: 'witty_vt_terminal_scrollback_line']
fn witty_vt_terminal_scrollback_line_export(raw voidptr, row_index uint, out_cells &terminal_c.CellC, max_cells uint, out_len &uint) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.scrollback_line(row_index, out_cells, max_cells, out_len)
}

@[export: 'witty_vt_terminal_scrollback_text']
fn witty_vt_terminal_scrollback_text_export(raw voidptr, row_index uint, out_buf &u8, out_buf_size uint, out_len &uint) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.scrollback_text(row_index, out_buf, out_buf_size, out_len)
}

@[export: 'witty_vt_terminal_set_key_encoder_opts']
fn witty_vt_terminal_set_key_encoder_opts_export(term_raw voidptr, encoder_raw voidptr) {
	if isnil(term_raw) || isnil(encoder_raw) {
		return
	}
	handle := unsafe { &terminal_c.TerminalHandle(term_raw) }
	mut encoder := unsafe { &terminal_c.KeyEncoder(encoder_raw) }
	handle.sync_key_encoder(mut encoder)
}

@[export: 'witty_vt_terminal_bell_count']
fn witty_vt_terminal_bell_count_export(raw voidptr) u64 {
	if isnil(raw) {
		return 0
	}
	handle := unsafe { &terminal_c.TerminalHandle(raw) }
	return handle.bell_count
}

// ============================================================
// RenderState & snapshot
// ============================================================

@[export: 'witty_vt_render_state_new']
fn witty_vt_render_state_new_export(allocator &memalloc.Allocator, out &voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(out) {
		return .invalid_value
	}
	status, handle := unsafe { terminal_c.render_state_new_alloc(lib_vt_allocator(allocator)) }
	unsafe {
		*out = voidptr(handle)
	}
	return status
}

@[export: 'witty_vt_render_state_free']
fn witty_vt_render_state_free_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut handle := unsafe { &terminal_c.RenderStateHandle(raw) }
	terminal_c.render_state_free(mut handle)
}

@[export: 'witty_vt_render_state_update']
fn witty_vt_render_state_update_export(state_raw voidptr, term_raw voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(state_raw) || isnil(term_raw) {
		return .invalid_value
	}
	mut state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	mut term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	state.update(mut term)
	return .success
}

@[export: 'witty_vt_render_state_get_info']
fn witty_vt_render_state_get_info_export(state_raw voidptr, out &terminal_c.RenderInfoC) terminal_c.Result {
	if isnil(state_raw) || isnil(out) {
		return .invalid_value
	}
	state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	unsafe {
		*out = state.get_info()
	}
	return .success
}

@[export: 'witty_vt_render_state_get_dirty_rows']
fn witty_vt_render_state_get_dirty_rows_export(state_raw voidptr, out_dirty_flags &bool, len uint) terminal_c.Result {
	if isnil(state_raw) {
		return .invalid_value
	}
	state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	return state.get_dirty_rows(out_dirty_flags, len)
}

@[export: 'witty_vt_render_state_next_dirty_row']
fn witty_vt_render_state_next_dirty_row_export(state_raw voidptr, cursor &uint, out_y &u16, out_info &terminal_c.RenderRowInfoC) bool {
	if isnil(state_raw) {
		return false
	}
	state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	return state.next_dirty_row(cursor, out_y, out_info)
}

@[export: 'witty_vt_render_state_clear_dirty']
fn witty_vt_render_state_clear_dirty_export(state_raw voidptr) {
	if isnil(state_raw) {
		return
	}
	mut state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	state.clear_dirty()
}

@[export: 'witty_vt_render_state_get_row']
fn witty_vt_render_state_get_row_export(state_raw voidptr, y u16, out &terminal_c.RenderRowInfoC) terminal_c.Result {
	if isnil(state_raw) {
		return .invalid_value
	}
	state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	return state.get_row(y, out)
}

@[export: 'witty_vt_render_state_get_row_cells']
fn witty_vt_render_state_get_row_cells_export(state_raw voidptr, y u16, out_cells &terminal_c.CellC, max_cells uint, out_count &uint) terminal_c.Result {
	if isnil(state_raw) {
		return .invalid_value
	}
	state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	return state.get_row_cells(y, out_cells, max_cells, out_count)
}

@[export: 'witty_vt_render_state_get_cell_grapheme']
fn witty_vt_render_state_get_cell_grapheme_export(state_raw voidptr, x u16, y u16, out_cps &u32, max_cps uint, out_count &uint) terminal_c.Result {
	if isnil(state_raw) {
		return .invalid_value
	}
	state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	return state.get_cell_grapheme(x, y, out_cps, max_cps, out_count)
}

@[export: 'witty_vt_render_state_get_palette']
fn witty_vt_render_state_get_palette_export(state_raw voidptr, out_256 &terminal_c.RGB) terminal_c.Result {
	if isnil(state_raw) {
		return .invalid_value
	}
	state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	return state.get_palette(out_256)
}

@[export: 'witty_vt_terminal_snapshot']
fn witty_vt_terminal_snapshot_export(term_raw voidptr, state_raw voidptr, out &terminal_c.RenderInfoC) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(term_raw) || isnil(state_raw) {
		return .invalid_value
	}
	mut term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	mut state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	state.update(mut term)
	if !isnil(out) {
		unsafe {
			*out = state.get_info()
		}
	}
	return .success
}

// ============================================================
// Formatter
// ============================================================

@[export: 'witty_vt_formatter_new']
fn witty_vt_formatter_new_export(allocator &memalloc.Allocator, term_raw voidptr, opts &terminal_c.FormatterOptionsC, out &voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(out) || isnil(term_raw) {
		return .invalid_value
	}
	term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	opt_val := if isnil(opts) {
		?(&terminal_c.FormatterOptionsC)(none)
	} else {
		?(&terminal_c.FormatterOptionsC)(unsafe { opts })
	}
	status, handle := unsafe { terminal_c.formatter_new_alloc(lib_vt_allocator(allocator), term, opt_val) }
	unsafe {
		*out = voidptr(handle)
	}
	return status
}

@[export: 'witty_vt_formatter_free']
fn witty_vt_formatter_free_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut handle := unsafe { &terminal_c.FormatterHandle(raw) }
	terminal_c.formatter_free(mut handle)
}

@[export: 'witty_vt_formatter_format_buf']
fn witty_vt_formatter_format_buf_export(raw voidptr, out_buf &u8, out_buf_size uint, out_len &uint) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.FormatterHandle(raw) }
	return handle.format_buf(out_buf, out_buf_size, out_len)
}

@[export: 'witty_vt_formatter_format_alloc']
fn witty_vt_formatter_format_alloc_export(raw voidptr, allocator &memalloc.Allocator, out_buf &&u8, out_len &uint) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.FormatterHandle(raw) }
	return unsafe { handle.format_alloc(lib_vt_allocator(allocator), out_buf, out_len) }
}

@[export: 'witty_vt_string_free']
fn witty_vt_string_free_export(allocator &memalloc.Allocator, ptr &u8, len uint) {
	terminal_c.ensure_runtime_thread()
	unsafe {
		terminal_c.string_free(lib_vt_allocator(allocator), ptr, len)
	}
}

// ============================================================
// Binary snapshot streaming
// ============================================================

@[export: 'witty_vt_terminal_snapshot_stream']
fn witty_vt_terminal_snapshot_stream_export(term_raw voidptr, opts &terminal_c.SnapshotOptionsC, write_fn terminal_c.SnapshotWriteFn, ctx voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(term_raw) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.TerminalHandle(term_raw) }
	opt_val := if isnil(opts) {
		?(&terminal_c.SnapshotOptionsC)(none)
	} else {
		?(&terminal_c.SnapshotOptionsC)(unsafe { opts })
	}
	return handle.snapshot_stream(opt_val, write_fn, ctx)
}

@[export: 'witty_vt_terminal_snapshot_alloc']
fn witty_vt_terminal_snapshot_alloc_export(term_raw voidptr, opts &terminal_c.SnapshotOptionsC, allocator &memalloc.Allocator, out_buf &&u8, out_len &uint) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(term_raw) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.TerminalHandle(term_raw) }
	opt_val := if isnil(opts) {
		?(&terminal_c.SnapshotOptionsC)(none)
	} else {
		?(&terminal_c.SnapshotOptionsC)(unsafe { opts })
	}
	return unsafe { handle.snapshot_alloc(opt_val, lib_vt_allocator(allocator), out_buf, out_len) }
}

@[export: 'witty_vt_snapshot_free']
fn witty_vt_snapshot_free_export(allocator &memalloc.Allocator, ptr &u8, len uint) {
	terminal_c.ensure_runtime_thread()
	unsafe {
		terminal_c.snapshot_free(lib_vt_allocator(allocator), ptr, len)
	}
}

// ============================================================
// Tier 3: Search, Selection, GridRef, Kitty graphics, lock-split RenderState
// ============================================================

@[export: 'witty_vt_search_new']
fn witty_vt_search_new_export(allocator &memalloc.Allocator, term_raw voidptr, out &voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(out) || isnil(term_raw) {
		return .invalid_value
	}
	term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	status, handle := unsafe { terminal_c.search_new_alloc(lib_vt_allocator(allocator), term) }
	unsafe {
		*out = voidptr(handle)
	}
	return status
}

@[export: 'witty_vt_search_free']
fn witty_vt_search_free_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut handle := unsafe { &terminal_c.SearchHandle(raw) }
	terminal_c.search_free(mut handle)
}

@[export: 'witty_vt_search_set_query']
fn witty_vt_search_set_query_export(raw voidptr, needle &u8, needle_len uint, opts &terminal_c.SearchOptionsC) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return .invalid_value
	}
	mut handle := unsafe { &terminal_c.SearchHandle(raw) }
	opt_val := if isnil(opts) {
		?(&terminal_c.SearchOptionsC)(none)
	} else {
		?(&terminal_c.SearchOptionsC)(unsafe { opts })
	}
	return handle.set_query(needle, needle_len, opt_val)
}

@[export: 'witty_vt_search_match_count']
fn witty_vt_search_match_count_export(raw voidptr) uint {
	if isnil(raw) {
		return 0
	}
	handle := unsafe { &terminal_c.SearchHandle(raw) }
	return handle.match_count()
}

@[export: 'witty_vt_search_get_match']
fn witty_vt_search_get_match_export(raw voidptr, index uint, out &terminal_c.SearchMatchC) bool {
	if isnil(raw) {
		return false
	}
	handle := unsafe { &terminal_c.SearchHandle(raw) }
	return handle.get_match(index, out)
}

@[export: 'witty_vt_selection_set']
fn witty_vt_selection_set_export(term_raw voidptr, range &terminal_c.SelectionRangeC) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(term_raw) {
		return .invalid_value
	}
	mut term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	return term.selection_set(range)
}

@[export: 'witty_vt_selection_get']
fn witty_vt_selection_get_export(term_raw voidptr, out &terminal_c.SelectionRangeC) terminal_c.Result {
	if isnil(term_raw) {
		return .invalid_value
	}
	term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	return term.selection_get(out)
}

@[export: 'witty_vt_selection_clear']
fn witty_vt_selection_clear_export(term_raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(term_raw) {
		return
	}
	mut term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	term.selection_clear()
}

@[export: 'witty_vt_grid_ref_track']
fn witty_vt_grid_ref_track_export(term_raw voidptr, row u32, col u16, out &voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(term_raw) || isnil(out) {
		return .invalid_value
	}
	mut term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	status, handle := unsafe { terminal_c.grid_ref_track(mut term, row, col) }
	unsafe {
		*out = voidptr(handle)
	}
	return status
}

@[export: 'witty_vt_grid_ref_resolve']
fn witty_vt_grid_ref_resolve_export(raw voidptr, out &terminal_c.GridCoordC) terminal_c.Result {
	if isnil(raw) {
		return .invalid_value
	}
	handle := unsafe { &terminal_c.GridRefHandle(raw) }
	return handle.resolve(out)
}

@[export: 'witty_vt_grid_ref_untrack']
fn witty_vt_grid_ref_untrack_export(raw voidptr) {
	terminal_c.ensure_runtime_thread()
	if isnil(raw) {
		return
	}
	mut handle := unsafe { &terminal_c.GridRefHandle(raw) }
	terminal_c.grid_ref_untrack(mut handle)
}

@[export: 'witty_vt_kitty_image_count']
fn witty_vt_kitty_image_count_export(term_raw voidptr) uint {
	if isnil(term_raw) {
		return 0
	}
	term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	return term.kitty_image_count()
}

@[export: 'witty_vt_kitty_image_get']
fn witty_vt_kitty_image_get_export(term_raw voidptr, image_id u32, out &terminal_c.ImageInfoC) terminal_c.Result {
	if isnil(term_raw) {
		return .invalid_value
	}
	term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	return term.kitty_image_get(image_id, out)
}

@[export: 'witty_vt_kitty_next_placement']
fn witty_vt_kitty_next_placement_export(term_raw voidptr, cursor &uint, out &terminal_c.ImagePlacementC) bool {
	if isnil(term_raw) {
		return false
	}
	term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	return term.kitty_next_placement(cursor, out)
}

@[export: 'witty_vt_render_state_begin_update']
fn witty_vt_render_state_begin_update_export(state_raw voidptr, term_raw voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(state_raw) || isnil(term_raw) {
		return .invalid_value
	}
	mut state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	mut term := unsafe { &terminal_c.TerminalHandle(term_raw) }
	return state.begin_update(mut term)
}

@[export: 'witty_vt_render_state_end_update']
fn witty_vt_render_state_end_update_export(state_raw voidptr) terminal_c.Result {
	terminal_c.ensure_runtime_thread()
	if isnil(state_raw) {
		return .invalid_value
	}
	mut state := unsafe { &terminal_c.RenderStateHandle(state_raw) }
	return state.end_update()
}
