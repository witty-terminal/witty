module core

import apprt
import configpkg
import input
import sync
import terminal
import eventloop

fn test_modal_bindings_consume_keys_and_copy_or_insert() ! {
	mut t := terminal.Terminal.init(terminal.Options{ cols: 18, rows: 3 })!
	defer { t.deinit() }
	t.print_string('界🙂 https://test.org/a(b).')!
	mut rt := apprt.RuntimeSurface{}
	mut cfg := configpkg.Config.default_config()
	cfg.keybind.parse_cli('ctrl+shift+u=activate_hints:url:copy')!
	cfg.keybind.parse_cli('ctrl+shift+space=toggle_vi_mode')!
	mut s := Surface{
		config:         DerivedConfig.from_config(&cfg)!
		rt_surface:     &rt
		renderer_state: RendererState{ mutex: sync.new_mutex(), terminal_: &t }
	}
	defer { s.renderer_state.mutex.destroy() }
	s.renderer_thread.wakeup = eventloop.Async.init()!
	defer { s.renderer_thread.wakeup.deinit() }
	mods := input.Mods.init(true, true, false, false, false, false, input.SideInfo{})
	assert s.key_callback(input.KeyEvent{ key: .key_u, mods: mods, unshifted_codepoint: u32(`u`) })! == .consumed
	assert s.renderer_state.keyboard_overlay.labels[0].x == 5
	assert s.key_callback(input.KeyEvent{ key: .key_a, utf8: 'a' })! == .consumed
	assert rt.clipboards[.standard][0].data == 'https://test.org/a(b)'
	assert !s.renderer_state.keyboard_overlay.active
	assert s.key_callback(input.KeyEvent{ key: .key_a, action: .release })! == .consumed
	assert s.key_callback(input.KeyEvent{ key: .space, mods: mods, unshifted_codepoint: 32 })! == .consumed
	for k in ['g', 'g', 'v', 'l', 'y'] {
		assert s.key_callback(input.KeyEvent{ utf8: k })! == .consumed
	}
	assert rt.clipboards[.standard][0].data == '界🙂'
	assert s.key_callback(input.KeyEvent{ key: .escape })! == .consumed
	assert !s.vi.active
	assert s.io.messages.len == 0
	assert s.perform_binding_action(input.Action.parse('activate_hints:url:insert')!)!
	assert s.key_callback(input.KeyEvent{ key: .key_a, utf8: 'a' })! == .consumed
	assert s.io.messages[0].write_slice().bytestr() == 'https://test.org/a(b)'
}

fn test_hint_presets_and_dense_labels() ! {
	mut t := terminal.Terminal.init(terminal.Options{ cols: 80, rows: 2 })!
	defer { t.deinit() }
	t.print_string('src/main.v:42 ./file:bad deadbeef1234 ISSUE-22')!
	mut h := HintsState{}
	p := &t.screens.active.pages
	h.activate(p, 0, 'line', [])!
	assert h.matches.map(it.text) == ['src/main.v:42']
	h.activate(p, 0, 'path', [])!
	assert h.matches[0].text == 'src/main.v:42'
	h.activate(p, 0, 'hash', [])!
	assert h.matches[0].text == 'deadbeef1234'
	h.activate(p, 0, 'custom', [r'ISSUE-\d+', r'^'])!
	assert h.feed('a')? == 'ISSUE-22'
	assert h.action == .copy
	for n in [26, 27, 676, 677] {
		labels := generate_hint_labels(n)
		assert labels[0] != labels.last()
		assert labels[0].len == labels.last().len
		assert labels.last().len == if n == 26 {
			1
		} else if n <= 676 {
			2
		} else {
			3
		}
	}
}

fn test_vi_modes_words_search_and_wrap() ! {
	mut t := terminal.Terminal.init(terminal.Options{ cols: 10, rows: 4 })!
	defer { t.deinit() }
	t.print_string('  abc def abc')!
	t.carriage_return()
	t.linefeed()!
	t.print_string('XYZ XYZ')!
	mut v := ViCursor{ active: true }
	p := &t.screens.active.pages
	v.handle_key('^', false, p)
	assert v.col == 2
	v.handle_key('v', false, p)
	v.handle_key('e', false, p)
	assert v.handle_key('y', false, p) == 'abc'
	v.handle_key('w', false, p)
	assert v.col == 6
	v.handle_key('V', false, p)
	v.handle_key('w', false, p)
	assert v.row == 1
	assert v.handle_key('y', false, p) == '  abc def abc'
	v.handle_key('v', true, p)
	v.handle_key('j', false, p)
	v.handle_key('l', false, p)
	assert v.handle_key('y', false, p) == 'ab\nXY'
	for k in ['/', 'X', 'enter'] { v.handle_key(k, false, p) }
	assert v.col == 4
	v.handle_key('N', false, p)
	assert v.col == 0
	v.handle_key('n', false, p)
	assert v.col == 4
}

fn test_vi_eviction_drops_pruned_anchor_and_tracks_viewport() ! {
	mut t := terminal.Terminal.init(terminal.Options{ cols: 8, rows: 3, max_scrollback: 1000000 })!
	defer { t.deinit() }
	mut p := &t.screens.active.pages
	p.set_max_lines(5)
	for _ in 0 .. 6 { t.linefeed()! }
	mut v := ViCursor{ active: true, base: p.row_base }
	v.handle_key('v', false, p)
	v.handle_key('L', false, p)
	assert v.row == 2
	t.linefeed()!
	v.reconcile(p)
	assert v.sel_mode == .none
	assert v.row == 1
	v.handle_key('G', false, p)
	v.handle_key('u', true, p)
	v.handle_key('H', false, p)
	assert v.row == v.top
}

fn test_wrapped_search_and_stale_hints() ! {
	mut t := terminal.Terminal.init(terminal.Options{ cols: 9, rows: 3 })!
	defer { t.deinit() }
	t.print_string('https://witty.org')!
	p := &t.screens.active.pages
	mut v := ViCursor{ active: true, query: 'witty' }
	v.jump_search(p, false)
	assert v.col == 8
	mut h := HintsState{}
	h.activate(p, 0, 'url', [])!
	assert h.action == .open
	assert h.unchanged(p, 0)
	t.carriage_return()
	t.print_string('X')!
	assert !h.unchanged(p, 0)
	assert h.feed('esc') == none
	assert h.matches.len == 0
}
