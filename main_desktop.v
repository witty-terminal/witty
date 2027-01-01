module main

$if (linux || macos || windows) && app_runtime_ui ?&& !app_runtime_none ?&& linux && !vinix ?&& (sw_wayland ?|| sokol_wayland ?|| sw_wayland_fallback ?) {
	import apprt.sw_wayland
}

$if (linux || macos || windows) && app_runtime_ui ?&& !app_runtime_none ?&& !(linux && !vinix ?&& sw_wayland ?&& !sokol_wayland ?) {
	import apprt.ui_runtime
}

$if (linux || macos || windows) && app_runtime_ui ?&& !app_runtime_none ? {
	import apprt
	import cli
	import core
	import global_state
	import internal_os
	import os
	import source_startup
}

$if (linux || macos || windows) && app_runtime_ui ?&& !app_runtime_none ?&& macos && !renderer_opengl ? {
	import renderer
}

$if (linux || macos || windows) && app_runtime_ui ?&& !app_runtime_none ? {

	@[noreturn]
	fn desktop_startup_error(message string) {
		eprintln(message)
		$if windows {
			if os.args.len == 1 {
				source_startup.report_launch_error(message)
			}
		}
		exit(1)
	}

	// V gives GUI programs (they link gdi32) a wWinMain that sends stdout and
	// stderr to NUL unless a parent console exists, which drops redirected CLI
	// output. Keep the console entry; the PE still uses the GUI subsystem, and
	// prepare_app attaches to a parent console when needed.
	@[console]
	fn main() {
		source_startup.prepare_app()
		mut screenshot := ScreenshotLaunch{}
		mut args := if os.args.len > 1 { os.args[1..] } else { []string{} }
		is_terminal_exec := internal_os.parse_terminal_exec(os.args) != none
		mut server_mode := false
		mut quick_class := ''
		// xdg-terminal-exec supplies a command in argv, including its own flags.
		if !is_terminal_exec {
			screenshot, args = parse_screenshot_launch(args) or {
				eprintln('Witty: ${err.msg()}')
				exit(1)
			}
			// Headless, agent, session, screen, mcp, and offscreen software screenshot
			// modes bypass X11/Wayland/OpenGL/Fontconfig and keep stdout pure.
			if cli.is_headless_or_agent_invocation(args, screenshot.path, screenshot.renderer_mode) {
				code := cli.run_headless_or_subcommand(args, screenshot.path, screenshot.delay,
					screenshot.exit_on_eof, screenshot.renderer_mode) or {
					eprintln('Witty: ${err.msg()}')
					exit(1)
				}
				exit(code)
			}
			socket_path, cleaned_args := cli.extract_socket_flag(args) or {
				desktop_startup_error('Witty: ${err.msg()}')
			}
			args = cleaned_args.clone()
			if socket_path.len > 0 {
				apprt.set_ipc_socket_override(socket_path) or {
					desktop_startup_error('Witty: ${err.msg()}')
				}
			}
			// A compositor shortcut can start a persistent native layer-shell
			// terminal or toggle it via the same owner-private IPC channel.
			$if linux && !vinix ? && (sw_wayland ? || sokol_wayland ? || sw_wayland_fallback ?) {
				if args.len > 0 && args[0] == '+toggle-quick-terminal' {
					quick_class = apprt.default_ipc_class() + '.quick'
					mut options := []string{}
					for arg in args[1..] {
						if arg.starts_with('--class=') {
							quick_class = arg.all_after('--class=')
						} else if arg.all_before('=') in ['--quick-terminal-position',
							'--quick-terminal-autohide', '--quick-terminal-keyboard-interactivity',
							'--quick-terminal-size'] && arg.contains('=') {
							options << arg
						} else {
							desktop_startup_error('Unexpected Quick Terminal argument: ${arg}')
						}
					}
					attached := apprt.try_client_toggle_quick_terminal(quick_class) or {
						desktop_startup_error('Witty: ${err}')
					}
					if attached { exit(0) }
					args = options.clone()
					mut argv := [os.args[0]]
					argv << options
					internal_os.set_process_args(argv)
				}
			}
			server_mode = cli.has_server_flag(args)
			if server_mode {
				args = cli.strip_server_flag_before_exec(args)
			} else if cli.is_client_launch_invocation(args) {
				ipc_args := cli.client_launch_args_for_ipc(args)
				attached := apprt.try_client_new_window_argv(ipc_args) or {
					desktop_startup_error('Witty: ${err.msg()}')
				}
				if attached {
					exit(0)
				}
				if args.len > 0 && args[0] == 'client' {
					args = ipc_args.clone()
				}
			}
			if screenshot.path != '' {
				mut argv := [os.args[0]]
				argv << args
				internal_os.set_process_args(argv)
			}
		}
		detected := global_state.detect_action(args) or {
			desktop_startup_error(startup_error_message(err))
		}
		if detected.action == none {
			if display_err := cli.gui_display_error() {
				desktop_startup_error('Witty: ${display_err}')
			}
		}
		mut state := global_state.get_state_mut()
		state.init_args(args) or {
			desktop_startup_error(startup_error_message(err))
		}
		defer { state.deinit() }
		ghostty_cli_try_action()

		$if macos && !renderer_opengl ? {
			renderer.warmup_metal_device_async()
		}

		// Create our app state.
		mut app := core.App.create() or {
			desktop_startup_error('failed to create app: ${err}')
		}
		defer {
			app.destroy()
		}

		$if linux && !vinix ? && (sw_wayland ? || sokol_wayland ? || sw_wayland_fallback ?) {
			if quick_class != '' {
				sw_wayland.run_quick_terminal(mut app, quick_class) or {
					desktop_startup_error('Witty: ${err}')
				}
				return
			}
		}
		$if linux && !vinix ?&& sw_wayland ?&& !sokol_wayland ? {
			if server_mode {
				sw_wayland.run_server(mut app, '') or {
					desktop_startup_error('Witty: ${err}')
				}
			} else {
				sw_wayland.run(mut app, screenshot.path, screenshot.delay) or {
					desktop_startup_error('Witty: ${err}')
				}
			}
		} $else $if linux && !vinix ?&& (sw_wayland ?|| sokol_wayland ?|| sw_wayland_fallback ?) {
			software_req := software_renderer_requested(screenshot.renderer_mode,
				os.getenv('WITTY_RENDERER'), $if renderer_software ? { true } $else { false })
			has_sokol_wl := $if sokol_wayland ? { true } $else { false }
			has_x11 := os.getenv('DISPLAY').trim_space().len > 0
			backend := select_desktop_backend_hybrid(sw_wayland.is_supported(), software_req,
				has_x11, has_sokol_wl)
			if backend == .sw_wayland {
				if server_mode {
					sw_wayland.run_server(mut app, '') or {
						desktop_startup_error('Witty: ${err}')
					}
				} else {
					sw_wayland.run(mut app, screenshot.path, screenshot.delay) or {
						desktop_startup_error('Witty: ${err}')
					}
				}
			} else {
				if server_mode {
					ui_runtime.run_server(mut app, '') or {
						desktop_startup_error('Witty: ${err}')
					}
				} else {
					ui_runtime.run(mut app, screenshot.path, screenshot.delay) or {
						desktop_startup_error('Witty: ${err}')
					}
				}
			}
		} $else {
			if server_mode {
				ui_runtime.run_server(mut app, '') or {
					desktop_startup_error('Witty: ${err}')
				}
			} else {
				ui_runtime.run(mut app, screenshot.path, screenshot.delay) or {
					desktop_startup_error('Witty: ${err}')
				}
			}
		}
	}
} $else $if (linux || macos || windows) && !app_runtime_none ?&& !test {
	$compile_error('Build Witty with make (Windows: Git Bash and MinGW). See README.md for the patched V compiler and native dependencies.')
}

enum DesktopBackend {
	ui_runtime
	sw_wayland
}

fn software_renderer_requested(renderer_mode string, env_renderer string, build_software bool) bool {
	if renderer_mode == 'software' {
		return true
	}
	if renderer_mode == 'opengl' {
		return false
	}
	if build_software {
		return true
	}
	return env_renderer.trim_space().to_lower() == 'software'
}

fn select_desktop_backend(pure_sw_wayland bool, sw_wayland_available bool, software_requested bool) DesktopBackend {
	if pure_sw_wayland {
		return .sw_wayland
	}
	if sw_wayland_available && software_requested {
		return .sw_wayland
	}
	return .ui_runtime
}

fn select_desktop_backend_hybrid(sw_wayland_available bool, software_requested bool, has_x11 bool, has_sokol_wayland bool) DesktopBackend {
	if sw_wayland_available && (software_requested || (!has_x11 && !has_sokol_wayland)) {
		return .sw_wayland
	}
	return .ui_runtime
}
