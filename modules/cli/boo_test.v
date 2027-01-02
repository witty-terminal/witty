module cli

fn test_boo_parser_state_source_layout_and_ordinals() {
	assert sizeof(BooParseState) == 1
	assert [BooParseState.normal, .span, .in_tag, .in_closing_tag].map(u8(it)) == [
		u8(0),
		1,
		2,
		3,
	]
}

fn test_boo_all_pinned_frames_update_the_retained_buffer_and_wrap() {
	frames := decompress_boo_frames()!
	assert frames.len == 235
	assert frames[0].contains('<span class="b">')
	mut boo := Boo{
		frames: frames
	}
	mut has_outline := false
	for i in 0 .. frames.len {
		assert int(boo.frame) == i
		boo.update_frame()
		for cell in boo.buffer {
			assert cell.text.len > 0
			assert cell.width == 1
			if idx := cell.style.fg_index {
				has_outline = true
				assert idx == 4
			}
		}
	}
	assert boo.frame == 0
	assert has_outline
}

fn test_boo_render_centers_frame_and_shows_small_screen_warning() {
	mut boo := Boo{
		frames: decompress_boo_frames()!
	}
	boo.update_frame()

	mut screen := TuiScreen.new(TuiWinsize{
		cols: 102
		rows: 43
	})
	boo.render_to_screen(mut screen)
	cell := screen.read_cell(1, 1) or { panic('missing centered cell') }
	assert cell.text == boo.buffer[0].text
	assert !screen.cursor_vis

	mut small := TuiScreen.new(TuiWinsize{
		cols: 80
		rows: 24
	})
	boo.render_to_screen(mut small)
	assert small.row_text(11).contains('Screen must be at least 100w x 41h')

	mut narrow := TuiScreen.new(TuiWinsize{
		cols: 20
		rows: 24
	})
	boo.render_to_screen(mut narrow)
	assert narrow.row_text(11).contains('Screen must be at le')
	assert narrow.row_text(12).contains('ast 100w x 41h')
}

fn test_boo_exit_keys() {
	assert !boo_should_quit(TuiKey{ kind: .char_, ch: `c` })
	assert boo_should_quit(TuiKey{ kind: .char_, ch: `c`, ctrl: true })
	assert boo_should_quit(TuiKey{ kind: .char_, ch: `q` })
	assert boo_should_quit(TuiKey{ kind: .escape })
}
