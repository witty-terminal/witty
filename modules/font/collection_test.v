module font

import math

fn test_collection_tag_layouts_and_source_ordinals() {
	assert sizeof(SizeAdjustment) == 1
	assert [SizeAdjustment.none_, .ic_width, .ex_height, .cap_height, .line_height].map(u8(it)) == [u8(0),
		1, 2, 3, 4]
	assert default_fallback_adjustment == .ic_width
	assert sizeof(EntryFaceKind) == 1
	assert u8(EntryFaceKind.deferred) == 0
	assert u8(EntryFaceKind.loaded) == 1
	assert sizeof(EntryScaleFactorKind) == 1
	assert u8(EntryScaleFactorKind.adjustment) == 0
	assert u8(EntryScaleFactorKind.scale) == 1
	deferred_face := EntryFace(DeferredFace{})
	loaded_face := EntryFace(Face{})
	adjustment := EntryScaleFactor(EntryScaleAdjustment{
		adjustment: .cap_height
	})
	scale := EntryScaleFactor(EntryScale{
		scale: 1.25
	})
	assert deferred_face.kind() == .deferred
	assert loaded_face.kind() == .loaded
	assert adjustment.kind() == .adjustment
	assert scale.kind() == .scale
	assert deferred_face is DeferredFace
	assert loaded_face is Face
	assert adjustment is EntryScaleAdjustment
	assert scale is EntryScale
}

// Tests for Collection (translated from ghostty/src/font/Collection.zig).

fn collection_test_options(lib Library, points f32) LoadOptions {
	return LoadOptions{
		library: lib
		size: DesiredSize{
			points: points
			xdpi: 96
			ydpi: 96
		}
	}
}

fn collection_test_add(mut c Collection, data []u8, style Style, adjustment SizeAdjustment) Index {
	load_options := c.load_options or { panic('missing collection load options') }
	face := Face.init_mem(load_options.library, data, load_options.face_options()) or { panic(err) }
	return c.add(face, AddOptions{
		style: style
		fallback: false
		size_adjustment: adjustment
	}) or { panic(err) }
}

fn assert_collection_close(expected f64, actual f64, tolerance f64) {
	assert math.abs(expected - actual) <= tolerance, 'expected ${expected}, got ${actual}'
}

fn collection_test_metrics(mut c Collection, idx Index) FaceMetrics {
	mut face := c.get_face(idx) or { panic(err) }
	return face.get_metrics()
}

fn test_collection_init() {
	mut c := Collection.init()
	c.deinit()
}

fn test_entry_or_alias_const_entry_resolves_both_arms() {
	entry_value := EntryOrAlias(Entry{
		face: EntryFace(DeferredFace{})
		fallback: true
	})
	assert entry_value.get_const_entry().fallback
	assert entry_value is Entry

	target := Entry{
		face: EntryFace(DeferredFace{})
		fallback: true
	}
	alias_value := EntryOrAlias(EntryAlias{
		entry: &target
	})
	assert alias_value.get_const_entry() == &target
	assert alias_value is EntryAlias
	assert target.face.kind() == .deferred
	assert target.scale_factor.kind() == .scale
}

fn test_collection_add_full() {
	mut lib := Library.init() or { panic(err) }
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	// The capacity check depends only on the number of entries. Populate the
	// same 8190 slots without opening 8190 duplicate FreeType faces.
	for _ in 0 .. int(index_special_start) - 1 {
		c.regular_faces << EntryOrAlias.new_entry(Entry{
			face: EntryFace(DeferredFace{})
		})
	}
	mut face := Face.init_mem(lib, embedded_regular, FaceOptions{
		size: DesiredSize{ points: 12 }
	}) or { panic(err) }
	c.add(face, AddOptions{ style: .regular }) or {
		assert err.msg() == 'collection full'
		face.deinit()
		return
	}
	assert false, 'expected collection full'
}

fn test_add_deferred_without_loading_options() {
	mut c := Collection.init()
	defer {
		c.deinit()
	}

	// Adding a deferred face without load options should fail.
	c.add_deferred(DeferredFace{}, AddOptions{
		style: .regular
		fallback: false
		size_adjustment: .none_
	}) or {
		// Expected: deferred loading unavailable
		assert err.msg() == 'deferred loading unavailable'
		return
	}
	assert false, 'expected error'
}

fn test_get_face() {
	mut lib := Library.init() or { panic(err) }
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	c.load_options = collection_test_options(lib, 12)
	idx := collection_test_add(mut c, embedded_regular, .regular, .none_)
	face1 := c.get_face(idx) or { panic(err) }
	face2 := c.get_face(idx) or { panic(err) }
	assert face1 == face2
}

fn test_get_index() {
	mut lib := Library.init() or { panic(err) }
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	c.load_options = collection_test_options(lib, 12)
	collection_test_add(mut c, embedded_regular, .regular, .none_)
	for cp := u32(32); cp < 127; cp++ {
		assert c.get_index(cp, .regular, PresentationMode.any()) != none
	}
	assert c.get_index(0x1f978, .regular, PresentationMode.any()) == none
}

fn test_complete_styles() {
	mut lib := Library.init() or { panic(err) }
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	c.load_options = collection_test_options(lib, 12)
	collection_test_add(mut c, embedded_regular, .regular, .none_)
	assert c.get_index(u32(`A`), .bold, PresentationMode.any()) == none
	assert c.get_index(u32(`A`), .italic, PresentationMode.any()) == none
	assert c.get_index(u32(`A`), .bold_italic, PresentationMode.any()) == none
	c.complete_styles(FontSyntheticStyle{}) or { panic(err) }
	assert c.get_index(u32(`A`), .bold, PresentationMode.any()) != none
	assert c.get_index(u32(`A`), .italic, PresentationMode.any()) != none
	assert c.get_index(u32(`A`), .bold_italic, PresentationMode.any()) != none
}

fn test_set_size() {
	mut lib := Library.init() or { panic(err) }
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	c.load_options = collection_test_options(lib, 12)
	collection_test_add(mut c, embedded_regular, .regular, .none_)
	assert (c.load_options or { panic('missing options') }).size.points == 12
	c.set_size(DesiredSize{ points: 24, xdpi: 96, ydpi: 96 }) or { panic(err) }
	assert (c.load_options or { panic('missing options') }).size.points == 24
}

fn test_has_codepoint() {
	mut lib := Library.init() or { panic(err) }
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	c.load_options = collection_test_options(lib, 12)
	idx := collection_test_add(mut c, embedded_regular, .regular, .none_)
	assert c.has_codepoint(idx, u32(`A`), PresentationMode.any())
	assert !c.has_codepoint(idx, 0x1f978, PresentationMode.any())
}

fn test_has_codepoint_emoji_default_graphical() {
	mut lib := Library.init_backend(.fontconfig_freetype) or { panic(err) }
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	c.load_options = collection_test_options(lib, 12)
	idx := collection_test_add(mut c, embedded_emoji_bytes(), .regular, .none_)
	assert !c.has_codepoint(idx, u32(`A`), PresentationMode.any())
	assert c.has_codepoint(idx, 0x1f978, PresentationMode.any())
}

fn test_metrics() {
	mut lib := Library.init() or { panic(err) }
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	c.load_options = collection_test_options(lib, 12)
	collection_test_add(mut c, embedded_inconsolata, .regular, .none_)
	c.update_metrics() or { panic(err) }
	metrics := c.metrics or { panic('missing metrics') }
	assert metrics.cell_width == 8
	assert metrics.cell_height == 17
	assert metrics.cell_baseline == 3
	assert metrics.underline_position == 17
	assert metrics.strikethrough_position == 10
	assert_collection_close(16.784, metrics.icon_height, 0.001)
	assert_collection_close(12.24, metrics.icon_height_single, 0.001)
	assert_collection_close(-0.04, metrics.face_y, 0.001)
	c.set_size(DesiredSize{ points: 24, xdpi: 96, ydpi: 96 }) or { panic(err) }
	resized := c.metrics or { panic('missing resized metrics') }
	assert resized.cell_width == 16
	assert resized.cell_height == 34
	assert resized.cell_baseline == 6
	assert resized.underline_thickness == 2
	assert resized.strikethrough_position == 19
	assert_collection_close(33.568, resized.icon_height, 0.001)
}

fn test_adjusted_sizes() {
	mut lib := Library.init() or { panic(err) }
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	c.load_options = collection_test_options(lib, 12)
	collection_test_add(mut c, embedded_inconsolata, .regular, .none_)
	c.update_metrics() or { panic(err) }
	for adjustment in [SizeAdjustment.ex_height, .cap_height] {
		idx := collection_test_add(mut c, embedded_monaspace_neon, .regular, adjustment)
		primary := collection_test_metrics(mut c, Index{})
		fallback := collection_test_metrics(mut c, idx)
		if adjustment == .ex_height {
			assert_collection_close(primary.ex_height(), fallback.ex_height(), 0.5)
		} else {
			assert_collection_close(primary.cap_height(), fallback.cap_height(), 0.5)
		}
		c.set_size(DesiredSize{ points: 37, xdpi: 96, ydpi: 96 }) or { panic(err) }
		primary_resized := collection_test_metrics(mut c, Index{})
		fallback_resized := collection_test_metrics(mut c, idx)
		if adjustment == .ex_height {
			assert_collection_close(primary_resized.ex_height(), fallback_resized.ex_height(), 0.5)
		} else {
			assert_collection_close(primary_resized.cap_height(), fallback_resized.cap_height(), 0.5)
		}
		c.set_size(DesiredSize{ points: 12, xdpi: 96, ydpi: 96 }) or { panic(err) }
	}
	none_idx := collection_test_add(mut c, embedded_monaspace_neon, .regular, .none_)
	assert (c.get_face(Index{}) or { panic(err) }).size.points == (c.get_face(none_idx) or {
		panic(err)
	}).size.points
	symbol_idx := collection_test_add(mut c, embedded_symbols_nerd_font_bytes(), .regular, .ex_height)
	primary_metrics := collection_test_metrics(mut c, Index{})
	symbol_metrics := collection_test_metrics(mut c, symbol_idx)
	assert_collection_close(primary_metrics.line_height(), symbol_metrics.line_height(), 0.5)
}

fn test_face_metrics() {
	mut lib := Library.init() or { panic(err) }
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	c.load_options = collection_test_options(lib, 12)
	narrow_idx := collection_test_add(mut c, embedded_cozette, .regular, .none_)
	wide_idx := collection_test_add(mut c, embedded_geist_mono, .regular, .none_)
	narrow := collection_test_metrics(mut c, narrow_idx)
	wide := collection_test_metrics(mut c, wide_idx)
	assert_collection_close(16.0, narrow.px_per_em, 0.001)
	$if macos {
		// The native CoreText backend uses unhinted advances.
		assert_collection_close(7.3828125, narrow.cell_width, 0.001)
	} $else {
		// Ghostty lists 8.0 for FreeType, but its test never runs: the guard
		// `backend != .web_canvas` skips every native backend. FreeType 2.13.2
		// (Ghostty's pinned build and the system library alike) rounds Cozette's
		// 7.39 px advance to 7 under the default light hinting target.
		assert_collection_close(7.0, narrow.cell_width, 0.001)
	}
	assert_collection_close(12.3046875, narrow.ascent, 0.001)
	$if macos {
		assert_collection_close(9.6, wide.cell_width, 0.001)
	} $else {
		assert_collection_close(10.0, wide.cell_width, 0.001)
	}
	assert_collection_close(14.72, wide.ascent, 0.001)
	assert narrow.ic_width() == 2 * narrow.cell_width
	assert wide.ic_width() == wide.ascii_height()
}

fn test_index_special() {
	assert sizeof(Index) == sizeof(u16)
	assert sizeof(Special) == sizeof(u16)

	// Verify special index properties.
	idx := Index.init_special(.sprite)
	assert idx.int() == 0xfff8
	assert idx.special() != none
	assert idx.special() or { Special.sprite } == .sprite

	// Normal index should not be special.
	normal := Index{}
	assert normal.special() == none
}

fn test_font_synthetic_style_packed_layout_matches_ghostty() {
	assert sizeof(FontSyntheticStyle) == 1
	assert FontSyntheticStyle{}.int_val() == 0x07
	style := FontSyntheticStyle.init(true, false, true)
	assert style.int_val() == 0x05
	assert style.bold()
	assert !style.italic()
	assert style.bold_italic()
}

fn test_index_packed_layout_matches_ghostty() {
	for style in [Style.regular, .bold, .italic, .bold_italic] {
		for face_index in [u16(0), 1, 42, 0x1ffe, 0x1fff] {
			idx := Index.init(style, face_index)
			packed := idx.int()
			assert packed == (face_index << 3) | u16(style)
			assert idx.style() == style
			assert idx.idx() == face_index
		}
	}
}

fn test_presentation_mode() {
	// Test PresentationMode constructors.
	explicit := PresentationMode.explicit(.emoji)
	assert explicit is PresentationModeExplicit
	assert (explicit as PresentationModeExplicit).presentation == .emoji

	default_ := PresentationMode.default_(.text)
	assert default_ is PresentationModeDefault
	assert (default_ as PresentationModeDefault).presentation == .text

	any := PresentationMode.any()
	assert any is PresentationModeAny
}

fn test_ensure_embedded_fallbacks_gates_cjk_and_arabic() ! {
	mut lib := Library.init_backend(.freetype)!
	defer { lib.deinit() }
	mut c := Collection.init()
	defer { c.deinit() }
	c.load_options = collection_test_options(lib, 12)
	_ = c.add(Face.init_mem(lib, embedded_regular, c.load_options?.face_options())!, AddOptions{
		style:           .regular
		size_adjustment: .none_
	})!
	c.add_pending_embedded(PendingEmbeddedFace{
		kind:    .symbols
		data_fn: embedded_symbols_nerd_font_bytes
		opts:    AddOptions{ style: .regular, fallback: true, size_adjustment: .none_ }
	})
	c.add_pending_embedded(PendingEmbeddedFace{
		kind:    .emoji_color
		data_fn: embedded_emoji_bytes
		opts:    AddOptions{ style: .regular, fallback: true, size_adjustment: .none_ }
	})
	c.add_pending_embedded(PendingEmbeddedFace{
		kind:    .emoji_text
		data_fn: embedded_emoji_text_bytes
		opts:    AddOptions{ style: .regular, fallback: true, size_adjustment: .none_ }
	})

	// CJK & Arabic misses must NOT materialize SymbolsNerdFont or Emoji TTFs.
	c.ensure_embedded_fallbacks_for(0x4e2d, .regular, PresentationMode.default_(.text))!
	c.ensure_embedded_fallbacks_for(0x0627, .regular, PresentationMode.default_(.text))!
	c.ensure_embedded_fallbacks_for(0x4e2d, .regular, PresentationMode.any())!
	assert c.pending_embedded.len == 3
	assert c.regular_faces.len == 1

	// Nerd Font symbol miss materializes only .symbols.
	c.ensure_embedded_fallbacks_for(0xf07b, .regular, PresentationMode.default_(.text))!
	assert c.pending_embedded.len == 2
	assert c.regular_faces.len == 2

	// Emoji miss materializes only the requested emoji face.
	c.ensure_embedded_fallbacks_for(0x1f600, .regular, PresentationMode.default_(.emoji))!
	assert c.pending_embedded.len == 1
	assert c.regular_faces.len == 3
}

fn test_face_get_scale_metrics_matches_full_metrics() ! {
	mut lib := Library.init_backend(.freetype)!
	defer { lib.deinit() }
	mut face := Face.init_mem(lib, embedded_inconsolata, FaceOptions{
		size: DesiredSize{ points: 12, xdpi: 96, ydpi: 96 }
	})!
	defer { face.deinit() }
	full := face.get_metrics()
	scale := face.get_scale_metrics()
	assert scale.px_per_em == full.px_per_em
	assert scale.ascent == full.ascent
	assert scale.descent == full.descent
	assert scale.line_gap == full.line_gap
	assert scale.cap_height == full.cap_height
	assert scale.ex_height == full.ex_height
	assert scale.ic_width == full.ic_width
}
