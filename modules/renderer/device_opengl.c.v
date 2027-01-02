@[has_globals]
module renderer

$if !vinix ? && !renderer_software ? && (renderer_opengl ? || (!renderer_metal ? && !macos && !ios)) {
	import opengl

	struct SharedOpenGLDevice {
	mut:
		surface_count int
		has_caps      bool
		caps          opengl.GLCapabilities
		tier          opengl.GLShaderTier = .gl43
	}

	pub struct OpenGLDeviceStats {
	pub:
		surface_count int
		has_caps      bool
		tier          opengl.GLShaderTier
	}

	__global (
		shared_opengl_device SharedOpenGLDevice
	)

	fn shared_opengl_device_acquire() (opengl.GLCapabilities, opengl.GLShaderTier) {
		shared_opengl_device.surface_count++
		if shared_opengl_device.has_caps {
			return shared_opengl_device.caps, shared_opengl_device.tier
		}
		caps := opengl.capabilities()
		tier := opengl.select_shader_tier(caps)
		if caps.major > 0 {
			shared_opengl_device.caps = caps
			shared_opengl_device.tier = tier
			shared_opengl_device.has_caps = true
		}
		return caps, tier
	}

	fn shared_opengl_device_update_caps(caps opengl.GLCapabilities, tier opengl.GLShaderTier) {
		if caps.major > 0 {
			shared_opengl_device.caps = caps
			shared_opengl_device.tier = tier
			shared_opengl_device.has_caps = true
		} else if shared_opengl_device.surface_count <= 1 {
			shared_opengl_device.has_caps = false
		}
	}

	fn shared_opengl_device_release() {
		if shared_opengl_device.surface_count > 0 {
			shared_opengl_device.surface_count--
		}
		if shared_opengl_device.surface_count == 0 {
			shared_opengl_device.has_caps = false
			shared_opengl_device.caps = opengl.GLCapabilities{}
			shared_opengl_device.tier = .gl43
		}
	}

	pub fn shared_opengl_device_stats() OpenGLDeviceStats {
		return OpenGLDeviceStats{
			surface_count: shared_opengl_device.surface_count
			has_caps:      shared_opengl_device.has_caps
			tier:          shared_opengl_device.tier
		}
	}
}
