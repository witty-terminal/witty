module renderer

import configpkg
import font
import font.shaper as fontshaper
import log
import sync

// SoftwareFramebuffer holds a reusable CPU pixel surface for Vinix and
// desktop software fallback when OpenGL 3.3+ is unavailable or disabled.
pub struct SoftwareFramebuffer {
pub mut:
	pixels    []u32
	rgba      []u8
	width     u32
	height    u32
	has_frame bool
	frame_gen u64
}

pub fn (mut fb SoftwareFramebuffer) reserve(width u32, height u32) ! {
	if width == 0 || height == 0 || width > 8192 || height > 8192 {
		return error('invalid software framebuffer dimensions ${width}x${height}')
	}
	resized := fb.width != width || fb.height != height
	count := int(width) * int(height)
	if fb.pixels.len != count {
		fb.pixels = []u32{len: count}
	}
	rgba_len := count * 4
	if fb.rgba.len != rgba_len {
		fb.rgba = []u8{len: rgba_len}
	}
	if resized {
		fb.has_frame = false
	}
	fb.width = width
	fb.height = height
}

pub fn (mut fb SoftwareFramebuffer) deinit() {
	fb.pixels = []u32{}
	fb.rgba = []u8{}
	fb.width = 0
	fb.height = 0
	fb.has_frame = false
	fb.frame_gen = 0
}

$if !wasm32 && !renderer_webgl ? {
	// enable_software_fallback switches a desktop renderer into CPU raster mode
	// when an OpenGL 3.3+ context cannot be initialized.
	pub fn (mut r Renderer) enable_software_fallback() {
		if r.draw_mutex != unsafe { nil } {
			r.draw_mutex.lock()
		}
		defer {
			if r.draw_mutex != unsafe { nil } {
				r.draw_mutex.unlock()
			}
		}
		r.software_fallback = true
		r.mark_dirty()
		r.cells_rebuilt = true
	}

	pub fn (r &Renderer) is_software_fallback() bool {
		return r.software_fallback
	}

	pub fn (r &Renderer) is_software() bool {
		$if vinix ? || renderer_software ? {
			return true
		}
		return r.software_fallback
	}

	fn (overlay &Overlay) blend_software(pixels voidptr, width u32, padding Padding) {
		dst := unsafe { &u32(pixels) }
		for y in 0 .. overlay.surface.height {
			row := (int(padding.top) + y) * int(width) + int(padding.left)
			for x in 0 .. overlay.surface.width {
				src := overlay.surface.pixels[y * overlay.surface.width + x]
				if src != 0 {
					unsafe { dst[row + x] = overlay_over(src, dst[row + x]) }
				}
			}
		}
	}

	// draw_software_frame writes a terminal frame to a caller-owned BGRA buffer.
	pub fn (mut r Renderer) draw_software_frame(pixels voidptr, width u32, height u32, force bool) bool {
		if pixels == unsafe { nil } || width == 0 || height == 0 {
			return false
		}
		if r.draw_mutex != unsafe { nil } {
			r.draw_mutex.lock()
		}
		defer {
			if r.draw_mutex != unsafe { nil } {
				r.draw_mutex.unlock()
			}
		}
		return r.draw_software_frame_locked(pixels, width, height, force)
	}

	fn (mut r Renderer) draw_software_frame_locked(pixels voidptr, width u32, height u32, force bool) bool {
		if width != r.size.screen.width || height != r.size.screen.height {
			// The I/O and renderer threads apply a pane resize asynchronously.
			return false
		}
		if !force && !r.cells_rebuilt {
			return false
		}
		if r.font_grid == unsafe { nil } {
			return false
		}
		u := &r.uniforms
		p := u.padding_extend
		padding := u32(p.left) | (u32(p.right) << 1) | (u32(p.up) << 2) | (u32(p.down) << 3)
		mut grid := r.font_grid
		if grid.lock != unsafe { nil } {
			grid.lock.rlock()
		}
		defer {
			if grid.lock != unsafe { nil } {
				grid.lock.runlock()
			}
		}
		row_count := int(u.grid_size[1])
		cols := int(u.grid_size[0])
		can_partial := r.overlay == none && !force && !r.software_full_dirty && !u.scroll_backgrounds
			&& pixels == r.software_last_pixels
			&& row_count > 0 && r.size.cell.height > 0
			&& r.software_dirty_rows.len == row_count
			&& r.software_dirty_spans.len == row_count
		mut has_dirty_row := !can_partial
		mut has_dirty_spans := false
		if can_partial {
			if r.software_dirty_px_spans.len != row_count {
				r.software_dirty_px_spans = []u32{len: row_count}
			}
			cell_w := int(r.size.cell.width)
			bg_x := int(u.grid_padding[3])
			for y, dirty in r.software_dirty_rows {
				if dirty == 0 {
					r.software_dirty_px_spans[y] = 0
					continue
				}
				has_dirty_row = true
				raw_span := r.software_dirty_spans[y]
				if raw_span == 0x0000_ffff || cols <= 0 || cell_w <= 0 {
					r.software_dirty_px_spans[y] = u32(width)
				} else {
					col_l := int(raw_span >> 16)
					col_r := int(raw_span & 0xffff)
					mut px_l := if col_l <= 0 { 0 } else { bg_x + col_l * cell_w }
					if px_l < 0 {
						px_l = 0
					} else if px_l > int(width) {
						px_l = int(width)
					}
					mut px_r := if col_r >= cols - 1 {
						int(width)
					} else {
						bg_x + (col_r + 1) * cell_w
					}
					if px_r < px_l {
						px_r = px_l
					} else if px_r > int(width) {
						px_r = int(width)
					}
					r.software_dirty_px_spans[y] = (u32(px_l) << 16) | u32(px_r)
				}
			}
			has_dirty_spans = true
			if !has_dirty_row {
				r.cells_rebuilt = false
				return false
			}
		}
		frame := C.witty_raster_frame{
			pixels:           pixels
			width:            i32(width)
			height:           i32(height)
			stride:           uint(width)
			cell_width:       i32(r.size.cell.width)
			cell_height:      i32(r.size.cell.height)
			columns:          i32(u.grid_size[0])
			rows:             i32(u.grid_size[1])
			glyph_x:          i32(r.size.padding.left)
			glyph_y:          i32(r.size.padding.top)
			background_x:     i32(u.grid_padding[3])
			background_y:     i32(u.grid_padding[0])
			padding_extend:   padding | (u32(u.scroll_backgrounds) << 4)
			minimum_contrast: u.min_contrast
			cursor_col:       u.cursor_pos[0]
			cursor_row:       u.cursor_pos[1]
			background:       u.bg_color
			cursor:           u.cursor_color
			cursor_wide:      u.bools.cursor_wide
			srgb_output:      true
			bg_cells:         r.cells.bg_cells.data
			bg_count:         uint(r.cells.bg_cells.len)
			dirty_rows:       if can_partial { r.software_dirty_rows.data } else { unsafe { nil } }
			dirty_spans:      if can_partial && has_dirty_spans {
				r.software_dirty_px_spans.data
			} else {
				unsafe { nil }
			}
			dirty_rows_count: if can_partial { uint(r.software_dirty_rows.len) } else { uint(0) }
			grayscale:        grid.atlas_grayscale.data.data
			color:            grid.atlas_color.data.data
			grayscale_size:   grid.atlas_grayscale.size
			color_size:       grid.atlas_color.size
		}
		mut dirty_count := row_count
		if can_partial {
			dirty_count = 0
			for dirty in r.software_dirty_rows {
				if dirty != 0 {
					dirty_count++
				}
			}
		}
		if dirty_count >= 8 {
			mut runs := []C.witty_raster_glyph_run{len: r.cells.fg_rows.lists.len}
			for y, glyphs in r.cells.fg_rows.lists {
				if glyphs.len == 0 {
					continue
				}
				if can_partial && y >= 1 && y <= row_count {
					screen_row := y - 1
					row_dirty := r.software_dirty_rows[screen_row] != 0
						|| (screen_row > 0 && r.software_dirty_rows[screen_row - 1] != 0)
						|| (screen_row + 1 < row_count && r.software_dirty_rows[screen_row + 1] != 0)
					if !row_dirty {
						continue
					}
				}
				runs[y] = C.witty_raster_glyph_run{
					data:  glyphs.data
					count: uint(glyphs.len)
				}
			}
			_ = C.witty_window_raster_frame_mt(&frame, runs.data, uint(runs.len), dirty_count, 0)
		} else {
			C.witty_window_raster_background(&frame)
			for y, glyphs in r.cells.fg_rows.lists {
				if glyphs.len == 0 {
					continue
				}
				// CellContents.fg_rows stores the block cursor at index 0, screen rows
				// 0..row_count-1 at indices 1..row_count, and non-block cursors at
				// index row_count + 1.
				if can_partial && y >= 1 && y <= row_count {
					screen_row := y - 1
					row_dirty := r.software_dirty_rows[screen_row] != 0
						|| (screen_row > 0 && r.software_dirty_rows[screen_row - 1] != 0)
						|| (screen_row + 1 < row_count && r.software_dirty_rows[screen_row + 1] != 0)
					if !row_dirty {
						continue
					}
				}
				C.witty_window_raster_glyphs(&frame, glyphs.data, uint(glyphs.len))
			}
		}
		// Resize can precede the next update_frame. Only composite an
		// overlay that still fits the caller-owned buffer.
		if overlay := r.overlay {
			if u64(r.size.padding.left) + overlay.width() <= width
				&& u64(r.size.padding.top) + overlay.height() <= height {
				overlay.blend_software(pixels, width, r.size.padding)
			}
		}
		r.software_last_pixels = pixels
		r.software_full_dirty = false
		for mut dirty in r.software_dirty_rows {
			dirty = 0
		}
		for mut span in r.software_dirty_spans {
			span = 0
		}
		r.cells_rebuilt = false
		return true
	}

	// draw_software_framebuffer renders into the renderer-owned SoftwareFramebuffer
	// (reused across frames) and converts to RGBA8 for desktop UI presentation.
	pub fn (mut r Renderer) draw_software_framebuffer(width u32, height u32, force bool) bool {
		if width == 0 || height == 0 {
			return false
		}
		if r.draw_mutex != unsafe { nil } {
			r.draw_mutex.lock()
		}
		defer {
			if r.draw_mutex != unsafe { nil } {
				r.draw_mutex.unlock()
			}
		}
		return r.draw_software_framebuffer_locked(width, height, force)
	}

	fn (mut r Renderer) draw_software_framebuffer_locked(width u32, height u32, force bool) bool {
		resized := r.software_fb.width != width || r.software_fb.height != height
		if r.size.screen.width != width || r.size.screen.height != height {
			r.size.screen = ScreenSize{
				width:  width
				height: height
			}
			r.update_screen_size_uniforms()
		}
		r.software_fb.reserve(width, height) or { return false }
		u := &r.uniforms
		row_count := int(u.grid_size[1])
		cell_height := int(r.size.cell.height)
		bg_y := int(u.grid_padding[0])
		can_partial_swizzle := r.overlay == none && !force && !resized && !u.scroll_backgrounds
			&& r.software_fb.has_frame
			&& !r.software_full_dirty && r.software_fb.pixels.data == r.software_last_pixels
			&& row_count > 0 && cell_height > 0 && r.software_dirty_rows.len == row_count
		mut min_px_y := int(height)
		mut max_px_y := 0
		if can_partial_swizzle {
			for y in 0 .. row_count {
				if r.software_dirty_rows[y] == 0 {
					continue
				}
				mut band_top := if y == 0 { 0 } else { bg_y + y * cell_height }
				if band_top < 0 {
					band_top = 0
				} else if band_top > int(height) {
					band_top = int(height)
				}
				mut band_bottom := if y == row_count - 1 {
					int(height)
				} else {
					bg_y + (y + 1) * cell_height
				}
				if band_bottom < 0 {
					band_bottom = 0
				} else if band_bottom > int(height) {
					band_bottom = int(height)
				}
				if band_top < min_px_y {
					min_px_y = band_top
				}
				if band_bottom > max_px_y {
					max_px_y = band_bottom
				}
			}
		}
		drawn := r.draw_software_frame_locked(r.software_fb.pixels.data, width, height,
			force || resized || !r.software_fb.has_frame)
		if drawn {
			if can_partial_swizzle && min_px_y < max_px_y {
				pixel_offset := uint(min_px_y) * uint(width)
				pixel_count := uint(max_px_y - min_px_y) * uint(width)
				unsafe {
					C.witty_window_raster_bgra_to_rgba(&u32(r.software_fb.pixels.data) + pixel_offset,
						&u8(r.software_fb.rgba.data) + pixel_offset * 4, pixel_count)
				}
			} else {
				pixel_count := uint(width) * uint(height)
				C.witty_window_raster_bgra_to_rgba(r.software_fb.pixels.data, r.software_fb.rgba.data,
					pixel_count)
			}
			r.software_fb.has_frame = true
			r.software_fb.frame_gen++
		}
		return drawn
	}

	// software_framebuffer_rgba returns the latest rendered RGBA8 pixels and size.
	pub fn (r &Renderer) software_framebuffer_rgba() ([]u8, u32, u32) {
		return r.software_fb.rgba, r.software_fb.width, r.software_fb.height
	}

	// software_framebuffer_state returns RGBA8 pixels, size, validity, and generation counter.
	pub fn (r &Renderer) software_framebuffer_state() ([]u8, u32, u32, bool, u64) {
		return r.software_fb.rgba, r.software_fb.width, r.software_fb.height, r.software_fb.has_frame, r.software_fb.frame_gen
	}

	// init_software_headless creates a CPU software Renderer that never touches
	// OpenGL, Metal, X11, or Xvfb. Safe for headless --screenshot and --renderer=software.
	pub fn Renderer.init_software_headless(opts RendererOpts) !Renderer {
		shaper := fontshaper.NativeShaper.init_backend(opts.font_grid.backend(), font.ShaperOptions{
			features: opts.config.font_features
		})!
		bg_alpha := background_opacity_alpha(opts.config.background_opacity)
		api := $if vinix ? || renderer_software ? {
			SoftwareAPI{
				blending: opts.config.blending
			}
		} $else $if renderer_metal ?|| ( ( macos || ios ) && !renderer_opengl ?) {
			MetalAPI{}
		} $else {
			OpenGLAPI{
				blending: opts.config.blending
			}
		}
		mut result := Renderer{
			draw_mutex:        sync.new_mutex()
			surface_mailbox:   opts.surface_mailbox
			api:               api
			images:            ImageRenderState.empty()
			config:            opts.config
			grid_metrics:      opts.font_grid.metrics
			size:              opts.size
			font_grid:         opts.font_grid
			font_shaper:       shaper
			font_shaper_cache: font.ShaperCache.init()
			software_fallback: true
			uniforms:          Uniforms{
				min_contrast: opts.config.min_contrast
				cursor_pos:   [u16(0xffff), u16(0xffff)]!
				bg_color:     [opts.config.background.r, opts.config.background.g,
					opts.config.background.b, bg_alpha]!
				bools:        UniformBools{
					use_display_p3:        opts.config.colorspace == .display_p3
					use_linear_blending:   opts.config.blending.is_linear()
					use_linear_correction: opts.config.blending == .linear_corrected
				}
			}
		}
		result.update_font_grid_uniforms()
		result.update_screen_size_uniforms()
		return result
	}
}

$if (linux || windows) && !vinix ? {
	fn (mut r Renderer) software_screenshot_frame() !ScreenshotFrame {
		if r.draw_mutex != unsafe { nil } {
			r.draw_mutex.lock()
		}
		defer {
			if r.draw_mutex != unsafe { nil } {
				r.draw_mutex.unlock()
			}
		}
		width := r.size.screen.width
		height := r.size.screen.height
		if width == 0 || height == 0 {
			return error('no completed terminal frame')
		}
		_ = r.draw_software_framebuffer_locked(width, height, !r.software_fb.has_frame)
		if !r.software_fb.has_frame {
			return error('no completed terminal frame')
		}
		return ScreenshotFrame{
			width:  int(r.software_fb.width)
			height: int(r.software_fb.height)
			rgba:   r.software_fb.rgba.clone()
		}
	}
}

$if vinix ? || renderer_software ? {
	pub struct SoftwareAPI {
	mut:
		blending configpkg.AlphaBlending
	}

	// The shared renderer stores these handles for its GPU backends.
	pub struct SoftwareResources {
	mut:
		grayscale_modified u64
		color_modified     u64
	}

	fn (mut resources SoftwareResources) deinit() {}

	fn (mut api SoftwareAPI) deinit() {}

	fn (mut image Image) upload(_ &SoftwareAPI) ! {
		return error('GPU image upload is unavailable with the software renderer')
	}

	fn Renderer.init_software(opts RendererOpts) !Renderer {
		shaper := fontshaper.NativeShaper.init_backend(opts.font_grid.backend(), font.ShaperOptions{
			features: opts.config.font_features
		})!
		bg_alpha := background_opacity_alpha(opts.config.background_opacity)
		mut result := Renderer{
			draw_mutex:        sync.new_mutex()
			surface_mailbox:   opts.surface_mailbox
			api:               SoftwareAPI{
				blending: opts.config.blending
			}
			images:            ImageRenderState.empty()
			config:            opts.config
			grid_metrics:      opts.font_grid.metrics
			size:              opts.size
			font_grid:         opts.font_grid
			font_shaper:       shaper
			font_shaper_cache: font.ShaperCache.init()
			software_fallback: true
			uniforms:          Uniforms{
				min_contrast: opts.config.min_contrast
				cursor_pos:   [u16(0xffff), u16(0xffff)]!
				bg_color:     [opts.config.background.r, opts.config.background.g,
					opts.config.background.b, bg_alpha]!
			}
		}
		if opts.config.custom_shaders.items.len > 0 {
			log.warn('Custom shaders require a GPU renderer')
		}
		result.update_font_grid_uniforms()
		result.update_screen_size_uniforms()
		return result
	}
}
