module renderer

import font
import input
import font.shaper as fontshaper
import terminal
import configpkg
import collections
import macos_bridge as macos
import os
import sync
import wuffs.png as wuffs_png

struct SurfaceEventCapture {
mut:
	health_events      []Health
	health_timeouts    []collections.BlockingQueueTimeoutKind
	scrollbar_events   []terminal.Scrollbar
	scrollbar_timeouts []collections.BlockingQueueTimeoutKind
}

fn capture_surface_event(data voidptr, event SurfaceEvent, timeout collections.BlockingQueueTimeout) u32 {
	mut capture := unsafe { &SurfaceEventCapture(data) }
	match event {
		RendererHealthEvent {
			capture.health_events << event.health
			capture.health_timeouts << timeout.kind()
		}
		ScrollbarEvent {
			capture.scrollbar_events << event.scrollbar
			capture.scrollbar_timeouts << timeout.kind()
		}
	}

	return u32(capture.health_events.len + capture.scrollbar_events.len)
}

// ============================================================
// Renderer tests
// ============================================================

// Test creating a DerivedConfig with defaults.
fn test_derived_config_defaults() {
	config := DerivedConfig{}
	assert config.background_opacity == 1.0
	assert config.cursor_opacity == 1.0
	assert config.min_contrast == 0.0
	assert config.vsync == true
	assert config.faint_opacity == 128
	assert !config.scroll_to_bottom_on_output
}

fn test_scroll_to_bottom_on_output_follows_new_rows_after_synchronized_output() ! {
	for follow_output in [false, true] {
		config := configpkg.Config{
			scroll_to_bottom: configpkg.ScrollToBottom.init(false, follow_output)
		}
		mut render := Renderer{ config: DerivedConfig.init(&config)! }
		mut term := terminal.Terminal.init(terminal.Options{ rows: 3, cols: 20 })!
		defer { term.deinit() }
		state := RenderState{ mutex: sync.new_mutex(), terminal_: &term }
		mut stream := term.vt_stream()
		defer { stream.deinit() }

		stream.next_slice('one\r\ntwo\r\nthree\r\nfour\r\nfive'.bytes())!
		_ = render.update_frame_critical(&state) or { return error('missing initial frame') }
		term.scroll_viewport(terminal.ScrollViewport.from_delta(-2))!
		start := render.update_frame_critical(&state) or { return error('missing scrolled frame') }
		assert !term.screens.active.viewport_is_bottom()

		// In-place edits to the last row preserve the scrolled viewport.
		stream.next_slice(' edited'.bytes())!
		edited := render.update_frame_critical(&state) or { return error('missing edited frame') }
		assert edited.scrollbar.offset == start.scrollbar.offset

		stream.next_slice('\x1b[?2026h\r\nsix'.bytes())!
		assert render.update_frame_critical(&state) == none
		assert !term.screens.active.viewport_is_bottom()
		stream.next_slice('\x1b[?2026l'.bytes())!
		updated := render.update_frame_critical(&state) or { return error('missing output frame') }
		assert term.screens.active.viewport_is_bottom() == follow_output
		assert (updated.scrollbar.offset > start.scrollbar.offset) == follow_output
	}
}

fn test_background_opacity_alpha_rounds_like_source() {
	assert background_opacity_alpha(0.0) == 0
	assert background_opacity_alpha(0.5) == 128
	assert background_opacity_alpha(1.0) == 255
}

fn test_renderer_emits_health_transitions_and_dirty_scrollbar() {
	mut capture := SurfaceEventCapture{}
	mailbox := SurfaceMailbox{
		user_data: voidptr(&capture)
		push_fn:   capture_surface_event
	}
	mut render := Renderer{
		surface_mailbox: mailbox
		scrollbar:       terminal.Scrollbar{
			total:  20
			offset: 3
			len:    5
		}
		scrollbar_dirty: true
	}
	render.frame_completed(.unhealthy)
	render.frame_completed(.unhealthy)
	render.frame_completed(.healthy)
	assert capture.health_events == [.unhealthy, .healthy]
	assert capture.health_timeouts == [.forever, .forever]

	// Metal's offscreen API reports zero size without a view. OpenGL queries
	// GL_VIEWPORT and needs a configured runtime context for a draw attempt.
	$if renderer_metal ?|| ((macos || ios) && !renderer_opengl ?) {
		// A zero-sized renderer exits before GPU work, but the source renderer's
		// deferred scrollbar delivery still runs for that draw attempt.
		render.draw_frame(false)!
		assert capture.scrollbar_events.len == 1
		assert capture.scrollbar_events[0].eql(render.scrollbar)
		assert capture.scrollbar_timeouts == [.instant]
		assert !render.scrollbar_dirty
	}
}

fn test_frame_completion_always_releases_swap_chain_slot() {
	mut render := Renderer{
		frame_sema: sync.new_semaphore_init(0)
		health:     .healthy
	}

	// An unchanged health value still completes a frame and must return its
	// swap-chain permit. This wait would block forever if the early return from
	// the old translation were reintroduced.
	render.frame_completed(.healthy)
	render.frame_sema.wait()
	render.frame_sema.destroy()
	render.frame_sema = unsafe { nil }
}

fn test_swap_chain_slot_can_be_acquired_again_after_release() ! {
	mut render := Renderer{
		frame_sema: sync.new_semaphore_init(1)
	}
	defer {
		render.frame_sema.destroy()
		render.frame_sema = unsafe { nil }
	}

	render.acquire_frame()!
	render.release_frame()
	render.acquire_frame()!
	render.release_frame()
}

fn test_renderer_focus_transition_updates_source_state() ! {
	mut render := Renderer{
		focused: true
	}
	render.set_focus(false)!
	assert !render.focused
	assert render.custom_shader_focused_changed

	render.custom_shader_focused_changed = false
	render.set_focus(true)!
	assert render.focused
	assert render.custom_shader_focused_changed
}

fn test_update_frame_marks_search_viewport_dirty() ! {
	mut term := terminal.Terminal.init(terminal.Options{ cols: 2, rows: 2 })!
	defer { term.deinit() }
	term.modes.set(.cursor_visible, false)
	state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut render := Renderer{
		images: ImageRenderState.empty()
	}
	assert !term.flags.search_viewport_dirty()
	render.update_frame(&state, true)!
	assert term.flags.search_viewport_dirty()
}

// Test DerivedConfig init and deinit.
fn test_derived_config_deinit() {
	mut config := DerivedConfig{
		font_features:  ['liga', 'calt']
		custom_shaders: configpkg.RepeatablePath{
			items: [configpkg.Path(configpkg.PathRequired{ path: '/tmp/shader.glsl' })]
		}
		bg_image:       configpkg.PathRequired{
			path: '/tmp/background.png'
		}
	}
	config.deinit()
	assert config.font_features.len == 0
	assert config.custom_shaders.items.len == 0
	assert config.bg_image == none
}

fn test_prep_background_image_detects_magic_without_extension() ! {
	path := os.join_path(os.dir(@FILE), '..', 'terminal', 'kitty_testdata',
		'image-png-none-50x76-2147483647-raw.data')
	mut render := Renderer{
		config: DerivedConfig{
			bg_image: configpkg.PathRequired{
				path: path
			}
		}
	}
	render.prep_background_image()!
	mut image := render.bg_image or { return error('background image was not prepared') }
	assert image is ImagePending
	pending := image.get_pending() or { return error('background image has no pending pixels') }
	assert pending.width == 50
	assert pending.height == 76
	assert pending.data.len == 50 * 76 * 4
	image.deinit()
}

fn test_derived_config_owns_shader_path_list() {
	mut cfg := configpkg.Config.default_config()
	cfg.custom_shader.items << configpkg.PathRequired{
		path: '/tmp/first.glsl'
	}
	mut derived := DerivedConfig.init(&cfg)!
	cfg.custom_shader.items[0] = configpkg.PathRequired{
		path: '/tmp/changed.glsl'
	}
	cfg.custom_shader.items << configpkg.PathRequired{
		path: '/tmp/second.glsl'
	}
	assert derived.custom_shaders.items.len == 1
	assert derived.custom_shaders.items[0] is configpkg.PathRequired
	assert (derived.custom_shaders.items[0] as configpkg.PathRequired).path == '/tmp/first.glsl'
	derived.deinit()
}

fn test_derived_config_compiles_default_links() {
	cfg := configpkg.Config.default_config()
	mut derived := DerivedConfig.init(&cfg)!
	assert derived.links.links.len == 1
	derived.deinit()
	assert derived.links.links.len == 0
}

fn test_derived_config_preserves_explicit_bold_color() {
	mut cfg := configpkg.Config.default_config()
	cfg.load_string('bold-color = #123456\n')
	mut derived := DerivedConfig.init(&cfg)!
	bold := derived.bold_color or { panic('missing bold color') }
	assert bold is terminal.BoldColorColor
	assert (bold as terminal.BoldColorColor).color == terminal.RGB{
		r: 0x12
		g: 0x34
		b: 0x56
	}
	derived.deinit()
}

fn test_terminal_color_resolves_explicit_and_cell_colors() {
	fg := terminal.RGB{
		r: 10
		g: 20
		b: 30
	}
	bg := terminal.RGB{
		r: 40
		g: 50
		b: 60
	}
	explicit := configpkg.TerminalColorColor{
		color: configpkg.ColorRGB{
			r: 1
			g: 2
			b: 3
		}
	}
	assert resolve_terminal_color(explicit, false, fg, bg) == terminal.RGB{
		r: 1
		g: 2
		b: 3
	}
	assert resolve_terminal_color(configpkg.TerminalColorCellForeground{}, false, fg, bg) == fg
	assert resolve_terminal_color(configpkg.TerminalColorCellForeground{}, true, fg, bg) == bg
	assert resolve_terminal_color(configpkg.TerminalColorCellBackground{}, false, fg, bg) == bg
	assert resolve_terminal_color(configpkg.TerminalColorCellBackground{}, true, fg, bg) == fg
}

fn inspector_features_callback(ptr voidptr) []OverlayFeature {
	assert !isnil(ptr)
	return [.semantic_prompts, .highlight_hyperlinks]
}

fn test_render_state_reads_features_from_opaque_inspector() {
	bridge := InspectorOverlayBridge{
		overlay_features_fn: inspector_features_callback
	}
	state := RenderState{
		inspector: voidptr(&bridge)
	}
	assert state.inspector_overlay_features() == [.semantic_prompts, .highlight_hyperlinks]
	assert RenderState{}.inspector_overlay_features().len == 0
}

fn test_renderer_rebuilds_reuses_and_removes_inspector_overlay() ! {
	mut render := Renderer{
		size:           Size{
			screen: ScreenSize{
				width:  40
				height: 10
			}
			cell:   CellSize{
				width:  10
				height: 10
			}
		}
		images:         ImageRenderState.empty()
		terminal_state: terminal.RenderState{
			row_data: [
				terminal.RenderRow{
					raw:   terminal.RowData{
						header: &terminal.PageRowHeader{ hyperlink: true }
					}
					cells: [
						terminal.RenderCell{},
						terminal.RenderCell{
							raw: terminal.CellData{
								has_hyperlink: true
							}
						},
						terminal.RenderCell{
							raw: terminal.CellData{
								has_hyperlink: true
							}
						},
						terminal.RenderCell{},
					]
				},
			]
		}
	}

	render.rebuild_overlay([.highlight_hyperlinks], none)!
	mut overlay := render.overlay or { return error('overlay was not created') }
	assert overlay.width() == 40
	assert overlay.height() == 10
	assert overlay.surface.pixels[5 * 40 + 15] >> 24 == 96
	pixels := overlay.surface.pixels.data

	render.rebuild_overlay([.highlight_hyperlinks], none)!
	overlay = render.overlay or { return error('overlay was not retained') }
	assert overlay.surface.pixels.data == pixels
	render.images.overlay_update(render.overlay)
	assert render.images.overlay_placements.len == 1

	render.rebuild_overlay([], none)!
	assert render.overlay == none
	render.images.overlay_update(render.overlay)
	assert render.images.overlay_placements.len == 0
	render.images.deinit()
}

fn test_renderer_set_macos_display_id_preserves_fallible_entry_point() {
	mut render := Renderer{}
	render.set_macos_display_id(1)!
}

// Test CellContents resize and reset.
fn test_cell_contents_resize() ! {
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 80, rows: 24 })!
	assert cells.size.columns == 80
	assert cells.size.rows == 24
	assert cells.bg_cells.len == 80 * 24
	assert cells.fg_rows.lists.len == 26
	assert cells.fg_rows.lists[0].len == 0
	assert cells.fg_rows.lists[0].cap >= 1
	assert cells.fg_rows.lists[1].cap >= 80
	assert cells.fg_rows.lists[25].len == 0
	assert cells.fg_rows.lists[25].cap >= 1
}

// Test CellContents reset clears everything.
fn test_cell_contents_reset() ! {
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 10, rows: 5 })!

	// Set some bg cell data
	mut bg_cell := unsafe { &CellBg(cells.bg_cell(0, 0)) }
	unsafe {
		*bg_cell = CellBg([u8(255), 0, 0, 255]!)
	}

	// Add a fg cell
	cells.add(.text, CellText{
		grid_pos:   [u16(0), u16(0)]!
		color:      [u8(255), 255, 255, 255]!
		glyph_size: [u32(10), u32(20)]!
	})!

	cells.reset()

	// Check bg is cleared
	assert cells.bg_cells[0] == CellBg([u8(0), 0, 0, 0]!)
	// Check fg is cleared
	assert cells.fg_rows.lists[1].len == 0
}

// Test CellContents clear for a specific row.
fn test_cell_contents_clear_row() ! {
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 10, rows: 5 })!

	// Add fg cells to rows 0 and 1
	cells.add(.text, CellText{
		grid_pos: [u16(0), u16(0)]!
		color:    [u8(255), 255, 255, 255]!
	})!
	cells.add(.text, CellText{
		grid_pos: [u16(0), u16(1)]!
		color:    [u8(255), 255, 255, 255]!
	})!

	// Clear row 0 only, including the last background cell at the boundary.
	opaque := CellBg([u8(100), 150, 200, 255]!)
	cells.bg_cells[9] = opaque
	cells.bg_cells[10] = opaque
	cells.clear(0)
	assert cells.bg_cells[9] == CellBg([u8(0), 0, 0, 0]!)
	assert cells.bg_cells[10] == opaque
	assert cells.fg_rows.lists[1].len == 0
	assert cells.fg_rows.lists[2].len == 1
}

// Test cursor set/get.
fn test_cell_contents_cursor() ! {
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 80, rows: 24 })!

	// No cursor by default
	assert cells.get_cursor_glyph() == none

	// Set a cursor
	cursor_cell := CellText{
		bools:    cell_text_bools(false, true)
		grid_pos: [u16(5), u16(10)]!
		color:    [u8(255), 255, 255, 255]!
	}
	cells.set_cursor(cursor_cell, .block)
	assert cells.fg_rows.lists[0] == [cursor_cell]
	assert cells.fg_rows.lists[25].len == 0

	got := cells.get_cursor_glyph() or {
		assert false, 'expected cursor'
		return
	}
	assert got.grid_pos[0] == 5
	assert got.grid_pos[1] == 10
	assert got.bools.is_cursor_glyph()

	// Non-block cursor styles are stored after all screen rows so the shared
	// flattened buffer naturally draws them last.
	cells.set_cursor(cursor_cell, .bar)
	assert cells.fg_rows.lists[0].len == 0
	assert cells.fg_rows.lists[25] == [cursor_cell]
	assert cells.get_cursor_glyph()? == cursor_cell

	cells.set_cursor(none, none)
	assert cells.fg_rows.lists[0].len == 0
	assert cells.fg_rows.lists[25].len == 0
	assert cells.get_cursor_glyph() == none
}

fn test_cell_contents_cursor_with_zero_sized_screen() ! {
	mut cells := CellContents{}
	cells.resize(GridSize{})!
	assert cells.fg_rows.lists.len == 2
	cells.set_cursor(CellText{ bools: cell_text_bools(false, true) }, .block)
	assert cells.fg_rows.lists[0].len == 0
	assert cells.fg_rows.lists[1].len == 0
	assert cells.get_cursor_glyph() == none
}

// Test Uniforms default values.
fn test_uniforms_defaults() {
	u := Uniforms{}
	assert u.min_contrast == 0.0
	assert u.bools.cursor_wide == false
}

// Test Size.terminal.
fn test_size_terminal() {
	s := Size{
		screen:  ScreenSize{
			width:  800
			height: 600
		}
		cell:    CellSize{
			width:  10
			height: 20
		}
		padding: Padding{
			top:    5
			bottom: 5
			left:   5
			right:  5
		}
	}
	ts := s.terminal()
	// The terminal area is the screen with padding removed. It is not rounded
	// down to a whole-cell multiple.
	assert ts.width == 790
	assert ts.height == 590
}

// Test ScreenSize.blank_padding.
fn test_screen_size_blank_padding() {
	s := Size{
		screen:  ScreenSize{
			width:  800
			height: 600
		}
		cell:    CellSize{
			width:  10
			height: 20
		}
		padding: Padding{
			top:    0
			bottom: 0
			left:   0
			right:  0
		}
	}
	grid := GridSize{
		columns: 80
		rows:    30
	}
	bp := s.screen.blank_padding(s.padding, grid, s.cell).add(s.padding)
	// Screen 800x600, grid 80*10=800, 30*20=600 => no extra padding
	assert bp.left == 0
	assert bp.right == 0
	assert bp.top == 0
	assert bp.bottom == 0
}

fn test_screen_size_blank_padding_is_trailing_and_includes_explicit_padding() {
	s := Size{
		screen:  ScreenSize{
			width:  108
			height: 112
		}
		cell:    CellSize{
			width:  10
			height: 20
		}
		padding: Padding{
			top:    2
			bottom: 3
			left:   1
			right:  2
		}
	}
	bp := s.screen.blank_padding(s.padding, GridSize{ columns: 10, rows: 5 }, s.cell).add(s.padding)
	assert bp.left == 1
	assert bp.top == 2
	assert bp.right == 7
	assert bp.bottom == 10
}

// Test Padding.add.
fn test_padding_add() {
	a := Padding{
		top:    5
		bottom: 5
		left:   10
		right:  10
	}
	b := Padding{
		top:    3
		bottom: 3
		left:   7
		right:  7
	}
	c := a.add(b)
	assert c.top == 8
	assert c.bottom == 8
	assert c.left == 17
	assert c.right == 17
}

// Test GridSize.
fn test_grid_size() {
	mut s := Size{
		screen:  ScreenSize{
			width:  800
			height: 600
		}
		cell:    CellSize{
			width:  10
			height: 20
		}
		padding: Padding{
			top:    0
			bottom: 0
			left:   0
			right:  0
		}
	}
	g := s.grid()
	assert g.columns == 80
	assert g.rows == 30
}

fn test_grid_size_equals() {
	a := GridSize{
		columns: 80
		rows:    24
	}
	assert a.equals(GridSize{ columns: 80, rows: 24 })
	assert !a.equals(GridSize{ columns: 81, rows: 24 })
}

// Test ScreenSize.equals.
fn test_screen_size_equals() {
	a := ScreenSize{
		width:  800
		height: 600
	}
	b := ScreenSize{
		width:  800
		height: 600
	}
	c := ScreenSize{
		width:  1024
		height: 768
	}
	assert a.equals(b)
	assert !a.equals(c)
}

// Test Health enum.
fn test_health_enum() {
	h := Health.healthy
	assert h == .healthy
	assert h != .unhealthy
	assert sizeof(Health) == sizeof(int)
	assert int(Health.healthy) == 0
	assert int(Health.unhealthy) == 1
}

// Test Style enum values.
fn test_cursor_style_enum() {
	assert Style.block != Style.bar
	assert Style.block_hollow != Style.underline
}

// Test BgImageBuffer defaults.
fn test_bg_image_buffer_defaults() {
	buf := BgImageBuffer{}
	assert sizeof(BgImageInfo) == 1
	assert sizeof(BgImageBuffer) == 8
	assert __offsetof(BgImageBuffer, opacity) == 0
	assert __offsetof(BgImageBuffer, info) == 4
	assert buf.opacity == 1.0
	assert buf.info.position() == .mc
	assert buf.info.fit() == .contain
	assert !buf.info.repeats()
	assert buf.info.packed() == 4
}

// Test CustomShaderUniforms defaults.
fn test_custom_shader_uniforms_defaults() {
	u := CustomShaderUniforms{}
	assert u.focus == 1
	assert u.frame_rate == 60.0
	assert u.time == 0.0
	assert sizeof(CustomShaderUniforms) == 4480
	assert __offsetof(CustomShaderUniforms, channel_time) == 32
	assert __offsetof(CustomShaderUniforms, palette) == 288
}

// Test HighlightTag enum.
fn test_highlight_tag() {
	t1 := HighlightTag.search_match
	t2 := HighlightTag.search_match_selected
	assert t1 != t2
	assert u8(t1) == 0
	assert u8(t2) == 1
}

// Test Preedit width calculation.
fn test_preedit_width() {
	p := Preedit{
		codepoints: [
			PreeditCodepoint{
				codepoint: 0x3042
				wide:      true
			}, // あ (wide)
			PreeditCodepoint{
				codepoint: 0x3044
				wide:      true
			}, // い (wide)
			PreeditCodepoint{
				codepoint: 0x61
				wide:      false
			}, // a (narrow)
		]
	}
	assert p.width() == 5 // 2 + 2 + 1
}

fn test_preedit_range_fits() {
	p := RenderPreedit{
		codepoints: [
			RenderPreeditCodepoint{
				codepoint: u32(`a`)
			},
			RenderPreeditCodepoint{
				codepoint: 0x3042
				wide:      true
			},
		]
	}
	start, end, cp_offset := p.range(2, 9)
	assert start == 2
	assert end == 4
	assert cp_offset == 0
}

fn test_preedit_range_one_cell_at_right_edge() {
	p := RenderPreedit{ codepoints: [RenderPreeditCodepoint{ codepoint: u32(`a`) }] }
	start, end, cp_offset := p.range(9, 9)
	assert start == 9
	assert end == 9
	assert cp_offset == 0
}

fn test_preedit_range_keeps_trailing_codepoints_when_clipped() {
	p := RenderPreedit{
		codepoints: [
			RenderPreeditCodepoint{
				codepoint: u32(`a`)
			},
			RenderPreeditCodepoint{
				codepoint: u32(`b`)
			},
			RenderPreeditCodepoint{
				codepoint: 0x3042
				wide:      true
			},
		]
	}
	start, end, cp_offset := p.range(8, 9)
	assert start == 7
	assert end == 9
	assert cp_offset == 1
}

// Test CellText initialization.
fn test_cell_text_init() {
	ct := CellText{
		atlas:      .grayscale
		bools:      cell_text_bools(true, false)
		grid_pos:   [u16(42), u16(7)]!
		color:      [u8(200), 100, 50, 255]!
		glyph_pos:  [u32(100), u32(200)]!
		glyph_size: [u32(8), u32(16)]!
		bearings:   [i16(1), i16(-2)]!
	}
	assert ct.atlas == .grayscale
	assert ct.bools.no_min_contrast()
	assert ct.grid_pos[0] == 42
	assert ct.grid_pos[1] == 7
	assert ct.color[0] == 200
	assert ct.glyph_size[0] == 8
	assert ct.bearings[1] == -2
}

// Test UniformBools initialization.
fn test_uniform_bools() {
	b := UniformBools{
		cursor_wide:    true
		use_display_p3: true
	}
	assert b.cursor_wide == true
	assert b.use_display_p3 == true
	assert b.use_linear_blending == false
}

// Test PaddingExtend.
fn test_padding_extend() {
	pe := PaddingExtend{
		up:    true
		down:  true
		left:  true
		right: true
	}
	assert pe.up == true
	assert pe.right == true
}

fn test_resize_refreshes_terminal_projection_and_padding() ! {
	mut render := Renderer{}
	render.cells.resize(GridSize{ columns: 8, rows: 4 })!
	render.set_screen_size(Size{
		screen:  ScreenSize{ width: 90, height: 72 }
		cell:    CellSize{ width: 10, height: 16 }
		padding: Padding{ top: 2, right: 3, bottom: 4, left: 5 }
	})
	assert render.cells_rebuilt
	assert render.uniforms.screen_size == [f32(90), 72]!
	assert render.uniforms.grid_padding == [f32(2), 5, 6, 5]!
	assert render.uniforms.projection_matrix[0] == f32(2) / 90
	assert render.uniforms.projection_matrix[5] == -f32(2) / 72
}

// Test multiple fg cells per row.
fn test_multiple_fg_cells_per_row() ! {
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 80, rows: 24 })!

	// Add multiple cells to the same row
	for col in 0 .. 10 {
		cells.add(.text, CellText{
			grid_pos:   [u16(col), u16(0)]!
			color:      [u8(255), 255, 255, 255]!
			glyph_size: [u32(8), u32(16)]!
		})!
	}

	assert cells.fg_rows.lists[1].len == 10
	assert cells.fg_rows.lists[2].len == 0
}

// Test the source-shaped background-cell pointer accessor.
fn test_bg_cell_access() ! {
	assert sizeof(CellBg) == 4

	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 10, rows: 5 })!

	// Set bg for cell at (3, 2)
	mut bg_cell := unsafe { &CellBg(cells.bg_cell(2, 3)) }
	unsafe {
		*bg_cell = CellBg([u8(100), 150, 200, 255]!)
	}

	// Read it back
	idx := 2 * 10 + 3
	assert cells.bg_cells[idx] == CellBg([u8(100), 150, 200, 255]!)

	assert cells.bg_cell(2, 3) == voidptr(&cells.bg_cells[idx])
}

// Test AtlasKind enum.
fn test_atlas_kind() {
	assert sizeof(AtlasKind) == 1
	assert u8(AtlasKind.grayscale) == 0
	assert u8(AtlasKind.color) == 1
}

// Test source cell content keys.
fn test_cell_key_source_layout_and_ordinals() {
	assert sizeof(CellKey) == 1
	assert u8(CellKey.bg) == 0
	assert u8(CellKey.text) == 1
	assert u8(CellKey.underline) == 2
	assert u8(CellKey.strikethrough) == 3
	assert u8(CellKey.overline) == 4
}

fn test_cell_selected_source_layout_and_ordinals() {
	assert sizeof(CellSelected) == 1
	assert u8(CellSelected.false_) == 0
	assert u8(CellSelected.selection) == 1
	assert u8(CellSelected.search) == 2
	assert u8(CellSelected.search_selected) == 3
}

// Test FontStyleStatus defaults.
fn test_font_style_status() {
	s := FontStyleStatus{}
	assert s.bold == true
	assert s.italic == true
	assert s.bold_italic == true
}

// Test balanced padding when the top cap has no effect.
fn test_balance_padding() {
	mut s := Size{
		screen:  ScreenSize{
			width:  810
			height: 610
		}
		cell:    CellSize{
			width:  10
			height: 20
		}
		padding: Padding{}
	}
	s.set_padding(Padding{}, .true_)
	// 810/10 = 81 cols, extra 0. 610/20 = 30 rows, extra 10. The
	// vertical shift caps top padding to half a cell width.
	assert s.padding.top == 5
	assert s.padding.bottom == 5
}

fn test_balance_padding_modes() {
	mut s := Size{
		screen:  ScreenSize{
			width:  805
			height: 639
		}
		cell:    CellSize{
			width:  10
			height: 20
		}
		padding: Padding{}
	}
	s.set_padding(Padding{}, .true_)
	assert s.padding.left == 2
	assert s.padding.right == 2
	assert s.padding.top == 5
	assert s.padding.bottom == 13

	s.set_padding(Padding{}, .equal)
	assert s.padding == Padding{ top: 9, bottom: 9, left: 2, right: 2 }

	explicit := Padding{ top: 3, bottom: 17, left: 12, right: 7 }
	s.set_padding(explicit, .false_)
	assert s.padding == explicit
}

// Verify the production row path shapes codepoints, rasterizes their glyphs,
// and emits foreground cells backed by the shared font atlases.
$if renderer_metal ?|| ((macos || ios) && !renderer_opengl ?) {
	fn test_rebuild_row_shapes_and_renders_text() ! {
		// The OpenGL renderer creates its frame buffers and shaders during init,
		// so it needs a current GL context, which the Linux window runtime supplies. Metal
		// needs no context, so this test runs on macOS only.
		$if !macos {
			return
		}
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

		mut render := Renderer.init(RendererOpts{
			font_grid: &grid
			config:    DerivedConfig{}
			size:      Size{
				screen: ScreenSize{
					width:  300
					height: 100
				}
				cell:   CellSize{
					width:  grid.metrics.cell_width
					height: grid.metrics.cell_height
				}
			}
		})!
		defer { render.deinit() }

		// The renderer loop owns CVDisplayLink lifecycle. Its callback only queues
		// draw-now work onto the renderer thread; it never renders on CoreVideo's
		// callback thread.
		mut render_thread := RendererThread{}
		render.loop_enter(&render_thread)!
		assert render.has_vsync()
		render.loop_exit()
		assert !render.has_vsync()
		render.cells.resize(GridSize{ columns: 3, rows: 1 })!

		row := terminal.RenderRow{
			cells: [
				terminal.RenderCell{
					raw: terminal.CellData.init(u32(`A`))
				},
				terminal.RenderCell{
					raw: terminal.CellData.init(u32(`B`))
				},
				terminal.RenderCell{
					raw: terminal.CellData.init(u32(`C`))
				},
			]
		}
		links := terminal.CellSet{}
		render.rebuild_row(0, &row, none, &links)!

		assert render.cells.fg_rows.lists[1].len == 3
		for cell in render.cells.fg_rows.lists[1] {
			assert cell.glyph_size[0] > 0
			assert cell.glyph_size[1] > 0
		}
		assert grid.glyphs.len == 3

		// Runs completely covered by preedit are not shaped or cached.
		cache_count := render.font_shaper_cache.count()
		preedit_row := terminal.RenderRow{
			cells: [
				terminal.RenderCell{ raw: terminal.CellData.init(u32(`D`)) },
				terminal.RenderCell{ raw: terminal.CellData.init(u32(`E`)) },
				terminal.RenderCell{ raw: terminal.CellData.init(u32(`F`)) },
			]
		}
		// Rebuild twice: a shaped run would be cached on its second shape.
		for _ in 0 .. 2 {
			render.rebuild_row(0, &preedit_row, PreeditRange{ y: 0, x: [u16(0), 2]! }, &links)!
		}
		assert render.font_shaper_cache.count() == cache_count
		assert grid.glyphs.len == 3

		// Leaving preedit in the middle of a run advances the shared cell position.
		// The cache stores a run only when it is shaped again, so the first shape
		// of the remaining cells is not cached and the second one is.
		render.rebuild_row(0, &preedit_row, PreeditRange{ y: 0, x: [u16(0), 0]! }, &links)!
		assert render.font_shaper_cache.count() == cache_count
		assert grid.glyphs.len == 5
		render.rebuild_row(0, &preedit_row, PreeditRange{ y: 0, x: [u16(0), 0]! }, &links)!
		assert render.font_shaper_cache.count() == cache_count + 1
		assert grid.glyphs.len == 5

		// Exercise the complete off-screen Metal frame path with the exact cells
		// produced above. This compiles/binds all resources, draws the background
		// and glyph instances, commits the command buffer, and waits for the GPU.
		render.uniforms.grid_size = [u16(3), 1]!
		render.uniforms.bools.use_display_p3 = true
		render.uniforms.bg_color = [u8(30), 60, 90, 255]!
		render.update_screen_size_uniforms()
		render.cells_rebuilt = true
		render.draw_frame(true)!
		assert render.health == .healthy
		// Ghostty initializes the swap-chain index to zero and nextFrame advances
		// before returning, so the first Metal frame uses slot one.
		assert render.frame_index == 1
		assert render.frames[1].target.width == 300
		assert render.frames[1].target.height == 100
		mut background_pixel := []u8{len: 4}
		macos.metal_texture_get_bytes(render.frames[1].target.texture, mut background_pixel, 4,
			299, 99, 1, 1)
		assert background_pixel == [u8(90), 60, 30, 255]

		path := os.join_path(os.temp_dir(), 'witty-terminal-frame-${os.getpid()}.png')
		defer { os.rm(path) or {} }
		render.screenshot_png(path)!
		png := wuffs_png.decode(os.read_bytes(path)!)!
		assert png.width == 300
		assert png.height == 100
		channels := png.data.len / int(png.width * png.height)
		assert channels in [3, 4]
		last_pixel := png.data[png.data.len - channels..]
		assert last_pixel[..3] == [u8(30), 60, 90]

		// Keep the composing row intact when the renderer updates a clean frame.
		render.terminal_state.rows = 1
		render.terminal_state.cols = 3
		render.terminal_state.row_data = [preedit_row]
		render.terminal_state.cursor.viewport = terminal.ViewportPoint{ x: 1 }
		render.terminal_state.dirty = .full
		preedit := RenderPreedit{ codepoints: [RenderPreeditCodepoint{ codepoint: u32(`x`) }] }
		render.rebuild_cells(preedit, none, &links)!
		// Two surrounding glyphs, one composing glyph and its underline.
		assert render.cells.fg_rows.lists[1].len == 4
		bg := unsafe { *(&CellBg(render.cells.bg_cell(0, 1))) }
		assert bg == CellBg([u8(0), 0, 0, 0]!)

		render.terminal_state.dirty = .false_
		render.rebuild_cells(preedit, none, &links)!
		assert render.cells.fg_rows.lists[1].len == 4
	}
}

fn test_background_color_alpha_uses_native_glass_material() {
	assert background_color_alpha(0.5, configpkg.BackgroundBlurFalse{}) == 128
	$if macos {
		assert background_color_alpha(0.5, configpkg.BackgroundBlurMacosGlassRegular{}) == 0
		assert background_color_alpha(0.5, configpkg.BackgroundBlurMacosGlassClear{}) == 0
	} $else {
		assert background_color_alpha(0.5, configpkg.BackgroundBlurMacosGlassRegular{}) == 128
		assert background_color_alpha(0.5, configpkg.BackgroundBlurMacosGlassClear{}) == 128
	}
}

fn test_clean_frame_skip_and_cursor_blink_invalidation() ! {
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

	mut term := terminal.Terminal.init(terminal.Options{ cols: 4, rows: 2 })!
	defer { term.deinit() }
	mut state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut render := Renderer{
		grid_metrics:      grid.metrics
		size: Size{
			screen: ScreenSize{width: 4 * grid.metrics.cell_width, height: 2 * grid.metrics.cell_height}
			cell: CellSize{width: grid.metrics.cell_width, height: grid.metrics.cell_height}
		}
		font_grid:         &grid
		font_shaper:       font_shaper
		font_shaper_cache: font_shaper_cache
		images:            ImageRenderState.empty()
	}
	defer {
		render.font_shaper.deinit()
		render.font_shaper_cache.deinit()
	}

	// First frame always builds cells.
	render.update_frame(&state, true)!
	assert render.cells_rebuilt
	assert render.has_rendered_frame

	// Clearing cells_rebuilt (as draw_frame does) and updating again with no
	// terminal/cursor/focus/preedit changes must skip rebuild_cells cleanly.
	render.cells_rebuilt = false
	render.update_frame(&state, true)!
	assert !render.cells_rebuilt

	// Cursor blink toggle must invalidate and rebuild.
	render.update_frame(&state, false)!
	assert render.cells_rebuilt

	// Returning to clean state skips again.
	render.cells_rebuilt = false
	render.update_frame(&state, false)!
	assert !render.cells_rebuilt

	// New terminal output marks dirty and triggers rebuild.
	mut stream := term.vt_stream()
	defer { stream.deinit() }
	stream.next_slice('A'.bytes())!
	render.update_frame(&state, false)!
	assert render.cells_rebuilt

	// A hint must draw real glyphs over a clean frame and restore its text.
	original := render.cells.fg_rows.lists[1].clone()
	state.key_hints = input.KeyHintSnapshot{
		visible: true
		prefix_label: 'f1>'
		entries: [input.KeyHintEntry{key: 'a', label: 'new_window'}]
	}
	render.cells_rebuilt = false
	render.update_frame(&state, false)!
	assert render.cells_rebuilt
	assert render.cells.fg_rows.lists[1] == original
	popup := render.overlay or { panic('missing hint overlay') }
	assert popup.surface.pixels.any((it & 255) > 150)
	render.cells_rebuilt = false
	render.update_frame(&state, false)!
	assert !render.cells_rebuilt
	state.key_hints = none
	render.update_frame(&state, false)!
	assert render.cells_rebuilt
	assert render.cells.fg_rows.lists[1] == original
	assert render.cells.fg_rows.lists[2].len == 0
}

fn test_software_fallback_framebuffer_lifecycle() ! {
	mut render := Renderer{
		images: ImageRenderState.empty()
	}
	assert !render.is_software_fallback()
	render.enable_software_fallback()
	assert render.is_software_fallback()
	assert render.is_software()

	mut fb := SoftwareFramebuffer{}
	fb.reserve(16, 8)!
	assert fb.pixels.len == 128
	assert fb.rgba.len == 512
	assert fb.width == 16 && fb.height == 8
	fb.deinit()
	assert fb.pixels.len == 0
	assert fb.rgba.len == 0
}

struct MockInspectorOverlayHost {
	bridge InspectorOverlayBridge
mut:
	features []OverlayFeature
}

fn mock_inspector_overlay_features(ptr voidptr) []OverlayFeature {
	host := unsafe { &MockInspectorOverlayHost(ptr) }
	return host.features.clone()
}

fn test_search_matches_dirty_invalidates_clean_frame_skip() ! {
	mut term := terminal.Terminal.init(terminal.Options{ cols: 4, rows: 2 })!
	defer { term.deinit() }
	state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut render := Renderer{
		images: ImageRenderState.empty()
	}

	render.update_frame(&state, true)!
	assert render.cells_rebuilt
	render.cells_rebuilt = false

	// Clean frame skips rebuild.
	render.update_frame(&state, true)!
	assert !render.cells_rebuilt

	// Marking search_matches_dirty on an otherwise clean terminal must NOT skip.
	render.search_matches_dirty = true
	render.update_frame(&state, true)!
	assert !render.search_matches_dirty
	assert render.cells_rebuilt
}

fn test_open_inspector_overlay_updates_invalidate_clean_frame_skip() ! {
	mut term := terminal.Terminal.init(terminal.Options{ cols: 4, rows: 2 })!
	defer { term.deinit() }
	mut host := MockInspectorOverlayHost{
		bridge:   InspectorOverlayBridge{
			overlay_features_fn: mock_inspector_overlay_features
		}
		features: [.semantic_prompts]
	}
	mut state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
		inspector: voidptr(&host)
	}
	defer { state.mutex.destroy() }
	mut render := Renderer{
		images: ImageRenderState.empty()
		size:   Size{
			screen: ScreenSize{ width: 40, height: 32 }
			cell:   CellSize{ width: 10, height: 16 }
		}
	}

	// Open overlay on frame 1.
	render.update_frame(&state, true)!
	assert render.cells_rebuilt
	assert render.overlay != none
	assert render.last_overlay_hash != 0
	render.cells_rebuilt = false

	// Unchanged open overlay skips clean frame.
	render.update_frame(&state, true)!
	assert !render.cells_rebuilt

	// Changing overlay features while overlay stays open (overlay_active == true
	// on both frames) must invalidate clean-frame skip and update overlay hash.
	prev_hash := render.last_overlay_hash
	host.features = [.semantic_prompts, .highlight_hyperlinks]
	render.update_frame(&state, true)!
	assert render.cells_rebuilt
	assert render.last_overlay_hash != prev_hash
	render.cells_rebuilt = false

	// Closing the overlay must also invalidate clean-frame skip.
	host.features = []
	render.update_frame(&state, true)!
	assert render.cells_rebuilt
	assert render.overlay == none
	assert render.last_overlay_hash == 0
}

fn test_background_opacity_preserves_translucent_alpha_in_uniforms_and_software() ! {
	mut term := terminal.Terminal.init(terminal.Options{ cols: 2, rows: 1 })!
	defer { term.deinit() }
	term.colors.background = terminal.DynamicRGB.init(terminal.RGB{ r: 40, g: 80, b: 120 })
	state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut cfg := configpkg.Config.default_config()
	cfg.background_opacity = 0.5
	mut render := Renderer{
		config: DerivedConfig.init(&cfg)!
		images: ImageRenderState.empty()
		size:   Size{
			screen: ScreenSize{ width: 20, height: 16 }
			cell:   CellSize{ width: 10, height: 16 }
		}
	}
	defer { render.config.deinit() }

	render.update_frame(&state, false)!
	assert render.uniforms.bg_color[3] == 128

	$if !vinix ?&& !renderer_software ?&& (renderer_opengl ?|| (!renderer_metal ?&& !macos && !ios)) {
		packed := gl_uniforms(render.uniforms)
		assert packed.bg_color[3] == 128
	}

	// Verify software rasterizer also preserves premultiplied translucent alpha.
	mut grid := font.SharedGrid{
		metrics: font.Metrics{ cell_width: 10, cell_height: 16 }
		lock:    sync.new_rwmutex()
	}
	defer { grid.lock.destroy() }
	render.font_grid = &grid
	render.enable_software_fallback()
	assert render.draw_software_framebuffer(20, 16, true)
	rgba, w, h := render.software_framebuffer_rgba()
	assert w == 20 && h == 16
	assert rgba.len == 20 * 16 * 4
	assert rgba[3] == 128
}

fn test_cell_contents_right_sized_capacity_and_transient_trim() ! {
	mut cells := CellContents{}
	cells.resize(GridSize{ columns: 80, rows: 24 })!
	// Foreground row lists start at 1x columns capacity instead of 3x worst-case,
	// while still growing on demand for decorated/combining cells.
	assert cells.fg_rows.lists[1].cap == 80
	assert cells.fg_rows.lists[0].cap == 1
	assert cells.fg_rows.lists[25].cap == 1

	// Simulate a transient burst exceeding 8x columns and > 256 elements on row 0.
	for i in 0 .. 700 {
		cells.add(.text, CellText{
			grid_pos: [u16(i % 80), 0]!
		})!
	}
	assert cells.fg_rows.lists[1].cap >= 700
	cells.clear(0)
	assert cells.fg_rows.lists[1].len == 0
	assert cells.fg_rows.lists[1].cap == 80
}

fn test_software_lut_blending_and_dirty_row_partial_redraw() ! {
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

	mut term := terminal.Terminal.init(terminal.Options{ cols: 4, rows: 4 })!
	defer { term.deinit() }
	term.colors.background = terminal.DynamicRGB.init(terminal.RGB{ r: 10, g: 20, b: 30 })
	term.colors.foreground = terminal.DynamicRGB.init(terminal.RGB{ r: 220, g: 230, b: 240 })
	term.modes.set(.cursor_visible, true)
	mut state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut stream := term.vt_stream()
	defer { stream.deinit() }
	// Keep block cursor on row 3 (>= 3) while rows 0..2 remain clean.
	stream.next_slice('\x1b[4;1H'.bytes())!

	mut cfg := configpkg.Config.default_config()
	cfg.background_opacity = 0.5
	cfg.cursor_color = none
	cw := grid.metrics.cell_width
	ch := grid.metrics.cell_height
	sw := cw * 4
	sh := ch * 4
	mut render := Renderer{
		config:            DerivedConfig.init(&cfg)!
		images:            ImageRenderState.empty()
		grid_metrics:      grid.metrics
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

	// Frame 1: full initial draw (premultiplied translucent bg: (10,20,30) * 128/255).
	render.update_frame(&state, true)!
	assert render.draw_software_framebuffer(sw, sh, false)
	assert render.software_dirty_rows == [u8(0), u8(0), u8(0), u8(0)]
	assert !render.software_full_dirty
	rgba0, w, h := render.software_framebuffer_rgba()
	assert w == sw && h == sh
	assert render.uniforms.bg_color == [u8(10), 20, 30, 128]!
	assert rgba0[0] == 5
	assert rgba0[1] == 10
	assert rgba0[2] == 15
	assert rgba0[3] == 128

	// Clean frame should skip redraw completely.
	render.update_frame(&state, true)!
	assert !render.draw_software_framebuffer(sw, sh, false)

	// Dirty only row 3 with an explicit opaque cell background, glyph 'A' at (2,3),
	// and block cursor advancing to (3,3) while rows 0..1 stay clean.
	row_bytes := int(sw * ch * 4)
	clean_rows01_snapshot := rgba0[..row_bytes * 2].clone()
	stream.next_slice('\x1b[4;3H\x1b[48;2;200;100;50mA\x1b[0m'.bytes())!

	render.update_frame(&state, true)!
	assert render.software_dirty_rows == [u8(0), u8(0), u8(0), u8(1)]
	assert render.uniforms.cursor_pos == [u16(3), u16(3)]!
	assert !render.software_full_dirty
	assert render.draw_software_framebuffer(sw, sh, false)
	assert render.software_dirty_rows == [u8(0), u8(0), u8(0), u8(0)]

	rgba1, _, _ := render.software_framebuffer_rgba()
	assert rgba1[..row_bytes * 2] == clean_rows01_snapshot
	cell_px := (3 * int(ch) * int(sw) + 2 * int(cw)) * 4
	assert rgba1[cell_px + 0] == 200
	assert rgba1[cell_px + 1] == 100
	assert rgba1[cell_px + 2] == 50
	assert rgba1[cell_px + 3] == 255
	// Block cursor at (3,3) must be painted over row 3 despite rows 0..1 being clean.
	cursor_px := ((3 * int(ch) + 2) * int(sw) + 3 * int(cw) + 2) * 4
	assert rgba1[cursor_px + 0] == 220
	assert rgba1[cursor_px + 1] == 230
	assert rgba1[cursor_px + 2] == 240
	assert rgba1[cursor_px + 3] == 255

	// Forced full redraw must match the partial dirty-row framebuffer byte-for-byte.
	partial_copy := rgba1.clone()
	assert render.draw_software_framebuffer(sw, sh, true)
	rgba_full, _, _ := render.software_framebuffer_rgba()
	assert rgba_full == partial_copy

	// Hint-only transitions must invalidate clean frames in both backends.
	hints := input.KeyHintSnapshot{
		visible: true
		entries: [input.KeyHintEntry{key: 'n', label: 'A'}]
	}
	state.key_hints = hints
	render.update_frame(&state, true)!
	assert render.images.overlay_placements.len == 1
	ov := render.overlay or { panic('missing popup') }
	assert ov.surface.pixels.any(it >> 24 == 230)
	assert ov.surface.pixels.any((it & 255) > 150)
	assert render.draw_software_framebuffer(sw, sh, false)
	with_hint, _, _ := render.software_framebuffer_rgba()
	assert with_hint != partial_copy
	render.update_frame(&state, true)!
	assert !render.draw_software_framebuffer(sw, sh, false)
	state.key_hints = none
	render.update_frame(&state, true)!
	assert render.images.overlay_placements.len == 0
	assert render.overlay == none
	assert render.draw_software_framebuffer(sw, sh, false)
	cleared, _, _ := render.software_framebuffer_rgba()
	assert cleared == partial_copy

	// Showing and dismissing hints must preserve a fractionally scrolled frame.
	term.scroll_up(1)!
	term.smooth_scroll.viewport_offset_px = -3
	render.update_frame(&state, true)!
	assert render.uniforms.scroll_backgrounds
	assert render.draw_software_framebuffer(sw, sh, false)
	bare, _, _ := render.software_framebuffer_rgba()
	baseline := bare.clone()

	state.key_hints = hints
	render.update_frame(&state, true)!
	assert render.uniforms.scroll_backgrounds
	assert render.images.overlay_placements.len == 1
	assert render.draw_software_framebuffer(sw, sh, false)
	blended, _, _ := render.software_framebuffer_rgba()
	assert blended != baseline
	snapshot := blended.clone()
	assert render.draw_software_framebuffer(sw, sh, true)
	full, _, _ := render.software_framebuffer_rgba()
	assert full == snapshot

	state.key_hints = none
	render.update_frame(&state, true)!
	assert render.uniforms.scroll_backgrounds
	assert render.draw_software_framebuffer(sw, sh, false)
	restored, _, _ := render.software_framebuffer_rgba()
	assert restored == baseline
}

fn test_software_non_block_cursor_blink_and_visibility_dirty_rows() ! {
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

	mut term := terminal.Terminal.init(terminal.Options{ cols: 4, rows: 3 })!
	defer { term.deinit() }
	term.colors.background = terminal.DynamicRGB.init(terminal.RGB{ r: 10, g: 20, b: 30 })
	term.colors.foreground = terminal.DynamicRGB.init(terminal.RGB{ r: 220, g: 230, b: 240 })
	state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut stream := term.vt_stream()
	defer { stream.deinit() }
	// Enable blinking bar cursor (DECSCUSR 5) on row 1 (clean row).
	stream.next_slice('\x1b[5 q\x1b[2;2H'.bytes())!

	mut cfg := configpkg.Config.default_config()
	cw := grid.metrics.cell_width
	ch := grid.metrics.cell_height
	sw := cw * 4
	sh := ch * 3
	mut render := Renderer{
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

	// Blink visible on frame 1.
	render.update_frame(&state, true)!
	assert render.uniforms.cursor_pos == [u16(0xffff), u16(0xffff)]!
	assert render.software_last_cursor_row == 1
	assert render.software_last_cursor_style? == .bar
	assert render.draw_software_framebuffer(sw, sh, false)
	rgba_on, _, _ := render.software_framebuffer_rgba()
	cursor_on_snapshot := rgba_on.clone()

	// Blink toggles off while terminal rows remain clean: row 1 must be marked dirty.
	render.update_frame(&state, false)!
	assert render.software_dirty_rows == [u8(0), u8(1), u8(0)]
	assert render.software_last_cursor_row == 0xffff
	assert render.software_last_cursor_style == none
	assert !render.software_full_dirty
	assert render.draw_software_framebuffer(sw, sh, false)
	rgba_off, _, _ := render.software_framebuffer_rgba()
	assert rgba_off != cursor_on_snapshot
	cursor_off_partial := rgba_off.clone()
	assert render.draw_software_framebuffer(sw, sh, true)
	rgba_off_full, _, _ := render.software_framebuffer_rgba()
	assert rgba_off_full == cursor_off_partial

	// Blink toggles back on: row 1 must be marked dirty and restore exact bar cursor pixels.
	render.update_frame(&state, true)!
	assert render.software_dirty_rows == [u8(0), u8(1), u8(0)]
	assert render.software_last_cursor_row == 1
	assert render.software_last_cursor_style? == .bar
	assert render.draw_software_framebuffer(sw, sh, false)
	rgba_restored, _, _ := render.software_framebuffer_rgba()
	assert rgba_restored == cursor_on_snapshot
}

fn test_terminal_state_frame_count_resets_at_100k() ! {
	mut term := terminal.Terminal.init(terminal.Options{ cols: 4, rows: 2 })!
	defer { term.deinit() }
	state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut render := Renderer{
		images:                     ImageRenderState.empty()
		terminal_state_frame_count: 100_000
	}
	render.update_frame(&state, false)!
	assert render.terminal_state_frame_count == 1
	render.update_frame(&state, false)!
	assert render.terminal_state_frame_count == 2
}

struct DemandTestFlag {
mut:
	done u32
}

fn test_render_state_demand_handoff_and_lock_split() ! {
	mut term := terminal.Terminal.init(terminal.Options{ cols: 4, rows: 2 })!
	defer { term.deinit() }
	mut state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }

	// Fast path: yield_to_demand returns immediately when uncontended.
	assert !state.has_demand()
	state.yield_to_demand()

	// Contended path: renderer registers demand, releases via unlock_demand,
	// and a concurrent IO waiter completes handoff without starvation.
	state.lock_demand()
	assert state.has_demand()
	mut state_ref := &state
	mut flag := &DemandTestFlag{}
	t := spawn fn [mut state_ref, mut flag] () {
		state_ref.yield_to_demand()
		_ = C.__atomic_fetch_add(&flag.done, u64(1), 0)
	}()
	state.unlock_demand()
	t.wait()
	assert !state.has_demand()
	assert flag.done == 1

	// Lock split: begin_update releases state.mutex before end_update runs.
	mut cfg := configpkg.Config.default_config()
	mut render := Renderer{
		config: DerivedConfig.init(&cfg)!
		images: ImageRenderState.empty()
	}
	defer { render.config.deinit() }
	mut critical := render.begin_update(&state) or { return error('expected critical update') }
	assert !state.has_demand()
	$if !windows || windows_7 ? {
		assert state.mutex.try_lock()
		state.mutex.unlock()
	} $else {
		// Windows SRWLOCK does not implement try_lock without `-d windows_7`;
		// acquiring non-recursive lock() on this thread still proves unlock_demand ran.
		state.mutex.lock()
		state.mutex.unlock()
	}
	render.end_update(mut critical, false)!
	assert render.has_rendered_frame
}

fn test_set_surface_visible_and_offscreen_software_png_and_dirty_col_spans() ! {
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

	mut term := terminal.Terminal.init(terminal.Options{ cols: 20, rows: 3 })!
	defer { term.deinit() }
	term.colors.background = terminal.DynamicRGB.init(terminal.RGB{ r: 40, g: 44, b: 52 })
	term.colors.foreground = terminal.DynamicRGB.init(terminal.RGB{ r: 220, g: 224, b: 232 })
	state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut stream := term.vt_stream()
	defer { stream.deinit() }
	// Blinking bar cursor at col 10 on row 1 (leaving surrounding cols clean).
	stream.next_slice('\x1b[5 q\x1b[2;11H'.bytes())!

	mut cfg := configpkg.Config.default_config()
	cw := grid.metrics.cell_width
	ch := grid.metrics.cell_height
	sw := cw * 20
	sh := ch * 3
	mut render := Renderer.init_software_headless(RendererOpts{
		config:    DerivedConfig.init(&cfg)!
		font_grid: &grid
		size:      Size{
			screen: ScreenSize{ width: sw, height: sh }
			cell:   CellSize{ width: cw, height: ch }
		}
	})!
	defer { render.deinit() }
	assert render.is_software()

	$if (linux || windows) && !vinix ? {
		png_path := os.join_path(os.temp_dir(), 'witty-sw-offscreen-${os.getpid()}.png')
		defer { os.rm(png_path) or {} }
		render.render_software_offscreen_png(&state, png_path, sw, sh, true)!
		decoded := wuffs_png.decode(os.read_bytes(png_path)!)!
		assert decoded.width == sw && decoded.height == sh
		assert decoded.data[0..4] == [u8(40), 44, 52, 255]

		// Toggle bar cursor off on clean row 1: span must stay tight around col 10
		// rather than 0x0000_ffff full row, and match full forced redraw byte-for-byte.
		_ = render.render_software_offscreen_rgba(&state, sw, sh, false)!
		// Verify hidden surface frees transient buffers and rebuilds cleanly on reveal.
		render.set_surface_visible(false)
		assert !render.surface_visible
		assert render.software_fb.pixels.len == 0
		assert render.software_fb.rgba.len == 0
		assert render.cells_staging.len == 0
		assert !render.has_rendered_frame

		render.set_surface_visible(true)
		assert render.surface_visible
		revealed := render.render_software_offscreen_rgba(&state, sw, sh, true)!
		assert revealed.rgba[0..4] == [u8(40), 44, 52, 255]
	}

	// Ensure Frame 1 is rendered cleanly on all OSes (including macOS where
	// the PNG/EGL-independent offscreen block above is skipped) before toggling
	// cursor blink off on row 1.
	render.update_frame(&state, true)!
	_ = render.draw_software_framebuffer(sw, sh, false)

	// Verify cursor blink updates tight column span cleanly when toggling on/off.
	render.update_frame(&state, false)!
	assert render.software_dirty_rows == [u8(0), u8(1), u8(0)]
	assert render.software_dirty_spans[1] != 0x0000_ffff
	assert render.draw_software_framebuffer(sw, sh, false)
	partial, _, _ := render.software_framebuffer_rgba()
	partial_copy := partial.clone()
	assert render.draw_software_framebuffer(sw, sh, true)
	full, _, _ := render.software_framebuffer_rgba()
	assert full == partial_copy
}

fn test_software_framebuffer_state_resets_has_frame_on_resize_and_clears_without_ghosting() ! {
	$if !vinix ? && !wasm32 {
		mut library := font.Library.init()!
		defer {
			library.deinit()
		}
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
		collection.add(font.Face.init_mem(library, font.embedded_regular, load_opts.face_options())!,
			font.AddOptions{
			style:           .regular
			fallback:        false
			size_adjustment: .none_
		})!
		mut grid := font.SharedGrid.init(font.CodepointResolver{
			collection: collection
		})!
		defer {
			grid.deinit()
		}

		mut term := terminal.Terminal.init(terminal.Options{ cols: 16, rows: 4 })!
		defer {
			term.deinit()
		}
		term.colors.background = terminal.DynamicRGB.init(terminal.RGB{ r: 40, g: 44, b: 52 })
		term.colors.foreground = terminal.DynamicRGB.init(terminal.RGB{ r: 220, g: 224, b: 232 })
		state := RenderState{
			mutex:     sync.new_mutex()
			terminal_: &term
		}
		defer {
			state.mutex.destroy()
		}
		mut stream := term.vt_stream()
		defer {
			stream.deinit()
		}
		stream.next_slice('\x1b[?25l\x1b[1;1H\x1b[38;2;255;100;50m████▓▓▒▒░░\x1b[2;1HFASTFETCH'.bytes())!

		mut cfg := configpkg.Config.default_config()
		w := grid.metrics.cell_width * 16
		h := grid.metrics.cell_height * 4
		mut render := Renderer.init_software_headless(RendererOpts{
			config:    DerivedConfig.init(&cfg)!
			size:      Size{
				screen: ScreenSize{ width: w, height: h }
				cell:   CellSize{
					width:  grid.metrics.cell_width
					height: grid.metrics.cell_height
				}
			}
			font_grid: &grid
		})!
		defer {
			render.deinit()
		}

		// Before first draw, software framebuffer must NOT claim a valid frame.
		_, _, _, init_has_frame, init_gen := render.software_framebuffer_state()
		assert !init_has_frame
		assert init_gen == 0

		// Frame 1: draw dense ASCII/block characters.
		render.update_frame(&state, false)!
		assert render.draw_software_framebuffer(w, h, false)
		_, fw, fh, has1, gen1 := render.software_framebuffer_state()
		assert has1 && fw == w && fh == h && gen1 == 1

		// Frame 2: full clear (simulating `clear` after fastfetch) -> opaque bg, zero ghosting.
		stream.next_slice('\x1b[2J\x1b[H'.bytes())!
		render.update_frame(&state, false)!
		assert render.draw_software_framebuffer(w, h, false)
		cleared_rgba, _, _, has2, gen2 := render.software_framebuffer_state()
		assert has2 && gen2 == 2
		for i := 0; i < cleared_rgba.len; i += 4 {
			assert cleared_rgba[i + 0] == 40
			assert cleared_rgba[i + 1] == 44
			assert cleared_rgba[i + 2] == 52
			assert cleared_rgba[i + 3] == 255
		}

		// Resize invalidates has_frame until freshly drawn.
		render.software_fb.reserve(w + 4, h + 4)!
		_, rw, rh, has_after_reserve, _ := render.software_framebuffer_state()
		assert !has_after_reserve && rw == w + 4 && rh == h + 4
	}
}

fn test_display_link_idle_parking_state_machine() {
	mut render := Renderer{
		focused:         true
		surface_visible: true
	}
	assert !render.is_display_link_parked()

	// A single clean frame does not park yet.
	render.update_display_link_idle(false)
	assert !render.is_display_link_parked()

	// Threshold consecutive clean frames park the display link.
	render.update_display_link_idle(false)
	assert render.is_display_link_parked()

	// Any dirty frame or mark_dirty wakes immediately and resets the counter.
	render.update_display_link_idle(true)
	assert !render.is_display_link_parked()
	render.update_display_link_idle(false)
	assert !render.is_display_link_parked()
	render.update_display_link_idle(false)
	assert render.is_display_link_parked()

	render.mark_dirty()
	assert !render.is_display_link_parked()

	// Unfocused or hidden surfaces do not enter idle-parked state.
	render.focused = false
	render.update_display_link_idle(false)
	render.update_display_link_idle(false)
	assert !render.is_display_link_parked()
	render.focused = true
	render.surface_visible = false
	render.update_display_link_idle(false)
	render.update_display_link_idle(false)
	assert !render.is_display_link_parked()
	render.surface_visible = true
	render.update_display_link_idle(false)
	render.update_display_link_idle(false)
	assert render.is_display_link_parked()
	render.set_visible(false)
	assert !render.is_display_link_parked()
}
