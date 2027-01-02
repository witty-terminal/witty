module renderer

import math

fn test_runtime_renderer_fallback_chain() {
	// Default / auto keeps OpenGL as primary, falling back to software.
	assert resolve_runtime_renderer('', true, true) == .opengl
	assert resolve_runtime_renderer('auto', true, true) == .opengl
	assert resolve_runtime_renderer('', true, false) == .software

	// Opt-in Vulkan chain: Vulkan -> OpenGL 4.3 -> wl_shm software.
	assert resolve_runtime_renderer('vulkan', true, true) == .vulkan
	assert resolve_runtime_renderer('VULKAN', true, false) == .vulkan
	assert resolve_runtime_renderer('vulkan', false, true) == .opengl
	assert resolve_runtime_renderer('vulkan', false, false) == .software

	// Explicit OpenGL and software selectors.
	assert resolve_runtime_renderer('opengl', true, true) == .opengl
	assert resolve_runtime_renderer('opengl', true, false) == .software
	assert resolve_runtime_renderer('software', true, true) == .software
}

fn test_vulkan_pipeline_specs_cover_all_core_passes() {
	specs := vulkan_pipeline_specs()
	assert specs.len == 6
	kinds := specs.map(it.kind)
	assert .cell_bg in kinds
	assert .glyph_atlas in kinds
	assert .decoration in kinds
	assert .cursor in kinds
	assert .image in kinds
	assert .shadertoy in kinds
	for spec in specs {
		assert spec.entry_vertex == 'main'
		assert spec.entry_frag == 'main'
	}
}

fn test_vulkan_swapchain_resize_and_out_of_date_state_machine() {
	mut sc := VulkanSwapchainState{}
	sc.on_resize(800, 600)
	assert sc.needs_recreate
	sc.mark_recreated(800, 600)
	assert !sc.needs_recreate
	assert sc.generation == 1
	assert sc.recreate_count == 1

	assert sc.on_acquire_result(vk_success) == .ok
	assert !sc.needs_recreate

	assert sc.on_present_result(vk_suboptimal_khr) == .present_suboptimal
	assert sc.suboptimal_frames == 1
	assert sc.needs_recreate
	sc.mark_recreated(800, 600)

	assert sc.on_acquire_result(vk_error_out_of_date_khr) == .recreate
	assert sc.needs_recreate
	sc.mark_recreated(1024, 768)
	assert sc.generation == 3
	assert sc.width == 1024
	assert sc.height == 768
}

fn test_vulkan_spirv_validation() {
	// Valid 20-byte SPIR-V header (little-endian magic 0x07230203).
	valid := [u8(0x03), 0x02, 0x23, 0x07, 0, 0x01, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0]
	validate_spirv_binary(valid)!

	for bad in [
		[]u8{},
		[u8(0x03), 0x02, 0x23, 0x07],
		[u8(0x03), 0x02, 0x23, 0x07, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1],
		[u8(0xde), 0xad, 0xbe, 0xef, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
	] {
		if _ := validate_spirv_binary(bad) {
			assert false, 'expected SPIR-V validation failure'
		}
	}
}

fn test_vulkan_uniform_block_packing_and_alignment() {
	assert sizeof(VulkanUniformBlock) == 160
	assert sizeof(VulkanUniformBlock) % 16 == 0
	u := Uniforms{
		cell_size:      [f32(10), 20]!
		screen_size:    [f32(800), 600]!
		grid_size:      [u16(80), 30]!
		grid_padding:   [f32(2), 3, 4, 5]!
		cursor_pos:     [u16(7), 9]!
		bg_color:       [u8(17), 34, 51, 255]!
		cursor_color:   [u8(255), 128, 0, 255]!
		min_contrast:   3.0
		padding_extend: PaddingExtend{ left: true, up: true }
		bools:          UniformBools{
			use_display_p3:      true
			use_linear_blending: true
			cursor_wide:         true
		}
	}
	block := vulkan_uniform_block_from_renderer(&u)
	assert block.cell_size == [f32(10), 20]!
	assert block.grid_size == [u32(80), 30]!
	assert block.cursor_pos == [u32(7), 9]!
	assert math.abs(block.bg_color[0] - f32(17) / 255.0) < 0.0001
	assert block.min_contrast == 3.0
	assert block.flags == (u32(1) | u32(2) | u32(8))
	assert block.padding_extend == (u32(1) | u32(4))
}

fn test_vulkan_staging_pool_reclamation() {
	mut pool := VulkanStagingPool{}
	pool.record_alloc(1024)
	pool.record_alloc(4096)
	assert pool.active_bytes == 5120
	assert pool.high_water == 5120
	assert pool.alloc_count == 2

	freed := pool.reclaim_idle()
	assert freed == 5120
	assert pool.active_bytes == 0
	assert pool.high_water == 5120
	assert pool.reclaimed_total == 5120
	assert pool.reclaim_count == 1
}

fn test_vulkan_loader_missing_library_falls_back_gracefully() {
	mut backend := VulkanBackend{}
	defer {
		backend.deinit()
	}
	if _ := backend.init_headless('/nonexistent/libvulkan.so.999') {
		assert false, 'missing libvulkan must fail gracefully'
	}
	assert !backend.initialized
	assert !probe_vulkan_runtime('/nonexistent/libvulkan.so.999')
	assert resolve_runtime_renderer('vulkan', probe_vulkan_runtime('/nonexistent/libvulkan.so.999'),
		true) == .opengl
}

fn test_vulkan_headless_offscreen_render_and_reclaim() {
	$if !(linux || freebsd) {
		return
	}
	mut backend := VulkanBackend{}
	backend.init_headless('libvulkan.so.1') or {
		// Gracefully skip on headless CI runners without a working Vulkan ICD.
		return
	}
	defer {
		backend.deinit()
	}
	info := backend.info()
	assert info.device_name.len > 0

	rgba := backend.render_clear_rgba(16, 16, [f32(17) / 255.0, f32(34) / 255.0, f32(51) / 255.0,
		1.0]!)!
	assert rgba.len == 16 * 16 * 4
	assert math.abs(int(rgba[0]) - 17) <= 2
	assert math.abs(int(rgba[1]) - 34) <= 2
	assert math.abs(int(rgba[2]) - 51) <= 2
	assert rgba[3] == 255

	reclaimed := backend.reclaim_idle_memory()
	assert reclaimed > 0
}
