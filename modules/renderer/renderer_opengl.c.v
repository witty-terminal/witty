module renderer

// The OpenGL specialization of the generic renderer. Ghostty instantiates
// GenericRenderer with OpenGL on Linux at compile time; these are the parts of
// the translated renderer that only that instantiation compiles.
import font
import font.shaper as fontshaper
import highlight
import log
import os
import sync
import terminal

$if macos && renderer_opengl ? {
	import macos_bridge as macos
}

$if !vinix ? && !renderer_software ? && (renderer_opengl ? || (!renderer_metal ? && !macos && !ios)) {
	import opengl

	const gl_cull_face_cap = u32(0x0b44)
	const gl_depth_test_cap = u32(0x0b71)
	const gl_stencil_test_cap = u32(0x0b90)
	const gl_scissor_test_cap = u32(0x0c11)

	fn prepare_opengl_render_state(linear bool, width u32, height u32) {
		// UI/Sokol passes disable GL_FRAMEBUFFER_SRGB on default passes and set
		// glColorMask(true, true, true, false) via sokol_gl/gg. Restore full RGBA
		// writes, viewport, and sRGB framebuffer encoding for our .srgba target.
		opengl.color_mask(true, true, true, true)
		opengl.disable(gl_scissor_test_cap) or {}
		opengl.disable(gl_depth_test_cap) or {}
		opengl.disable(gl_cull_face_cap) or {}
		opengl.disable(gl_stencil_test_cap) or {}
		opengl.viewport(0, 0, int(width), int(height)) or {}
		if linear {
			opengl.enable(opengl.gl_framebuffer_srgb) or {}
		} else {
			opengl.disable(opengl.gl_framebuffer_srgb) or {}
		}
	}

	fn Renderer.init_opengl(opts RendererOpts) !Renderer {
		mut font_shaper := fontshaper.NativeShaper.init_backend(opts.font_grid.backend(), font.ShaperOptions{
			features: opts.config.font_features
		})!
		mut api := OpenGLAPI.init(RendererOptions{
			config:    opts.config
			font_grid: opts.font_grid
			size:      opts.size
		}) or {
			font_shaper.deinit()
			return err
		}
		renderer_env := os.getenv('WITTY_RENDERER')
		if renderer_env == 'vulkan' {
			if probe_vulkan_runtime('libvulkan.so.1') {
				log.info('vulkan backend available; falling back to OpenGL 4.3 for full swapchain parity until presentation integration completes')
			} else {
				log.warn('WITTY_RENDERER=vulkan requested, but libvulkan.so.1 or a compatible GPU is unavailable; falling back to OpenGL 4.3')
			}
		}
		software_requested := renderer_env == 'software'
		detected_tier := api.refresh_capabilities()
		use_software_fallback := software_requested || api.caps.major == 0
			|| detected_tier == .unsupported
		mut shaders := GLShaders{}
		mut has_custom_shaders := false
		mut frames := []GLFrameState{}
		if !use_software_fallback {
			glsl_ver := if api.tier == .gl33 { u32(330) } else { u32(430) }
			post_shaders := load_from_files_for_glsl_version(opts.config.custom_shaders, .glsl,
				glsl_ver) or {
				log.warn('error loading custom shaders err=${err}')
				[]string{}
			}
			shaders = api.init_shaders(post_shaders) or {
				api.deinit()
				font_shaper.deinit()
				return err
			}
			has_custom_shaders = shaders.post_pipelines.len > 0
			frames = []GLFrameState{cap: opengl_swap_chain_count}
			for i in 0 .. opengl_swap_chain_count {
				if i == 1 || opengl_swap_chain_count == 1 {
					frame := GLFrameState.init(&api, has_custom_shaders) or {
						for mut initialized in frames {
							initialized.deinit()
						}
						shaders.deinit()
						api.deinit()
						font_shaper.deinit()
						return err
					}
					frames << frame
				} else {
					frames << GLFrameState{}
				}
			}
		} else if opts.config.custom_shaders.items.len > 0 {
			log.warn('Custom shaders require OpenGL 3.3+; software fallback active')
		}

		mut display_link := unsafe { &DisplayLink(nil) }
		$if macos {
			if opts.config.vsync {
				display_link = macos.CVDisplayLink.create_with_active_cg_displays() or {
					for mut frame in frames { frame.deinit() }
					shaders.deinit()
					api.deinit()
					font_shaper.deinit()
					return err
				}
			}
		}

		metrics := opts.font_grid.metrics
		bg_alpha := background_opacity_alpha(opts.config.background_opacity)
		mut result := Renderer{
			display_link:           display_link
			draw_mutex:             sync.new_mutex()
			surface_mailbox:        opts.surface_mailbox
			api:                    api
			images:                 ImageRenderState.empty()
			shaders:                shaders
			frames:                 frames
			frame_sema:             if use_software_fallback {
				unsafe { nil }
			} else {
				sync.new_semaphore_init(u32(opengl_swap_chain_count))
			}
			software_fallback:      use_software_fallback
			config:                 opts.config
			grid_metrics:           metrics
			size:                   opts.size
			focused:                true
			scrollbar:              terminal.Scrollbar{}
			search_matches:         []highlight.Flattened{}
			cells:                  CellContents{}
			uniforms:               Uniforms{
				min_contrast: opts.config.min_contrast
				cursor_pos:   [u16(0xFFFF), u16(0xFFFF)]!
				bg_color:     [
					opts.config.background.r,
					opts.config.background.g,
					opts.config.background.b,
					bg_alpha,
				]!
				bools:        UniformBools{
					use_display_p3:        opts.config.colorspace == .display_p3
					use_linear_blending:   opts.config.blending.is_linear()
					use_linear_correction: opts.config.blending == .linear_corrected
				}
			}
			custom_shader_uniforms: CustomShaderUniforms{
				focus: 1
			}
			font_grid:              opts.font_grid
			font_shaper:            font_shaper
			font_shaper_cache:      font.ShaperCache.init()
			has_custom_shaders:     has_custom_shaders
		}
		result.update_font_grid_uniforms()
		result.update_screen_size_uniforms()
		result.update_bg_image_buffer()
		result.prep_background_image() or {
			result.deinit()
			return err
		}
		return result
	}

	fn (mut self Renderer) release_opengl_transient_resources_locked() {
		if self.frames.len > 0 && self.frame_sema != unsafe { nil } {
			// Wait for in-flight frames to drain before releasing slot buffers, then
			// restore permits so the swap chain remains reusable on surface reveal.
			for _ in 0 .. self.frames.len {
				self.frame_sema.wait()
			}
			for _ in 0 .. self.frames.len {
				self.frame_sema.post()
			}
		}
		for mut frame in self.frames {
			frame.release_transient()
		}
		self.api.release_output_target()
		self.release_hidden_gpu_resources = false
	}

	fn (mut self Renderer) deinit_opengl_swap_chain() {
		if self.swap_chain_defunct {
			return
		}
		self.drain_frame_semaphore(self.frames.len)
		for mut frame in self.frames {
			frame.deinit()
		}
		self.frames = []GLFrameState{}
	}

	fn (mut self Renderer) draw_frame_opengl(sync_ bool) ! {
		if !self.surface_visible {
			if !self.software_fallback && self.release_hidden_gpu_resources {
				self.release_opengl_transient_resources_locked()
			}
			return
		}
		if self.software_fallback {
			sw_w := self.size.screen.width
			sw_h := self.size.screen.height
			if sw_w > 0 && sw_h > 0 {
				_ = self.draw_software_framebuffer_locked(sw_w, sw_h, sync_)
			}
			return
		}

		self.api.draw_frame_start()
		defer {
			self.api.draw_frame_end()
		}

		detected_tier := self.api.refresh_capabilities()
		if detected_tier != .unsupported && detected_tier != self.shaders.tier {
			self.reinitialize_shaders = true
		}

		surface_width, surface_height := self.api.surface_size()
		if surface_width == 0 || surface_height == 0 {
			return
		}
		size_changed := self.size.screen.width != surface_width
			|| self.size.screen.height != surface_height
		needs_redraw := size_changed || self.cells_rebuilt || self.reinitialize_shaders
			|| self.has_animations() || self.api.last_target == none || sync_
		if !needs_redraw {
			is_idle := self.kitty_animation_deadline == none && !self.search_matches_dirty
			self.update_display_link_idle(!is_idle)
			self.api.present_last_target()!
			return
		}
		self.update_display_link_idle(true)
		self.cells_rebuilt = false
		if self.frames.len == 0 {
			return error('OpenGL swap chain is unavailable')
		}

		self.acquire_frame()!
		mut frame_submitted := false
		defer {
			if !frame_submitted {
				self.release_frame()
			}
		}
		// Match SwapChain.nextFrame: select the slot before any later operation
		// can fail, preserving the source round-robin sequence after errors.
		self.frame_index = (self.frame_index + 1) % self.frames.len
		mut frame_state := &self.frames[self.frame_index]

		// Wait on this slot's previous GPU fence (from N-2 frames ago) before
		// mutating its buffers/textures. On steady-state double-buffering the
		// fence is already signaled and returns without stalling.
		if frame_state.fence.is_valid() {
			_ = frame_state.fence.client_wait(true, 1_000_000_000)
			frame_state.fence.destroy()
		}
		frame_state.ensure_initialized(&self.api, self.has_custom_shaders)!

		if self.reinitialize_shaders {
			self.reinitialize_shaders = false
			self.api.release_gg()
			self.shaders.deinit()
			glsl_ver := if self.api.tier == .gl33 { u32(330) } else { u32(430) }
			post_shaders := load_from_files_for_glsl_version(self.config.custom_shaders, .glsl,
				glsl_ver) or {
				log.warn('error loading custom shaders err=${err}')
				[]string{}
			}
			self.shaders = self.api.init_shaders(post_shaders)!
			self.has_custom_shaders = self.shaders.post_pipelines.len > 0
		}

		if self.api.tier == .gl33 && frame_state.cells_bg.tbo_texture == 0 {
			frame_state.cells_bg.init_tbo(.r32ui)!
		}

		if self.has_custom_shaders {
			if _ := frame_state.custom_shader_state {
			} else {
				mut state := GLCustomShaderState.init(&self.api)!
				state.resize(&self.api, surface_width, surface_height)!
				frame_state.custom_shader_state = state
			}
		} else if mut state := frame_state.custom_shader_state {
			state.deinit()
			frame_state.custom_shader_state = none
		}

		if size_changed {
			self.size.screen = ScreenSize{
				width:  surface_width
				height: surface_height
			}
			self.update_screen_size_uniforms()
		}

		if frame_state.target.width != surface_width || frame_state.target.height != surface_height
			|| frame_state.target_config_modified != self.target_config_modified {
			frame_state.resize_target(&self.api, surface_width, surface_height)!
			frame_state.target_config_modified = self.target_config_modified
		}

		_ = self.images.upload(&self.api)
		self.upload_background_image()!
		self.update_custom_shader_uniforms_for_frame()!

		gpu_uniforms := gl_uniforms(self.uniforms)
		frame_state.uniforms.sync_value(&gpu_uniforms)!
		frame_state.cells_bg.sync_values(self.cells.bg_cells)!
		fg_count := frame_state.cells.sync_from_array_lists_staged(self.cells.fg_rows.lists,
			mut self.cells_staging)!
		if mut state := frame_state.custom_shader_state {
			state.uniforms.sync_value(&self.custom_shader_uniforms)!
			frame_state.custom_shader_state = state
		}
		if frame_state.bg_image_buffer_modified != self.bg_image_buffer_modified {
			frame_state.bg_image_buffer.sync_value(&self.bg_image_buffer)!
			frame_state.bg_image_buffer_modified = self.bg_image_buffer_modified
		}

		grayscale_modified := self.font_grid.atlas_grayscale.modified.load()
		if grayscale_modified > frame_state.grayscale_modified {
			self.sync_gl_atlas_texture(&self.font_grid.atlas_grayscale, mut frame_state.grayscale)!
			frame_state.grayscale_modified = self.font_grid.atlas_grayscale.modified.load()
		}
		color_modified := self.font_grid.atlas_color.modified.load()
		if color_modified > frame_state.color_modified {
			self.sync_gl_atlas_texture(&self.font_grid.atlas_color, mut frame_state.color)!
			frame_state.color_modified = self.font_grid.atlas_color.modified.load()
		}

		if image := self.bg_image {
			if image is ImageReady && image.texture.id != 0 {
				self.shaders.ensure_bg_image_shader()!
			}
		}
		has_image_draws := self.images.kitty_placements.len > 0 || self.images.overlay_placements.len > 0
		if has_image_draws {
			self.shaders.ensure_image_shader()!
		}

		mut frame := self.api.begin_frame(mut frame_state.target)!
		mut terminal_attachment := GLRenderAttachment{
			target:      GLRenderAttachmentTarget(frame_state.target)
			clear_color: [f32(0), 0, 0, 0]!
		}
		if state := frame_state.custom_shader_state {
			terminal_attachment = GLRenderAttachment{
				target:      GLRenderAttachmentTarget(state.back_texture)
				clear_color: [f32(0), 0, 0, 0]!
			}
		}
		mut pass := frame.render_pass(terminal_attachment)!
		prepare_opengl_render_state(self.config.blending.is_linear(), surface_width,
			surface_height)

		if image := self.bg_image {
			if image is ImageReady && image.texture.id != 0 && self.shaders.bg_image.program != 0 {
				mut bg_step := GLRenderStepFast{
					pipeline:      &self.shaders.bg_image
					uniforms:      frame_state.uniforms
					has_uniforms:  true
					buffer_count:  1
					texture_count: 1
					draw:          GLDraw{
						primitive:    .triangle
						vertex_count: 3
					}
				}
				bg_step.buffers[0] = frame_state.bg_image_buffer
				bg_step.textures[0] = image.texture
				pass.step_fast(mut bg_step)
			}
		} else {
			mut bg_step := GLRenderStepFast{
				pipeline:     &self.shaders.bg_color
				uniforms:     frame_state.uniforms
				has_uniforms: true
				buffer_count: 2
				draw:         GLDraw{
					primitive:    .triangle
					vertex_count: 3
				}
			}
			bg_step.buffers[1] = frame_state.cells_bg
			pass.step_fast(mut bg_step)
		}

		if has_image_draws && self.shaders.image.program != 0 {
			self.images.draw(&self.api, mut self.shaders.image, mut frame_state.image_vertex_buffer,
				mut pass, .kitty_below_bg)
		}
		mut cell_bg_step := GLRenderStepFast{
			pipeline:     &self.shaders.cell_bg
			uniforms:     frame_state.uniforms
			has_uniforms: true
			buffer_count: 2
			draw:         GLDraw{
				primitive:    .triangle
				vertex_count: 3
			}
		}
		cell_bg_step.buffers[1] = frame_state.cells_bg
		pass.step_fast(mut cell_bg_step)
		if has_image_draws && self.shaders.image.program != 0 {
			self.images.draw(&self.api, mut self.shaders.image, mut frame_state.image_vertex_buffer,
				mut pass, .kitty_below_text)
		}
		mut cell_text_step := GLRenderStepFast{
			pipeline:      &self.shaders.cell_text
			uniforms:      frame_state.uniforms
			has_uniforms:  true
			buffer_count:  2
			texture_count: 2
			draw:          GLDraw{
				primitive:      .triangle_strip
				vertex_count:   4
				instance_count: fg_count
			}
		}
		cell_text_step.buffers[0] = frame_state.cells
		cell_text_step.buffers[1] = frame_state.cells_bg
		cell_text_step.textures[0] = frame_state.grayscale
		cell_text_step.textures[1] = frame_state.color
		pass.step_fast(mut cell_text_step)
		if has_image_draws && self.shaders.image.program != 0 {
			self.images.draw(&self.api, mut self.shaders.image, mut frame_state.image_vertex_buffer,
				mut pass, .kitty_above_text)
			self.images.draw(&self.api, mut self.shaders.image, mut frame_state.image_vertex_buffer,
				mut pass, .overlay)
		}
		pass.complete()

		if mut state := frame_state.custom_shader_state {
			for index, _ in self.shaders.post_pipelines {
				mut attachment := GLRenderAttachment{
					target:      GLRenderAttachmentTarget(frame_state.target)
					clear_color: [f32(0), 0, 0, 0]!
				}
				if index < self.shaders.post_pipelines.len - 1 {
					attachment = GLRenderAttachment{
						target:      GLRenderAttachmentTarget(state.front_texture)
						clear_color: [f32(0), 0, 0, 0]!
					}
				}
				mut post_pass := frame.render_pass(attachment)!
				prepare_opengl_render_state(self.config.blending.is_linear(), surface_width,
					surface_height)
				mut post_step := GLRenderStepFast{
					pipeline:      &self.shaders.post_pipelines[index]
					uniforms:      state.uniforms
					has_uniforms:  true
					texture_count: 1
					sampler_count: 1
					draw:          GLDraw{
						primitive:    .triangle
						vertex_count: 3
					}
				}
				post_step.textures[0] = state.back_texture
				post_step.samplers[0] = state.sampler
				post_pass.step_fast(mut post_step)
				post_pass.complete()
				state.swap()
			}
			frame_state.custom_shader_state = state
		}

		frame.complete_async(sync_, mut frame_state.fence)
		self.frame_completed(if frame.healthy { .healthy } else { .unhealthy })
		frame_submitted = true
	}

	fn (self &Renderer) sync_gl_atlas_texture(atlas &font.Atlas, mut texture GLTexture) ! {
		if atlas.format == .bgr {
			return error('BGR font atlases are unsupported by OpenGL')
		}
		if atlas.size > texture.width {
			mut replacement := GLTexture.init(self.api.atlas_texture_options(atlas.format)!,
				atlas.size, atlas.size, none)!
			texture.deinit()
			texture = replacement
		}
		texture.replace_region(0, 0, atlas.size, atlas.size, atlas.data)!
	}
}
