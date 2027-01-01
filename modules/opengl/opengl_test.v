module opengl

fn C.witty_gl_test_resolver_pointer() voidptr

fn C.witty_gl_test_resolver_gl33_pointer() voidptr

fn C.witty_gl_test_resolver_gl21_pointer() voidptr

fn C.witty_gl_test_context_loaded() int

fn test_glad_custom_loader_lifecycle() {
	version := load(C.witty_gl_test_resolver_pointer()) or { panic(err) }
	assert version_major(version) == 4
	assert version_minor(version) == 3
	assert C.witty_gl_test_context_loaded() == 1
	get_error() or { panic(err) }
	viewport := viewport_rect() or { panic(err) }
	assert viewport == [7, 11, 640, 480]!
	caps43 := capabilities()
	assert caps43.major == 4 && caps43.minor == 3
	assert caps43.has_khr_debug
	assert caps43.has_ssbo
	assert caps43.has_vertex_attrib_binding
	assert caps43.has_sync
	assert caps43.has_texture_buffer
	assert select_shader_tier(caps43) == .gl43
	unload()
	assert C.witty_gl_test_context_loaded() == 0
	assert capabilities() == GLCapabilities{}
}

fn test_glad_gl33_and_gl21_capability_tiers() {
	v33 := load(C.witty_gl_test_resolver_gl33_pointer()) or { panic(err) }
	assert version_major(v33) == 3
	assert version_minor(v33) == 3
	caps33 := capabilities()
	assert caps33.major == 3 && caps33.minor == 3
	assert !caps33.has_khr_debug
	assert !caps33.has_ssbo
	assert !caps33.has_vertex_attrib_binding
	assert caps33.has_sync
	assert caps33.has_texture_buffer
	assert has_extension('GL_ARB_texture_buffer_object')
	assert !has_extension('GL_KHR_debug')
	assert select_shader_tier(caps33) == .gl33
	if _ := debug_message_callback(fn (_ u32, _ u32, _ u32, _ u32, _ int, _ &u8, _ voidptr) {}, unsafe { nil }) {
		assert false, 'glDebugMessageCallback must fail when unavailable on GL 3.3'
	}
	unload()

	v21 := load(C.witty_gl_test_resolver_gl21_pointer()) or { panic(err) }
	assert version_major(v21) == 2
	assert version_minor(v21) == 1
	caps21 := capabilities()
	assert select_shader_tier(caps21) == .unsupported
	unload()
}

fn test_compile_surface() {
	// Compile-time smoke checks for translated pkg/opengl surface.
	_ = Primitive.triangle
	_ = BufferTarget.array
	_ = BufferUsage.dynamic_draw
	_ = TextureTarget.t2d
	_ = TextureParameter.min_filter
	_ = TextureInternalFormat.rgba
	_ = TextureFormat.rgba
	_ = TextureDataType.unsigned_byte
	_ = FramebufferTarget.framebuffer
	_ = FramebufferAttachment.color0
	_ = FramebufferStatus.complete
	_ = shader_type_vertex
	_ = shader_type_fragment
	_ = gl_float
	_ = gl_double
	_ = gl_half_float
	_ = gl_unsigned_int
	_ = BufferTarget.storage
	_ = BufferTarget.texture
	_ = TextureInternalFormat.r32ui
	_ = TextureInternalFormat.rgba32ui
	_ = GLShaderTier.gl33
	_ = GLShaderTier.gl43
	_ = Sync{}
}

fn test_native_enum_widths_match_ghostty_c_types() {
	assert sizeof(Primitive) == sizeof(i32)
	assert sizeof(BufferTarget) == sizeof(u32)
	assert sizeof(BufferUsage) == sizeof(u32)
	assert sizeof(TextureTarget) == sizeof(u32)
	assert sizeof(TextureParameter) == sizeof(u32)
	assert sizeof(TextureInternalFormat) == sizeof(i32)
	assert sizeof(TextureFormat) == sizeof(u32)
	assert sizeof(TextureMinFilter) == sizeof(i32)
	assert sizeof(TextureMagFilter) == sizeof(i32)
	assert sizeof(TextureWrap) == sizeof(i32)
	assert sizeof(TextureDataType) == sizeof(u32)
	assert sizeof(FramebufferTarget) == sizeof(u32)
	assert sizeof(FramebufferAttachment) == sizeof(u32)
	assert sizeof(FramebufferStatus) == sizeof(u32)
}

// Compile all generic Buffer.Binding translations without requiring a live GL
// context during the test.
fn compile_buffer_binding_generics(binding BufferBinding, data []u32) ! {
	binding.set_data(data, .dynamic_draw)!
	binding.set_sub_data(0, data)!
	value := u64(0)
	binding.set_data(&value, .dynamic_draw)!
	binding.set_sub_data(0, &value)!
	fixed := [4]f32{}
	binding.set_data(&fixed, .dynamic_draw)!
	binding.set_sub_data(0, &fixed)!
	binding.set_data_null[[4]f32](.dynamic_draw)!
	binding.attribute[[4]f32](0, 4, 1)!
	pixel_store(u32(C.GL_UNPACK_ALIGNMENT), u32(4))!
}

fn test_get_string_and_info_logged_are_safe_when_unloaded() {
	unload()
	assert get_string(gl_vendor) == ''
	assert get_string(gl_renderer) == ''
	assert get_string(gl_version) == ''
	first := mark_info_logged()
	second := mark_info_logged()
	if first {
		assert !second
	} else {
		assert !second
	}
}
