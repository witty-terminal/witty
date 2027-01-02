module ui_runtime

import apprt
import configpkg
import core
import collections
import gg
import input
import os
import renderer
import security
import sync
import terminal
import time
import ui
import eventloop

struct UxTestHarness {
mut:
	core_app         &core.App
	rt_app           &apprt.RuntimeApp
	term             terminal.Terminal
	renderer_mailbox &collections.BlockingQueue[renderer.RendererMessage]
	renderer_wakeup  eventloop.Async
	derived          core.DerivedConfig
	surf             core.Surface
	pane             &Pane
	app              &App
	prev_app         &App
}

fn new_ux_test_harness() !&UxTestHarness {
	core_app := &core.App{
		mailbox: core.MailboxQueue.create()!
	}
	rt_app := &apprt.RuntimeApp{
		config: configpkg.Config.default_config()
	}
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 80
		rows: 24
	})!
	renderer_mailbox := renderer.Mailbox.create()!
	renderer_wakeup := eventloop.Async.init()!
	derived := core.DerivedConfig.from_config(&rt_app.config)!

	mut h := &UxTestHarness{
		core_app:         core_app
		rt_app:           rt_app
		term:             term
		renderer_mailbox: renderer_mailbox
		renderer_wakeup:  renderer_wakeup
		derived:          derived
		pane:             unsafe { nil }
		app:              unsafe { nil }
		prev_app:         g_app
	}
	h.surf = core.Surface{
		app:             h.core_app
		rt_app:          h.rt_app
		rt_surface:      &apprt.RuntimeSurface{}
		config:          h.derived
		size:            renderer.Size{
			screen: renderer.ScreenSize{ width: 800, height: 480 }
			cell:   renderer.CellSize{ width: 10, height: 20 }
		}
		renderer_state:  core.RendererState{
			mutex:     sync.new_mutex()
			terminal_: &h.term
		}
		renderer_thread: renderer.RendererThread{
			mailbox: h.renderer_mailbox
			wakeup:  h.renderer_wakeup
		}
	}
	h.pane = &Pane{
		id:      1
		surface: &h.surf
		host:    &apprt.RuntimeSurface{
			content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
		}
		frame:   ui.rect(0, 0, 800, 480)
	}
	tree := collections.SplitTree.new[Pane](h.pane)
	h.app = &App{
		core:       h.core_app
		runtime:    h.rt_app
		tabs:       [
			Tab{
				id:     1
				tree:   tree
				active: collections.handle_root
			},
		]
		active_tab: 0
		ready:      true
	}
	g_app = h.app
	return h
}

fn (mut h UxTestHarness) close() {
	g_app = h.prev_app
	for mut tab in h.app.tabs {
		tab.tree.free()
	}
	h.derived.deinit()
	h.renderer_wakeup.deinit()
	h.renderer_mailbox.destroy()
	h.term.deinit()
	h.core_app.mailbox.destroy()
}

fn test_open_url_and_hover_sanitization_security_boundaries() ! {
	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}

	// Hover URL previews strip control bytes and Unicode bidi overrides.
	assert h.app.pane_action(mut h.pane, apprt.RuntimeAction{
		action: .mouse_over_link
		data:   apprt.ActionValue(apprt.MouseOverLink{
			url: 'https://example.com/\x1b[31m\u202eevil'
		})
	})!
	assert h.pane.hover_url == 'https://example.com/[31mevil'

	// Blocked URI schemes are rejected and surfaced via toast.
	for bad in ['javascript:alert(1)', 'data:text/html,<script>', 'smb://evil/share'] {
		if _ := h.app.app_action(apprt.RuntimeAction{
			action: .open_url
			data:   apprt.ActionValue(apprt.OpenUrl{ kind: .unknown, url: bad })
		}) {
			assert false, 'expected ${bad} to be blocked'
		}
		assert h.app.toast.starts_with('Blocked unsafe URL:')
	}

	// Local file:// URIs require an interactive confirmation dialog instead of auto-opening.
	assert h.app.app_action(apprt.RuntimeAction{
		action: .open_url
		data:   apprt.ActionValue(apprt.OpenUrl{ kind: .unknown, url: 'file:///tmp/readme.txt' })
	})!
	dialog := h.app.dialog or {
		assert false, 'expected confirmation dialog for local file:// URI'
		return
	}
	assert dialog.action == .open_file
	assert dialog.title == 'Open local file?'
}

fn test_software_fallback_presentation_lifecycle_and_guards() ! {
	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}

	old_env := os.getenv_opt('WITTY_RENDERER')
	os.setenv('WITTY_RENDERER', 'software', true)
	defer {
		if val := old_env {
			os.setenv('WITTY_RENDERER', val, true)
		} else {
			os.unsetenv('WITTY_RENDERER')
		}
	}

	$if (linux || windows) && !vinix ? {
		detect_runtime_renderer_fallback(mut h.app)
		assert h.app.software_fallback
	}

	mut term := terminal.Terminal.init(terminal.Options{ cols: 8, rows: 4 })!
	defer {
		term.deinit()
	}
	mut r := renderer.Renderer{}
	assert !r.is_software_fallback()
	r.enable_software_fallback()
	assert r.is_software_fallback()
	assert r.is_software()

	// Guarded prepare_draw_for_pane and restore_ui_state must succeed without GL calls.
	h.pane.surface.renderer.enable_software_fallback()
	$if (linux || windows) && !vinix ? {
		prepare_draw_for_pane(h.pane, apprt.SurfaceSize{ width: 320, height: 240 })!
		restore_ui_state()
	}
}

fn test_single_instance_ipc_server_roundtrip() ! {
	$if !windows && !vinix ? {
		runtime_dir := os.join_path(os.temp_dir(), 'witty-ui-ipc-test-${os.getpid()}')
		os.rmdir_all(runtime_dir) or {}
		os.mkdir_all(runtime_dir)!
		os.chmod(runtime_dir, 0o700)!
		defer {
			os.rmdir_all(runtime_dir) or {}
		}
		old_xdg := os.getenv_opt('XDG_RUNTIME_DIR')
		os.setenv('XDG_RUNTIME_DIR', runtime_dir, true)
		defer {
			if val := old_xdg {
				os.setenv('XDG_RUNTIME_DIR', val, true)
			} else {
				os.unsetenv('XDG_RUNTIME_DIR')
			}
		}

		mut h := new_ux_test_harness()!
		defer {
			h.close()
		}
		class_name := 'com.witty_terminal.witty.test_${os.getpid()}'
		h.app.start_ipc_server(class_name, fn () {})!
		defer {
			h.app.stop_ipc_server()
		}

		assert send_single_instance_ipc(class_name, ['ls', '-la'])!
		mut actions := []apprt.IpcAction{}
		for _ in 0 .. 100 {
			actions = h.app.ipc_server.drain_actions()
			if actions.len > 0 {
				break
			}
			time.sleep(5 * time.millisecond)
		}
		assert actions.len == 1
		assert actions[0].new_window.arguments or { []string{} } == ['ls', '-la']
	}
}

fn test_command_palette_filtering_navigation_and_session_save_restore() ! {
	base := os.join_path(os.temp_dir(), 'witty-session-test-${os.getpid()}')
	trusted_dir := os.join_path(base, 'trusted-ws')
	untrusted_dir := os.join_path(base, 'untrusted-ws')
	os.rmdir_all(base) or {}
	os.mkdir_all(trusted_dir)!
	os.mkdir_all(untrusted_dir)!
	defer {
		os.rmdir_all(base) or {}
	}

	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}

	// Command palette navigation & filtering.
	assert h.app.app_action(apprt.RuntimeAction{ action: .toggle_command_palette })!
	assert h.app.palette
	h.app.palette_query = 'theme'
	entries := h.app.filtered_palette_entries()
	assert entries.any(it.special == .switch_theme)
	h.app.palette_move_selection(1)
	assert dispatch_window_event(&gg.Event{ typ: .key_down, key_code: .escape })
	assert !h.app.palette

	// Session save/restore enforces TrustStore on working directories.
	session_path := os.join_path(base, 'session.json')
	state := SessionState{
		version:    1
		active_tab: 0
		theme:      ''
		tabs:       [
			SessionTab{
				active_pane: 0
				root:        SessionSplitNode{
					is_split: true
					vertical: false
					ratio:    0.5
					left:     [
						SessionSplitNode{
							pane: SessionPaneData{ cwd: trusted_dir, title: 'trusted\x1b]0;' }
						},
					]
					right:    [
						SessionSplitNode{
							pane: SessionPaneData{ cwd: untrusted_dir, title: 'untrusted' }
						},
					]
				}
			},
		]
	}
	save_session(session_path, state)!
	loaded := load_session(session_path)!
	assert loaded.tabs.len == 1

	mut store := security.TrustStore.new(os.join_path(base, 'trusted.tsv'))
	store.trust_path(trusted_dir)!
	plan := build_restore_session_plan(loaded, &store, [os.join_path(base, 'xdg')])
	assert plan.panes.len == 2
	assert plan.panes[0].cwd_trusted
	assert plan.panes[0].cwd == security.canonicalize_path(trusted_dir)!
	assert plan.panes[0].title == 'trusted]0;'
	assert !plan.panes[1].cwd_trusted
	assert plan.panes[1].cwd == ''
	assert plan.untrusted_cwds == [security.canonicalize_path(untrusted_dir)!]
}

fn test_benchmark_live_config_reload_and_tab_split_latency() ! {
	base := os.join_path(os.temp_dir(), 'witty-ux-bench-${os.getpid()}')
	xdg_witty := os.join_path(base, 'witty')
	os.rmdir_all(base) or {}
	os.mkdir_all(xdg_witty)!
	defer {
		os.rmdir_all(base) or {}
	}
	old_xdg := os.getenv_opt('XDG_CONFIG_HOME')
	os.setenv('XDG_CONFIG_HOME', base, true)
	defer {
		if val := old_xdg {
			os.setenv('XDG_CONFIG_HOME', val, true)
		} else {
			os.unsetenv('XDG_CONFIG_HOME')
		}
	}
	os.write_file(os.join_path(xdg_witty, 'config.witty'),
		'background = #1e1e2e\nforeground = #cdd6f4\ncursor-opacity = 0.9\n')!

	// Benchmark 1: Live config reload (load + parse + conditional eval + core update).
	mut core_app := core.App.create()!
	defer {
		core_app.deinit()
	}
	mut rt_app := apprt.RuntimeApp{
		config: configpkg.Config.load_args([])!
	}
	reload_iters := 10
	mut reload_total_ns := i64(0)
	for i in 0 .. reload_iters {
		t0 := time.sys_mono_now()
		mut next_cfg := configpkg.Config.load_args(['--cursor-opacity=0.${(i % 8) + 1}'])!
		core_app.update_config(mut rt_app, &next_cfg)!
		reload_total_ns += time.sys_mono_now() - t0
	}
	reload_avg_ms := f64(reload_total_ns) / f64(reload_iters) / 1_000_000.0
	println('BENCHMARK live_config_reload avg=${reload_avg_ms:.3f}ms')
	assert reload_avg_ms < 10.0, 'live config reload avg ${reload_avg_ms:.3f}ms exceeded 10ms target'

	// Benchmark 2: Tab & split tree + Surface/Terminal creation latency.
	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}
	split_iters := 10
	mut split_total_ns := i64(0)
	mut created_terms := []terminal.Terminal{cap: split_iters}
	defer {
		for mut t in created_terms {
			t.deinit()
		}
	}
	for i in 0 .. split_iters {
		t0 := time.sys_mono_now()
		t := terminal.Terminal.init(terminal.Options{ cols: 80, rows: 24 })!
		created_terms << t
		pane := &Pane{
			id:      i + 10
			surface: unsafe { nil }
			host:    &apprt.RuntimeSurface{
				content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
			}
			frame:   ui.rect(0, 0, 800, 480)
		}
		mut insert := collections.SplitTree.new[Pane](pane)
		mut tab := &h.app.tabs[0]
		tree := tab.tree.split_(tab.active, .right, 0.5, &insert)
		insert.free()
		tab.tree.free()
		tab.tree = tree
		split_total_ns += time.sys_mono_now() - t0
	}
	split_avg_ms := f64(split_total_ns) / f64(split_iters) / 1_000_000.0
	println('BENCHMARK tab_split_creation avg=${split_avg_ms:.3f}ms')
	assert split_avg_ms < 15.0, 'tab/split creation avg ${split_avg_ms:.3f}ms exceeded 15ms target'
}

fn test_linux_wayland_app_id_wm_class_and_background_opacity_parity() ! {
	mut cfg := configpkg.Config.default_config()
	app_id := effective_window_app_id(&cfg)
	assert app_id.starts_with('com.witty_terminal.witty')
	assert effective_x11_instance_name(&cfg) == 'witty'
	assert !screen_is_transparent(&cfg)

	cfg.class = 'com.witty_terminal.witty'
	cfg.x11_instance_name = 'witty-hyprland'
	cfg.background = configpkg.ColorRGB{ r: 0x1e, g: 0x1e, b: 0x2e }
	cfg.background_opacity = 0.8
	assert effective_window_app_id(&cfg) == 'com.witty_terminal.witty'
	assert effective_x11_instance_name(&cfg) == 'witty-hyprland'
	assert screen_background_color(&cfg) == 0x1e1e2e
	assert screen_is_transparent(&cfg)

	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}
	h.app.runtime.config = cfg.clone()
	root := h.app.screen(ui.rect(0, 0, 800, 600))
	assert root.kind == .screen
	assert root.box.transparent
	assert root.box.bg == 0x1e1e2e
}

fn has_ui_element_id(el ui.Element, target string) bool {
	if el.id == target {
		return true
	}
	for child in el.children {
		if has_ui_element_id(child, target) {
			return true
		}
	}
	return false
}

fn test_agent_panel_palette_screen_and_control_wiring() ! {
	clear_agent_states()
	defer {
		clear_agent_states()
	}
	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}
	prev_g := g_app
	g_app = h.app
	defer {
		g_app = prev_g
	}

	h.app.palette = true
	entries := h.app.filtered_palette_entries()
	mut found_entry := PaletteEntry{}
	mut found := false
	for entry in entries {
		if entry.id == 'palette-builtin-agent-panel' {
			found_entry = entry
			found = true
			break
		}
	}
	assert found
	assert found_entry.title == 'Toggle Command Blocks'

	h.app.execute_palette_entry(found_entry)
	assert !h.app.palette
	opened_root := h.app.screen(ui.rect(0, 0, 800, 600))
	assert has_ui_element_id(opened_root, 'agent-panel-overlay')

	handle_control('agent-close')
	closed_root := h.app.screen(ui.rect(0, 0, 800, 600))
	assert !has_ui_element_id(closed_root, 'agent-panel-overlay')
}

fn test_wayland_alpha_and_fractional_scale_readiness() {
	mut cfg := configpkg.Config.default_config()
	old_wl := os.getenv_opt('WAYLAND_DISPLAY')
	defer {
		if v := old_wl {
			os.setenv('WAYLAND_DISPLAY', v, true)
		} else {
			os.unsetenv('WAYLAND_DISPLAY')
		}
	}
	os.unsetenv('WAYLAND_DISPLAY')
	assert !effective_window_alpha(&cfg)
	$if linux {
		os.setenv('WAYLAND_DISPLAY', 'wayland-1', true)
		assert !effective_window_alpha(&cfg)
	}

	os.unsetenv('WAYLAND_DISPLAY')
	cfg.background_opacity = 0.85
	assert effective_window_alpha(&cfg)

	assert sanitize_render_scale(1.25) == 1.25
	assert sanitize_render_scale(1.5) == 1.5
	assert sanitize_render_scale(1.75) == 1.75
	px := size_in_pixels(ui.rect(0, 0, 801, 601), 1.25)
	assert px.width == 1001
	assert px.height == 751

	$if linux && !vinix ? {
		// Regression test for issue #144: when sapp_dpi_scale() reports 1.0 on
		// X11/XWayland, Xft.dpi (e.g. 120 = 1.25x, 144 = 1.5x) must still apply.
		assert C.witty_ui_x11_scale_resolve(1.0, 120.0, c'') == 1.25
		assert C.witty_ui_x11_scale_resolve(1.0, 144.0, c'') == 1.5
		assert C.witty_ui_x11_scale_resolve(0.0, 192.0, c'') == 2.0
		assert C.witty_ui_x11_scale_resolve(1.0, 96.0, c'2') == 2.0
		assert C.witty_ui_x11_scale_resolve(1.5, 120.0, c'2') == 1.5
		assert C.witty_ui_x11_scale_resolve(1.0, 0.0, c'') == 1.0
		assert C.witty_ui_x11_scale_resolve(1.0, 1000.0, c'') == 8.0
		assert C.witty_ui_x11_scale_resolve(1.0, 12.0, c'') == 0.5
	}
}

fn test_ipc_server_starts_and_stops_without_poll_delay() ! {
	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}
	t0 := time.sys_mono_now()
	cls := 'com.witty_terminal.witty-test-${os.getpid()}'
	h.app.start_ipc_server(cls, fn () {})!
	time.sleep(20 * time.millisecond)
	t_stop := time.sys_mono_now()
	h.app.stop_ipc_server()
	stop_ms := f64(time.sys_mono_now() - t_stop) / 1_000_000.0
	total_ms := f64(time.sys_mono_now() - t0) / 1_000_000.0
	assert total_ms >= 15.0
	assert stop_ms < 25.0, 'expected pipe-woken stop < 25ms, got ${stop_ms:.3f}ms'
}

fn test_premap_window_options_honor_cli_class_title_and_opacity() ! {
	cfg := configpkg.Config.load_args([
		'--config-default-files=false',
		'--class=com.example.omarchy',
		'--title=Hyprland Terminal',
		'--background-opacity=0.82',
	])!
	assert effective_window_app_id(&cfg) == 'com.example.omarchy'
	assert effective_window_title(&cfg) == 'Hyprland Terminal'
	assert effective_window_alpha(&cfg)

	default_cfg := configpkg.Config.default_config()
	assert effective_window_title(&default_cfg) == 'Witty'
	assert effective_window_app_id(&default_cfg).starts_with('com.witty_terminal.witty')
}

fn test_no_display_preflight_guard_checks_display_and_wayland_env() {
	assert !has_linux_display_env_for_backend('', '', false)
	assert !has_linux_display_env_for_backend('   ', '\t', false)
	assert !has_linux_display_env_for_backend('', '', true)
	assert !has_linux_display_env_for_backend('', 'wayland-0', false)
	assert has_linux_display_env_for_backend('', 'wayland-0', true)
	assert has_linux_display_env_for_backend(':0', '', false)
	assert has_linux_display_env_for_backend(':0', '', true)
	assert has_linux_display_env_for_backend(':1', 'wayland-1', false)
	assert has_linux_display_env_for_backend(':1', 'wayland-1', true)

	pure_wl_err := linux_display_error('', 'wayland-0', false) or {
		panic('expected pure-Wayland error for X11-only build')
	}
	assert pure_wl_err.contains('WAYLAND_DISPLAY is set')
	assert pure_wl_err.contains('-Dwayland=true')
	assert linux_display_error('', 'wayland-0', true) == none
	no_disp_err := linux_display_error('', '', false) or {
		panic('expected error when neither DISPLAY nor WAYLAND_DISPLAY is set')
	}
	assert no_disp_err.contains('no display server found')

	$if sokol_wayland ?|| sw_wayland_fallback ? {
		assert has_linux_display_env('', 'wayland-1')
	} $else {
		assert !has_linux_display_env('', 'wayland-1')
	}
	assert has_linux_display_env(':0', '')
}

fn test_reload_config_updates_font_size_and_family_live() ! {
	base := os.join_path(os.temp_dir(), 'witty-font-reload-test-${os.getpid()}')
	xdg := os.join_path(base, 'xdg')
	witty_dir := os.join_path(xdg, 'witty')
	os.rmdir_all(base) or {}
	os.mkdir_all(witty_dir)!
	defer {
		os.rmdir_all(base) or {}
	}
	old_xdg := os.getenv_opt('XDG_CONFIG_HOME')
	os.setenv('XDG_CONFIG_HOME', xdg, true)
	defer {
		if value := old_xdg {
			os.setenv('XDG_CONFIG_HOME', value, true)
		} else {
			os.unsetenv('XDG_CONFIG_HOME')
		}
	}

	cfg_path := os.join_path(witty_dir, 'config.witty')
	os.write_file(cfg_path, 'font-size = 12\nfont-family = Monospace\n')!

	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}
	initial_cfg := configpkg.Config.load_args([])!
	h.app.core.update_config(mut h.app.runtime, &initial_cfg)!
	assert h.app.runtime.config.font_size == 12
	assert h.app.runtime.config.font_family == ['Monospace']

	// Edit config on disk and drive the SIGUSR2 reload path.
	os.write_file(cfg_path, 'font-size = 18\nfont-family = DejaVu Sans Mono\n')!
	h.app.reload_config_from_signal()
	assert h.app.runtime.config.font_size == 18
	assert h.app.runtime.config.font_family == ['DejaVu Sans Mono']
}

fn test_strip_server_cli_flags_and_parse_ipc_open_request() ! {
	assert strip_server_cli_flags(['witty', '--server', '--title=Main']) == ['witty', '--title=Main']

	base := os.join_path(os.temp_dir(), 'witty-ipc-req-test-${os.getpid()}')
	work_dir := os.join_path(base, 'work')
	os.rmdir_all(base) or {}
	os.mkdir_all(work_dir)!
	defer {
		os.rmdir_all(base) or {}
	}

	store := security.TrustStore.new(os.join_path(base, 'trusted.tsv'))
	req := parse_ipc_open_request([
		'--working-directory=${work_dir}',
		'--title=Build\x1b]0;Tab',
		'-e',
		'sh',
		'-c',
		'echo hi',
	], &store, [])!
	assert req.working_directory or { '' } == security.canonicalize_path(work_dir)!
	assert req.title or { '' } == 'Build]0;Tab'
	cmd := req.command or {
		assert false, 'expected DirectCmd from -e'
		return
	}
	assert cmd is configpkg.DirectCmd
	assert (cmd as configpkg.DirectCmd).direct == ['sh', '-c', 'echo hi']

	if _ := parse_ipc_open_request(['--working-directory=${os.join_path(base, 'missing')}'],
		&store, []) {
		assert false, 'expected error for missing IPC working directory'
	}
}

fn test_on_ime_event_routes_preedit_commit_and_clear() ! {
	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}
	on_ime_event(ui.ImeEvent{
		kind:   .preedit
		text:   'かん'
		cursor: 2
		length: 2
	})
	pane := h.app.active_pane() or {
		assert false, 'expected active pane'
		return
	}
	assert pane.has_preedit
	assert h.surf.renderer_state.preedit != none

	on_ime_event(ui.ImeEvent{
		kind: .commit
		text: '漢'
	})
	assert !pane.has_preedit
	assert h.surf.renderer_state.preedit == none
	assert h.surf.io.messages.len == 1
	assert h.surf.io.messages[0].write_slice().bytestr() == '漢'

	on_ime_event(ui.ImeEvent{
		kind: .preedit
		text: '字'
	})
	assert pane.has_preedit
	on_ime_event(ui.ImeEvent{
		kind: .clear
	})
	assert !pane.has_preedit
	assert h.surf.renderer_state.preedit == none
}

fn test_multi_tab_close_clears_gl_presentation_and_reveals_remaining_tab() ! {
	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}

	// Nil-surface synthetic pane must safely release/destroy presentation without
	// dereferencing a nil Surface or uninitialized Renderer.draw_mutex on any OS.
	mut nil_surface_pane := &Pane{
		id:      99
		surface: unsafe { nil }
		host:    &apprt.RuntimeSurface{}
		frame:   ui.rect(0, 0, 800, 480)
	}
	mut nil_tab := Tab{
		id:     99
		tree:   collections.SplitTree.new[Pane](nil_surface_pane)
		active: collections.handle_root
	}
	defer {
		nil_tab.tree.free()
	}
	nil_tab.release_presentation()
	nil_surface_pane.destroy_presentation()

	mut nil_r := unsafe { &renderer.Renderer(nil) }
	nil_r.trim_hidden_gpu_resources()
	mut zero_r := renderer.Renderer{}
	zero_r.trim_hidden_gpu_resources()
	$if renderer_metal ? || ((macos || ios) && !renderer_opengl ?) {
		nil_r.release_ui_metal_targets()
		zero_r.release_ui_metal_targets()
		_ = nil_r.ui_metal_target()
		_ = zero_r.ui_metal_target()
	}

	mut mailbox2 := renderer.Mailbox.create()!
	defer {
		mailbox2.destroy()
	}
	mut wakeup2 := eventloop.Async.init()!
	defer {
		wakeup2.deinit()
	}
	mut term2 := terminal.Terminal.init(terminal.Options{ cols: 80, rows: 24 })!
	defer {
		term2.deinit()
	}
	mut surf2 := core.Surface{
		app:             h.core_app
		rt_app:          h.rt_app
		rt_surface:      &apprt.RuntimeSurface{}
		config:          h.derived
		size:            h.surf.size
		renderer_state:  core.RendererState{
			mutex:     sync.new_mutex()
			terminal_: &term2
		}
		renderer_thread: renderer.RendererThread{
			mailbox: mailbox2
			wakeup:  wakeup2
		}
	}
	defer {
		surf2.renderer_state.mutex.destroy()
	}
	mut pane2 := &Pane{
		id:      2
		surface: &surf2
		host:    &apprt.RuntimeSurface{
			content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
		}
		frame:   ui.rect(0, 0, 800, 480)
	}

	mut mailbox3 := renderer.Mailbox.create()!
	defer {
		mailbox3.destroy()
	}
	mut wakeup3 := eventloop.Async.init()!
	defer {
		wakeup3.deinit()
	}
	mut term3 := terminal.Terminal.init(terminal.Options{ cols: 80, rows: 24 })!
	defer {
		term3.deinit()
	}
	mut surf3 := core.Surface{
		app:             h.core_app
		rt_app:          h.rt_app
		rt_surface:      &apprt.RuntimeSurface{}
		config:          h.derived
		size:            h.surf.size
		renderer_state:  core.RendererState{
			mutex:     sync.new_mutex()
			terminal_: &term3
		}
		renderer_thread: renderer.RendererThread{
			mailbox: mailbox3
			wakeup:  wakeup3
		}
	}
	defer {
		surf3.renderer_state.mutex.destroy()
	}
	mut pane3 := &Pane{
		id:      3
		surface: &surf3
		host:    &apprt.RuntimeSurface{
			content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
		}
		frame:   ui.rect(0, 0, 800, 480)
	}

	h.app.tabs << Tab{
		id:     2
		tree:   collections.SplitTree.new[Pane](pane2)
		active: collections.handle_root
	}
	h.app.tabs << Tab{
		id:     3
		tree:   collections.SplitTree.new[Pane](pane3)
		active: collections.handle_root
	}

	// Simulate OpenGL mode (sw_image.id == 0) registering GL surface textures across 3 tabs.
	ui.set_gl_surface_texture(h.pane.element_id(), 101, 800, 480)
	h.app.select_pane(1, collections.handle_root)
	ui.set_gl_surface_texture(pane2.element_id(), 102, 800, 480)
	h.app.select_pane(2, collections.handle_root)
	ui.set_gl_surface_texture(pane3.element_id(), 103, 800, 480)
	assert h.app.active_tab == 2

	// Drain previous mailbox messages on pane2 so we assert the reveal on close.
	for _ in 0 .. 16 {
		_ = mailbox2.pop() or { break }
	}

	// Close the 3rd (active) tab. destroy_presentation must clear OpenGL surface image state
	// even when sw_image.id == 0, and tab 2 must receive a reveal VisibleMessage(true).
	h.app.close_pane(pane3.id)
	assert h.app.tabs.len == 2
	assert h.app.active_tab == 1
	active := h.app.active_pane() or {
		assert false, 'expected remaining tab 2 active'
		return
	}
	assert active.id == pane2.id

	mut saw_visible_true := false
	for _ in 0 .. 16 {
		msg := mailbox2.pop() or { break }
		if msg is renderer.VisibleMessage && msg.visible {
			saw_visible_true = true
		}
	}
	assert saw_visible_true
}

fn test_cursor_shape_boundaries_reset_to_arrow_outside_terminal_panes() ! {
	mut h := new_ux_test_harness()!
	defer {
		h.close()
	}
	mut pane := h.app.active_pane() or {
		assert false, 'expected active pane'
		return
	}
	pane.frame = ui.rect(0, bar_height, 800, 600)
	pane.cursor = PaneCursor{
		shape: .ibeam
	}

	// Inside terminal pane -> pane cursor (.ibeam) and pointer tracked in pane.
	cur_in, pid_in, in_pane := h.app.cursor_for_pointer(120, bar_height + 40)
	assert in_pane
	assert pid_in == pane.id
	assert cur_in.shape == .ibeam

	// Over tab bar / frame header above pane.frame -> default arrow.
	cur_tab, pid_tab, in_tab := h.app.cursor_for_pointer(120, 8)
	assert !in_tab
	assert pid_tab == 0
	assert cur_tab.shape == .arrow

	// Beyond right/bottom margins -> default arrow.
	cur_margin, pid_margin, in_margin := h.app.cursor_for_pointer(850, bar_height + 40)
	assert !in_margin
	assert pid_margin == 0
	assert cur_margin.shape == .arrow

	// Over scrollbar track -> default arrow.
	h.app.runtime.config.scrollbar = .system
	pane.scrollbar = terminal.Scrollbar{
		total:  200
		offset: 0
		len:    50
	}
	track := pane.scrollbar_track() or {
		assert false, 'expected scrollbar track'
		return
	}
	cur_scroll, pid_scroll, in_scroll := h.app.cursor_for_pointer(track.x + 1, track.y + 10)
	assert !in_scroll
	assert pid_scroll == 0
	assert cur_scroll.shape == .arrow
	pane.scrollbar = terminal.Scrollbar{}

	// Over find panel overlay -> default arrow.
	pane.search = true
	find_r := pane.find_rect()
	cur_find, pid_find, in_find := h.app.cursor_for_pointer(find_r.x + 10, find_r.y + 10)
	assert !in_find
	assert pid_find == 0
	assert cur_find.shape == .arrow
	pane.search = false

	// When agent command-block overlay is open -> default arrow.
	mut agent_st := agent_state_for_pane(pane.id)
	agent_st.open = true
	cur_agent, pid_agent, in_agent := h.app.cursor_for_pointer(120, bar_height + 40)
	assert !in_agent
	assert pid_agent == 0
	assert cur_agent.shape == .arrow
	agent_st.open = false
	remove_agent_state(pane.id)

	// When dialog, palette, or context menu is open -> default arrow.
	h.app.palette = true
	cur_pal, _, in_pal := h.app.cursor_for_pointer(120, bar_height + 40)
	assert !in_pal
	assert cur_pal.shape == .arrow
	h.app.palette = false

	h.app.context_menu = ui.rect(50, 50, 120, 120)
	cur_ctx, _, in_ctx := h.app.cursor_for_pointer(120, bar_height + 40)
	assert !in_ctx
	assert cur_ctx.shape == .arrow
	h.app.context_menu = none

	h.app.dialog = Dialog{
		title:   'Confirm'
		message: 'Test'
		button:  'OK'
	}
	cur_dlg, _, in_dlg := h.app.cursor_for_pointer(120, bar_height + 40)
	assert !in_dlg
	assert cur_dlg.shape == .arrow
	h.app.dialog = none

	// pointer_event sets pointer_in_pane on pane move, resets on tab-bar move and mouse_leave.
	assert h.app.pointer_event(.move, .unknown, 120, bar_height + 40, 0, 0, input.Mods{})
	assert h.app.pointer_in_pane
	assert h.app.pointer_pane_id == pane.id

	assert !h.app.pointer_event(.move, .unknown, 120, 8, 0, 0, input.Mods{})
	assert !h.app.pointer_in_pane
	assert h.app.pointer_pane_id == 0

	// .mouse_shape updates pane.cursor without marking pointer inside pane when outside.
	h.app.pane_action(mut pane, apprt.RuntimeAction{
		action: .mouse_shape
		data:   terminal.MouseShape.text
	})!
	assert pane.cursor.shape == .ibeam
	assert !h.app.pointer_in_pane

	assert h.app.pointer_event(.move, .unknown, 120, bar_height + 40, 0, 0, input.Mods{})
	assert h.app.pointer_in_pane
	h.app.ready = true
	assert !dispatch_window_event(&gg.Event{
		typ: .mouse_leave
	})
	assert !h.app.pointer_in_pane
	assert h.app.pointer_pane_id == 0
}
