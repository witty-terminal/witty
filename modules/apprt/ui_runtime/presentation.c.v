module ui_runtime

$if (linux || windows) && !vinix ? {
	import apprt
	import renderer
	import sokol.gfx
	import stbi
	import ui

	$if !renderer_software ? {
		import opengl
	}

	struct PanePresentation {
	mut:
		sw_image     gfx.Image
		sw_width     u32
		sw_height    u32
		sw_uploaded  bool
		sw_frame_gen u64
	}

	fn (mut tab Tab) release_presentation() {
		mut iterator := tab.tree.iterator()
		for {
			entry := iterator.next() or { break }
			if isnil(entry.view) {
				continue
			}
			mut pane := unsafe { entry.view }
			pane.clear_presentation()
			if !isnil(pane.surface) {
				pane.surface.renderer.trim_hidden_gpu_resources()
			}
		}
	}

	fn (mut pane Pane) clear_presentation() {
		if isnil(pane) {
			return
		}
		ui.clear_surface_image(pane.element_id())
		if pane.presentation.sw_image.id != 0 {
			if gfx.is_valid() {
				gfx.destroy_image(pane.presentation.sw_image)
			}
			pane.presentation.sw_image = gfx.Image{}
		}
		pane.presentation.sw_width = 0
		pane.presentation.sw_height = 0
		pane.presentation.sw_uploaded = false
		pane.presentation.sw_frame_gen = 0
	}

	fn (mut pane Pane) destroy_presentation() {
		pane.clear_presentation()
	}

	fn initial_window_scale() f64 {
		raw := ui.scale()
		$if linux {
			if ui.is_wayland() {
				return if raw > 0 && raw == raw { raw } else { 1.0 }
			}
			x11_scale := linux_x11_scale()
			if raw <= 0 || raw != raw {
				return x11_scale
			}
			if raw == 1.0 && x11_scale != 1.0 && x11_scale > 0 {
				return x11_scale
			}
		}
		return if raw > 0 && raw == raw { raw } else { 1.0 }
	}

	fn quit_window() { ui.quit() }

	fn (mut pane Pane) enable_presentation() {
		$if renderer_software ? {
			pane.surface.renderer.enable_software_fallback()
		} $else {
			if (g_app != unsafe { nil } && g_app.software_fallback) || pane.surface.renderer.is_software() {
				pane.surface.renderer.enable_software_fallback()
				return
			}
			pane.surface.renderer.api.texture_output = true
		}
	}

	fn prepare_draw_for_pane(pane &Pane, size apprt.SurfaceSize) ! {
		if pane.surface.renderer.is_software() {
			return
		}
		$if !renderer_software ? {
			opengl.viewport(0, 0, int(size.width), int(size.height))!
		}
	}

	fn restore_ui_state() {
		$if renderer_software ? {
			if gfx.is_valid() {
				gfx.reset_state_cache()
			}
		} $else $if linux {
			if g_app != unsafe { nil } && g_app.software_fallback {
				if gfx.is_valid() {
					gfx.reset_state_cache()
				}
				return
			}
			renderer.restore_ui_opengl_state()
		} $else {
			if gfx.is_valid() {
				gfx.reset_state_cache()
			}
		}
	}

	fn (mut pane Pane) present_software(force bool) !bool {
		size := pane.host.size
		if size.width == 0 || size.height == 0 {
			return false
		}
		_, cur_w, cur_h, cur_has_frame, cur_gen := pane.surface.renderer.software_framebuffer_state()
		needs_initial := !pane.presentation.sw_uploaded
			|| !cur_has_frame
			|| cur_w != size.width
			|| cur_h != size.height
			|| pane.presentation.sw_width != size.width
			|| pane.presentation.sw_height != size.height
		if force || needs_initial || cur_gen == pane.presentation.sw_frame_gen {
			_ = pane.surface.renderer.draw_software_framebuffer(size.width, size.height,
				force || needs_initial)
		}
		rgba, w, h, has_frame, frame_gen := pane.surface.renderer.software_framebuffer_state()
		if !has_frame || w == 0 || h == 0 || rgba.len < int(w) * int(h) * 4 {
			return false
		}
		if !gfx.is_valid() {
			return false
		}
		if pane.presentation.sw_image.id == 0 || pane.presentation.sw_width != w
			|| pane.presentation.sw_height != h {
			if pane.presentation.sw_image.id != 0 {
				ui.clear_surface_image(pane.element_id())
				gfx.destroy_image(pane.presentation.sw_image)
			}
			mut desc := gfx.ImageDesc{
				type:         ._2d
				width:        int(w)
				height:       int(h)
				num_mipmaps:  1
				pixel_format: .rgba8
				usage:        .dynamic
			}
			pane.presentation.sw_image = gfx.make_image(&desc)
			pane.presentation.sw_width = w
			pane.presentation.sw_height = h
			pane.presentation.sw_uploaded = false
			pane.presentation.sw_frame_gen = 0
		}
		if !pane.presentation.sw_uploaded || pane.presentation.sw_frame_gen != frame_gen {
			mut img_data := gfx.ImageData{}
			img_data.subimage[0][0] = gfx.Range{
				ptr:  unsafe { &rgba[0] }
				size: uint(w) * uint(h) * 4
			}
			gfx.update_image(pane.presentation.sw_image, &img_data)
			pane.presentation.sw_uploaded = true
			pane.presentation.sw_frame_gen = frame_gen
		}
		ui.set_surface_image(pane.element_id(), pane.presentation.sw_image.id, int(w), int(h))
		return true
	}

	fn (mut pane Pane) present() !bool {
		if pane.surface.renderer.is_software() {
			force := g_app != unsafe { nil } && g_app.screenshot != ''
			return pane.present_software(force)
		}
		$if !renderer_software ? {
			target := pane.surface.renderer.api.texture_target or { return false }
			ui.set_gl_surface_texture(pane.element_id(), target.texture, int(target.width), int(target.height))
			return true
		}
		return false
	}

	fn (mut pane Pane) capture(path string) ! {
		image := pane.surface.renderer.screenshot_frame()!
		stbi.stbi_write_png(path, image.width, image.height, 4, image.rgba.data, image.width * 4)!
	}
}
