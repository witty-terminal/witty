module renderer

$if (linux || windows) && !vinix ? {
	import stbi
}

$if (linux || windows) && !vinix ? && !renderer_software ? {
	import opengl

	pub struct ScreenshotFrame {
	pub:
		width  int
		height int
		rgba   []u8
	}

	// screenshot_frame reads the completed target, including custom shader passes.
	// The caller must make the surface's GL context current.
	pub fn (mut r Renderer) screenshot_frame() !ScreenshotFrame {
		if r.software_fallback {
			return r.software_screenshot_frame()
		}
		r.draw_mutex.lock()
		defer { r.draw_mutex.unlock() }
		target := r.api.last_target or { return error('no completed terminal frame') }
		width, height := int(target.width), int(target.height)
		opengl.finish()
		pixels := opengl.Framebuffer{ id: target.fbo }.read_rgba8(u32(target.width),
			u32(target.height))!
		data := unsafe { &u8(pixels.data) }

		stride := width * 4
		row := []u8{len: stride}
		for y in 0 .. height / 2 {
			bottom := y * stride
			top := (height - y - 1) * stride
			unsafe {
				vmemcpy(row.data, data + bottom, stride)
				vmemcpy(data + bottom, data + top, stride)
				vmemcpy(data + top, row.data, stride)
			}
		}
		return ScreenshotFrame{ width: width, height: height, rgba: pixels }
	}
} $else $if (linux || windows) && renderer_software ? {
	pub struct ScreenshotFrame {
	pub:
		width  int
		height int
		rgba   []u8
	}

	pub fn (mut r Renderer) screenshot_frame() !ScreenshotFrame {
		return r.software_screenshot_frame()
	}
}

$if (linux || windows) && !vinix ? {
	// screenshot_png writes the latest rendered frame (software or OpenGL) to a PNG file.
	pub fn (mut r Renderer) screenshot_png(path string) ! {
		image := r.screenshot_frame()!
		stbi.stbi_write_png(path, image.width, image.height, 4, image.rgba.data, image.width * 4)!
	}

	// render_software_offscreen_rgba updates from `state` (if non-nil) and rasterizes
	// directly to RGBA8 using the CPU software renderer with zero X11/OpenGL/Xvfb.
	pub fn (mut r Renderer) render_software_offscreen_rgba(state &RenderState, width u32, height u32, cursor_blink_visible bool) !ScreenshotFrame {
		if width == 0 || height == 0 {
			return error('invalid software offscreen dimensions ${width}x${height}')
		}
		if !r.software_fallback {
			r.enable_software_fallback()
		}
		if r.size.screen.width != width || r.size.screen.height != height {
			mut next_size := r.size
			next_size.screen = ScreenSize{
				width:  width
				height: height
			}
			r.set_screen_size(next_size)
		}
		if state != unsafe { nil } {
			r.update_frame(state, cursor_blink_visible)!
		}
		return r.software_screenshot_frame()!
	}

	// render_software_offscreen_png renders `state` offscreen in software mode and
	// encodes the resulting RGBA framebuffer directly to `path` as a PNG image.
	pub fn (mut r Renderer) render_software_offscreen_png(state &RenderState, path string, width u32, height u32, cursor_blink_visible bool) ! {
		image := r.render_software_offscreen_rgba(state, width, height, cursor_blink_visible)!
		stbi.stbi_write_png(path, image.width, image.height, 4, image.rgba.data, image.width * 4)!
	}
}
