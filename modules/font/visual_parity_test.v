module font

// Visual parity tests covering box-drawing sprites, Powerline / Nerd Font
// geometric glyph constraints, color vs text emoji rasterization, and
// SharedGrid L1/L2 cache + lazy embedded fallback equivalence.

fn test_visual_parity_box_drawing_and_block_sprites() {
	metrics := default_grid_metrics(10, 20)
	mut atlas := Atlas.init(128, .grayscale)!
	defer { atlas.deinit() }
	sf := SpriteFace{
		metrics: metrics
	}

	// Horizontal line (U+2500) spans full cell width.
	h_line := sf.render_glyph(mut atlas, 0x2500, RenderOptions{
		cell_width:   1
		grid_metrics: metrics
	})!
	assert h_line.width == 10
	assert h_line.height >= 1

	// Vertical line (U+2502) spans full cell height.
	v_line := sf.render_glyph(mut atlas, 0x2502, RenderOptions{
		cell_width:   1
		grid_metrics: metrics
	})!
	assert v_line.height == 20
	assert v_line.width >= 1

	// Full block (U+2588) fills the entire 10x20 cell with solid coverage.
	full_block := sf.render_glyph(mut atlas, 0x2588, RenderOptions{
		cell_width:   1
		grid_metrics: metrics
	})!
	assert full_block.width == 10
	assert full_block.height == 20
	mut lit := 0
	for y in full_block.atlas_y .. full_block.atlas_y + full_block.height {
		for x in full_block.atlas_x .. full_block.atlas_x + full_block.width {
			if atlas.data[int(y * atlas.size + x)] == 255 {
				lit++
			}
		}
	}
	assert lit == 200
}

fn test_visual_parity_powerline_and_nerd_font_constraints() {
	mut lib := Library.init_backend(.freetype)!
	defer { lib.deinit() }
	mut nf_face := Face.init_mem(lib, embedded_test_nerd_font, FaceOptions{
		size: DesiredSize{ points: 12, xdpi: 96, ydpi: 96 }
	})!
	defer { nf_face.deinit() }
	metrics := Metrics.calc(nf_face.get_metrics())

	mut atlas := Atlas.init(256, .grayscale)!
	defer { atlas.deinit() }

	// Powerline triangle (U+E0B0) uses stretch constraint to cover full cell height.
	pl_constraint := get_constraint(0xe0b0) or {
		assert false, 'missing Powerline U+E0B0 constraint'
		return
	}
	pl_idx := nf_face.glyph_id(0xe0b0) or {
		assert false, 'missing U+E0B0 glyph in JetBrainsMonoNerdFont'
		return
	}
	pl_glyph := nf_face.render_glyph(mut atlas, pl_idx, RenderOptions{
		grid_metrics:     metrics
		cell_width:       1
		constraint:       pl_constraint
		constraint_width: 1
	})!
	assert pl_glyph.width > 0 && pl_glyph.width <= metrics.cell_width + 2
	assert pl_glyph.height >= metrics.cell_height - 1

	// Nerd Font icon (U+EA61 lightbulb) respects single-cell vs double-cell width.
	icon_constraint := get_constraint(0xea61) or {
		assert false, 'missing Nerd Font U+EA61 constraint'
		return
	}
	icon_idx := nf_face.glyph_id(0xea61) or {
		assert false, 'missing U+EA61 glyph in JetBrainsMonoNerdFont'
		return
	}
	single_icon := nf_face.render_glyph(mut atlas, icon_idx, RenderOptions{
		grid_metrics:     metrics
		cell_width:       1
		constraint:       icon_constraint
		constraint_width: 1
	})!
	wide_icon := nf_face.render_glyph(mut atlas, icon_idx, RenderOptions{
		grid_metrics:     metrics
		cell_width:       2
		constraint:       icon_constraint
		constraint_width: 2
	})!
	assert single_icon.width > 0 && single_icon.width <= metrics.cell_width + 1
	assert wide_icon.width >= single_icon.width
}

fn test_visual_parity_color_vs_text_emoji_atlases() {
	mut lib := Library.init_backend(.fontconfig_freetype)!
	defer { lib.deinit() }
	mut c := Collection.init()
	c.load_options = LoadOptions{
		library: lib
		size:    DesiredSize{ points: 12, xdpi: 96, ydpi: 96 }
	}
	lo := c.load_options or { panic('missing load options') }
	_ = c.add(Face.init_mem(lib, embedded_regular, lo.face_options())!, AddOptions{
		style:           .regular
		size_adjustment: .none_
	})!
	c.add_pending_embedded(PendingEmbeddedFace{
		kind: .text_style
		data: embedded_regular
		opts: AddOptions{
			style:           .bold
			fallback:        true
			size_adjustment: .none_
		}
	})
	c.add_pending_embedded(PendingEmbeddedFace{
		kind:    .emoji_color
		data_fn: embedded_emoji_bytes
		opts:    AddOptions{
			style:           .regular
			fallback:        true
			size_adjustment: .none_
		}
	})
	c.add_pending_embedded(PendingEmbeddedFace{
		kind:    .emoji_text
		data_fn: embedded_emoji_text_bytes
		opts:    AddOptions{
			style:           .regular
			fallback:        true
			size_adjustment: .none_
		}
	})

	mut grid := SharedGrid.init(CodepointResolver{
		collection: c
	})!
	defer { grid.deinit() }

	// ASCII hits primary face without materializing pending embedded fallbacks.
	a_res := grid.get_index(u32(`A`), .regular, none)!
	assert a_res.has_value && a_res.index.idx() == 0
	assert grid.resolver.collection.has_pending_embedded()

	// Bold ASCII lookup materializes only the bold text face, keeping emoji unloaded.
	bold_res := grid.get_index(u32(`A`), .bold, none)!
	assert bold_res.has_value && bold_res.index.style() == .bold
	assert grid.resolver.collection.has_pending_embedded()

	// L1 cache hit returns identical result.
	a_res2 := grid.get_index(u32(`A`), .regular, none)!
	assert a_res2.has_value && a_res2.index.int() == a_res.index.int()

	// VS15/VS16 triggers granular lazy materialization (text emoji first, then color emoji).
	text_idx := grid.get_index(0x270c, .regular, Presentation.text)!
	assert grid.resolver.collection.has_pending_embedded()
	emoji_idx := grid.get_index(0x270c, .regular, Presentation.emoji)!
	assert !grid.resolver.collection.has_pending_embedded()
	assert text_idx.has_value && emoji_idx.has_value
	assert text_idx.index.idx() != emoji_idx.index.idx()

	mut text_face := grid.resolver.collection.get_face(text_idx.index)!
	text_gi := text_face.glyph_id(0x270c) or { panic('missing text victory hand') }
	text_render := grid.render_glyph(text_idx.index, text_gi, RenderOptions{
		grid_metrics: grid.metrics
		cell_width:   1
	})!
	assert text_render.presentation == .text
	assert text_render.glyph.width > 0

	mut emoji_face := grid.resolver.collection.get_face(emoji_idx.index)!
	emoji_gi := emoji_face.glyph_id(0x270c) or { panic('missing emoji victory hand') }
	emoji_render := grid.render_glyph(emoji_idx.index, emoji_gi, RenderOptions{
		grid_metrics: grid.metrics
		cell_width:   2
	})!
	assert emoji_render.presentation == .emoji
	assert emoji_render.glyph.width > 0 && emoji_render.glyph.height > 0

	// Repeated render_glyph hits L1 glyph cache with identical atlas coords.
	emoji_render2 := grid.render_glyph(emoji_idx.index, emoji_gi, RenderOptions{
		grid_metrics: grid.metrics
		cell_width:   2
	})!
	assert emoji_render2.glyph.atlas_x == emoji_render.glyph.atlas_x
	assert emoji_render2.glyph.atlas_y == emoji_render.glyph.atlas_y
}
