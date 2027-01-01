module renderer

// Optional runtime-loaded Vulkan GPU backend (Linux/BSD) with explicit
// fallback chain: Vulkan (opt-in via WITTY_RENDERER=vulkan) -> OpenGL 4.3 ->
// wl_shm software. Zero hard link-time or DT_NEEDED dependency on libvulkan.

pub const spirv_magic_number = u32(0x0723_0203)
pub const vk_success = i32(0)
pub const vk_suboptimal_khr = i32(1000001003)
pub const vk_error_out_of_date_khr = i32(-1000001004)
pub const vk_error_surface_lost_khr = i32(-1000000000)

// RuntimeRendererKind names the runtime-selected backend in the fallback chain.
pub enum RuntimeRendererKind as u8 {
	vulkan
	opengl
	software
}

// VulkanPipelineKind enumerates the native SPIR-V rendering pipelines.
pub enum VulkanPipelineKind as u8 {
	cell_bg
	glyph_atlas
	decoration
	cursor
	image
	shadertoy
}

// SwapchainAction classifies VkAcquireNextImageKHR / vkQueuePresentKHR results.
pub enum SwapchainAction as u8 {
	ok
	present_suboptimal
	recreate
}

// VulkanShaderStage identifies a native SPIR-V shader stage.
pub enum VulkanShaderStage as u8 {
	vertex
	fragment
}

// VulkanPipelineSpec describes descriptor and blending metadata for one pipeline.
pub struct VulkanPipelineSpec {
pub:
	kind          VulkanPipelineKind
	entry_vertex  string
	entry_frag    string
	srgb_blending bool
	uses_uniforms bool
	uses_sampler  bool
}

// vulkan_pipeline_specs returns the complete set of core Vulkan pipeline specs.
pub fn vulkan_pipeline_specs() []VulkanPipelineSpec {
	return [
		VulkanPipelineSpec{
			kind:          .cell_bg
			entry_vertex:  'main'
			entry_frag:    'main'
			srgb_blending: true
			uses_uniforms: true
		},
		VulkanPipelineSpec{
			kind:          .glyph_atlas
			entry_vertex:  'main'
			entry_frag:    'main'
			srgb_blending: true
			uses_uniforms: true
			uses_sampler:  true
		},
		VulkanPipelineSpec{
			kind:          .decoration
			entry_vertex:  'main'
			entry_frag:    'main'
			srgb_blending: true
			uses_uniforms: true
		},
		VulkanPipelineSpec{
			kind:          .cursor
			entry_vertex:  'main'
			entry_frag:    'main'
			srgb_blending: true
			uses_uniforms: true
		},
		VulkanPipelineSpec{
			kind:          .image
			entry_vertex:  'main'
			entry_frag:    'main'
			srgb_blending: true
			uses_uniforms: true
			uses_sampler:  true
		},
		VulkanPipelineSpec{
			kind:          .shadertoy
			entry_vertex:  'main'
			entry_frag:    'main'
			srgb_blending: false
			uses_uniforms: true
			uses_sampler:  true
		},
	]
}

// resolve_runtime_renderer implements the explicit fallback chain:
//   - "software": always wl_shm / CPU software
//   - "opengl":   OpenGL 4.3 if available, else software
//   - "vulkan":   Vulkan (opt-in) if available, else OpenGL 4.3, else software
//   - "" / "auto": OpenGL 4.3 if available, else software (keeps default stable)
pub fn resolve_runtime_renderer(env_value string, vulkan_probe_ok bool, opengl_probe_ok bool) RuntimeRendererKind {
	req := env_value.trim_space().to_lower()
	return match req {
		'software' {
			.software
		}
		'opengl' {
			if opengl_probe_ok { .opengl } else { .software }
		}
		'vulkan' {
			if vulkan_probe_ok {
				.vulkan
			} else if opengl_probe_ok {
				.opengl
			} else {
				.software
			}
		}
		else {
			if opengl_probe_ok { .opengl } else { .software }
		}
	}
}

// classify_swapchain_result maps a VkResult to a swapchain action.
pub fn classify_swapchain_result(vk_result i32) SwapchainAction {
	if vk_result == vk_success {
		return .ok
	}
	if vk_result == vk_suboptimal_khr {
		return .present_suboptimal
	}
	return .recreate
}

// validate_spirv_binary verifies SPIR-V binary magic, alignment, and header size.
pub fn validate_spirv_binary(bytes []u8) ! {
	if bytes.len < 20 {
		return error('SPIR-V binary too short: ${bytes.len} bytes')
	}
	if bytes.len % 4 != 0 {
		return error('SPIR-V binary length must be 4-byte aligned: ${bytes.len}')
	}
	magic := u32(bytes[0]) | (u32(bytes[1]) << 8) | (u32(bytes[2]) << 16) | (u32(bytes[3]) << 24)
	if magic != spirv_magic_number {
		return error('invalid SPIR-V magic header: 0x${magic:08x}')
	}
}

// VulkanUniformBlock is the std140-aligned Vulkan uniform buffer matching
// renderer.Uniforms without modifying GLUniforms or MetalUniforms layouts.
@[packed]
pub struct VulkanUniformBlock {
pub:
	projection_matrix [16]f32
	cell_size         [2]f32
	screen_size       [2]f32
	grid_padding      [4]f32
	grid_size         [2]u32
	cursor_pos        [2]u32
	bg_color          [4]f32
	cursor_color      [4]f32
	min_contrast      f32
	flags             u32
	padding_extend    u32
	reserved          u32
}

// vulkan_uniform_block_from_renderer packs Renderer uniforms into std140 order.
pub fn vulkan_uniform_block_from_renderer(u &Uniforms) VulkanUniformBlock {
	mut flags := u32(0)
	if u.bools.use_display_p3 {
		flags |= 1 << 0
	}
	if u.bools.use_linear_blending {
		flags |= 1 << 1
	}
	if u.bools.use_linear_correction {
		flags |= 1 << 2
	}
	if u.bools.cursor_wide {
		flags |= 1 << 3
	}
	pe := u32(u.padding_extend.left) | (u32(u.padding_extend.right) << 1)
		| (u32(u.padding_extend.up) << 2) | (u32(u.padding_extend.down) << 3)
	return VulkanUniformBlock{
		projection_matrix: u.projection_matrix
		cell_size:         u.cell_size
		screen_size:       u.screen_size
		grid_padding:      u.grid_padding
		grid_size:         [u32(u.grid_size[0]), u32(u.grid_size[1])]!
		cursor_pos:        [u32(u.cursor_pos[0]), u32(u.cursor_pos[1])]!
		bg_color:          [
			f32(u.bg_color[0]) / 255.0,
			f32(u.bg_color[1]) / 255.0,
			f32(u.bg_color[2]) / 255.0,
			f32(u.bg_color[3]) / 255.0,
		]!
		cursor_color:      [
			f32(u.cursor_color[0]) / 255.0,
			f32(u.cursor_color[1]) / 255.0,
			f32(u.cursor_color[2]) / 255.0,
			f32(u.cursor_color[3]) / 255.0,
		]!
		min_contrast:      u.min_contrast
		flags:             flags
		padding_extend:    pe
	}
}

// VulkanSwapchainState tracks swapchain extent, resize, and out-of-date recovery.
pub struct VulkanSwapchainState {
pub mut:
	width             u32
	height            u32
	generation        u64
	needs_recreate    bool
	suboptimal_frames u64
	recreate_count    u64
}

pub fn (mut s VulkanSwapchainState) on_resize(width u32, height u32) {
	if width != s.width || height != s.height {
		s.width = width
		s.height = height
		s.needs_recreate = true
	}
}

pub fn (mut s VulkanSwapchainState) on_acquire_result(vk_result i32) SwapchainAction {
	action := classify_swapchain_result(vk_result)
	match action {
		.ok {}
		.present_suboptimal {
			s.suboptimal_frames++
			s.needs_recreate = true
		}
		.recreate {
			s.needs_recreate = true
		}
	}
	return action
}

pub fn (mut s VulkanSwapchainState) on_present_result(vk_result i32) SwapchainAction {
	return s.on_acquire_result(vk_result)
}

pub fn (mut s VulkanSwapchainState) mark_recreated(width u32, height u32) {
	s.width = width
	s.height = height
	s.generation++
	s.recreate_count++
	s.needs_recreate = false
}

// VulkanStagingPool tracks staging buffer allocations and explicit idle reclamation.
pub struct VulkanStagingPool {
pub mut:
	active_bytes    u64
	high_water      u64
	reclaimed_total u64
	alloc_count     u64
	reclaim_count   u64
}

pub fn (mut p VulkanStagingPool) record_alloc(bytes u64) {
	p.active_bytes += bytes
	if p.active_bytes > p.high_water {
		p.high_water = p.active_bytes
	}
	p.alloc_count++
}

pub fn (mut p VulkanStagingPool) reclaim_idle() u64 {
	freed := p.active_bytes
	p.active_bytes = 0
	p.reclaimed_total += freed
	p.reclaim_count++
	return freed
}

// VulkanBackendInfo summarizes the selected Vulkan device.
pub struct VulkanBackendInfo {
pub:
	device_name     string
	api_version     u32
	vendor_id       u32
	device_id       u32
	device_type     u32
	allocated_bytes u64
	reclaimed_bytes u64
}

$if (linux || freebsd) && !android && !wasm32 && !vinix ? {
	#include "@VMODROOT/modules/renderer/vulkan_dlopen.h"

	@[typedef]
	struct C.WittyVkContext {
	mut:
		loaded          bool
		initialized     bool
		api_version     u32
		vendor_id       u32
		device_id       u32
		device_type     u32
		device_name     [256]char
		allocated_bytes u64
		reclaimed_bytes u64
		error           [256]char
	}

	fn C.witty_vk_context_init_headless(ctx &C.WittyVkContext, lib_path &char) bool
	fn C.witty_vk_context_deinit(ctx &C.WittyVkContext)
	fn C.witty_vk_reclaim_idle_memory(ctx &C.WittyVkContext) u64
	fn C.witty_vk_offscreen_render_clear(ctx &C.WittyVkContext, width u32, height u32, r f32, g f32, b f32, a f32, out_rgba &u8, out_bytes uint) bool
	fn C.witty_vk_create_shader_module(ctx &C.WittyVkContext, spirv_bytes &u8, spirv_len uint, out_module &u64) bool

	pub struct VulkanBackend {
	mut:
		ctx C.WittyVkContext
	pub mut:
		initialized bool
		swapchain   VulkanSwapchainState
		staging     VulkanStagingPool
	}

	pub fn (mut v VulkanBackend) init_headless(lib_path string) ! {
		path_c := if lib_path.len > 0 { &char(lib_path.str) } else { unsafe { nil } }
		if !C.witty_vk_context_init_headless(&v.ctx, path_c) {
			msg := unsafe { cstring_to_vstring(&v.ctx.error[0]) }.clone()
			return error(msg)
		}
		v.initialized = true
	}

	pub fn (v &VulkanBackend) info() VulkanBackendInfo {
		return VulkanBackendInfo{
			device_name:     if v.initialized {
				unsafe { cstring_to_vstring(&v.ctx.device_name[0]) }.clone()
			} else {
				''
			}
			api_version:     v.ctx.api_version
			vendor_id:       v.ctx.vendor_id
			device_id:       v.ctx.device_id
			device_type:     v.ctx.device_type
			allocated_bytes: v.ctx.allocated_bytes
			reclaimed_bytes: v.ctx.reclaimed_bytes
		}
	}

	pub fn (mut v VulkanBackend) render_clear_rgba(width u32, height u32, bg [4]f32) ![]u8 {
		if !v.initialized {
			return error('vulkan backend not initialized')
		}
		needed := int(width) * int(height) * 4
		mut out := []u8{len: needed}
		if !C.witty_vk_offscreen_render_clear(&v.ctx, width, height, bg[0], bg[1], bg[2], bg[3],
			out.data, uint(needed))
		{
			msg := unsafe { cstring_to_vstring(&v.ctx.error[0]) }.clone()
			return error(msg)
		}
		return out
	}

	pub fn (mut v VulkanBackend) create_shader_module(spirv []u8) !u64 {
		validate_spirv_binary(spirv)!
		if !v.initialized {
			return error('vulkan backend not initialized')
		}
		mut mod := u64(0)
		if !C.witty_vk_create_shader_module(&v.ctx, spirv.data, uint(spirv.len), &mod) {
			msg := unsafe { cstring_to_vstring(&v.ctx.error[0]) }.clone()
			return error(msg)
		}
		return mod
	}

	pub fn (mut v VulkanBackend) reclaim_idle_memory() u64 {
		freed_pool := v.staging.reclaim_idle()
		if !v.initialized {
			return freed_pool
		}
		return freed_pool + C.witty_vk_reclaim_idle_memory(&v.ctx)
	}

	pub fn (mut v VulkanBackend) deinit() {
		if v.initialized {
			C.witty_vk_context_deinit(&v.ctx)
			v.initialized = false
		}
		_ = v.staging.reclaim_idle()
	}

	// probe_vulkan_runtime checks whether libvulkan.so.1 can initialize a device.
	pub fn probe_vulkan_runtime(lib_path string) bool {
		mut backend := VulkanBackend{}
		backend.init_headless(lib_path) or { return false }
		backend.deinit()
		return true
	}
} $else {
	pub struct VulkanBackend {
	pub mut:
		initialized bool
		swapchain   VulkanSwapchainState
		staging     VulkanStagingPool
	}

	pub fn (mut v VulkanBackend) init_headless(_ string) ! {
		return error('vulkan backend is only enabled on Linux/BSD')
	}

	pub fn (v &VulkanBackend) info() VulkanBackendInfo {
		return VulkanBackendInfo{}
	}

	pub fn (mut v VulkanBackend) render_clear_rgba(_ u32, _ u32, _ [4]f32) ![]u8 {
		return error('vulkan backend is only enabled on Linux/BSD')
	}

	pub fn (mut v VulkanBackend) create_shader_module(_ []u8) !u64 {
		return error('vulkan backend is only enabled on Linux/BSD')
	}

	pub fn (mut v VulkanBackend) reclaim_idle_memory() u64 {
		return v.staging.reclaim_idle()
	}

	pub fn (mut v VulkanBackend) deinit() {
		v.initialized = false
		_ = v.staging.reclaim_idle()
	}

	pub fn probe_vulkan_runtime(_ string) bool {
		return false
	}
}
