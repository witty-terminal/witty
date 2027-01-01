module renderer

import font
import font.shaper as fontshaper
import sync
import terminal

fn test_renderer_bidi_rtl_layout_and_cursor_visual_mapping() ! {
	mut library := font.Library.init()!
	defer { library.deinit() }
	mut collection := font.Collection.init()
	collection.load_options = font.LoadOptions{
		library: library
		size:    font.DesiredSize{
			points: 12
			xdpi:   96
			ydpi:   96
		}
	}
	load_opts := collection.load_options or { return error('missing font load options') }
	collection.add(font.Face.init_mem(library, font.embedded_regular, load_opts.face_options())!, font.AddOptions{
		style:           .regular
		fallback:        false
		size_adjustment: .none_
	})!
	collection.add(font.Face.init_mem(library, font.embedded_arabic, load_opts.face_options())!, font.AddOptions{
		style:           .regular
		fallback:        false
		size_adjustment: .none_
	})!
	mut grid := font.SharedGrid.init(font.CodepointResolver{
		collection: collection
	})!
	defer { grid.deinit() }
	mut font_shaper := fontshaper.NativeShaper.init_backend(grid.backend(), font.ShaperOptions{})!
	mut font_shaper_cache := font.ShaperCache.init()

	mut term := terminal.Terminal.init(terminal.Options{ cols: 16, rows: 2 })!
	defer { term.deinit() }
	mut stream := term.vt_stream()
	defer { stream.deinit() }

	// Row 0: pure LTR (fast path stays inactive).
	// Row 1: Arabic RTL word 'عربي' (4 chars at logical 0..3 -> visual 3..0).
	stream.next_slice('hello\r\nعربي'.bytes())!
	// Place cursor at logical column 0 on row 1 ('ع', which renders at visual col 3).
	stream.next_slice('\x1b[2;1H'.bytes())!

	state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut render := Renderer{
		font_grid:         &grid
		font_shaper:       font_shaper
		font_shaper_cache: font_shaper_cache
		images:            ImageRenderState.empty()
	}
	defer {
		render.font_shaper.deinit()
		render.font_shaper_cache.deinit()
	}

	render.update_frame(&state, true)!

	// Row 0 uses pure LTR fast path.
	assert !render.terminal_state.row_data[0].bidi.active
	// Row 1 uses active UAX #9 BiDi layout.
	assert render.terminal_state.row_data[1].bidi.active
	assert render.terminal_state.row_data[1].bidi.base_level == 1

	// Logical col 0 ('ع') maps to visual col 3; cursor uniform matches visual col 3.
	expected_vis_cursor := render.terminal_state.logical_to_visual(1, 0)
	assert expected_vis_cursor == 3
	assert render.terminal_state.cursor_visual_col() == expected_vis_cursor
	assert render.uniforms.cursor_pos == [expected_vis_cursor, u16(1)]!

	// Every emitted glyph on row 1 sits within valid visual columns, with
	// glyphs occupying visual columns 0..3 for the 4-letter Arabic word.
	mut seen_cols := [4]bool{}
	for g in render.cells.fg_rows.lists[2] {
		if g.grid_pos[0] < 4 {
			seen_cols[int(g.grid_pos[0])] = true
		}
	}
	assert seen_cols[0] && seen_cols[1] && seen_cols[2] && seen_cols[3]

	// Switching to ECMA-48 SM 8 (explicit mode) bypasses implicit reordering
	// and places cursor back at visual col 0 == logical col 0.
	stream.next_slice('\x1b[8h'.bytes())!
	render.update_frame(&state, true)!
	assert !render.terminal_state.row_data[1].bidi.active
	assert render.terminal_state.cursor_visual_col() == 0
	assert render.uniforms.cursor_pos == [u16(0), u16(1)]!
}
