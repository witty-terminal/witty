module ui_runtime

import gg
import input
import sokol.sapp
import ui

fn physical_key(code gg.KeyCode) input.Key {
	n := int(code)
	name := match true {
		n >= 65 && n <= 90 { 'key_${u8(n + 32).ascii_str()}' }
		n >= 48 && n <= 57 { 'digit_${n - 48}' }
		n >= 320 && n <= 329 { 'numpad_${n - 320}' }
		else {
			match code.str() {
				'left', 'right', 'up', 'down' { 'arrow_${code}' }
				'left_bracket' { 'bracket_left' }
				'right_bracket' { 'bracket_right' }
				'apostrophe' { 'quote' }
				'grave_accent' { 'backquote' }
				'left_shift' { 'shift_left' }
				'right_shift' { 'shift_right' }
				'left_control' { 'control_left' }
				'right_control' { 'control_right' }
				'left_alt' { 'alt_left' }
				'right_alt' { 'alt_right' }
				'left_super' { 'meta_left' }
				'right_super' { 'meta_right' }
				'menu' { 'context_menu' }
				'kp_decimal', 'kp_divide', 'kp_multiply', 'kp_subtract',
				'kp_add', 'kp_enter', 'kp_equal' {
					'numpad_${code.str()[3..]}'
				}
				else { code.str() }
			}
		}
	}
	return input.key_from_name(name) or { input.Key.unidentified }
}

// is_non_text_key reports keys and modified chords that never produce a
// paired printable .char event and must be dispatched immediately without
// waiting in pending_key.
pub fn is_non_text_key(code gg.KeyCode, mods input.Mods) bool {
	if (mods.ctrl() && !mods.alt()) || mods.super_() {
		return true
	}
	n := int(code)
	return n == 0 || n == 161 || n == 162 || (n >= 256 && n <= 319) || n == 335 || n >= 340
}

fn key_event(event &gg.Event) input.KeyEvent {
	code := int(event.key_code)
	unshifted := if code >= 65 && code <= 90 {
		u32(code + 32)
	} else if code >= 32 && code <= 96 {
		u32(code)
	} else {
		u32(0)
	}
	mods := input.Mods.from_int(u16(event.modifiers & 0x0f))
	mut utf8 := ''
	mut consumed_mods := input.Mods{}
	// Map Ctrl+Shift+= (Ctrl++ on US layouts) so TriggerKeyUnicode '+' matches
	// the default increase_font_size binding via effective_mods().
	if event.key_code == .equal && mods.shift() && (mods.ctrl() || mods.super_()) && !mods.alt() {
		utf8 = '+'
		consumed_mods = input.Mods.init(true, false, false, false, false, false, input.SideInfo{})
	}
	return input.KeyEvent{
		key:                 physical_key(event.key_code)
		action:              if event.typ == .key_up {
			.release
		} else if event.key_repeat {
			.repeat
		} else {
			.press
		}
		mods:                mods
		consumed_mods:       consumed_mods
		utf8:                utf8
		unshifted_codepoint: unshifted
	}
}

pub fn dispatch_window_event(event &gg.Event) bool {
	return window_event(event)
}

fn window_event(event &gg.Event) bool {
	mut app := g_app
	if app == unsafe { nil } || !app.ready { return false }
	if event.typ != .char { app.flush_pending_key('') }
	match event.typ {
		.focused, .unfocused {
			app.focused = event.typ == .focused
			app.core.focus_event(app.focused)
			app.apply_focus()
			if !app.focused {
				$if windows {
					if g_win_quick_terminal_visible && app.runtime.config.quick_terminal_autohide {
						toggle_quick_terminal_platform(&app.runtime.config)
					}
				}
				app.update_preedit(none)
				app.mouse_buttons = 0
				app.mouse_pane = 0
				app.pointer_in_pane = false
				app.pointer_pane_id = 0
				app.scrollbar_dragging = false
				app.scrollbar_drag_pane = 0
				update_mouse_cursor(default_arrow_cursor())
			}
			return false
		}
		.mouse_leave {
			app.pointer_in_pane = false
			app.pointer_pane_id = 0
			update_mouse_cursor(default_arrow_cursor())
			return false
		}
		.mouse_enter {
			app.sync_pointer_cursor(f64(event.mouse_x), f64(event.mouse_y))
			return false
		}
		.iconified, .suspended {
			if app.active_tab >= 0 && app.active_tab < app.tabs.len {
				app.tabs[app.active_tab].set_panes_visible(false)
			}
			return false
		}
		.restored, .resumed {
			if app.active_tab >= 0 && app.active_tab < app.tabs.len {
				app.tabs[app.active_tab].set_panes_visible(true)
			}
			return false
		}
		.resized {
			$if linux {
				sync_window_opaque_region(&app.runtime.config, event.window_width,
					event.window_height, false)
			}
			return false
		}
		.quit_requested {
			if app.core.needs_confirm_quit() {
				sapp.cancel_quit()
				app.confirm_close()
				return true
			}
			return false
		}
		else {}
	}
	if event.typ == .key_down && event.key_code == .escape {
		app.update_preedit(none)
		if app.dialog != none || app.palette || app.context_menu != none {
			app.dialog = none
			app.palette = false
			app.palette_mode = .commands
			app.context_menu = none
			ui.focus('')
			return true
		}
	}
	if app.palette && event.typ == .key_down {
		match event.key_code {
			.up {
				app.palette_move_selection(-1)
				return true
			}
			.down {
				app.palette_move_selection(1)
				return true
			}
			.enter {
				app.palette_execute_selected()
				return true
			}
			else {}
		}
	}
	if app.dialog != none || app.palette || app.context_menu != none {
		if event.typ == .mouse_move {
			app.sync_pointer_cursor(f64(event.mouse_x), f64(event.mouse_y))
		}
		return false
	}
	if event.typ == .mouse_down {
		if mut pane := app.active_pane() {
			pane.find_pending = false
		}
	}
	if event.typ in [.key_down, .key_up, .char] {
		// An inspector text field keeps its keys.
		if ui.focused_id().starts_with('insp-') { return false }
		if current := app.active_pane() {
			focused := ui.focused_id() == 'find-query'
			if current.search && (focused || current.find_pending) {
				mut pane := unsafe { current }
				if event.typ == .key_down && event.key_code == .escape {
					pane.end_find()
					return true
				}
				if focused {
					pane.find_pending = false
					return false
				}
				// Focus is deferred until the first layout mounts the field.
				// Keep early text in the query and away from the PTY.
				if event.typ == .char && event.char_code >= 32 && event.char_code != 127
					&& event.modifiers & 8 == 0 && event.modifiers & 6 != 2 {
					pane.update_query(pane.query + rune(event.char_code).str())
				} else if event.typ == .key_down && event.key_code == .backspace && pane.query.len > 0 {
					chars := pane.query.runes()
					pane.update_query(chars[..chars.len - 1].string())
				}
				return true
			}
		}
		match event.typ {
			.key_down {
				mods := input.Mods.from_int(u16(event.modifiers & 0x0f))
				if is_non_text_key(event.key_code, mods) {
					app.dispatch_key(key_event(event))
				} else {
					app.pending_key = key_event(event)
				}
			}
			.key_up { app.dispatch_key(key_event(event)) }
			.char {
				if event.char_code >= 32 && event.char_code != 127 {
					app.update_preedit(none)
					text := rune(event.char_code).str()
					if _ := app.pending_key {
						app.flush_pending_key(text)
					} else if event.modifiers & 10 == 0 {
						app.dispatch_key(input.KeyEvent{ utf8: text })
					}
				}
			}
			else {}
		}
		return true
	}
	phase := match event.typ {
		.mouse_move { PointerPhase.move }
		.mouse_down { PointerPhase.down }
		.mouse_up { PointerPhase.up }
		.mouse_scroll { PointerPhase.scroll }
		else { return false }
	}
	button := match event.mouse_button {
		.left { input.MouseButton.left }
		.middle { input.MouseButton.middle }
		.right { input.MouseButton.right }
		else { input.MouseButton.unknown }
	}
	mods := input.Mods.from_int(u16(event.modifiers & 0x0f))
	return app.pointer_event(phase, button, f64(event.mouse_x), f64(event.mouse_y),
		f64(event.scroll_x), f64(event.scroll_y), mods)
}
