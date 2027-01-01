@[has_globals]
module ui_runtime

import apprt
import buildcfg
import configpkg
import core
import input
import internal_os
import log
import os
import ui

struct App {
mut:
	core                  &core.App
	runtime               &apprt.RuntimeApp
	tabs                  []Tab
	active_tab            int
	next_id               int
	focused               bool = true
	ready                 bool
	started               bool
	initializing          &Pane = unsafe { nil }
	preinit_pane          &Pane = unsafe { nil }
	screenshot            string
	screenshot_delay      f64
	capture_size          apprt.SurfaceSize
	capture_started       bool
	capture_due           bool
	capture_complete      bool
	failure               ?IError
	dialog                ?Dialog
	palette               bool
	palette_query         string
	palette_selected      int
	palette_mode          PaletteMode
	theme_names           []string
	theme_override        ?string
	context_menu          ?ui.Rect
	toast                 string
	toast_timer           ui.TimerId
	pending_key           ?input.KeyEvent
	mouse_pane            int
	mouse_buttons         u32
	pointer_in_pane       bool
	pointer_pane_id       int
	scrollbar_dragging    bool
	scrollbar_drag_pane   int
	scrollbar_drag_offset f64
	software_fallback     bool
	server_mode           bool
	ipc_server            IpcServerState
	a11y                  A11yRuntimeState
	pending_window_x      i32
	pending_window_y      i32
	pending_window_pos    bool
	pending_maximize      bool
}

__global g_app = &App(unsafe { nil })

pub fn has_linux_display_env_for_backend(display string, wayland_display string, has_wayland bool) bool {
	has_x11 := display.trim_space().len > 0
	if has_wayland {
		return has_x11 || wayland_display.trim_space().len > 0
	}
	return has_x11
}

pub fn has_linux_display_env(display string, wayland_display string) bool {
	has_wayland := $if sokol_wayland ?|| sw_wayland_fallback ? { true } $else { false }
	return has_linux_display_env_for_backend(display, wayland_display, has_wayland)
}

fn linux_display_error(display string, wayland_display string, has_wayland bool) ?string {
	if has_linux_display_env_for_backend(display, wayland_display, has_wayland) {
		return none
	}
	if !has_wayland && wayland_display.trim_space().len > 0 {
		return 'WAYLAND_DISPLAY is set, but DISPLAY is unset and this binary was built without native Wayland support (-Dwayland=true)'
	}
	return 'no display server found (neither DISPLAY nor WAYLAND_DISPLAY is set); cannot launch Witty GUI'
}

fn check_display_available() ! {
	$if linux && !vinix ?&& !headless ?&& !ui_headless ? {
		has_wayland := $if sokol_wayland ?|| sw_wayland_fallback ? { true } $else { false }
		if msg := linux_display_error(os.getenv('DISPLAY'), os.getenv('WAYLAND_DISPLAY'),
			has_wayland) {
			return error(msg)
		}
	}
}

pub fn run(mut terminal core.App, path string, delay f64) ! {
	run_with_server_mode(mut terminal, path, delay, false, '')!
}

// run_server starts Witty as a shared-process daemon sharing config, font
// discovery/grids, and the UI display connection across client tabs opened via
// `witty +new-window` / `witty client`.
pub fn run_server(mut terminal core.App, class_override string) ! {
	run_with_server_mode(mut terminal, '', 0, true, class_override)!
}

fn run_with_server_mode(mut terminal core.App, path string, delay f64, server_mode bool, class_override string) ! {
	check_display_available()!
	internal_os.init_global_domain() or { log.warn('i18n initialization failed: ${err}') }
	raw_args := if server_mode {
		strip_server_cli_flags(internal_os.process_args())
	} else {
		internal_os.process_args()
	}
	mut config := configpkg.Config.load_argv(raw_args) or { config_load_failure(err) }
	$if windows {
		prepare_quick_terminal(mut config)
	}
	if class_override.len > 0 {
		config.class = class_override
	}
	if path != '' {
		config.wait_after_command = true
		config.window_show_tab_bar = .never
	}
	mut app := &App{
		core:             terminal
		runtime:          &apprt.RuntimeApp{ config: config, action_fn: dispatch_action, wakeup_fn: wakeup }
		screenshot:       path
		screenshot_delay: delay
		server_mode:      server_mode
	}
	app.runtime.user_data = app
	g_app = app
	defer {
		app.cleanup_preinit_pane()
		app.stop_ipc_server()
		stop_reload_signal()
		g_app = unsafe { nil }
	}
	_ = start_reload_signal(ui.request_refresh)
	if path == '' {
		app.start_ipc_server(app.runtime.config.class or { default_window_class() }, ui.request_refresh) or {
			log.warn('single-instance IPC socket unavailable: ${err}')
		}
	}
	$if !vinix ? {
		// Pre-spawn Tab 0's font grid, terminal, and shell PTY before opening
		// the GUI window so shell initialization overlaps with EGL/GL setup.
		app.precreate_initial_pane() or {
			log.warn('early pane pre-initialization skipped: ${err}')
		}
	}
	run_window(mut app)
	if err := app.failure { return err }
	if !app.started { return error('UI could not open a terminal window') }
	if path != '' && !app.capture_complete {
		return error('terminal closed before screenshot')
	}
}

pub fn default_window_class() string {
	debug := buildcfg.mode_string in ['Debug', 'ReleaseSafe']
	return if debug { 'com.witty_terminal.witty-debug' } else { 'com.witty_terminal.witty' }
}

fn config_load_failure(err IError) configpkg.Config {
	mut fallback := configpkg.Config.default()
	fallback.add_diagnostic_fmt(err.msg())
	return fallback
}

fn window_ready(_ voidptr) {
	mut app := g_app
	$if macos {
		configure_window_colorspace()
		configure_window_background(&app.runtime.config)
		configure_window_render_targets()
		start_window_presentation(app.screenshot == '')
	}
	app.ready = true
	app.started = true
	app.a11y.init()
	detect_runtime_renderer_fallback(mut app)
	app.core.focus_event(true)
	identify_window_with_instance(app.runtime.config.class or { default_window_class() },
		app.runtime.config.x11_instance_name or { 'witty' })
	configure_window_background(&app.runtime.config)
	if app.screenshot == '' && !app.runtime.config.fullscreen {
		if app.pending_window_pos {
			_ = set_initial_window_position(app.pending_window_x, app.pending_window_y)
			app.pending_window_pos = false
		}
		if app.pending_maximize {
			set_initial_window_maximized(true)
			app.pending_maximize = false
		}
	}
	$if linux || windows {
		if scheme := detect_system_color_scheme() {
			app.core.color_scheme_event(mut app.runtime, scheme) or {}
			app.core.color_scheme_surfaces(scheme)
		}
	}
	app.attach_initial_tab() or {
		app.failure = err
		quit_window()
		return
	}
	if app.screenshot != '' {
		ui.after(10, capture_timeout)
	}
	if summary := app.runtime.config.untrusted_summary() {
		app.dialog = Dialog{
			title:   'Untrusted configuration'
			message: summary
			button:  'Trust & Reload'
			action:  .trust_config
		}
	} else if text := config_diagnostics(&app.runtime.config) {
		app.dialog = Dialog{ title: 'Configuration', message: text }
	}
	ui.request_refresh()
}

fn config_diagnostics(config &configpkg.Config) ?string {
	mut messages := []string{}
	for diagnostic in config.diagnostics {
		messages << diagnostic.format()
	}
	return if messages.len == 0 { none } else { messages.join('\n') }
}

fn window_cleanup() {
	stop_reload_signal()
	mut app := g_app
	$if windows {
		cleanup_quick_terminal()
	}
	if app.screenshot == '' && !is_quick_terminal()
		&& apprt.should_save_window_state(app.runtime.config.window_save_state, false) {
		if saved := get_window_geometry() {
			apprt.save_window_state(saved) or {
				log.warn('failed to save window state: ${err}')
			}
		}
	}
	app.a11y.deinit()
	app.stop_ipc_server()
	app.ready = false
	app.cleanup_preinit_pane()
	$if macos {
		stop_window_presentation()
	}
	for mut tab in app.tabs {
		mut iterator := tab.tree.iterator()
		for {
			entry := iterator.next() or { break }
			mut pane := unsafe { entry.view }
			app.destroy_pane(mut pane)
		}
		tab.tree.free()
	}
	app.tabs.clear()
}

fn capture_timeout() {
	mut app := g_app
	if app.capture_started { return }
	app.failure = error('terminal did not render a frame for the screenshot')
	quit_window()
}

fn wakeup(_ voidptr) {
	if g_app == unsafe { nil } || !g_app.ready {
		return
	}
	ui.request_refresh()
}

fn (mut app App) reload_config_from_signal() {
	reloaded := app.app_action(apprt.RuntimeAction{
		action: .reload_config
		target: apprt.Target(apprt.AppTarget{})
		data:   apprt.ActionValue(apprt.ReloadConfig{ soft: false })
	}) or {
		log.warn('config reload on SIGUSR2 failed: ${err}')
		false
	}
	if reloaded {
		ui.request_refresh()
	}
}

fn build_screen() ui.Element {
	mut app := g_app
	if app.ready {
		app.drain_ipc_actions()
		if consume_reload_signal() {
			app.reload_config_from_signal()
		}
		app.flush_pending_key('')
		app.core.tick(mut app.runtime) or { log.error('terminal update failed: ${err}') }
	}
	return app.screen(ui.bounds())
}

fn (mut app App) drain_ipc_actions() {
	actions := app.ipc_server.drain_actions()
	for action in actions {
		if action.tag == .toggle_quick_terminal {
			_ = toggle_quick_terminal_platform(&app.runtime.config)
			continue
		}
		if app.server_mode {
			app.open_ipc_tab(action.new_window.arguments) or {
				log.warn('failed to open shared-process IPC tab: ${err}')
			}
			continue
		}
		app.new_window_with_args(action.new_window.arguments) or {
			log.warn('failed to handle IPC new_window: ${err}')
		}
	}
}

fn (mut app App) confirm_close() {
	if app.core.needs_confirm_quit() {
		app.dialog = Dialog{
			title:   'Close window?'
			message: 'A terminal process is still running.'
			button:  'Close window'
			action:  .quit
		}
		ui.request_refresh()
		return
	}
	quit_window()
}

fn (mut app App) new_window(parent ?&Pane) ! {
	$if vinix ? {
		return error('Open another Witty window from the Vinix launcher')
	}
	mut args := []string{}
	if pane := parent {
		if app.runtime.config.window_inherit_working_directory {
			if pwd := pane.surface.pwd() {
				args << '--working-directory=${pwd}'
			}
		}
	}
	if app.server_mode {
		app.open_ipc_tab(if args.len > 0 { ?[]string(args) } else { none })!
		return
	}
	app.spawn_window_process(args)!
}

fn (mut app App) new_window_with_args(ipc_args ?[]string) ! {
	$if vinix ? {
		return error('Open another Witty window from the Vinix launcher')
	}
	if app.server_mode {
		app.open_ipc_tab(ipc_args)!
		return
	}
	mut args := []string{}
	if command := ipc_args {
		if command.len > 0 {
			args << '-e'
			args << command
		}
	}
	app.spawn_window_process(args)!
}

fn (mut app App) spawn_window_process(args []string) ! {
	executable := os.executable()
	mut child := os.new_process(executable)
	child.set_args(args)
	child.run()
	if child.pid <= 0 {
		return error('could not open a new Witty window')
	}
	spawn wait_for_window(mut child)
}

fn wait_for_window(mut child os.Process) {
	child.wait()
	child.close()
}
