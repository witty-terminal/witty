module ui_runtime

import apprt
import configpkg
import core
import collections
import math
import terminal
import ui

@[heap]
struct Pane {
	id int
mut:
	surface      &core.Surface
	host         &apprt.RuntimeSurface
	surface_ref  &core.SurfaceRef = unsafe { nil }
	frame        ui.Rect
	title        string = 'Terminal'
	search       bool
	find_pending bool
	query        string
	matches      ?uint
	selected     ?uint
	readonly     bool
	inspector    bool
	progress     ?u8
	scrollbar    terminal.Scrollbar
	hover_url    string
	has_preedit  bool
	cursor       PaneCursor
	presentation PanePresentation
}

struct Tab {
	id int
mut:
	tree            collections.SplitTree[Pane]
	active          collections.Handle
	broadcast_input bool
}

fn (mut pane Pane) ref() &Pane { return pane }

fn (mut pane Pane) unref() {}

fn (pane &Pane) eql(other &Pane) bool { return pane.id == other.id }

fn (mut app App) alloc_pane(scale f32, size apprt.SurfaceSize, title ?string) &Pane {
	app.next_id++
	mut pane := &Pane{
		id:      app.next_id
		surface: &core.Surface{}
		host:    &apprt.RuntimeSurface{
			content_scale:         apprt.ContentScale{ x: scale, y: scale }
			size:                  size
			renderer_shares_gg:    $if macos { true } $else { false }
			close_fn:              close_surface
			set_clipboard_fn:      set_clipboard
			clipboard_request_fn:  clipboard_request
			supports_clipboard_fn: supports_clipboard
			startup_size_fn:       startup_size
		}
	}
	pane.host.user_data = pane
	pane.surface_ref = &core.SurfaceRef{ id: pane.id, core_surface: pane.surface, rt_app: app.runtime }
	if title_override := title {
		if title_override.len > 0 {
			pane.title = title_override
		}
	}
	return pane
}

fn (mut app App) precreate_initial_pane() ! {
	if !isnil(app.preinit_pane) {
		return
	}
	mut pane := app.alloc_pane(1.0, apprt.SurfaceSize{ width: 800, height: 600 }, none)
	app.initializing = pane
	defer { app.initializing = unsafe { nil } }
	pane.surface.init_io_with_options(&app.runtime.config, mut app.core, app.runtime, pane.host,
		core.SurfaceInitOptions{})!
	pane.host.size = apprt.SurfaceSize{
		width:  pane.surface.size.screen.width
		height: pane.surface.size.screen.height
	}
	app.preinit_pane = pane
}

fn (mut app App) cleanup_preinit_pane() {
	if isnil(app.preinit_pane) {
		return
	}
	mut pane := app.preinit_pane
	app.preinit_pane = unsafe { nil }
	pane.surface.deinit()
}

fn (mut app App) attach_initial_tab() ! {
	if isnil(app.preinit_pane) {
		app.new_tab(none)!
		return
	}
	defer { restore_ui_state() }
	mut pane := app.preinit_pane
	app.preinit_pane = unsafe { nil }
	mut attached := false
	defer {
		if !attached {
			pane.surface.deinit()
		}
	}
	app.initializing = pane
	defer { app.initializing = unsafe { nil } }
	scale := f32(initial_window_scale())
	frame := ui.bounds()
	config := app.runtime.config
	pane.host.content_scale = apprt.ContentScale{ x: scale, y: scale }
	use_layout_size := $if macos {
		app.tabs.len > 0 || config.window_width == 0 || config.window_height == 0
	} $else {
		true
	}
	pane.host.size = if use_layout_size {
		size_in_pixels(frame, f64(scale))
	} else {
		apprt.SurfaceSize{}
	}
	pane.surface.finish_renderer_init()!
	pane.enable_presentation()
	app.core.add_surface(pane.surface_ref)
	attached = true
	app.tabs << Tab{ id: pane.id, tree: collections.SplitTree.new[Pane](pane) }
	app.select_pane(app.tabs.len - 1, collections.handle_root)
}

fn (mut app App) create_pane(parent ?&Pane) !&Pane {
	return app.create_pane_with_options(parent, none, none, none)
}

fn (mut app App) create_pane_with_options(parent ?&Pane, working_directory ?string, command ?configpkg.Command, title ?string) !&Pane {
	defer { restore_ui_state() }
	scale := f32(initial_window_scale())
	frame := ui.bounds()
	mut config := app.runtime.config
	// A configured initial grid on macOS is sized from the runtime's
	// bootstrap viewport, like the embedded terminal.
	use_layout_size := $if macos {
		app.tabs.len > 0 || config.window_width == 0 || config.window_height == 0
	} $else {
		true
	}
	initial_host_size := if use_layout_size {
		size_in_pixels(frame, f64(scale))
	} else {
		apprt.SurfaceSize{}
	}
	mut pane := app.alloc_pane(scale, initial_host_size, title)
	// Actions during initialization can set the title before the pane is mounted.
	app.initializing = pane
	defer { app.initializing = unsafe { nil } }
	if wd := working_directory {
		config.working_directory = wd
	} else if old := parent {
		if pwd := old.surface.pwd() {
			config.working_directory = pwd
		}
	}
	pane.surface.init_with_options(&config, mut app.core, app.runtime, pane.host, core.SurfaceInitOptions{
		command: command
		title:   title
	})!
	pane.enable_presentation()
	app.core.add_surface(pane.surface_ref)
	return pane
}

fn startup_size(data voidptr, size apprt.InitialSize, minimum apprt.SizeLimit) ?apprt.SurfaceSize {
	mut app := g_app
	if app.tabs.len > 0 { return none }
	mut pane := unsafe { &Pane(data) }
	scale := pane.host.content_scale
	// The startup action supplies logical window dimensions and pixel minimums.
	requested := apprt.SurfaceSize{
		width:  u32(math.min(65535, math.max(math.round(f64(size.width) * scale.x), minimum.min_width)))
		height: u32(math.min(65535, math.max(math.round(f64(size.height) * scale.y), minimum.min_height)))
	}
	$if !macos {
		if app.screenshot != '' {
			app.capture_size = requested
			pane.host.size = requested
			return requested
		}
	}
	// On macOS the capture follows the live pane size, including later resizes.
	if !set_initial_window_size(requested.width, requested.height) { return none }
	pane.host.size = requested
	return requested
}

fn (mut app App) destroy_pane(mut pane Pane) {
	defer { restore_ui_state() }
	remove_agent_state(pane.id)
	pane.destroy_presentation()
	if !isnil(pane.surface_ref) {
		app.core.delete_surface(pane.surface_ref)
	}
	if !isnil(pane.surface) && pane.surface.renderer_os_thread != none {
		pane.surface.deinit()
	}
}

fn (pane &Pane) element_id() string { return 'terminal-${pane.id}' }

fn size_in_pixels(frame ui.Rect, scale f64) apprt.SurfaceSize {
	return apprt.SurfaceSize{
		width:  u32(math.max(1, math.round(frame.width * scale)))
		height: u32(math.max(1, math.round(frame.height * scale)))
	}
}

fn prepare_pane_size(mut pane Pane, size apprt.SurfaceSize, scale f64) ! {
	if pane.host.content_scale.x != f32(scale) {
		pane.host.content_scale = apprt.ContentScale{ x: f32(scale), y: f32(scale) }
		pane.surface.content_scale_callback(pane.host.content_scale)!
	}
	if pane.host.size != size {
		pane.host.size = size
		pane.surface.size_callback(size)!
	}
}

fn mark_capture_due() {
	g_app.capture_due = true
}
