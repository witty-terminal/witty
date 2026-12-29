module main

$if (linux || macos || windows) && app_runtime_ui ?&& !app_runtime_none ? {
	import apprt
	import apprt.ui_runtime
	import cli
	import core
	import global_state
	import internal_os
	import os
	import source_startup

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

		// Create our app state.
		mut app := core.App.create() or {
			desktop_startup_error('failed to create app: ${err}')
		}
		defer {
			app.destroy()
		}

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
} $else $if (linux || macos || windows) && !app_runtime_none ?&& !test {
	$compile_error('Build Witty with make (Windows: Git Bash and MinGW). See README.md for the patched V compiler and native dependencies.')
}
