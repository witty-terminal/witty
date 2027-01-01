module agent

import apprt
import configpkg
import font
import os
import renderer
import security
import stbi
import sync
import terminal
import time

// render_terminal_png renders a single offscreen software frame of term using
// Witty's shared CPU rasterizer and writes a PNG to output_path (or stdout if '-').
pub fn render_terminal_png(mut term terminal.Terminal, cfg &configpkg.Config, output_path string) ! {
	state := renderer.RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer {
		state.mutex.destroy()
	}
	render_state_screenshot_png(&state, cfg, output_path)!
}

// render_state_screenshot_png renders a single offscreen software frame from a
// RenderState without requiring X11, Wayland, OpenGL, or Fontconfig discovery.
pub fn render_state_screenshot_png(state &renderer.RenderState, cfg &configpkg.Config, output_path string) ! {
	if output_path.len == 0 || output_path.contains_u8(0) {
		return error('invalid screenshot output path')
	}
	$if (linux || windows) && !renderer_metal ? {
		if isnil(state.terminal_) {
			return error('terminal state is unavailable for screenshot')
		}
		state.mutex.lock()
		cols := u32(state.terminal_.cols)
		rows := u32(state.terminal_.rows)
		state.mutex.unlock()
		if cols == 0 || rows == 0 {
			return error('terminal dimensions must be non-zero for screenshot')
		}

		mut library := font.Library.init()!
		defer {
			library.deinit()
		}
		mut collection := font.Collection.init()
		pts := if cfg.font_size > 0 { cfg.font_size } else { f32(12) }
		collection.load_options = font.LoadOptions{
			library: library
			size:    font.DesiredSize{
				points: pts
				xdpi:   96
				ydpi:   96
			}
		}
		load_opts := collection.load_options or { return error('missing font load options') }
		collection.add(font.Face.init_mem(library, font.embedded_variable_bytes(), load_opts.face_options())!, font.AddOptions{
			style:           .regular
			fallback:        false
			size_adjustment: .none_
		})!
		mut grid := font.SharedGrid.init(font.CodepointResolver{
			collection: collection
		})!
		defer {
			grid.deinit()
		}

		cw := if grid.metrics.cell_width > 0 { grid.metrics.cell_width } else { u32(8) }
		ch := if grid.metrics.cell_height > 0 { grid.metrics.cell_height } else { u32(16) }
		sw := cw * cols
		sh := ch * rows

		prev_renderer_env := os.getenv_opt('WITTY_RENDERER')
		os.setenv('WITTY_RENDERER', 'software', true)
		defer {
			if prev := prev_renderer_env {
				os.setenv('WITTY_RENDERER', prev, true)
			} else {
				os.unsetenv('WITTY_RENDERER')
			}
		}

		mut derived := renderer.DerivedConfig.init(cfg)!
		mut render := renderer.Renderer.init(renderer.RendererOpts{
			content_scale: 1.0
			font_grid:     &grid
			config:        derived
			size:          renderer.Size{
				screen: renderer.ScreenSize{ width: sw, height: sh }
				cell:   renderer.CellSize{ width: cw, height: ch }
			}
		}) or {
			derived.deinit()
			return err
		}
		defer {
			render.deinit()
		}
		render.enable_software_fallback()
		render.update_frame(state, true)!
		_ = render.draw_software_framebuffer(sw, sh, true)
		rgba, w, h := render.software_framebuffer_rgba()
		if w == 0 || h == 0 || rgba.len < int(w) * int(h) * 4 {
			return error('software screenshot produced an empty framebuffer')
		}

		if output_path == '-' {
			priv_dir := apprt.ipc_socket_dir()
			security.ensure_ipc_dir(priv_dir)!
			tmp_path := os.join_path(priv_dir, 'witty-shot-${os.getpid()}-${u64(time.sys_mono_now())}.png')
			defer {
				os.rm(tmp_path) or {}
			}
			stbi.stbi_write_png(tmp_path, int(w), int(h), 4, rgba.data, int(w) * 4)!
			$if !windows {
				os.chmod(tmp_path, 0o600) or {}
			}
			bytes := os.read_bytes(tmp_path)!
			mut out := os.stdout()
			out.write(bytes)!
			out.flush()
			return
		}
		dir := os.dir(output_path)
		if dir.len > 0 && !os.exists(dir) {
			os.mkdir_all(dir)!
		}
		stbi.stbi_write_png(output_path, int(w), int(h), 4, rgba.data, int(w) * 4)!
	} $else {
		return error('offscreen software screenshot is only available on Linux/Windows')
	}
}
