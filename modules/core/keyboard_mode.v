module core

import apprt
import input
import renderer as rendererpkg
import terminal

fn (mut s Surface) start_keyboard_mode(spec string) ! {
	s.renderer_state.mutex.lock()
	defer { s.renderer_state.mutex.unlock() }
	mut screen := s.renderer_state.terminal_.screens.active
	top := int(screen.pages.scrollbar().offset)
	toggle_off := s.vi.active
	s.vi = ViCursor{}
	s.hints = HintsState{}
	s.renderer_state.keyboard_overlay = rendererpkg.KeyboardOverlay{}
	if spec != '' {
		s.hints.activate(&screen.pages, top, spec, s.config.hint_pattern) or {
			s.hints = HintsState{}
			return err
		}
	} else if !toggle_off {
		s.vi.enter(mut screen.pages, *screen.cursor.page_pin)
	}
	s.refresh_keyboard_overlay(&screen.pages, top)
	s.queue_render()!
}

fn (mut s Surface) refresh_keyboard_overlay(p &terminal.PageList, top int) {
	mut o := rendererpkg.KeyboardOverlay{
		active:  s.vi.active || s.hints.matches.len > 0
		list_id: p.list_id
		top:     p.row_base + u64(top)
		cols:    int(p.cols)
		rows:    int(p.rows)
	}
	if s.vi.active { s.vi.decorate(mut o, p) } else { s.hints.decorate(mut o) }
	s.renderer_state.keyboard_overlay = o
}

fn modal_text(e input.KeyEvent) string {
	match e.key {
		.escape { return 'esc' }
		.enter, .numpad_enter { return 'enter' }
		.backspace { return 'backspace' }
		else {}
	}
	if !e.mods.ctrl() && e.utf8.len > 0 { return e.utf8 }
	cp := e.key.codepoint() or { return '' }
	key := rune(cp).str()
	if !e.mods.shift() { return key }
	return match key {
		'4' { '$' }
		'6' { '^' }
		'/' { '?' }
		else { key.to_upper() }
	}
}

fn (mut s Surface) modal_key(e input.KeyEvent) ! {
	if e.action == .release || e.composing || e.key.modifier() { return }
	s.keyboard.last_trigger = e.binding_hash()
	key := modal_text(e)
	if s.vi.active && s.vi.search == '' {
		if entry := s.config.keybind.set.get_event(e) {
			value := entry.value
			if value is input.Leaf && value.action is input.ActionToggleViMode {
				if e.action == .repeat { return }
				s.start_keyboard_mode('')!
				return
			}
		}
	}
	if key == '' { return }
	mut action := HintAction.copy
	mut text := ''
	s.renderer_state.mutex.lock()
	mut p := &s.renderer_state.terminal_.screens.active.pages
	o := s.renderer_state.keyboard_overlay
	if p.list_id != o.list_id || int(p.cols) != o.cols || int(p.rows) != o.rows
		|| (!s.vi.active && !o.valid(s.renderer_state.terminal_)) {
		s.vi = ViCursor{}
		s.hints = HintsState{}
	} else if s.vi.active {
		s.vi.reconcile(p)
		text = s.vi.handle_key(key, e.mods.ctrl(), p)
	} else {
		action = s.hints.action
		if value := s.hints.feed(key) {
			if s.hints.unchanged(p, int(o.top - p.row_base)) { text = value }
		}
		if s.hints.matches.len == 0 { s.hints = HintsState{} }
	}
	s.refresh_keyboard_overlay(p, if o.top >= p.row_base { int(o.top - p.row_base) } else { 0 })
	s.renderer_state.mutex.unlock()
	s.queue_render()!
	if text == '' { return }
	// Clipboard, paste and URL handlers may acquire the renderer lock.
	match action {
		.copy {
			s.rt_surface.set_clipboard(.standard, [apprt.ClipboardContent{ mime: 'text/plain', data: text }], false)!
		}
		.open { s.open_url(apprt.OpenUrl{ url: text })! }
		.insert {
			if !s.readonly { s.complete_clipboard_paste(text, false)! }
		}
	}
}
