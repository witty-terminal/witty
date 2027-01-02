module renderer

import log

$if !vinix ? && !renderer_software ? && (renderer_opengl ? || (!renderer_metal ? && !macos && !ios)) {
	import crypto.sha256
	import dl
	import encoding.binary
	import opengl
	import os
	import sokol.gfx

	// OpenGL sub-types: Buffer, Frame, RenderPass, Pipeline, Sampler, Target, Texture.
	//
	// Translated from ghostty/src/renderer/opengl/*.zig.

	// ============================================================
	// OpenGL Buffer
	// ============================================================

	pub struct GLBuffer {
	pub mut:
		id          u32
		len         uint
		target      opengl.BufferTarget = .array
		usage       opengl.BufferUsage  = .dynamic_draw
		tbo_texture u32
		tbo_format  opengl.TextureInternalFormat = .r32ui
	}

	pub struct GLBufferOptions {
	pub:
		target opengl.BufferTarget = .array
		usage  opengl.BufferUsage  = .dynamic_draw
	}

	pub fn GLBuffer.init(opts GLBufferOptions, len uint) !GLBuffer {
		buffer := opengl.Buffer.create()!
		binding := buffer.bind(opts.target) or {
			buffer.destroy()
			return err
		}
		binding.set_data_null_manual(len, opts.usage) or {
			binding.unbind()
			buffer.destroy()
			return err
		}
		binding.unbind()
		return GLBuffer{
			id:     buffer.id
			len:    len
			target: opts.target
			usage:  opts.usage
		}
	}

	pub fn GLBuffer.init_fill[T](opts GLBufferOptions, data []T) !GLBuffer {
		buffer := opengl.Buffer.create()!
		binding := buffer.bind(opts.target) or {
			buffer.destroy()
			return err
		}
		byte_len := data.len * int($sizeof(T))
		bytes := if byte_len == 0 {
			[]u8{}
		} else {
			unsafe { voidptr(data.data).vbytes(byte_len) }
		}
		binding.set_data(bytes, opts.usage) or {
			binding.unbind()
			buffer.destroy()
			return err
		}
		binding.unbind()
		return GLBuffer{
			id:     buffer.id
			len:    uint(byte_len)
			target: opts.target
			usage:  opts.usage
		}
	}

	pub fn (mut self GLBuffer) init_tbo(internal_format opengl.TextureInternalFormat) ! {
		if self.id == 0 {
			return error('GLBuffer must be initialized before creating TBO')
		}
		if self.tbo_texture == 0 {
			tex := opengl.Texture.create()!
			self.tbo_texture = tex.id
		}
		self.tbo_format = internal_format
		self.refresh_tbo()!
	}

	fn (self &GLBuffer) refresh_tbo() ! {
		if self.tbo_texture == 0 {
			return
		}
		tex_bind := opengl.Texture{
			id: self.tbo_texture
		}.bind(.buffer)!
		defer {
			tex_bind.unbind()
		}
		tex_bind.buffer(self.tbo_format, opengl.Buffer{
			id: self.id
		})!
	}

	pub fn (mut self GLBuffer) deinit() {
		if self.tbo_texture != 0 {
			opengl.Texture{
				id: self.tbo_texture
			}.destroy()
			self.tbo_texture = 0
		}
		if self.id != 0 {
			opengl.Buffer{
				id: self.id
			}.destroy()
		}
		self.id = 0
		self.len = 0
	}

	pub fn (mut self GLBuffer) sync_raw(ptr voidptr, required uint) ! {
		buffer := opengl.Buffer{
			id: self.id
		}
		binding := buffer.bind(self.target)!
		defer {
			binding.unbind()
		}
		if required > self.len {
			self.len = required * 2
			binding.set_data_null_manual(self.len, self.usage)!
			self.refresh_tbo()!
		}
		if required > 0 && ptr != unsafe { nil } {
			binding.set_sub_data_raw(0, ptr, required)!
		}
	}

	pub fn (mut self GLBuffer) sync(data []u8) ! {
		ptr := if data.len > 0 { voidptr(data.data) } else { unsafe { nil } }
		self.sync_raw(ptr, uint(data.len))!
	}

	pub fn (mut self GLBuffer) sync_value[T](value &T) ! {
		self.sync_raw(voidptr(value), uint($sizeof(T)))!
	}

	pub fn (mut self GLBuffer) sync_value_orphan[T](value &T) ! {
		byte_len := uint($sizeof(T))
		buffer := opengl.Buffer{
			id: self.id
		}
		binding := buffer.bind(self.target)!
		defer {
			binding.unbind()
		}
		if byte_len > self.len {
			self.len = byte_len * 2
		}
		binding.set_data_null_manual(self.len, self.usage)!
		binding.set_sub_data_raw(0, voidptr(value), byte_len)!
	}

	pub fn (mut self GLBuffer) sync_values[T](values []T) ! {
		if values.len == 0 {
			self.sync_raw(unsafe { nil }, 0)!
			return
		}
		byte_len := uint(values.len) * uint($sizeof(T))
		self.sync_raw(voidptr(values.data), byte_len)!
	}

	// Like GLBuffer.sync but takes data from an array of lists, rather than a
	// single array. Returns the number of items synced.
	pub fn (mut self GLBuffer) sync_from_array_lists[T](lists [][]T) !uint {
		buffer := opengl.Buffer{
			id: self.id
		}
		binding := buffer.bind(self.target)!
		defer {
			binding.unbind()
		}

		mut total_len := uint(0)
		for list in lists {
			total_len += uint(list.len)
		}

		// If we need more space than our buffer has, we need to reallocate. This
		// local specialization stores bytes, so `len` is a byte count.
		req_bytes := total_len * uint($sizeof(T))
		if req_bytes > self.len {
			// Reallocate the buffer to hold double what we require.
			self.len = req_bytes * 2
			binding.set_data_null_manual(self.len, self.usage)!
			self.refresh_tbo()!
		}

		// We can fit within the buffer so we can just replace bytes.
		mut i := uint(0)
		for list in lists {
			if list.len == 0 {
				continue
			}
			byte_len := uint(list.len) * uint($sizeof(T))
			binding.set_sub_data_raw(i, voidptr(list.data), byte_len)!
			i += byte_len
		}

		return total_len
	}

	// sync_from_array_lists_staged flattens lists into a reused staging buffer
	// so the GPU upload completes in a single glBufferSubData call with zero
	// steady-state heap allocations.
	pub fn (mut self GLBuffer) sync_from_array_lists_staged[T](lists [][]T, mut staging []u8) !uint {
		mut total_len := uint(0)
		for list in lists {
			total_len += uint(list.len)
		}
		if total_len == 0 {
			return 0
		}
		req_bytes := total_len * uint($sizeof(T))
		if staging.len < int(req_bytes) {
			staging = []u8{len: int(req_bytes)}
		} else if staging.len > 256 * 1024 && staging.len > int(req_bytes) * 4 {
			staging = []u8{len: int(req_bytes) * 2}
		}
		mut offset := uint(0)
		for list in lists {
			if list.len == 0 {
				continue
			}
			byte_len := uint(list.len) * uint($sizeof(T))
			unsafe {
				vmemcpy(voidptr(&u8(staging.data) + offset), voidptr(list.data), int(byte_len))
			}
			offset += byte_len
		}
		self.sync_raw(staging.data, req_bytes)!
		return total_len
	}

	// ============================================================
	// OpenGL Frame
	// ============================================================

	pub struct GLFrame {
	pub mut:
		healthy bool       = true
		api     &OpenGLAPI = unsafe { nil }
		target  &GLTarget  = unsafe { nil }
	}

	pub fn GLFrame.begin(mut api OpenGLAPI, mut target GLTarget) !GLFrame {
		$if linux && !renderer_metal ? && !vinix ? {
			C.witty_gg_gl_save_ui_state()
		}
		return GLFrame{
			api:    unsafe { &api }
			target: unsafe { &target }
		}
	}

	fn (mut frame GLFrame) render_pass(attachment GLRenderAttachment) !GLRenderPass {
		mut pass := GLRenderPass.begin([attachment])
		$if linux && !renderer_metal ? && !vinix ? && !renderer_software ? {
			scope, format := frame.api.gg_render_pass(attachment)!
			pass.gg_scope = scope
			pass.gg_format = format
			pass.gg_api = frame.api
			pass.gg_needs_reset = true
		}
		return pass
	}

	// Complete this frame and present the target.
	//
	// When `sync_` is false and GL sync fences are available, completes
	// asynchronously via a GLsync fence + glFlush() instead of stalling the
	// CPU thread with glFinish().
	pub fn (mut self GLFrame) complete(sync_ bool) {
		mut dummy := opengl.Sync{}
		self.complete_async(sync_, mut dummy)
		if dummy.is_valid() {
			dummy.destroy()
		}
	}

	pub fn (mut self GLFrame) complete_async(sync_ bool, mut out_fence opengl.Sync) {
		$if linux && !renderer_metal ? && !vinix ? && !renderer_software ? {
			if self.api != unsafe { nil } && self.api.gg.handle != unsafe { nil } {
				C.witty_gg_gl_commit(self.api.gg.handle)
			}
		}

		// If there are any GL errors, consider the frame unhealthy.
		opengl.get_error() or { self.healthy = false }

		// If the frame is healthy, present it. A presentation failure is reported
		// but does not change the health we report for the frame itself.
		if self.healthy && self.api != unsafe { nil } && self.target != unsafe { nil } {
			mut api := unsafe { self.api }
			target := unsafe { *self.target }
			api.present(target) or {
				log.error('Failed to present render target: err=${err}')
			}
		}

		if sync_ || !opengl.has_sync() {
			opengl.finish()
			return
		}
		out_fence.destroy()
		if fence := opengl.Sync.fence() {
			out_fence = fence
		}
		opengl.flush()
	}

	// ============================================================
	// OpenGL RenderPass
	// ============================================================

	pub enum GLRenderAttachmentKind as u8 {
		texture
		target
	}

	pub type GLRenderAttachmentTarget = GLTexture | GLTarget

	pub fn (self GLRenderAttachmentTarget) kind() GLRenderAttachmentKind {
		return match self {
			GLTexture { .texture }
			GLTarget { .target }
		}
	}

	pub struct GLRenderAttachment {
	pub:
		target      GLRenderAttachmentTarget @[required]
		clear_color ?[4]f32
	}

	pub struct GLRenderPass {
	pub mut:
		attachments []GLRenderAttachment
		step_number uint
	mut:
		gg_scope       voidptr
		gg_api         &OpenGLAPI = unsafe { nil }
		gg_format      gfx.PixelFormat
		gg_needs_reset bool
	}

	pub struct GLDraw {
	pub:
		primitive      opengl.Primitive @[required]
		vertex_count   uint            @[required]
		instance_count uint = 1
	}

	pub struct GLRenderStep {
	pub:
		pipeline GLPipeline @[required]
		uniforms ?GLBuffer
		buffers  []GLBuffer
		textures []GLTexture
		samplers []GLSampler
		draw     GLDraw @[required]
	}

	pub struct GLRenderStepFast {
	pub mut:
		pipeline      &GLPipeline = unsafe { nil }
		uniforms      GLBuffer
		has_uniforms  bool
		buffers       [2]GLBuffer
		buffer_count  u8
		textures      [2]GLTexture
		texture_count u8
		samplers      [1]GLSampler
		sampler_count u8
		draw          GLDraw @[required]
	}

	pub fn GLRenderPass.begin(attachments []GLRenderAttachment) GLRenderPass {
		return GLRenderPass{
			attachments: attachments
		}
	}

	pub fn (mut self GLRenderPass) step(s GLRenderStep) {
		mut pipeline := s.pipeline
		mut uniforms := GLBuffer{}
		mut has_uniforms := false
		if u := s.uniforms {
			uniforms = u
			has_uniforms = true
		}
		buf_ptr := if s.buffers.len > 0 { s.buffers.data } else { unsafe { nil } }
		tex_ptr := if s.textures.len > 0 { s.textures.data } else { unsafe { nil } }
		smp_ptr := if s.samplers.len > 0 { s.samplers.data } else { unsafe { nil } }
		self.exec_step(mut &pipeline, uniforms, has_uniforms, buf_ptr, s.buffers.len, tex_ptr,
			s.textures.len, smp_ptr, s.samplers.len, s.draw)
	}

	pub fn (mut self GLRenderPass) step_fast(mut s GLRenderStepFast) {
		if s.pipeline == unsafe { nil } {
			return
		}
		buf_ptr := if s.buffer_count > 0 { &s.buffers[0] } else { unsafe { nil } }
		tex_ptr := if s.texture_count > 0 { &s.textures[0] } else { unsafe { nil } }
		smp_ptr := if s.sampler_count > 0 { &s.samplers[0] } else { unsafe { nil } }
		self.exec_step(mut s.pipeline, s.uniforms, s.has_uniforms, buf_ptr, int(s.buffer_count),
			tex_ptr, int(s.texture_count), smp_ptr, int(s.sampler_count), s.draw)
	}

	fn (mut self GLRenderPass) exec_step(mut pipeline &GLPipeline, uniforms GLBuffer, has_uniforms bool, buffers_ptr &GLBuffer, buffers_len int, textures_ptr &GLTexture, textures_len int, samplers_ptr &GLSampler, samplers_len int, draw GLDraw) {
		if draw.instance_count == 0 {
			return
		}
		if pipeline.program == 0 || pipeline.vao == 0 {
			return
		}

		gg_draw := $if linux && !renderer_metal ? && !vinix ? && !renderer_software ? {
			if draw.vertex_count <= max_i32 && draw.instance_count <= max_i32 {
				self.apply_gg_pipeline_raw(pipeline, draw.primitive)
			} else {
				false
			}
		} $else {
			false
		}
		mut program_binding := ?opengl.ProgramBinding(none)
		if !gg_draw {
			self.gg_needs_reset = true
			program := opengl.Program{ id: pipeline.program }
			program_binding = program.use() or { return }
		}
		defer {
			if binding := program_binding {
				binding.unbind()
			}
		}

		vao := opengl.VertexArray{
			id: pipeline.vao
		}
		vaobind := vao.bind() or { return }
		defer {
			vaobind.unbind()
		}

		mut framebuffer := ?opengl.FramebufferBinding(none)
		defer {
			if binding := framebuffer {
				binding.unbind()
			}
		}
		if self.gg_scope == unsafe { nil } {
			attachment := self.attachments[0]
			match attachment.target {
				GLTarget {
					fbo := opengl.Framebuffer{ id: attachment.target.fbo }
					framebuffer = fbo.bind(.framebuffer) or { return }
				}
				GLTexture {
					if pipeline.fbo == 0 {
						return
					}
					fbo := opengl.Framebuffer{ id: pipeline.fbo }
					binding := fbo.bind(.framebuffer) or { return }
					framebuffer = binding
					binding.texture_2d(.color0, attachment.target.target, opengl.Texture{
						id: attachment.target.id
					}, 0) or { return }
				}
			}
			if self.step_number == 0 {
				if color := attachment.clear_color {
					opengl.clear_color(color[0], color[1], color[2], color[3])
					opengl.clear(opengl.gl_color_buffer_bit)
				}
			}
		}

		if has_uniforms {
			opengl.Buffer{
				id: uniforms.id
			}.bind_base(.uniform, 1) or { return }
		}

		if buffers_len > 0 && buffers_ptr != unsafe { nil } {
			first := unsafe { buffers_ptr[0] }
			if first.id != 0 {
				if pipeline.tier == .gl43 {
					vaobind.bind_vertex_buffer(0, first.id, 0, int(pipeline.stride)) or { return }
				} else if first.id != pipeline.last_vbo && pipeline.attributes.len > 0 {
					vbo_bind := opengl.Buffer{ id: first.id }.bind(.array) or { return }
					configure_gl33_vertex_attributes(vbo_bind, pipeline.attributes,
						pipeline.stride, pipeline.step_function) or {
						vbo_bind.unbind()
						return
					}
					vbo_bind.unbind()
					pipeline.last_vbo = first.id
				}
			}
			for i in 1 .. buffers_len {
				buffer := unsafe { buffers_ptr[i] }
				if buffer.id == 0 {
					continue
				}
				if pipeline.tier == .gl43 {
					opengl.Buffer{
						id: buffer.id
					}.bind_base(.storage, u32(i)) or { return }
				} else if buffer.tbo_texture != 0 {
					opengl.texture_active(u32(1 + i)) or { return }
					opengl.Texture{
						id: buffer.tbo_texture
					}.bind(.buffer) or { return }
				}
			}
		}

		for i in 0 .. textures_len {
			texture := unsafe { textures_ptr[i] }
			if texture.id == 0 {
				continue
			}
			opengl.texture_active(u32(i)) or { return }

			opengl.Texture{
				id: texture.id
			}.bind(texture.target) or { return }
		}

		for i in 0 .. samplers_len {
			sampler := unsafe { samplers_ptr[i] }
			if sampler.id == 0 {
				continue
			}

			opengl.Sampler{
				id: sampler.id
			}.bind(u32(i)) or { return }
		}

		if gg_draw {
			gfx.draw(0, int(draw.vertex_count), int(draw.instance_count))
		} else {
			if pipeline.blending_enabled {
				opengl.enable(opengl.gl_blend) or { return }
				opengl.blend_func(opengl.gl_one, opengl.gl_one_minus_src_alpha) or { return }
			} else {
				opengl.disable(opengl.gl_blend) or { return }
			}
			opengl.draw_arrays_instanced(draw.primitive, 0, int(draw.vertex_count), int(draw.instance_count)) or { return }
		}
		self.step_number++
	}

	pub fn (mut self GLRenderPass) complete() {
		$if linux && !renderer_metal ? && !vinix ? && !renderer_software ? {
			if self.gg_scope != unsafe { nil } {
				C.witty_gg_gl_end_pass(self.gg_scope)
				self.gg_scope = unsafe { nil }
			}
		}
		opengl.flush()
	}

	// ============================================================
	// OpenGL Pipeline
	// ============================================================

	pub struct GLPipeline {
	pub mut:
		program          u32
		fbo              u32
		vao              u32
		stride           uint
		blending_enabled bool = true
		tier             opengl.GLShaderTier = .gl43
		last_vbo         u32
	mut:
		attributes      []GLVertexAttribute
		step_function   GLVertexStepFunction = .per_vertex
		vertex_source   string
		fragment_source string
	}

	pub struct GLPipelineOptions {
	pub:
		vertex_source    string @[required]
		fragment_source  string @[required]
		stride           uint
		attributes       []GLVertexAttribute
		step_function    GLVertexStepFunction = .per_vertex
		blending_enabled bool                 = true
	}

	pub enum GLVertexStepFunction as u8 {
		constant
		per_vertex
		per_instance
	}

	pub enum GLVertexScalarType as u8 {
		u8_
		u16_
		u32_
		i8_
		i16_
		i32_
		f32_
		f64_
	}

	pub struct GLVertexAttribute {
	pub:
		scalar_type GLVertexScalarType
		count       u32 = 1
		offset      u32
	}

	pub fn GLPipeline.init(opts GLPipelineOptions) !GLPipeline {
		tier := opengl.select_shader_tier(opengl.capabilities())
		effective := if tier == .unsupported { opengl.GLShaderTier.gl43 } else { tier }
		return GLPipeline.init_with_tier(opts, effective)
	}

	pub fn GLPipeline.init_with_tier(opts GLPipelineOptions, tier opengl.GLShaderTier) !GLPipeline {
		program := create_gl_program_cached(opts.vertex_source, opts.fragment_source, tier)!
		program_binding := program.use() or {
			program.destroy()
			return err
		}
		defer {
			program_binding.unbind()
		}
		configure_gl_program_bindings(program)
		fbo := opengl.Framebuffer.create() or {
			program.destroy()
			return err
		}
		fbo_binding := fbo.bind(.framebuffer) or {
			fbo.destroy()
			program.destroy()
			return err
		}
		defer {
			fbo_binding.unbind()
		}
		vao := opengl.VertexArray.create() or {
			fbo.destroy()
			program.destroy()
			return err
		}
		vao_binding := vao.bind() or {
			vao.destroy()
			fbo.destroy()
			program.destroy()
			return err
		}
		defer {
			vao_binding.unbind()
		}
		if tier == .gl43 {
			configure_gl_vertex_attributes(vao_binding, opts.attributes, opts.step_function) or {
				vao.destroy()
				fbo.destroy()
				program.destroy()
				return err
			}
		}
		return GLPipeline{
			program:          program.id
			vao:              vao.id
			fbo:              fbo.id
			stride:           opts.stride
			blending_enabled: opts.blending_enabled
			tier:             tier
			attributes:       opts.attributes
			step_function:    opts.step_function
			vertex_source:    opts.vertex_source
			fragment_source:  opts.fragment_source
		}
	}

	pub fn configure_gl_program_bindings(program opengl.Program) {
		program.bind_uniform_block('Globals', 1) or {}
		program.set_uniform_if_present('atlas_grayscale', 0) or {}
		program.set_uniform_if_present('atlas_color', 1) or {}
		program.set_uniform_if_present('bg_cells', 2) or {}
		program.set_uniform_if_present('image', 0) or {}
		program.set_uniform_if_present('iChannel0', 0) or {}
	}

	fn configure_gl33_vertex_attributes(binding opengl.BufferBinding, attributes []GLVertexAttribute, stride uint, step_function GLVertexStepFunction) ! {
		divisor := match step_function {
			.per_vertex { u32(0) }
			.per_instance { u32(1) }
			.constant { u32(0) }
		}
		for i, attribute in attributes {
			index := u32(i)
			binding.enable_attrib_array(index)!
			match attribute.scalar_type {
				.u8_ {
					binding.attribute_i_advanced(index, int(attribute.count), opengl.gl_unsigned_byte,
						int(stride), uint(attribute.offset))!
				}
				.u16_ {
					binding.attribute_i_advanced(index, int(attribute.count), opengl.gl_unsigned_short,
						int(stride), uint(attribute.offset))!
				}
				.u32_ {
					binding.attribute_i_advanced(index, int(attribute.count), opengl.gl_unsigned_int,
						int(stride), uint(attribute.offset))!
				}
				.i8_ {
					binding.attribute_i_advanced(index, int(attribute.count), opengl.gl_byte,
						int(stride), uint(attribute.offset))!
				}
				.i16_ {
					binding.attribute_i_advanced(index, int(attribute.count), opengl.gl_short,
						int(stride), uint(attribute.offset))!
				}
				.i32_ {
					binding.attribute_i_advanced(index, int(attribute.count), opengl.gl_int,
						int(stride), uint(attribute.offset))!
				}
				.f32_, .f64_ {
					binding.attribute_advanced(index, int(attribute.count), opengl.gl_float,
						false, int(stride), uint(attribute.offset))!
				}
			}
			binding.attribute_divisor(index, divisor)!
		}
	}

	fn configure_gl_vertex_attributes(binding opengl.VertexArrayBinding, attributes []GLVertexAttribute, step_function GLVertexStepFunction) ! {
		divisor := match step_function {
			.per_vertex { u32(0) }
			.per_instance { u32(1) }
			.constant { ~u32(0) }
		}
		for i, attribute in attributes {
			index := u32(i)
			binding.enable_attrib_array(index)!
			binding.attribute_binding(index, 0)!
			binding.binding_divisor(index, divisor)!
			match attribute.scalar_type {
				.u8_ {
					binding.attribute_i_format(index, int(attribute.count), opengl.gl_unsigned_byte, attribute.offset)!
				}
				.u16_ {
					binding.attribute_i_format(index, int(attribute.count), opengl.gl_unsigned_short, attribute.offset)!
				}
				.u32_ {
					binding.attribute_i_format(index, int(attribute.count), opengl.gl_unsigned_int, attribute.offset)!
				}
				.i8_ {
					binding.attribute_i_format(index, int(attribute.count), opengl.gl_byte, attribute.offset)!
				}
				.i16_ {
					binding.attribute_i_format(index, int(attribute.count), opengl.gl_short, attribute.offset)!
				}
				.i32_ {
					binding.attribute_i_format(index, int(attribute.count), opengl.gl_int, attribute.offset)!
				}
				.f32_ {
					binding.attribute_format(index, int(attribute.count), opengl.gl_float, false, attribute.offset)!
				}
				.f64_ {
					binding.attribute_l_format(index, int(attribute.count), attribute.offset)!
				}
			}
		}
	}

	pub fn (mut self GLPipeline) deinit() {
		if self.program != 0 {
			opengl.Program{
				id: self.program
			}.destroy()
		}
		if self.vao != 0 {
			opengl.VertexArray{
				id: self.vao
			}.destroy()
		}
		if self.fbo != 0 {
			opengl.Framebuffer{
				id: self.fbo
			}.destroy()
		}
		self.program = 0
		self.vao = 0
		self.fbo = 0
	}

	// ============================================================
	// OpenGL Sampler
	// ============================================================

	pub struct GLSampler {
	pub mut:
		id u32
	}

	pub struct GLSamplerOptions {
	pub:
		min_filter opengl.TextureMinFilter @[required]
		mag_filter opengl.TextureMagFilter @[required]
		wrap_s     opengl.TextureWrap      @[required]
		wrap_t     opengl.TextureWrap      @[required]
	}

	pub fn GLSampler.init(opts GLSamplerOptions) !GLSampler {
		sampler := opengl.Sampler.create()!
		sampler.parameter(.min_filter, int(opts.min_filter)) or {
			sampler.destroy()
			return err
		}
		sampler.parameter(.mag_filter, int(opts.mag_filter)) or {
			sampler.destroy()
			return err
		}
		sampler.parameter(.wrap_s, int(opts.wrap_s)) or {
			sampler.destroy()
			return err
		}
		sampler.parameter(.wrap_t, int(opts.wrap_t)) or {
			sampler.destroy()
			return err
		}
		return GLSampler{
			id: sampler.id
		}
	}

	pub fn (mut self GLSampler) deinit() {
		if self.id != 0 {
			opengl.Sampler{
				id: self.id
			}.destroy()
		}
		self.id = 0
	}

	// ============================================================
	// OpenGL Target
	// ============================================================

	pub struct GLTarget {
	pub mut:
		fbo             u32
		rbo             u32
		texture         u32
		width           uint
		height          uint
		internal_format opengl.TextureInternalFormat = .rgba
	}

	pub struct GLTargetOptions {
	pub:
		width           uint                        @[required]
		height          uint                        @[required]
		internal_format opengl.TextureInternalFormat @[required]
		texture         bool
	}

	pub fn GLTarget.init(opts GLTargetOptions) !GLTarget {
		fbo := opengl.Framebuffer.create()!
		mut result := GLTarget{ fbo: fbo.id, width: opts.width, height: opts.height,
			internal_format: opts.internal_format }
		mut complete := false
		defer {
			if !complete { result.deinit() }
		}
		fbo_bind := fbo.bind(.framebuffer)!
		defer { fbo_bind.unbind() }
		if opts.texture {
			texture := GLTexture.init(GLTextureOptions{
				format: .rgba
				internal_format: opts.internal_format
				target: .t2d
				min_filter: .linear
				mag_filter: .linear
				wrap_s: .clamp_to_edge
				wrap_t: .clamp_to_edge
			}, opts.width, opts.height, none)!
			result.texture = texture.id
			fbo_bind.texture_2d(.color0, .t2d, opengl.Texture{ id: texture.id }, 0)!
		} else {
			rbo := opengl.Renderbuffer.create()!
			result.rbo = rbo.id
			rbo_bind := rbo.bind()!
			defer { rbo_bind.unbind() }
			rbo_bind.storage(opts.internal_format, int(opts.width), int(opts.height))!
			fbo_bind.renderbuffer(.color0, rbo)!
		}
		complete = true
		return result
	}

	pub fn (mut self GLTarget) deinit() {
		if self.fbo != 0 {
			opengl.Framebuffer{ id: self.fbo }.destroy()
		}
		if self.rbo != 0 {
			opengl.Renderbuffer{ id: self.rbo }.destroy()
		}
		if self.texture != 0 {
			opengl.Texture{ id: self.texture }.destroy()
		}
		self.fbo = 0
		self.rbo = 0
		self.texture = 0
	}

	// ============================================================
	// OpenGL Texture
	// ============================================================

	pub struct GLTexture {
	pub mut:
		id     u32
		width  uint
		height uint
		format opengl.TextureFormat = .rgba
		target opengl.TextureTarget = .t2d
		internal_format opengl.TextureInternalFormat = .rgba
	}

	pub struct GLTextureOptions {
	pub:
		format          opengl.TextureFormat         @[required]
		internal_format opengl.TextureInternalFormat @[required]
		target          opengl.TextureTarget         @[required]
		min_filter      opengl.TextureMinFilter      @[required]
		mag_filter      opengl.TextureMagFilter      @[required]
		wrap_s          opengl.TextureWrap           @[required]
		wrap_t          opengl.TextureWrap           @[required]
	}

	pub fn GLTexture.init(opts GLTextureOptions, width uint, height uint, data ?[]u8) !GLTexture {
		texture := opengl.Texture.create()!
		binding := texture.bind(opts.target) or {
			texture.destroy()
			return err
		}
		binding.parameter(.wrap_s, int(opts.wrap_s)) or {
			binding.unbind()
			texture.destroy()
			return err
		}
		binding.parameter(.wrap_t, int(opts.wrap_t)) or {
			binding.unbind()
			texture.destroy()
			return err
		}
		binding.parameter(.min_filter, int(opts.min_filter)) or {
			binding.unbind()
			texture.destroy()
			return err
		}
		binding.parameter(.mag_filter, int(opts.mag_filter)) or {
			binding.unbind()
			texture.destroy()
			return err
		}
		mut ptr := voidptr(unsafe { nil })
		if d := data {
			if d.len > 0 {
				ptr = voidptr(d.data)
			}
		}
		binding.image_2d(0, opts.internal_format, int(width), int(height), opts.format, .unsigned_byte, ptr) or {
			binding.unbind()
			texture.destroy()
			return err
		}
		binding.unbind()
		return GLTexture{
			id:     texture.id
			width:  width
			height: height
			format: opts.format
			target: opts.target
			internal_format: opts.internal_format
		}
	}

	pub fn (mut self GLTexture) deinit() {
		if self.id != 0 {
			opengl.Texture{
				id: self.id
			}.destroy()
		}
		self.id = 0
	}

	pub fn (self GLTexture) replace_region(x uint, y uint, width uint, height uint, data []u8) ! {
		mut ptr := voidptr(unsafe { nil })
		if data.len > 0 {
			ptr = voidptr(data.data)
		}
		binding := opengl.Texture{
			id: self.id
		}.bind(self.target)!
		defer {
			binding.unbind()
		}
		binding.sub_image_2d(0, int(x), int(y), int(width), int(height), self.format, .unsigned_byte, ptr)!
	}

	// ============================================================
	// OpenGL per-frame resources
	// ============================================================

	// GLFrameState owns every OpenGL resource whose contents can change while a
	// frame is being assembled. Double-buffering with GLsync fences allows async
	// GPU execution without stalling the CPU on glFinish().
	pub struct GLFrameState {
	pub mut:
		uniforms                 GLBuffer
		cells                    GLBuffer
		cells_bg                 GLBuffer
		bg_image_buffer          GLBuffer
		image_vertex_buffer      GLBuffer
		grayscale                GLTexture
		grayscale_modified       uint
		color                    GLTexture
		color_modified           uint
		target                   GLTarget
		target_config_modified   uint
		bg_image_buffer_modified uint
		custom_shader_state      ?GLCustomShaderState
		fence                    opengl.Sync
	}

	pub fn GLFrameState.init(api &OpenGLAPI, custom_shaders bool) !GLFrameState {
		mut uniforms := GLBuffer.init(api.uniform_buffer_options(), uint($sizeof(GLUniforms)))!
		mut cells := GLBuffer.init(api.fg_buffer_options(), uint($sizeof(CellText))) or {
			uniforms.deinit()
			return err
		}
		mut cells_bg := GLBuffer.init(api.bg_buffer_options(), uint($sizeof(CellBg))) or {
			cells.deinit()
			uniforms.deinit()
			return err
		}
		if api.tier == .gl33 {
			cells_bg.init_tbo(.r32ui) or {
				cells_bg.deinit()
				cells.deinit()
				uniforms.deinit()
				return err
			}
		}
		mut bg_image_buffer := GLBuffer.init(api.bg_image_buffer_options(), uint($sizeof(BgImageBuffer))) or {
			cells_bg.deinit()
			cells.deinit()
			uniforms.deinit()
			return err
		}
		mut image_vertex_buffer := GLBuffer.init(api.image_buffer_options(), uint($sizeof(ImageVertex))) or {
			bg_image_buffer.deinit()
			cells_bg.deinit()
			cells.deinit()
			uniforms.deinit()
			return err
		}
		mut grayscale := GLTexture.init(api.atlas_texture_options(.grayscale)!, 1, 1, [
			u8(0),
		]) or {
			image_vertex_buffer.deinit()
			bg_image_buffer.deinit()
			cells_bg.deinit()
			cells.deinit()
			uniforms.deinit()
			return err
		}
		mut color := GLTexture.init(api.atlas_texture_options(.bgra)!, 1, 1, [u8(0), 0, 0, 0]) or {
			grayscale.deinit()
			image_vertex_buffer.deinit()
			bg_image_buffer.deinit()
			cells_bg.deinit()
			cells.deinit()
			uniforms.deinit()
			return err
		}
		mut custom_shader_state := if custom_shaders {
			GLCustomShaderState.init(api) or {
				color.deinit()
				grayscale.deinit()
				image_vertex_buffer.deinit()
				bg_image_buffer.deinit()
				cells_bg.deinit()
				cells.deinit()
				uniforms.deinit()
				return err
			}
		} else {
			none
		}
		mut target := api.init_target(1, 1) or {
			if mut state := custom_shader_state {
				state.deinit()
			}
			color.deinit()
			grayscale.deinit()
			image_vertex_buffer.deinit()
			bg_image_buffer.deinit()
			cells_bg.deinit()
			cells.deinit()
			uniforms.deinit()
			return err
		}
		return GLFrameState{
			uniforms:            uniforms
			cells:               cells
			cells_bg:            cells_bg
			bg_image_buffer:     bg_image_buffer
			image_vertex_buffer: image_vertex_buffer
			grayscale:           grayscale
			color:               color
			target:              target
			custom_shader_state: custom_shader_state
		}
	}

	pub fn (mut self GLFrameState) release_transient() {
		self.fence.destroy()
		self.target.deinit()
		self.cells.deinit()
		self.cells_bg.deinit()
		self.grayscale.deinit()
		self.color.deinit()
		self.image_vertex_buffer.deinit()
		if mut state := self.custom_shader_state {
			state.deinit()
		}
		self.custom_shader_state = none
		self.grayscale_modified = 0
		self.color_modified = 0
		self.target_config_modified = 0
	}

	pub fn (mut self GLFrameState) ensure_initialized(api &OpenGLAPI, custom_shaders bool) ! {
		if self.uniforms.id == 0 {
			self.uniforms = GLBuffer.init(api.uniform_buffer_options(), uint($sizeof(GLUniforms)))!
		}
		if self.cells.id == 0 {
			self.cells = GLBuffer.init(api.fg_buffer_options(), uint($sizeof(CellText)))!
		}
		if self.cells_bg.id == 0 {
			self.cells_bg = GLBuffer.init(api.bg_buffer_options(), uint($sizeof(CellBg)))!
		}
		if api.tier == .gl33 && self.cells_bg.tbo_texture == 0 {
			self.cells_bg.init_tbo(.r32ui)!
		}
		if self.bg_image_buffer.id == 0 {
			self.bg_image_buffer = GLBuffer.init(api.bg_image_buffer_options(), uint($sizeof(BgImageBuffer)))!
			self.bg_image_buffer_modified = 0
		}
		if self.image_vertex_buffer.id == 0 {
			self.image_vertex_buffer = GLBuffer.init(api.image_buffer_options(), uint($sizeof(ImageVertex)))!
		}
		if self.grayscale.id == 0 {
			self.grayscale = GLTexture.init(api.atlas_texture_options(.grayscale)!, 1, 1,
				[u8(0)])!
			self.grayscale_modified = 0
		}
		if self.color.id == 0 {
			self.color = GLTexture.init(api.atlas_texture_options(.bgra)!, 1, 1, [u8(0), 0,
				0, 0])!
			self.color_modified = 0
		}
		if custom_shaders && self.custom_shader_state == none {
			self.custom_shader_state = GLCustomShaderState.init(api)!
		}
		if self.target.fbo == 0 {
			self.target = api.init_target(1, 1)!
			self.target_config_modified = 0
		}
	}

	pub fn (mut self GLFrameState) deinit() {
		self.release_transient()
		self.uniforms.deinit()
		self.bg_image_buffer.deinit()
	}

	pub fn (mut self GLFrameState) resize_target(api &OpenGLAPI, width uint, height uint) ! {
		if mut state := self.custom_shader_state {
			state.resize(api, width, height)!
			self.custom_shader_state = state
		}
		mut target := api.init_target(width, height)!
		self.target.deinit()
		self.target = target
	}

	// GLCustomShaderState is the ping-pong texture pair and uniforms used by a
	// chain of Shadertoy-compatible post-processing pipelines.
	pub struct GLCustomShaderState {
	pub mut:
		front_texture GLTexture
		back_texture  GLTexture
		sampler       GLSampler
		uniforms      GLBuffer
	}

	pub fn GLCustomShaderState.init(api &OpenGLAPI) !GLCustomShaderState {
		mut uniforms := GLBuffer.init(api.uniform_buffer_options(), uint($sizeof(CustomShaderUniforms)))!
		mut front_texture := GLTexture.init(api.texture_options(), 1, 1, none) or {
			uniforms.deinit()
			return err
		}
		mut back_texture := GLTexture.init(api.texture_options(), 1, 1, none) or {
			front_texture.deinit()
			uniforms.deinit()
			return err
		}
		mut sampler := GLSampler.init(api.sampler_options()) or {
			back_texture.deinit()
			front_texture.deinit()
			uniforms.deinit()
			return err
		}
		return GLCustomShaderState{
			front_texture: front_texture
			back_texture:  back_texture
			sampler:       sampler
			uniforms:      uniforms
		}
	}

	pub fn (mut self GLCustomShaderState) deinit() {
		self.front_texture.deinit()
		self.back_texture.deinit()
		self.sampler.deinit()
		self.uniforms.deinit()
	}

	pub fn (mut self GLCustomShaderState) swap() {
		front := self.front_texture
		self.front_texture = self.back_texture
		self.back_texture = front
	}

	pub fn (mut self GLCustomShaderState) resize(api &OpenGLAPI, width uint, height uint) ! {
		mut front_texture := GLTexture.init(api.texture_options(), width, height, none)!
		mut back_texture := GLTexture.init(api.texture_options(), width, height, none) or {
			front_texture.deinit()
			return err
		}
		self.front_texture.deinit()
		self.back_texture.deinit()
		self.front_texture = front_texture
		self.back_texture = back_texture
	}

	// ============================================================
	// OpenGL Shaders
	// ============================================================

	// GLUniforms is the std140 byte layout consumed by common.glsl.
	pub struct GLUniforms {
	pub mut:
		projection_matrix [16]f32
		screen_size       [2]f32
		cell_size         [2]f32
		grid_size         [2]u16
		reserved0         [12]u8
		grid_padding      [4]f32
		padding_extend    u32
		min_contrast      f32
		cursor_pos        [2]u16
		cursor_color      [4]u8
		bg_color          [4]u8
		bools             u32
		reserved2         [8]u8
	}

	@[inline; noalloc]
	pub fn gl_uniforms(value Uniforms) GLUniforms {
		mut padding_extend := u32(0)
		if value.scroll_backgrounds { padding_extend |= 16 }
		if value.padding_extend.left {
			padding_extend |= 1
		}
		if value.padding_extend.right {
			padding_extend |= 2
		}
		if value.padding_extend.up {
			padding_extend |= 4
		}
		if value.padding_extend.down {
			padding_extend |= 8
		}
		mut bools := u32(0)
		if value.bools.cursor_wide {
			bools |= 1
		}
		if value.bools.use_display_p3 {
			bools |= 2
		}
		if value.bools.use_linear_blending {
			bools |= 4
		}
		if value.bools.use_linear_correction {
			bools |= 8
		}
		return GLUniforms{
			projection_matrix: value.projection_matrix
			screen_size:       value.screen_size
			cell_size:         value.cell_size
			grid_size:         value.grid_size
			grid_padding:      value.grid_padding
			padding_extend:    padding_extend
			min_contrast:      value.min_contrast
			cursor_pos:        value.cursor_pos
			cursor_color:      value.cursor_color
			bg_color:          value.bg_color
			bools:             bools
		}
	}

	pub struct GLShaders {
	pub mut:
		bg_color       GLPipeline
		cell_bg        GLPipeline
		cell_text      GLPipeline
		image          GLPipeline
		bg_image       GLPipeline
		post_pipelines []GLPipeline
		tier           opengl.GLShaderTier = .gl43
		defunct        bool
	}

	pub fn GLShaders.init(custom_shaders []string) !GLShaders {
		detected := opengl.select_shader_tier(opengl.capabilities())
		tier := if detected == .unsupported { opengl.GLShaderTier.gl43 } else { detected }
		return GLShaders.init_with_tier(custom_shaders, tier)
	}

	pub fn GLShaders.init_with_tier(custom_shaders []string, tier opengl.GLShaderTier) !GLShaders {
		effective := if tier == .unsupported { opengl.GLShaderTier.gl33 } else { tier }
		mut shaders := GLShaders{
			tier: effective
		}
		shaders.bg_color = gl_builtin_pipeline(gl_full_screen_vertex_shader, gl_bg_color_fragment_shader_raw, [], 0, .per_vertex, false, effective) or {
			return err
		}
		shaders.cell_bg = gl_builtin_pipeline(gl_full_screen_vertex_shader, gl_cell_bg_fragment_shader_raw, [], 0, .per_vertex, true, effective) or {
			shaders.deinit()
			return err
		}
		shaders.cell_text = gl_builtin_pipeline(gl_cell_text_vertex_shader_raw, gl_cell_text_fragment_shader_raw, gl_text_cell_attributes(), uint($sizeof(CellText)), .per_instance, true, effective) or {
			shaders.deinit()
			return err
		}
		// image and bg_image pipelines are deferred until first image/bg-image draw.
		for source in custom_shaders {
			pipeline := GLPipeline.init_with_tier(GLPipelineOptions{
				vertex_source:   gl_full_screen_vertex_shader
				fragment_source: source
			}, effective) or {
				for mut initialized in shaders.post_pipelines {
					initialized.deinit()
				}
				shaders.post_pipelines = []
				log.warn('error initializing postprocess shaders err=${err}')
				return shaders
			}
			shaders.post_pipelines << pipeline
		}
		return shaders
	}

	pub fn (mut self GLShaders) ensure_image_shader() ! {
		if self.defunct {
			return error('OpenGL shaders are defunct')
		}
		if self.image.program != 0 {
			return
		}
		self.image = gl_builtin_pipeline(gl_image_vertex_shader_raw, gl_image_fragment_shader_raw,
			gl_image_attributes(), uint($sizeof(ImageVertex)), .per_instance, true, self.tier)!
	}

	pub fn (mut self GLShaders) ensure_bg_image_shader() ! {
		if self.defunct {
			return error('OpenGL shaders are defunct')
		}
		if self.bg_image.program != 0 {
			return
		}
		self.bg_image = gl_builtin_pipeline(gl_bg_image_vertex_shader_raw, gl_bg_image_fragment_shader_raw,
			gl_bg_image_attributes(), uint($sizeof(BgImageBuffer)), .per_instance, true,
			self.tier)!
	}

	pub fn (mut self GLShaders) deinit() {
		if self.defunct {
			return
		}
		self.defunct = true
		self.bg_color.deinit()
		self.cell_bg.deinit()
		self.cell_text.deinit()
		self.image.deinit()
		self.bg_image.deinit()
		for mut p in self.post_pipelines {
			p.deinit()
		}
		self.post_pipelines = []
	}

	const gl_full_screen_vertex_shader = $embed_file('shaders/glsl/full_screen.v.glsl').to_string()
	const gl_common_shader = $embed_file('shaders/glsl/common.glsl').to_string()
	const gl_bg_color_fragment_shader_raw = $embed_file('shaders/glsl/bg_color.f.glsl').to_string()
	const gl_cell_bg_fragment_shader_raw = $embed_file('shaders/glsl/cell_bg.f.glsl').to_string()
	const gl_cell_text_vertex_shader_raw = $embed_file('shaders/glsl/cell_text.v.glsl').to_string()
	const gl_cell_text_fragment_shader_raw = $embed_file('shaders/glsl/cell_text.f.glsl').to_string()
	const gl_image_vertex_shader_raw = $embed_file('shaders/glsl/image.v.glsl').to_string()
	const gl_image_fragment_shader_raw = $embed_file('shaders/glsl/image.f.glsl').to_string()
	const gl_bg_image_vertex_shader_raw = $embed_file('shaders/glsl/bg_image.v.glsl').to_string()
	const gl_bg_image_fragment_shader_raw = $embed_file('shaders/glsl/bg_image.f.glsl').to_string()

	pub fn expand_gl_shader_for_tier(source string, tier opengl.GLShaderTier) string {
		expanded := source.replace('#include "common.glsl"', gl_common_shader)
		if tier == .gl43 {
			return expanded.replace('#version 330 core', '#version 430 core\n#define WITTY_GL_430 1')
		}
		return expanded
	}

	fn gl_builtin_pipeline(vertex_source string, fragment_source string, attributes []GLVertexAttribute, stride uint, step_function GLVertexStepFunction, blending_enabled bool, tier opengl.GLShaderTier) !GLPipeline {
		return GLPipeline.init_with_tier(GLPipelineOptions{
			vertex_source:    expand_gl_shader_for_tier(vertex_source, tier)
			fragment_source:  expand_gl_shader_for_tier(fragment_source, tier)
			attributes:       attributes
			stride:           stride
			step_function:    step_function
			blending_enabled: blending_enabled
		}, tier)
	}

	fn gl_text_cell_attributes() []GLVertexAttribute {
		return [
			GLVertexAttribute{ scalar_type: .u32_, count: 2, offset: __offsetof(CellText, glyph_pos) },
			GLVertexAttribute{ scalar_type: .u32_, count: 2, offset: __offsetof(CellText, glyph_size) },
			GLVertexAttribute{ scalar_type: .i16_, count: 2, offset: __offsetof(CellText, bearings) },
			GLVertexAttribute{ scalar_type: .u16_, count: 2, offset: __offsetof(CellText, grid_pos) },
			GLVertexAttribute{ scalar_type: .u8_, count: 4, offset: __offsetof(CellText, color) },
			GLVertexAttribute{ scalar_type: .u8_, count: 1, offset: __offsetof(CellText, atlas) },
			GLVertexAttribute{ scalar_type: .u8_, count: 1, offset: __offsetof(CellText, bools) },
		]
	}

	fn gl_image_attributes() []GLVertexAttribute {
		return [
			GLVertexAttribute{ scalar_type: .f32_, count: 2, offset: __offsetof(ImageVertex, grid_pos) },
			GLVertexAttribute{ scalar_type: .f32_, count: 2, offset: __offsetof(ImageVertex, cell_offset) },
			GLVertexAttribute{ scalar_type: .f32_, count: 4, offset: __offsetof(ImageVertex, source_rect) },
			GLVertexAttribute{ scalar_type: .f32_, count: 2, offset: __offsetof(ImageVertex, dest_size) },
		]
	}

	fn gl_bg_image_attributes() []GLVertexAttribute {
		return [
			GLVertexAttribute{ scalar_type: .f32_, count: 1, offset: __offsetof(BgImageBuffer, opacity) },
			GLVertexAttribute{ scalar_type: .u8_, count: 1, offset: __offsetof(BgImageBuffer, info) },
		]
	}

	const gl_program_binary_retrievable_hint = u32(0x8257)
	const gl_program_binary_length = u32(0x8741)
	const gl_num_program_binary_formats = u32(0x87fe)
	const gl_link_status = u32(0x8b82)
	const gl_shader_cache_magic = 'WTYGLSH1'
	const gl_shader_cache_header_len = 48
	const gl_shader_cache_max_bytes = 32 * 1024 * 1024

	fn C.witty_glGetIntegerv(pname u32, data &i32)
	fn C.witty_glGetProgramiv(program u32, pname u32, params &int)

	$if windows {
		fn C.wglGetProcAddress(name &char) voidptr
	}

	type GlProgramParameteriFn = fn (program u32, pname u32, value int)
	type GlGetProgramBinaryFn = fn (program u32, buf_size int, length &int, binary_format &u32, binary voidptr)
	type GlProgramBinaryFn = fn (program u32, binary_format u32, binary voidptr, length int)
	type WittyGlGetCtxFn = fn () voidptr
	type WittyGlProcLookupFn = fn (&char) voidptr

	struct GLProgramBinaryApi {
		program_parameter_i GlProgramParameteriFn = unsafe { nil }
		get_program_binary  GlGetProgramBinaryFn  = unsafe { nil }
		program_binary      GlProgramBinaryFn     = unsafe { nil }
	}

	fn gl_program_binary_proc_valid(ptr voidptr) bool {
		if ptr == unsafe { nil } {
			return false
		}
		addr := u64(ptr)
		return addr > 3 && addr != ~u64(0)
	}

	fn GLProgramBinaryApi.load() ?GLProgramBinaryApi {
		caps := opengl.capabilities()
		if caps.major == 0 {
			return none
		}
		supports_binary := caps.major > 4 || (caps.major == 4 && caps.minor >= 1)
			|| opengl.has_extension('GL_ARB_get_program_binary')
		if !supports_binary {
			return none
		}
		mut num_formats := i32(0)
		C.witty_glGetIntegerv(gl_num_program_binary_formats, &num_formats)
		opengl.get_error() or { return none }
		if num_formats <= 0 {
			return none
		}

		mut p_param := unsafe { nil }
		mut p_get := unsafe { nil }
		mut p_set := unsafe { nil }
		$if windows {
			p_param = C.wglGetProcAddress(c'glProgramParameteri')
			p_get = C.wglGetProcAddress(c'glGetProgramBinary')
			p_set = C.wglGetProcAddress(c'glProgramBinary')
		} $else $if linux || freebsd {
			mut resolved := false
			egl_lib := dl.open('libEGL.so.1', dl.rtld_lazy)
			if egl_lib != unsafe { nil } {
				p_ctx := dl.sym(egl_lib, 'eglGetCurrentContext')
				p_proc := dl.sym(egl_lib, 'eglGetProcAddress')
				if p_ctx != unsafe { nil } && p_proc != unsafe { nil }
					&& WittyGlGetCtxFn(p_ctx)() != unsafe { nil } {
					lookup := WittyGlProcLookupFn(p_proc)
					p_param = lookup(c'glProgramParameteri')
					p_get = lookup(c'glGetProgramBinary')
					p_set = lookup(c'glProgramBinary')
					resolved = true
				}
				dl.close(egl_lib)
			}
			if !resolved {
				gl_lib := dl.open('libGL.so.1', dl.rtld_lazy)
				if gl_lib != unsafe { nil } {
					mut p_proc := dl.sym(gl_lib, 'glXGetProcAddressARB')
					if p_proc == unsafe { nil } {
						p_proc = dl.sym(gl_lib, 'glXGetProcAddress')
					}
					if p_proc != unsafe { nil } {
						lookup := WittyGlProcLookupFn(p_proc)
						p_param = lookup(c'glProgramParameteri')
						p_get = lookup(c'glGetProgramBinary')
						p_set = lookup(c'glProgramBinary')
					}
					dl.close(gl_lib)
				}
			}
		}
		if !gl_program_binary_proc_valid(p_param) || !gl_program_binary_proc_valid(p_get)
			|| !gl_program_binary_proc_valid(p_set) {
			return none
		}
		return GLProgramBinaryApi{
			program_parameter_i: GlProgramParameteriFn(p_param)
			get_program_binary:  GlGetProgramBinaryFn(p_get)
			program_binary:      GlProgramBinaryFn(p_set)
		}
	}

	pub fn gl_shader_cache_dir() ?string {
		if no_cache := os.getenv_opt('NO_CACHE') {
			val := no_cache.trim_space().to_lower()
			if val !in ['', '0', 'false', 'no'] {
				return none
			}
		}
		if os.getenv('WITTY_GL_SHADER_CACHE').trim_space() == '0' {
			return none
		}
		xdg := os.getenv('XDG_CACHE_HOME').trim_space()
		if xdg.len > 0 {
			return os.join_path(xdg, 'witty', 'shaders')
		}
		home := os.home_dir().trim_space()
		if home.len == 0 {
			return none
		}
		return os.join_path(home, '.cache', 'witty', 'shaders')
	}

	pub fn gl_shader_cache_key(vendor string, gl_renderer string, gl_version string, tier opengl.GLShaderTier, vsrc string, fsrc string) string {
		mut h := sha256.new()
		parts := [
			'witty-gl-prog-v1',
			vendor,
			gl_renderer,
			gl_version,
			tier.str(),
			vsrc,
			fsrc,
		]
		for part in parts {
			mut len_buf := []u8{len: 4}
			binary.little_endian_put_u32(mut len_buf, u32(part.len))
			h.write(len_buf) or {}
			h.write(part.bytes()) or {}
		}
		return h.sum([]).hex()
	}

	pub fn encode_gl_program_binary_cache(binary_format u32, payload []u8) ![]u8 {
		if payload.len == 0 || payload.len > gl_shader_cache_max_bytes {
			return error('invalid shader binary payload size')
		}
		mut out := []u8{len: gl_shader_cache_header_len + payload.len}
		for i, b in gl_shader_cache_magic.bytes() {
			out[i] = b
		}
		binary.little_endian_put_u32(mut out[8..12], binary_format)
		binary.little_endian_put_u32(mut out[12..16], u32(payload.len))
		digest := sha256.sum(payload)
		for i in 0 .. 32 {
			out[16 + i] = digest[i]
		}
		copy(mut out[gl_shader_cache_header_len..], payload)
		return out
	}

	pub fn decode_gl_program_binary_cache(data []u8) !(u32, []u8) {
		if data.len <= gl_shader_cache_header_len {
			return error('shader cache entry truncated')
		}
		magic := gl_shader_cache_magic.bytes()
		for i in 0 .. magic.len {
			if data[i] != magic[i] {
				return error('invalid shader cache magic')
			}
		}
		bin_format := binary.little_endian_u32(data[8..12])
		bin_len := binary.little_endian_u32(data[12..16])
		if bin_len == 0 || bin_len > u32(gl_shader_cache_max_bytes) {
			return error('invalid shader cache binary length')
		}
		if data.len != gl_shader_cache_header_len + int(bin_len) {
			return error('shader cache file size mismatch')
		}
		payload := data[gl_shader_cache_header_len..].clone()
		digest := sha256.sum(payload)
		for i in 0 .. 32 {
			if data[16 + i] != digest[i] {
				return error('shader cache checksum mismatch')
			}
		}
		return bin_format, payload
	}

	fn save_gl_program_binary_cache(bin_api GLProgramBinaryApi, program_id u32, cache_path string) {
		mut bin_len := int(0)
		C.witty_glGetProgramiv(program_id, gl_program_binary_length, &bin_len)
		opengl.get_error() or { return }
		if bin_len <= 0 || bin_len > gl_shader_cache_max_bytes {
			return
		}
		mut buf := []u8{len: bin_len}
		mut actual_len := int(0)
		mut bin_fmt := u32(0)
		bin_api.get_program_binary(program_id, bin_len, &actual_len, &bin_fmt, buf.data)
		opengl.get_error() or { return }
		if actual_len <= 0 || actual_len > bin_len {
			return
		}
		encoded := encode_gl_program_binary_cache(bin_fmt, buf[..actual_len]) or { return }
		dir := os.dir(cache_path)
		os.mkdir_all(dir) or { return }
		tmp_path := '${cache_path}.tmp.${os.getpid()}'
		os.write_bytes(tmp_path, encoded) or {
			os.rm(tmp_path) or {}
			return
		}
		os.mv(tmp_path, cache_path) or { os.rm(tmp_path) or {} }
	}

	fn create_gl_program_cached(vsrc string, fsrc string, tier opengl.GLShaderTier) !opengl.Program {
		cache_dir := gl_shader_cache_dir() or { return opengl.Program.create_vf(vsrc, fsrc) }
		bin_api := GLProgramBinaryApi.load() or { return opengl.Program.create_vf(vsrc, fsrc) }

		key := gl_shader_cache_key(opengl.get_string(opengl.gl_vendor),
			opengl.get_string(opengl.gl_renderer), opengl.get_string(opengl.gl_version), tier,
			vsrc, fsrc)
		cache_path := os.join_path(cache_dir, '${key}.bin')

		if os.is_file(cache_path) {
			if raw := os.read_bytes(cache_path) {
				if fmt, payload := decode_gl_program_binary_cache(raw) {
					prog := opengl.Program.create()!
					bin_api.program_binary(prog.id, fmt, payload.data, payload.len)
					if _ := opengl.get_error() {
						mut link_ok := int(0)
						C.witty_glGetProgramiv(prog.id, gl_link_status, &link_ok)
						if link_ok == 1 {
							return prog
						}
					}
					prog.destroy()
				}
			}
			os.rm(cache_path) or {}
		}

		vs := opengl.Shader.create(opengl.shader_type_vertex)!
		defer {
			vs.destroy()
		}
		vs.set_source_and_compile(vsrc)!

		fs := opengl.Shader.create(opengl.shader_type_fragment)!
		defer {
			fs.destroy()
		}
		fs.set_source_and_compile(fsrc)!

		prog := opengl.Program.create()!
		bin_api.program_parameter_i(prog.id, gl_program_binary_retrievable_hint, 1)
		opengl.get_error() or {}
		prog.attach_shader(vs) or {
			prog.destroy()
			return err
		}
		prog.attach_shader(fs) or {
			prog.destroy()
			return err
		}
		prog.link() or {
			prog.destroy()
			return err
		}
		save_gl_program_binary_cache(bin_api, prog.id, cache_path)
		return prog
	}
}
