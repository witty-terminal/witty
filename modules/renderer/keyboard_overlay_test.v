module renderer

import terminal
import sync

fn test_keyboard_overlay_freezes_view_and_restores_unmodified_cells() ! {
	mut t := terminal.Terminal.init(terminal.Options{ cols: 12, rows: 2 })!
	defer { t.deinit() }
	t.print_string('界X test')!
	mut state := RenderState{ mutex: sync.new_mutex(), terminal_: &t }
	defer { state.mutex.destroy() }
	mut r := Renderer{}
	state.keyboard_overlay = KeyboardOverlay{
		active:  true
		list_id: t.screens.active.pages.list_id
		top:     t.screens.active.pages.row_base
		rows:    2
		cols:    12
		cursor:  terminal.ViewportPoint{}
		labels:  [KeyboardLabel{ x: 4, text: 'as' }]
	}
	t.linefeed()!
	t.linefeed()!
	_ = r.begin_update(&state) or { return error('missing frame') }
	assert !t.screens.active.viewport_is_bottom()
	assert r.terminal_state.cursor.cell.wide == .wide
	assert r.terminal_state.cursor.visual_style == .block_hollow
	assert r.terminal_state.row_data[0].cells[2].raw.codepoint() == 88
	assert r.terminal_state.row_data[0].cells[4].raw.codepoint() == 97
	state.keyboard_overlay = KeyboardOverlay{}
	_ = r.begin_update(&state) or { return error('missing restored frame') }
	assert r.terminal_state.row_data[0].cells[4].raw.codepoint() == 116
	assert r.terminal_state.dirty == .full
}
