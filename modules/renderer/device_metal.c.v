module renderer

$if renderer_metal ?|| ( ( macos || ios ) && !renderer_opengl ?) {
	import log
	import macos_bridge as macos

	#include "@VMODROOT/modules/renderer/metal_device.h"

	struct C.witty_metal_builtin_pipelines {
	mut:
		ready     bool
		bg_color  voidptr
		cell_bg   voidptr
		cell_text voidptr
		image     voidptr
		bg_image  voidptr
	}

	struct C.witty_metal_shared_device_state {
	mut:
		device               voidptr
		queue                voidptr
		library              voidptr
		pipelines_bgra8      C.witty_metal_builtin_pipelines
		pipelines_bgra8_srgb C.witty_metal_builtin_pipelines
		surface_count        i32
		library_loads        i32
		pipeline_builds      i32
		warmup_started       bool
	}

	fn C.witty_metal_device_lock()
	fn C.witty_metal_device_unlock()
	fn C.witty_metal_device_state() &C.witty_metal_shared_device_state

	pub struct MetalDeviceStats {
	pub:
		has_device      bool
		has_queue       bool
		has_library     bool
		surface_count   int
		library_loads   int
		pipeline_builds int
		warmup_started  bool
	}

	struct MetalBuiltinPipelines {
		bg_color  MetalPipeline
		cell_bg   MetalPipeline
		cell_text MetalPipeline
		image     MetalPipeline
		bg_image  MetalPipeline
	}

	fn shared_metal_device_ptr() voidptr {
		C.witty_metal_device_lock()
		defer { C.witty_metal_device_unlock() }
		state := C.witty_metal_device_state()
		return state.device
	}

	fn shared_metal_device_ensure_locked() !voidptr {
		mut state := C.witty_metal_device_state()
		if state.device == unsafe { nil } {
			device := macos.metal_system_default_device()
			if device == unsafe { nil } {
				return error('Metal not available')
			}
			state.device = device
		}
		return state.device
	}

	fn shared_metal_queue_ensure_locked() !voidptr {
		mut state := C.witty_metal_device_state()
		device := shared_metal_device_ensure_locked()!
		if state.queue == unsafe { nil } {
			queue := macos.metal_new_command_queue(device)
			if queue == unsafe { nil } {
				return error('Metal command queue unavailable')
			}
			state.queue = queue
		}
		return state.queue
	}

	fn shared_metal_library_ensure_locked() !voidptr {
		mut state := C.witty_metal_device_state()
		device := shared_metal_device_ensure_locked()!
		if state.library == unsafe { nil } {
			library := load_builtin_metal_library(device)!
			state.library = library
			state.library_loads++
		}
		return state.library
	}

	fn shared_metal_pipelines_from_c(cached C.witty_metal_builtin_pipelines) MetalBuiltinPipelines {
		return MetalBuiltinPipelines{
			bg_color:  MetalPipeline{
				handle:        cached.bg_color
				shared_handle: true
			}
			cell_bg:   MetalPipeline{
				handle:        cached.cell_bg
				shared_handle: true
			}
			cell_text: MetalPipeline{
				handle:        cached.cell_text
				shared_handle: true
			}
			image:     MetalPipeline{
				handle:        cached.image
				shared_handle: true
			}
			bg_image:  MetalPipeline{
				handle:        cached.bg_image
				shared_handle: true
			}
		}
	}

	fn shared_metal_pipelines_to_c(built MetalBuiltinPipelines) C.witty_metal_builtin_pipelines {
		return C.witty_metal_builtin_pipelines{
			ready:     true
			bg_color:  built.bg_color.handle
			cell_bg:   built.cell_bg.handle
			cell_text: built.cell_text.handle
			image:     built.image.handle
			bg_image:  built.bg_image.handle
		}
	}

	fn shared_metal_builtin_pipelines_ensure_locked(pixel_format MetalPixelFormat) !(voidptr, MetalBuiltinPipelines) {
		mut state := C.witty_metal_device_state()
		library := shared_metal_library_ensure_locked()!
		device := state.device
		if pixel_format == .bgra8unorm {
			if state.pipelines_bgra8.ready {
				return library, shared_metal_pipelines_from_c(state.pipelines_bgra8)
			}
			built := compile_builtin_metal_pipelines(device, library, pixel_format)!
			state.pipelines_bgra8 = shared_metal_pipelines_to_c(built)
			state.pipeline_builds++
			return library, shared_metal_pipelines_from_c(state.pipelines_bgra8)
		}
		if pixel_format == .bgra8unorm_srgb {
			if state.pipelines_bgra8_srgb.ready {
				return library, shared_metal_pipelines_from_c(state.pipelines_bgra8_srgb)
			}
			built := compile_builtin_metal_pipelines(device, library, pixel_format)!
			state.pipelines_bgra8_srgb = shared_metal_pipelines_to_c(built)
			state.pipeline_builds++
			return library, shared_metal_pipelines_from_c(state.pipelines_bgra8_srgb)
		}
		return error('Unsupported shared Metal pixel format: ${pixel_format}')
	}

	// shared_metal_device_acquire returns the process-wide MTLDevice and
	// optional shared MTLCommandQueue, incrementing the active surface count.
	pub fn shared_metal_device_acquire(need_queue bool) !(voidptr, voidptr) {
		C.witty_metal_device_lock()
		defer { C.witty_metal_device_unlock() }
		mut state := C.witty_metal_device_state()
		device := shared_metal_device_ensure_locked()!
		queue := if need_queue {
			shared_metal_queue_ensure_locked()!
		} else {
			voidptr(unsafe { nil })
		}
		state.surface_count++
		return device, queue
	}

	// shared_metal_device_release decrements the active surface count while
	// keeping the shared device, library, and built-in pipelines warm.
	pub fn shared_metal_device_release() {
		C.witty_metal_device_lock()
		defer { C.witty_metal_device_unlock() }
		mut state := C.witty_metal_device_state()
		if state.surface_count > 0 {
			state.surface_count--
		}
	}

	// shared_metal_library_acquire returns the cached built-in MTLLibrary for
	// the shared device.
	pub fn shared_metal_library_acquire() !voidptr {
		C.witty_metal_device_lock()
		defer { C.witty_metal_device_unlock() }
		return shared_metal_library_ensure_locked()
	}

	// shared_metal_builtin_pipelines returns the cached built-in library and
	// render pipelines for the shared device and pixel format.
	fn shared_metal_builtin_pipelines(pixel_format MetalPixelFormat) !(voidptr, MetalBuiltinPipelines) {
		C.witty_metal_device_lock()
		defer { C.witty_metal_device_unlock() }
		return shared_metal_builtin_pipelines_ensure_locked(pixel_format)
	}

	// warmup_metal_device eagerly initializes the shared MTLDevice, command
	// queue, and (when built with compiled_metallib) the shader library and
	// built-in pipelines. Safe to call multiple times or concurrently.
	pub fn warmup_metal_device() {
		mut pool := macos.AutoreleasePool.init()
		defer { pool.deinit() }
		C.witty_metal_device_lock()
		defer { C.witty_metal_device_unlock() }
		_ = shared_metal_queue_ensure_locked() or {
			log.debug('Metal device warmup skipped: ${err}')
			return
		}
		$if compiled_metallib ? {
			_ = shared_metal_builtin_pipelines_ensure_locked(.bgra8unorm) or {
				log.debug('Metal bgra8unorm pipeline warmup skipped: ${err}')
				return
			}
			_ = shared_metal_builtin_pipelines_ensure_locked(.bgra8unorm_srgb) or {
				log.debug('Metal bgra8unorm_srgb pipeline warmup skipped: ${err}')
				return
			}
		}
	}

	// warmup_metal_device_async starts background Metal device and pipeline
	// warmup once per process so first-surface initialization hits the cache.
	pub fn warmup_metal_device_async() {
		C.witty_metal_device_lock()
		mut state := C.witty_metal_device_state()
		if state.warmup_started {
			C.witty_metal_device_unlock()
			return
		}
		state.warmup_started = true
		C.witty_metal_device_unlock()
		spawn warmup_metal_device()
	}

	pub fn shared_metal_device_stats() MetalDeviceStats {
		C.witty_metal_device_lock()
		defer { C.witty_metal_device_unlock() }
		state := C.witty_metal_device_state()
		return MetalDeviceStats{
			has_device:      state.device != unsafe { nil }
			has_queue:       state.queue != unsafe { nil }
			has_library:     state.library != unsafe { nil }
			surface_count:   int(state.surface_count)
			library_loads:   int(state.library_loads)
			pipeline_builds: int(state.pipeline_builds)
			warmup_started:  state.warmup_started
		}
	}
}
