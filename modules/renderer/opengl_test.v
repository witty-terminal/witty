module renderer

import font
import opengl
import os

$if linux && !renderer_metal ? && !vinix ? && !renderer_software ? {
	import configpkg
	import dl
	import sync
	import terminal

	fn C.glScissor(x int, y int, width int, height int)

	type EglGetProcAddr = fn (&char) voidptr
	type EglGetPlatformDisplay = fn (u32, voidptr, voidptr) voidptr
	type EglInit = fn (voidptr, &i32, &i32) u32
	type EglBindAPI = fn (u32) u32
	type EglChooseConfig = fn (voidptr, &i32, &voidptr, i32, &i32) u32
	type EglCreateContext = fn (voidptr, voidptr, voidptr, &i32) voidptr
	type EglMakeCurrent = fn (voidptr, voidptr, voidptr, voidptr) u32
	type EglDestroyContext = fn (voidptr, voidptr) u32
	type EglTerminate = fn (voidptr) u32
}

fn C.witty_gl_test_resolver_pointer() voidptr
fn C.witty_gl_test_resolver_gl33_pointer() voidptr
fn C.witty_gl_test_resolver_gl21_pointer() voidptr

$if !vinix ? && !renderer_software ? && (renderer_opengl ?|| ( !renderer_metal ?&& !macos && !ios )) {
	fn test_image_texture_format_source_layout_and_ordinals() {
		assert sizeof(ImageTextureFormat) == 1
		assert u8(ImageTextureFormat.gray) == 0
		assert u8(ImageTextureFormat.rgba) == 1
		assert u8(ImageTextureFormat.bgra) == 2
	}

	fn test_render_pass_tags_and_counts_match_source_contract() {
		assert sizeof(GLRenderAttachmentKind) == 1
		assert u8(GLRenderAttachmentKind.texture) == 0
		assert u8(GLRenderAttachmentKind.target) == 1
		attachment_texture := GLRenderAttachmentTarget(GLTexture{
			id: 1
		})
		attachment_target := GLRenderAttachmentTarget(GLTarget{
			fbo: 2
		})
		assert attachment_texture.kind() == .texture
		assert attachment_target.kind() == .target
		assert attachment_texture is GLTexture
		assert attachment_target is GLTarget
		assert sizeof(GLVertexStepFunction) == 1
		assert u8(GLVertexStepFunction.constant) == 0
		assert u8(GLVertexStepFunction.per_vertex) == 1
		assert u8(GLVertexStepFunction.per_instance) == 2

		max_count := ~uint(0)
		buffer := GLBuffer{
			len: max_count
		}
		target := GLTarget{
			width:  max_count
			height: max_count
		}
		texture := GLTexture{
			width:  max_count
			height: max_count
		}
		draw := GLDraw{
			primitive:      .triangle_strip
			vertex_count:   max_count
			instance_count: max_count
		}
		assert buffer.len == max_count
		assert target.width == max_count
		assert target.height == max_count
		assert texture.width == max_count
		assert texture.height == max_count
		assert draw.vertex_count == max_count
		assert draw.instance_count == max_count
	}

	fn test_opengl_vertex_scalar_adapter_is_compact_and_complete() {
		assert sizeof(GLVertexScalarType) == 1
		assert u8(GLVertexScalarType.u8_) == 0
		assert u8(GLVertexScalarType.u16_) == 1
		assert u8(GLVertexScalarType.u32_) == 2
		assert u8(GLVertexScalarType.i8_) == 3
		assert u8(GLVertexScalarType.i16_) == 4
		assert u8(GLVertexScalarType.i32_) == 5
		assert u8(GLVertexScalarType.f32_) == 6
		assert u8(GLVertexScalarType.f64_) == 7
	}

	fn test_opengl_init_does_not_require_a_current_context() {
		default_api := OpenGLAPI.init(RendererOptions{})!
		assert default_api.blending == .native

		linear_api := OpenGLAPI.init(RendererOptions{
			config: DerivedConfig{
				blending: .linear_corrected
			}
		})!
		assert linear_api.blending == .linear_corrected
	}

	fn test_opengl_buffer_options_are_shared_by_every_role() {
		api := OpenGLAPI{}
		want := GLBufferOptions{
			target: .array
			usage:  .dynamic_draw
		}
		assert api.buffer_options() == want
		assert api.instance_buffer_options() == want
		assert api.uniform_buffer_options() == want
		assert api.fg_buffer_options() == want
		assert api.bg_buffer_options() == want
		assert api.image_buffer_options() == want
		assert api.bg_image_buffer_options() == want
	}

	fn test_opengl_options_retain_canonical_gl_types() {
		buffer := GLBufferOptions{
			target: .storage
			usage:  .dynamic_copy
		}
		assert buffer.target == opengl.BufferTarget.storage
		assert u32(buffer.target) == u32(C.GL_SHADER_STORAGE_BUFFER)
		assert buffer.usage == opengl.BufferUsage.dynamic_copy
		assert u32(buffer.usage) == u32(C.GL_DYNAMIC_COPY)

		texture := GLTextureOptions{
			format:          .rgb
			internal_format: .srgb
			target:          .cube_map
			min_filter:      .nearest_mipmap_linear
			mag_filter:      .nearest
			wrap_s:          .clamp_to_border
			wrap_t:          .mirrored_repeat
		}
		assert texture.format == opengl.TextureFormat.rgb
		assert texture.internal_format == opengl.TextureInternalFormat.srgb
		assert texture.target == opengl.TextureTarget.cube_map
		assert texture.min_filter == opengl.TextureMinFilter.nearest_mipmap_linear
		assert texture.mag_filter == opengl.TextureMagFilter.nearest
		assert texture.wrap_s == opengl.TextureWrap.clamp_to_border
		assert texture.wrap_t == opengl.TextureWrap.mirrored_repeat
	}

	fn test_opengl_texture_and_sampler_options_match_source() {
		api := OpenGLAPI{}
		assert api.texture_options() == GLTextureOptions{
			format:          .rgba
			internal_format: .srgba
			target:          .t2d
			min_filter:      .linear
			mag_filter:      .linear
			wrap_s:          .clamp_to_edge
			wrap_t:          .clamp_to_edge
		}
		assert api.sampler_options() == GLSamplerOptions{
			min_filter: .linear
			mag_filter: .linear
			wrap_s:     .clamp_to_edge
			wrap_t:     .clamp_to_edge
		}
	}

	fn test_opengl_image_texture_options_translate_pixel_layout_and_color_space() {
		api := OpenGLAPI{}
		gray := api.image_texture_options(.gray, false)
		assert gray.format == .red
		assert gray.internal_format == .rgba
		assert gray.min_filter == .linear

		bgra := api.image_texture_options(.bgra, true)
		assert bgra.format == .bgra
		assert bgra.internal_format == .srgba
	}

	fn test_opengl_atlas_texture_options_match_atlas_layout() {
		api := OpenGLAPI{}
		gray := api.atlas_texture_options(.grayscale)!
		assert gray.format == .red
		assert gray.internal_format == .red
		assert gray.target == .rectangle
		assert gray.min_filter == .nearest

		bgra := api.atlas_texture_options(.bgra)!
		assert bgra.format == .bgra
		assert bgra.internal_format == .rgba
		assert bgra.target == .rectangle

		if _ := api.atlas_texture_options(font.AtlasFormat.bgr) {
			assert false
		} else {
			assert err.msg().contains('unsupported')
		}
	}

	fn test_opengl_shader_include_expansion_matches_source_preprocessor() {
		assert opengl_min_version_major == 3
		assert opengl_min_version_minor == 3
		assert opengl_preferred_version_major == 4
		assert opengl_preferred_version_minor == 3
		assert opengl_swap_chain_count == 2

		expanded33 := expand_gl_shader_for_tier(gl_cell_text_vertex_shader_raw, .gl33)
		assert expanded33.starts_with('#version 330 core')
		assert !expanded33.starts_with('#include "common.glsl"')
		assert expanded33.contains('layout(std140) uniform Globals')
		assert expanded33.contains('uniform usamplerBuffer bg_cells;')
		assert expanded33.contains('texelFetch(bg_cells')
		assert expanded33.contains('layout(location = 0) in uvec2 glyph_pos;')

		// Ensure no GL 3.3 shader contains GL 4.2+ layout(binding=...) outside #ifdef WITTY_GL_430.
		shaders := [
			gl_bg_color_fragment_shader_raw,
			gl_cell_bg_fragment_shader_raw,
			gl_cell_text_vertex_shader_raw,
			gl_cell_text_fragment_shader_raw,
			gl_image_vertex_shader_raw,
			gl_image_fragment_shader_raw,
			gl_bg_image_vertex_shader_raw,
			gl_bg_image_fragment_shader_raw,
		]
		for raw in shaders {
			src33 := expand_gl_shader_for_tier(raw, .gl33)
			assert src33.starts_with('#version 330 core')
			for line in src33.split_into_lines() {
				trimmed := line.trim_space()
				if trimmed.contains('layout(binding') {
					// Only permitted inside #ifdef WITTY_GL_430 blocks.
					assert src33.contains('#ifdef WITTY_GL_430')
				}
			}
		}

		expanded43 := expand_gl_shader_for_tier(gl_cell_text_vertex_shader_raw, .gl43)
		assert expanded43.starts_with('#version 430 core')
		assert expanded43.contains('#define WITTY_GL_430 1')
		assert expanded43.contains('layout(binding = 1, std430) readonly buffer bg_cells')
	}

	fn test_opengl_context_negotiation_and_khr_debug_gating() ! {
		caps43 := negotiate_opengl_context(C.witty_gl_test_resolver_pointer())!
		assert caps43.major == 4 && caps43.minor == 3
		assert opengl.select_shader_tier(caps43) == .gl43
		opengl.unload()

		// OpenGL 3.3 without GL_KHR_debug or SSBO must succeed cleanly.
		caps33 := negotiate_opengl_context(C.witty_gl_test_resolver_gl33_pointer())!
		assert caps33.major == 3 && caps33.minor == 3
		assert !caps33.has_khr_debug
		assert opengl.select_shader_tier(caps33) == .gl33
		opengl.unload()

		// OpenGL 2.1 must fail negotiation cleanly so callers fall back to software.
		if _ := negotiate_opengl_context(C.witty_gl_test_resolver_gl21_pointer()) {
			assert false, 'OpenGL 2.1 should fail capability negotiation'
		} else {
			assert err.msg().contains('OpenGL 2.1')
		}
	}

	fn test_opengl_shader_vertex_layouts_match_source() {
		assert $sizeof(CellText) == 32
		assert __offsetof(CellText, glyph_pos) == 0
		assert __offsetof(CellText, glyph_size) == 8
		assert __offsetof(CellText, bearings) == 16
		assert __offsetof(CellText, grid_pos) == 20
		assert __offsetof(CellText, color) == 24
		assert __offsetof(CellText, atlas) == 28
		assert __offsetof(CellText, bools) == 29

		text := gl_text_cell_attributes()
		assert text.len == 7
		assert text[0] == GLVertexAttribute{ scalar_type: .u32_, count: 2, offset: 0 }
		assert text[6] == GLVertexAttribute{ scalar_type: .u8_, count: 1, offset: 29 }

		image := gl_image_attributes()
		assert image.len == 4
		assert $sizeof(ImageVertex) == 40
		assert __offsetof(ImageVertex, grid_pos) == 0
		assert __offsetof(ImageVertex, cell_offset) == 8
		assert __offsetof(ImageVertex, source_rect) == 16
		assert __offsetof(ImageVertex, dest_size) == 32
		assert image[0].offset == 0
		assert image[3].offset == 32

		bg_image := gl_bg_image_attributes()
		assert bg_image.len == 2
		assert bg_image[1].offset == 4
	}

	fn test_opengl_uniform_conversion_packs_boolean_fields() {
		packed := gl_uniforms(Uniforms{
			padding_extend: PaddingExtend{
				left: true
				up:   true
			}
			bools:          UniformBools{
				cursor_wide:           true
				use_display_p3:        true
				use_linear_blending:   true
				use_linear_correction: true
			}
		})
		assert packed.padding_extend == 5
		assert packed.bools == 0b1111
		assert __offsetof(GLUniforms, screen_size) == 64
		assert __offsetof(GLUniforms, grid_padding) == 96
		assert __offsetof(GLUniforms, bools) == 132
	}

	fn test_opengl_text_and_background_image_values_are_packed_for_gpu() {
		text := CellText{
			atlas:    .color
			bools:    cell_text_bools(true, true)
			bearings: [i16(-2), 7]!
		}
		assert u8(text.atlas) == 1
		assert text.bools.packed() == 3
		assert text.bearings[0] == -2
		assert text.bearings[1] == 7

		bg := BgImageBuffer{
			opacity: 0.5
			info:    bg_image_info(.br, .stretch, true)
		}
		assert bg.opacity == 0.5
		assert bg.info.packed() == u8(8 | (2 << 4) | (1 << 6))
	}

	fn test_renderer_init_falls_back_cleanly_on_gl21_or_witty_renderer_software() ! {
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

		// 1. Mock OpenGL 2.1 loaded -> Renderer.init must auto-switch to software
		// fallback without invoking GL 3.3/4.3 entry points, draw, and deinit cleanly.
		_ = opengl.load(C.witty_gl_test_resolver_gl21_pointer())!
		defer { opengl.unload() }
		mut render_gl21 := Renderer.init(RendererOpts{
			font_grid: &grid
			size:      Size{
				screen: ScreenSize{ width: 32, height: 16 }
				cell:   CellSize{ width: 8, height: 16 }
			}
		})!
		assert render_gl21.is_software_fallback()
		assert render_gl21.is_software()
		assert render_gl21.frames.len == 0
		render_gl21.draw_frame(false)!
		rgba21, w21, h21 := render_gl21.software_framebuffer_rgba()
		assert w21 == 32 && h21 == 16 && rgba21.len == 32 * 16 * 4
		render_gl21.deinit()

		// 2. WITTY_RENDERER=software with unloaded GL -> surface_init & Renderer.init
		// must succeed in software fallback without touching GL.
		opengl.unload()
		old := os.getenv_opt('WITTY_RENDERER')
		os.setenv('WITTY_RENDERER', 'software', true)
		defer {
			if prev := old {
				os.setenv('WITTY_RENDERER', prev, true)
			} else {
				os.unsetenv('WITTY_RENDERER')
			}
		}
		surface_init()!
		mut render_sw := Renderer.init(RendererOpts{
			font_grid: &grid
			size:      Size{
				screen: ScreenSize{ width: 24, height: 16 }
				cell:   CellSize{ width: 8, height: 16 }
			}
		})!
		assert render_sw.is_software_fallback()
		render_sw.draw_frame(false)!
		render_sw.deinit()
	}

	$if linux {
		fn abs_diff_u8(a u8, b u8) int {
			return if a > b { int(a) - int(b) } else { int(b) - int(a) }
		}
	}

	fn test_opengl_screenshot_preserves_opaque_alpha_and_srgb_after_ui_dirty_state() ! {
		$if linux {
			egl := dl.open('libEGL.so.1', dl.rtld_lazy)
			if egl == unsafe { nil } {
				return
			}
			defer { dl.close(egl) }

			p_get_proc_addr := dl.sym(egl, 'eglGetProcAddress')
			p_init := dl.sym(egl, 'eglInitialize')
			p_bind_api := dl.sym(egl, 'eglBindAPI')
			p_choose_cfg := dl.sym(egl, 'eglChooseConfig')
			p_create_ctx := dl.sym(egl, 'eglCreateContext')
			p_make_cur := dl.sym(egl, 'eglMakeCurrent')
			p_destroy_ctx := dl.sym(egl, 'eglDestroyContext')
			p_term := dl.sym(egl, 'eglTerminate')
			if p_get_proc_addr == unsafe { nil } || p_init == unsafe { nil }
				|| p_bind_api == unsafe { nil } || p_choose_cfg == unsafe { nil }
				|| p_create_ctx == unsafe { nil } || p_make_cur == unsafe { nil }
				|| p_destroy_ctx == unsafe { nil } || p_term == unsafe { nil } {
				return
			}

			egl_get_proc := EglGetProcAddr(p_get_proc_addr)
			p_get_plat := egl_get_proc(c'eglGetPlatformDisplayEXT')
			if p_get_plat == unsafe { nil } {
				return
			}
			dpy := EglGetPlatformDisplay(p_get_plat)(u32(0x31dd), unsafe { nil }, unsafe { nil })
			if dpy == unsafe { nil } {
				return
			}
			defer {
				_ = EglTerminate(p_term)(dpy)
			}
			mut maj := i32(0)
			mut min_ := i32(0)
			if EglInit(p_init)(dpy, &maj, &min_) == 0 {
				return
			}
			if EglBindAPI(p_bind_api)(u32(0x30a2)) == 0 {
				return
			}
			cfg_attrs := [i32(0x3040), 0x0008, 0x3024, 8, 0x3023, 8, 0x3022, 8, 0x3038]!
			mut cfg := unsafe { nil }
			mut num_cfg := i32(0)
			if EglChooseConfig(p_choose_cfg)(dpy, &cfg_attrs[0], &cfg, 1, &num_cfg) == 0 || num_cfg < 1 {
				return
			}
			ctx_attrs := [i32(0x3098), 3, 0x30fb, 3, 0x30fd, 1, 0x3038]!
			ctx := EglCreateContext(p_create_ctx)(dpy, cfg, unsafe { nil }, &ctx_attrs[0])
			if ctx == unsafe { nil } {
				return
			}
			defer {
				_ = EglDestroyContext(p_destroy_ctx)(dpy, ctx)
			}
			if EglMakeCurrent(p_make_cur)(dpy, unsafe { nil }, unsafe { nil }, ctx) == 0 {
				return
			}
			defer {
				_ = EglMakeCurrent(p_make_cur)(dpy, unsafe { nil }, unsafe { nil }, unsafe { nil })
			}

			// Ensure WITTY_RENDERER is not forced to software in this test.
			old_renderer := os.getenv_opt('WITTY_RENDERER')
			os.unsetenv('WITTY_RENDERER')
			defer {
				if prev := old_renderer {
					os.setenv('WITTY_RENDERER', prev, true)
				}
			}

			_ = negotiate_opengl_context(p_get_proc_addr) or { return }
			defer {
				opengl.unload()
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
			collection.add(font.Face.init_mem(library, font.embedded_regular, load_opts.face_options())!,
				font.AddOptions{
					style:           .regular
					fallback:        false
					size_adjustment: .none_
				})!
			mut grid := font.SharedGrid.init(font.CodepointResolver{
				collection: collection
			})!
			defer { grid.deinit() }

			mut term := terminal.Terminal.init(terminal.Options{ cols: 4, rows: 2 })!
			defer { term.deinit() }
			term.colors.background = terminal.DynamicRGB.init(terminal.RGB{ r: 40, g: 44, b: 52 })
			term.colors.foreground = terminal.DynamicRGB.init(terminal.RGB{ r: 220, g: 224, b: 232 })
			term.modes.set(.cursor_visible, false)
			state := RenderState{
				mutex:     sync.new_mutex()
				terminal_: &term
			}
			defer { state.mutex.destroy() }

			mut cfg_witty := configpkg.Config.default_config()
			cfg_witty.alpha_blending = .linear_corrected
			cfg_witty.background_opacity = 1.0
			derived := DerivedConfig.init(&cfg_witty)!
			mut render := Renderer.init(RendererOpts{
				config:    derived
				font_grid: &grid
				size:      Size{
					screen: ScreenSize{ width: 32, height: 24 }
					cell:   CellSize{ width: 8, height: 12 }
				}
			})!
			defer { render.deinit() }
			assert !render.is_software()
			render.api.texture_output = true
			opengl.viewport(0, 0, 32, 24)!

			// Simulate dirty GL state left behind by Sokol/gg UI passes before draw_frame:
			// alpha write disabled (glColorMask RGB only), GL_FRAMEBUFFER_SRGB disabled,
			// and a restrictive scissor box.
			opengl.color_mask(true, true, true, false)
			$if linux && !renderer_metal ? && !vinix ? && !renderer_software ? {
				C.glScissor(0, 0, 1, 1)
			}
			opengl.enable(gl_scissor_test_cap)!
			opengl.disable(opengl.gl_framebuffer_srgb)!

			render.update_frame(&state, false)!
			render.draw_frame(true)!
			shot := render.screenshot_frame()!
			assert shot.width == 32 && shot.height == 24
			assert shot.rgba.len == 32 * 24 * 4
			assert shot.rgba[3] == 255
			assert abs_diff_u8(shot.rgba[0], 40) <= 1
			assert abs_diff_u8(shot.rgba[1], 44) <= 1
			assert abs_diff_u8(shot.rgba[2], 52) <= 1
			center := (12 * 32 + 16) * 4
			assert shot.rgba[center + 3] == 255
			assert abs_diff_u8(shot.rgba[center + 0], 40) <= 1
			assert abs_diff_u8(shot.rgba[center + 1], 44) <= 1
			assert abs_diff_u8(shot.rgba[center + 2], 52) <= 1

			// Also verify .native blending mode writes exact sRGB bytes without double-gamma.
			mut native_cfg := configpkg.Config.default_config()
			native_cfg.alpha_blending = .native
			native_cfg.background_opacity = 1.0
			native_derived := DerivedConfig.init(&native_cfg)!
			render.change_config(&native_derived)!
			opengl.color_mask(true, true, true, false)
			opengl.enable(opengl.gl_framebuffer_srgb)!
			render.update_frame(&state, false)!
			render.draw_frame(true)!
			shot_native := render.screenshot_frame()!
			assert shot_native.rgba[3] == 255
			assert abs_diff_u8(shot_native.rgba[0], 40) <= 1
			assert abs_diff_u8(shot_native.rgba[1], 44) <= 1
			assert abs_diff_u8(shot_native.rgba[2], 52) <= 1

			// Verify hidden surface releases large transient GPU buffers and rebuilds
			// cleanly on reveal without losing shaders or rendering state.
			render.set_surface_visible(false)
			assert !render.surface_visible
			assert render.release_hidden_gpu_resources
			render.trim_hidden_gpu_resources()
			assert !render.release_hidden_gpu_resources
			assert render.api.last_target == none
			for frame_slot in render.frames {
				assert frame_slot.target.fbo == 0
				assert frame_slot.cells.id == 0
				assert frame_slot.cells_bg.id == 0
			}

			render.set_surface_visible(true)
			assert render.surface_visible
			render.update_frame(&state, false)!
			render.draw_frame(true)!
			shot_revealed := render.screenshot_frame()!
			assert shot_revealed.rgba[3] == 255
			assert abs_diff_u8(shot_revealed.rgba[0], 40) <= 1
			assert abs_diff_u8(shot_revealed.rgba[1], 44) <= 1
			assert abs_diff_u8(shot_revealed.rgba[2], 52) <= 1

			// Multi-tab lifecycle: creating 3 independent OpenGL renderers and closing
			// the 3rd must leave earlier tabs' texture targets valid with zero GL errors.
			derived2 := DerivedConfig.init(&cfg_witty)!
			mut render2 := Renderer.init(RendererOpts{
				config:    derived2
				font_grid: &grid
				size:      Size{
					screen: ScreenSize{ width: 32, height: 24 }
					cell:   CellSize{ width: 8, height: 12 }
				}
			})!
			mut render2_alive := true
			defer {
				if render2_alive {
					render2.deinit()
				}
			}
			render2.api.texture_output = true
			render2.update_frame(&state, false)!
			render2.draw_frame(true)!
			t2 := render2.api.texture_target or {
				return error('expected texture_target for renderer 2')
			}

			derived3 := DerivedConfig.init(&cfg_witty)!
			mut render3 := Renderer.init(RendererOpts{
				config:    derived3
				font_grid: &grid
				size:      Size{
					screen: ScreenSize{ width: 32, height: 24 }
					cell:   CellSize{ width: 8, height: 12 }
				}
			})!
			render3.api.texture_output = true
			render3.update_frame(&state, false)!
			render3.draw_frame(true)!
			t3 := render3.api.texture_target or {
				render3.deinit()
				return error('expected texture_target for renderer 3')
			}
			t1 := render.api.texture_target or {
				render3.deinit()
				return error('expected texture_target for renderer 1')
			}
			assert t1.texture != 0 && t2.texture != 0 && t3.texture != 0
			assert t1.texture != t2.texture && t2.texture != t3.texture && t1.texture != t3.texture

			// Deinit 3rd renderer (simulating closing tab 3) then redraw remaining tab 2.
			render3.deinit()
			opengl.get_error()!
			render2.mark_dirty()
			render2.update_frame(&state, false)!
			render2.draw_frame(true)!
			shot2 := render2.screenshot_frame()!
			assert shot2.rgba[3] == 255
			assert abs_diff_u8(shot2.rgba[0], 40) <= 1
			render2.deinit()
			render2_alive = false
			opengl.get_error()!
		}
	}

	fn test_shared_opengl_device_refcounts_across_surfaces() ! {
		before := shared_opengl_device_stats()
		mut api1 := OpenGLAPI.init(RendererOptions{})!
		mut api2 := OpenGLAPI.init(RendererOptions{})!
		mid := shared_opengl_device_stats()
		assert mid.surface_count == before.surface_count + 2
		api1.deinit()
		assert shared_opengl_device_stats().surface_count == before.surface_count + 1
		api2.deinit()
		assert shared_opengl_device_stats().surface_count == before.surface_count
	}

	fn test_atlas_color_shaders_decode_premultiplied_srgb() ! {
		gl_idx := gl_cell_text_fragment_shader_raw.index('case ATLAS_COLOR:') or {
			return error('missing ATLAS_COLOR branch in cell_text.f.glsl')
		}
		gl_branch := gl_cell_text_fragment_shader_raw[gl_idx..]
		assert gl_branch.contains('if (!use_linear_blending)')
		assert gl_branch.contains('color = linearize(color);')
		assert !gl_branch.contains('unlinearize(')

		metal_src := os.read_file(os.join_path(os.dir(@FILE), 'shaders.metal'))!
		metal_idx := metal_src.index('case ATLAS_COLOR:') or {
			return error('missing ATLAS_COLOR branch in shaders.metal')
		}
		metal_end := metal_src.index_after('fragment float4 cell_text_fragment', metal_idx) or {
			return error('missing cell_text_fragment after ATLAS_COLOR in shaders.metal')
		}
		metal_branch := metal_src[metal_idx..metal_end]
		assert metal_branch.contains('if (!uniforms.use_linear_blending)')
		assert metal_branch.contains('color = linearize(color);')
		assert !metal_branch.contains('unlinearize(')
	}
}
