// Copyright 2026 The Witty Terminal Authors
// SPDX-License-Identifier: MIT

module apprt

import configpkg
import os

pub struct ClientLaunchArgs {
pub mut:
	class             ?string
	working_directory ?string
	title             ?string
	command_args      ?[]string
}

pub fn parse_client_launch_args(args []string) !ClientLaunchArgs {
	mut parsed := ClientLaunchArgs{}
	mut i := 0
	for i < args.len {
		arg := args[i]
		if arg == '-e' {
			if i + 1 >= args.len {
				return error('The -e flag was specified on the command line, but no other arguments were found.')
			}
			parsed.command_args = args[i + 1..].clone()
			break
		}
		if arg.starts_with('--class=') {
			parsed.class = arg.all_after('--class=')
		} else if arg == '--class' && i + 1 < args.len {
			i++
			parsed.class = args[i]
		} else if arg.starts_with('--working-directory=') {
			parsed.working_directory = arg.all_after('--working-directory=')
		} else if arg == '--working-directory' && i + 1 < args.len {
			i++
			parsed.working_directory = args[i]
		} else if arg.starts_with('--title=') {
			parsed.title = arg.all_after('--title=')
		} else if arg == '--title' && i + 1 < args.len {
			i++
			parsed.title = args[i]
		}
		i++
	}
	return parsed
}

pub fn (c ClientLaunchArgs) to_ipc_arguments() ?[]string {
	mut out := []string{}
	if wd := c.working_directory {
		if wd.len > 0 {
			out << '--working-directory=${wd}'
		}
	}
	if title := c.title {
		if title.len > 0 {
			out << '--title=${title}'
		}
	}
	if cmd := c.command_args {
		if cmd.len > 0 {
			out << '-e'
			out << cmd
		}
	}
	return if out.len == 0 { none } else { out }
}

// try_client_new_window sends an IPC new-window request to a running Witty
// instance or `--server` daemon listening on `ipc_socket_path(class_name)`.
// Returns `true` if a live server accepted the request, `false` if no active
// server socket was reachable, or an error for invalid IPC arguments.
pub fn try_client_new_window(class_name string, args ?[]string) !bool {
	return try_client_action(class_name, IpcAction{
		new_window: IpcNewWindow{ arguments: args }
	})
}

// A separate native process owns the layer surface and persistent PTY.
// Share its class with the compositor shortcut, independently of the regular
// window's IPC listener. Only forward dropdown settings, never -e or a command.
pub fn launch_quick_terminal(config &configpkg.Config) bool {
	if os.getenv('WAYLAND_DISPLAY') == '' { return false }
	class := config.class or { default_ipc_class() }
	kbd := match config.quick_terminal_keyboard_interactivity {
		.none_ { 'none' }
		.on_demand { 'on-demand' }
		.exclusive { 'exclusive' }
	}
	mut args := ['+toggle-quick-terminal', '--class=${class}.quick',
		'--quick-terminal-position=${config.quick_terminal_position}',
		'--quick-terminal-autohide=${config.quick_terminal_autohide}',
		'--quick-terminal-keyboard-interactivity=${kbd}']
	if size := config.quick_terminal_size.format_entry() {
		args << '--quick-terminal-size=${size}'
	}
	mut child := os.new_process(os.executable())
	child.set_args(args)
	child.run()
	if child.pid <= 0 { return false }
	spawn wait_for_quick_terminal(mut child)
	return true
}

fn wait_for_quick_terminal(mut child os.Process) {
	child.wait()
	child.close()
}

pub fn try_client_toggle_quick_terminal(class_name string) !bool {
	return try_client_action(class_name, IpcAction{ tag: .toggle_quick_terminal })
}

fn try_client_action(class_name string, action IpcAction) !bool {
	valid_class := validate_ipc_class(class_name)!
	validate_ipc_action(action)!
	$if windows {
		return false
	} $else {
		socket_path := ipc_socket_path(valid_class)!
		if !os.exists(socket_path) {
			return false
		}
		fd := connect_secure_ipc_socket(socket_path) or { return false }
		defer {
			os.fd_close(fd)
		}
		send_ipc_action(fd, action)!
		return true
	}
}

// try_client_new_window_argv parses client flags (`--class`,
// `--working-directory`, `--title`, `-e ...`) and forwards a new-window action
// to a running Witty instance / `--server` daemon.
pub fn try_client_new_window_argv(args []string) !bool {
	parsed := parse_client_launch_args(args)!
	class_name := parsed.class or { default_ipc_class() }
	return try_client_new_window(class_name, parsed.to_ipc_arguments())
}
