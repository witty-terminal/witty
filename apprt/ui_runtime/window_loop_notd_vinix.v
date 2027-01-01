module ui_runtime

import apprt
import configpkg
import gg
import log
import os
import renderer
import sokol.sapp
import terminal
import time
import ui

pub fn effective_window_app_id(config &configpkg.Config) string {
	return config.class or { default_window_class() }
}

pub fn effective_x11_instance_name(config &configpkg.Config) string {
	return config.x11_instance_name or { 'witty' }
}

pub fn effective_window_title(config &configpkg.Config) string {
	if title := config.title {
		if title.len > 0 {
			return title
		}
	}
	return 'Witty'
}

pub fn effective_window_alpha(config &configpkg.Config) bool {
	return config.background_opacity < 1.0
}

fn run_window(mut app App) {
	check_display_available() or {
		app.failure = err
		return
	}
	config := app.runtime.config
	path := app.screenshot
	app_id := effective_window_app_id(&config)
	instance_name := effective_x11_instance_name(&config)
	$if linux {
		os.setenv('SAPP_APP_ID', app_id, false)
		os.setenv('RESOURCE_NAME', instance_name, false)
	}
	mut width, mut height := 800, 600
	$if windows || linux {
		if path == '' && !config.fullscreen {
			if config.window_width > 0 && config.window_height > 0 {
				if !isnil(app.preinit_pane) {
					if size := app.preinit_pane.surface.preinit_window_size() {
						width, height = int(size.width), int(size.height)
					}
				} else if size := app.core.initial_window_size(&config) {
					width, height = int(size.width), int(size.height)
				} else {
					log.warn('Unable to calculate initial window size: ${err}')
				}
			}
			saved := if apprt.should_restore_window_state(config.window_save_state, false) {
				apprt.load_window_state()
			} else {
				apprt.SavedWindowState{}
			}
			geom := apprt.resolve_startup_geometry(&config, saved, u32(width), u32(height), true,
				false)
			if geom.from_saved {
				width, height = int(geom.width), int(geom.height)
			}
			if geom.has_position {
				app.pending_window_x = geom.x
				app.pending_window_y = geom.y
				app.pending_window_pos = true
			}
			if geom.maximized {
				app.pending_maximize = true
			}
		}
	}
	ui.on_window_ready(window_ready)
	ui.on_window_cleanup(window_cleanup)
	ui.set_window_event_filter(window_event)
	ui.on_ime(on_ime_event)
	ui.set_gl_surface_renderer(render_pane)
	$if macos {
		ui.set_window_surface_renderer(render_window_pane)
	}
	mut window_opts := ui.WindowOptions{
		title:                effective_window_title(&config)
		width:                width
		height:               height
		sample_count:         1
		background:           true
		gl:                   $if macos || renderer_software ? { sapp.GlDesc{} } $else {
			sapp.GlDesc{
				major_version: renderer.opengl_min_version_major
				minor_version: renderer.opengl_min_version_minor
			}
		}
		fullscreen:           path == '' && config.fullscreen
		borderless:           path != '' || config.window_decoration == .none_
		macos_hidden_window:  $if macos { path != '' } $else { false }
		defer_font_init:      true
		render_root_surfaces: $if macos { true } $else { false }
	}
	want_alpha := effective_window_alpha(&config)
	$for field in ui.WindowOptions.fields {
		$if field.name == 'alpha' {
			window_opts = ui.WindowOptions{
				...window_opts
				alpha: want_alpha
			}
		}
		$if field.name == 'app_id' {
			window_opts = ui.WindowOptions{
				...window_opts
				app_id: app_id
			}
		}
	}
	ui.run_window_with_options(window_opts, build_screen, handle_control)
}

fn detect_runtime_renderer_fallback(mut app App) {
	$if (linux || windows) && !vinix ? {
		$if renderer_software ? {
			app.software_fallback = true
		} $else {
			if os.getenv('WITTY_RENDERER') == 'software' {
				app.software_fallback = true
				return
			}
			gl_major := C.sapp_gl_get_major_version()
			gl_minor := C.sapp_gl_get_minor_version()
			if gl_major > 0
				&& (gl_major * 10 + gl_minor) < (renderer.opengl_min_version_major * 10 + renderer.opengl_min_version_minor) {
				log.warn('OpenGL ${gl_major}.${gl_minor} context below 3.3; enabling software fallback')
				app.software_fallback = true
				return
			}
			renderer.negotiate_opengl_context(unsafe { nil }) or {
				log.warn('OpenGL 3.3+ context negotiation failed (${err}); enabling software fallback')
				app.software_fallback = true
			}
		}
	}
	_ = app
}

fn set_window_title(title string) {
	if sapp.isvalid() {
		gg.set_window_title(title)
	}
}

fn toggle_fullscreen() bool {
	if !sapp.isvalid() {
		return false
	}
	sapp.toggle_fullscreen()
	return true
}

fn (mut pane Pane) set_mouse_shape(shape terminal.MouseShape) {
	pane.cursor.shape = match shape {
		.text, .vertical_text { .ibeam }
		.pointer { .pointing_hand }
		.crosshair, .cell { .crosshair }
		.ew_resize, .col_resize, .e_resize, .w_resize { .resize_ew }
		.ns_resize, .row_resize, .n_resize, .s_resize { .resize_ns }
		.ne_resize, .sw_resize, .nesw_resize { .resize_nesw }
		.nw_resize, .se_resize, .nwse_resize { .resize_nwse }
		.no_drop, .not_allowed { .not_allowed }
		else { .arrow }
	}
}

fn set_mouse_visible(visible bool) {
	if sapp.isvalid() {
		sapp.show_mouse(visible)
	}
}

fn render_pane(id string, _ ui.Rect, scale f64, _ f64) {
	mut app := g_app
	if app.tabs.len == 0 { return }
	// Backends using the previous layout may still report the old tab's panes.
	mut pane := app.tabs[app.active_tab].pane_by_id(id.all_after('terminal-').int()) or { return }
	effective_scale := effective_render_scale(scale)
	app.draw(mut pane, effective_scale) or {
		app.failure = err
		quit_window()
	}
}

fn effective_render_scale(scale f64) f64 {
	s := sanitize_render_scale(scale)
	$if linux {
		if !ui.is_wayland() && s == 1.0 {
			x11_scale := linux_x11_scale()
			if x11_scale > 0 && x11_scale == x11_scale && x11_scale != 1.0 {
				return sanitize_render_scale(x11_scale)
			}
		}
	}
	return s
}

pub fn sanitize_render_scale(scale f64) f64 {
	if scale != scale || scale <= 0 {
		fallback := initial_window_scale()
		return if fallback > 0 && fallback == fallback { fallback } else { 1.0 }
	}
	if scale < 0.5 { return 0.5 }
	if scale > 8.0 { return 8.0 }
	return scale
}

fn (mut app App) draw(mut pane Pane, scale f64) ! {
	defer { restore_ui_state() }
	// Use the pane layout's current dimensions even if the callback reports
	// last frame's rectangle.
	size := if app.capture_size.width > 0 {
		app.capture_size
	} else {
		size_in_pixels(pane.frame, scale)
	}
	prepare_pane_size(mut pane, size, scale)!
	$if macos {
		prepare_draw(size)!
	} $else {
		prepare_draw_for_pane(pane, size)!
	}
	if app.screenshot != '' {
		pane.surface.draw()!
	} else {
		pane.surface.draw_coalesced()!
	}
	if pane.present()! {
		app.a11y.sync_pane(pane, i64(time.sys_mono_now()))
		if pane.has_preedit {
			app.sync_ime_cursor_rect()
		}
		if app.screenshot != '' && !app.capture_started {
			app.capture_started = true
			ui.after(app.screenshot_delay, mark_capture_due)
		}
		if app.capture_due {
			pane.capture(app.screenshot)!
			app.capture_complete = true
			quit_window()
		}
	}
}

struct PaneCursor {
mut:
	shape sapp.MouseCursor = .ibeam
}

fn pane_element(mut pane Pane, frame ui.Rect) ui.Element {
	return ui.opengl(pane.element_id(), frame)
}

fn default_arrow_cursor() PaneCursor { return PaneCursor{ shape: .arrow } }

fn update_mouse_cursor(cursor PaneCursor) {
	if sapp.isvalid() {
		sapp.set_mouse_cursor(cursor.shape)
	}
}
