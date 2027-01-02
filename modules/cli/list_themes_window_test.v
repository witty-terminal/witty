module cli

import os

fn test_preview_window_draws_empty_state_and_search_cursor() {
	mut p := Preview.init([], .all)!
	mut screen := TuiScreen.new(TuiWinsize{
		cols: 80
		rows: 20
	})
	p.draw_screen(mut screen)!
	assert screen.row_text(9).contains('No theme found!')
	assert !screen.cursor_vis
	p.mode = .search
	p.text_input.insert_slice_at_cursor('abc')
	p.draw_screen(mut screen)!
	assert screen.cursor_vis
	assert screen.cursor_row == 16
	assert screen.cursor_col == 24
	assert screen.row_text(16).contains('abc')
	p.deinit()
	screen.deinit()
}

fn test_preview_window_draws_theme_list_and_load_error() {
	missing := os.join_path(os.temp_dir(), 'witty-missing-window-theme-${os.getpid()}')
	os.rm(missing) or {}
	mut p := Preview{
		themes:     [ThemeListElement{
			theme: 'Missing'
			path:  missing
		}]
		filtered:   [uint(0)]
		text_input: TuiTextInput.new()
	}
	mut screen := TuiScreen.new(TuiWinsize{
		cols: 100
		rows: 24
	})
	p.draw_screen(mut screen)!
	assert (screen.read_cell(0, 0) or { panic('missing selected cell') }).text == '❯'
	assert (screen.read_cell(2, 0) or { panic('missing theme cell') }).link_uri == p.themes[0].to_uri()
	assert screen.row_text(11).contains('Unable to open Missing from:')
	assert !screen.cursor_vis
	p.text_input.deinit()
	screen.deinit()
}

fn test_preview_window_retains_pinned_palette_and_selection_colors() {
	path := os.join_path(os.temp_dir(), 'witty-window-preview-${os.getpid()}')
	os.write_file(path, 'foreground = 010203\nbackground = 040506\nselection-foreground = 0d0e0f\nselection-background = 101112\n')!
	defer { os.rm(path) or {} }
	mut p := Preview.init([ThemeListElement{
		theme: 'Window Preview'
		path:  path
	}], .all)!
	mut screen := TuiScreen.new(TuiWinsize{
		cols: 120
		rows: 60
	})
	p.draw_screen(mut screen)!
	assert screen.row_text(4).contains('  0')
	assert screen.row_text(21).contains('stdout.writeAll')
	assert screen.row_text(27).contains('stdout.print')
	selected := screen.read_cell(62, 27) or { panic('missing sample cell') }
	assert selected.style.bg == ?TuiRgb(TuiRgb{ r: 0x10, g: 0x11, b: 0x12 })
	p.deinit()
	screen.deinit()
}

fn test_preview_window_mouse_selection_and_highlight() {
	mut p := Preview{
		themes:     [
			ThemeListElement{ theme: 'One', path: '/missing/one' },
			ThemeListElement{ theme: 'Two', path: '/missing/two' },
			ThemeListElement{ theme: 'Three', path: '/missing/three' },
		]
		filtered:   [uint(0), 1, 2]
		text_input: TuiTextInput.new()
	}
	mut screen := TuiScreen.new(TuiWinsize{
		cols: 100
		rows: 20
	})
	p.update(Event(MouseEvent{
		mouse: TuiMouse{
			button: .left
			typ:    .release
			row:    2
			col:    5
		}
	}))!
	p.draw_screen(mut screen)!
	assert p.current == 2
	assert p.mouse == none
	p.update(Event(MouseEvent{
		mouse: TuiMouse{
			button: .none_
			typ:    .motion
			row:    1
			col:    5
		}
	}))!
	p.draw_screen(mut screen)!
	assert (screen.read_cell(2, 1) or { panic('missing highlighted cell') }).style.eql(p.ui_highlighted())
	p.text_input.deinit()
	screen.deinit()
}

fn test_preview_window_segments_wrap_with_reported_width() {
	mut screen := TuiScreen.new(TuiWinsize{
		cols: 8
		rows: 4
	})
	screen.print_segments_wrapped(2, 4, 1, 8, 4, [TuiSegment{
		text: 'ABCDEF'
	}])
	assert screen.row_text(1).contains('ABCD')
	assert (screen.read_cell(2, 2) or { panic('missing wrapped cell') }).text == 'E'
	screen.clear()
	screen.print_segments_wrapped(2, 2, 0, 8, 4, [TuiSegment{
		text: '👩‍🚀x'
	}])
	assert (screen.read_cell(4, 0) or { panic('missing unicode width cell') }).text == 'x'
	screen.deinit()
}

fn test_preview_window_help_and_save_modals() {
	mut p := Preview{
		themes:     [ThemeListElement{ theme: 'Theme A', path: '/missing/theme-a' }]
		filtered:   [uint(0)]
		text_input: TuiTextInput.new()
	}
	mut screen := TuiScreen.new(TuiWinsize{
		cols: 120
		rows: 40
	})
	p.mode = .help
	p.draw_screen(mut screen)!
	assert screen.row_text(10).contains('^C, q, ESC')
	assert !screen.cursor_vis
	p.mode = .save
	p.draw_screen(mut screen)!
	assert screen.row_text(15).contains('theme = Theme A')
	assert !screen.cursor_vis
	p.text_input.deinit()
	screen.deinit()
}

fn test_tui_screen_render_to_ansi_emits_truecolor_links_and_cursor() {
	mut screen := TuiScreen.new(TuiWinsize{
		cols: 6
		rows: 1
	})
	screen.print_text(0, 0, 6, 1, 'Hi', TuiStyle{
		fg:   TuiRgb{ r: 1, g: 2, b: 3 }
		bg:   TuiRgb{ r: 4, g: 5, b: 6 }
		bold: true
	}, 'file:///tmp/a')
	screen.cursor_vis = true
	screen.cursor_row = 0
	screen.cursor_col = 2
	out := screen.render_to_ansi()
	assert out.contains('38;2;1;2;3')
	assert out.contains('48;2;4;5;6')
	assert out.contains(']8;;file:///tmp/a\x07')
	assert out.contains('\x1b[1;3H\x1b[?25h')
}
