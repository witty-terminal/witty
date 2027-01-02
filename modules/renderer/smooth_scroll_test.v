module renderer

import terminal
import font
import font.shaper as fontshaper
import configpkg
import sync

fn test_fractional_scroll_clips_glyphs_and_backgrounds() ! {
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 3, rows: 3 })!
	mut edge := CellContents{}
	edge.resize(GridSize{ columns: 3, rows: 1 })!
	edge.bg_cells[1][0] = 99
	for y in 0 .. 12 {
		for _ in 0 .. 3 { cells.bg_cells << CellBg([u8(y), 0, 0, 255]!) }
	}
	glyph := CellText{ grid_pos: [u16(1), 1]!, glyph_size: [u32(6), 4]!, bearings: [
		i16(-1),
		4,
	]! }
	cells.fg_rows.lists[2] << glyph
	cells.fg_rows.lists[2] << CellText{ ...glyph, grid_pos: [u16(0), 1]! }
	edge.fg_rows.lists[1] << CellText{ ...glyph, grid_pos: [u16(1), 0]! }
	cells.scroll_slice(terminal.ScrollSlice{ x: 1, y: 1, width: 1, height: 2, offset: 2 }, edge, 4, 4)
	shifted := cells.fg_rows.lists[2][0]
	assert shifted.glyph_pos == [u32(1), 2]!
	assert shifted.glyph_size == [u32(4), 2]!
	assert shifted.bearings == [i16(0), 4]!
	assert cells.fg_rows.lists[2][1].bearings == glyph.bearings
	assert cells.fg_rows.lists[3][0].bools.is_cursor_glyph()
	assert cells.fg_rows.lists[3][0].bools.no_min_contrast()
	assert cells.fg_rows.lists[3][0].glyph_size[1] == 2
	assert cells.fg_rows.lists[3][0].bearings[1] == 2
	assert cells.bg_cells[9 + 4 * 3 + 1][0] == 6
	assert cells.bg_cells[9 + 10 * 3 + 1][0] == 99
	assert cells.bg_cells[9 + 10 * 3][0] == 10
	assert cells.bg_cells[9 + 3 * 3 + 1][0] == 3
}

fn test_scroll_composition_down_clips_at_viewport_bottom() ! {
	mut r := Renderer{}
	r.size.cell = CellSize{ width: 4, height: 4 }
	r.cells.resize(GridSize{ columns: 1, rows: 2 })!
	r.cells.bg_cells[0][0] = 17
	r.cells.bg_cells[1][0] = 19
	r.cells.fg_rows.lists[2] << CellText{ grid_pos: [u16(0), 1]!, glyph_size: [u32(4), 4]!, bearings: [
		i16(0),
		4,
	]! }
	r.terminal_state.scroll_slices << terminal.ScrollSlice{ width: 1, height: 2, offset: -1 }
	r.compose_scroll()!
	assert r.uniforms.scroll_backgrounds
	assert r.cells.bg_cells.len == 10
	assert r.cells.bg_cells[2][0] == 0
	assert r.cells.bg_cells[6][0] == 17
	assert r.cells.bg_cells[7][0] == 19
	assert r.cells.fg_rows.lists[2][0].glyph_size[1] == 3
	assert r.cells.fg_rows.lists[2][0].bearings[1] == 3
}

fn test_scroll_software_framebuffer_exposes_history_and_clips_region() ! {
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
	mut grid := font.SharedGrid.init(font.CodepointResolver{
		collection: collection
	})!
	defer { grid.deinit() }
	mut font_shaper := fontshaper.NativeShaper.init_backend(grid.backend(), font.ShaperOptions{})!
	mut font_shaper_cache := font.ShaperCache.init()

	mut term := terminal.Terminal.init(terminal.Options{ cols: 4, rows: 4, max_scrollback: 1000000 })!
	defer { term.deinit() }
	term.colors.background = terminal.DynamicRGB.init(terminal.RGB{ r: 10, g: 20, b: 30 })
	term.colors.foreground = terminal.DynamicRGB.init(terminal.RGB{ r: 220, g: 230, b: 240 })
	term.modes.set(.cursor_visible, false)
	state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut stream := term.vt_stream()
	defer { stream.deinit() }

	mut cfg := configpkg.Config.default_config()
	cfg.background_opacity = 1
	cfg.cursor_color = none
	cw := grid.metrics.cell_width
	ch := grid.metrics.cell_height
	sw := cw * 4
	sh := ch * 4
	mut render := Renderer{
		grid_metrics:      grid.metrics
		config:            DerivedConfig.init(&cfg)!
		images:            ImageRenderState.empty()
		font_grid:         &grid
		font_shaper:       font_shaper
		font_shaper_cache: font_shaper_cache
		size:              Size{
			screen: ScreenSize{ width: sw, height: sh }
			cell:   CellSize{ width: cw, height: ch }
		}
	}
	defer {
		render.config.deinit()
		render.font_shaper.deinit()
		render.font_shaper_cache.deinit()
		render.software_fb.deinit()
	}
	render.enable_software_fallback()

	term.smooth_scroll.cell_height_px = ch
	stream.next_slice('\x1b[48;2;200;30;40m   \x1b[0m\r\n\x1b[48;2;40;50;200m   \x1b[0m\r\n\r\n\r\n'.bytes())!
	term.smooth_scroll.viewport_offset_px = -4
	render.update_frame(&state, true)!
	assert render.draw_software_framebuffer(sw, sh, false)
	history, _, _ := render.software_framebuffer_rgba()
	assert history[0] == 200
	assert history[4 * sw * 4] == 40
	render.update_frame(&state, true)!
	assert !render.draw_software_framebuffer(sw, sh, false)
	term.smooth_scroll.viewport_offset_px = 0
	stream.next_slice('\x1b]2254;a=d:i=1:x=1:w=1:h=2\x07\x1b]2254;a=s:i=1:d=4\x07'.bytes())!
	render.update_frame(&state, true)!
	assert render.draw_software_framebuffer(sw, sh, false)
	region, _, _ := render.software_framebuffer_rgba()
	bottom := (ch - 1) * sw * 4
	assert region[bottom] == 40
	assert region[bottom + cw * 4] == 10
	assert region[bottom + cw * 8] == 40
	assert region[bottom + cw * 4 - sw * 16] == 40

	// Reversing a whole-row shift reveals the saved top strip, and a
	// synchronized update must not expose it until the transaction ends.
	stream.next_slice('\x1b[?2026h\x1b]2254;a=s:i=1:d=${ch - 4}\x07\x1b]2254;a=s:i=1:d=-4\x07'.bytes())!
	render.update_frame(&state, true)!
	assert !render.draw_software_framebuffer(sw, sh, false)
	stream.next_slice('\x1b[?2026l'.bytes())!
	render.update_frame(&state, true)!
	assert render.draw_software_framebuffer(sw, sh, false)
	restored, _, _ := render.software_framebuffer_rgba()
	assert restored[cw * 4] == 40
	assert restored[cw * 4 + sw * 16] == 10
	assert restored[bottom] == 40

	// A positive offset exposes the live bottom row below a pinned viewport.
	// A background-only edit there must repaint exactly the incoming strip.
	stream.next_slice('\x1b]2254;a=r:i=1\x07\x1b[4;1H'.bytes())!
	term.scroll_viewport(terminal.ScrollViewport.from_delta(-1))!
	term.smooth_scroll.viewport_offset_px = 4
	render.update_frame(&state, true)!
	assert render.draw_software_framebuffer(sw, sh, false)
	before, _, _ := render.software_framebuffer_rgba()
	strip := (sh - 4) * sw * 4
	assert before[strip] == 10
	stream.next_slice('\x1b[48;2;150;60;30m \x1b[0m'.bytes())!
	render.update_frame(&state, true)!
	assert render.draw_software_framebuffer(sw, sh, false)
	edited, _, _ := render.software_framebuffer_rgba()
	assert edited[strip] == 150
	assert edited[strip - sw * 4] == 10
	render.update_frame(&state, true)!
	assert !render.draw_software_framebuffer(sw, sh, false)
}
