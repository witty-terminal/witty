module ui_runtime

import apprt
import configpkg
import log
import os
import security
import sync

struct IpcServerState {
mut:
	server_fd       int = -1
	stop_read_fd    int = -1
	stop_write_fd   int = -1
	socket_path     string
	socket_managed  bool
	running         bool
	mu              &sync.Mutex = unsafe { nil }
	pending         []apprt.IpcAction
	worker          ?thread
}

fn (mut s IpcServerState) init_sync() {
	if isnil(s.mu) {
		s.mu = sync.new_mutex()
	}
}

fn (mut s IpcServerState) push_action(action apprt.IpcAction) {
	s.init_sync()
	s.mu.lock()
	s.pending << action
	s.mu.unlock()
}

fn (mut s IpcServerState) drain_actions() []apprt.IpcAction {
	if isnil(s.mu) {
		return []
	}
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	if s.pending.len == 0 {
		return []
	}
	out := s.pending.clone()
	s.pending.clear()
	return out
}

$if !windows && !vinix ? {
	#include <sys/socket.h>
	#include "@VMODROOT/modules/apprt/ui_runtime/ipc_nix.h"

	fn C.shutdown(sockfd int, how int) int
	fn C.witty_ipc_open_stop_pipe(read_fd &int, write_fd &int) int
	fn C.witty_ipc_signal_stop_pipe(write_fd int)
	fn C.witty_ipc_wait_accept(server_fd int, stop_read_fd int) int

	fn (mut app App) start_ipc_server(class_name string, wake fn ()) ! {
		mut fd := -1
		mut sock_path := ''
		mut managed := false
		if activated_fd := apprt.systemd_listen_fd() {
			fd = activated_fd
		} else {
			valid_class := apprt.validate_ipc_class(class_name)!
			sock_path = apprt.ipc_socket_path(valid_class)!
			fd = apprt.listen_secure_ipc_socket(sock_path)!
			managed = true
		}
		mut rfd := -1
		mut wfd := -1
		if C.witty_ipc_open_stop_pipe(&rfd, &wfd) != 0 {
			os.fd_close(fd)
			if managed && sock_path.len > 0 {
				os.rm(sock_path) or {}
			}
			return error('failed to open IPC stop pipe')
		}
		app.ipc_server.init_sync()
		app.ipc_server.server_fd = fd
		app.ipc_server.stop_read_fd = rfd
		app.ipc_server.stop_write_fd = wfd
		app.ipc_server.socket_path = sock_path
		app.ipc_server.socket_managed = managed
		app.ipc_server.running = true
		app.ipc_server.worker = spawn ipc_accept_loop(&app, wake)
	}

	fn ipc_accept_loop(app_ptr &App, wake fn ()) {
		mut app := unsafe { app_ptr }
		for app.ipc_server.running && app.ipc_server.server_fd >= 0 {
			ready := C.witty_ipc_wait_accept(app.ipc_server.server_fd, app.ipc_server.stop_read_fd)
			if ready <= 0 {
				break
			}
			if !app.ipc_server.running || app.ipc_server.server_fd < 0 {
				break
			}
			client_fd := apprt.accept_secure_ipc_client(app.ipc_server.server_fd) or {
				if !app.ipc_server.running {
					break
				}
				continue
			}
			action := apprt.recv_ipc_action(client_fd) or {
				os.fd_close(client_fd)
				log.warn('rejected invalid IPC frame: ${err}')
				continue
			}
			os.fd_close(client_fd)
			apprt.validate_ipc_action(action) or {
				log.warn('rejected invalid IPC action: ${err}')
				continue
			}
			app.ipc_server.push_action(action)
			if wake != unsafe { nil } {
				wake()
			}
		}
	}

	fn (mut app App) stop_ipc_server() {
		app.ipc_server.running = false
		if app.ipc_server.stop_write_fd >= 0 {
			C.witty_ipc_signal_stop_pipe(app.ipc_server.stop_write_fd)
		}
		if app.ipc_server.server_fd >= 0 {
			C.shutdown(app.ipc_server.server_fd, C.SHUT_RDWR)
		}
		if worker := app.ipc_server.worker {
			worker.wait()
			app.ipc_server.worker = none
		}
		if app.ipc_server.server_fd >= 0 {
			os.fd_close(app.ipc_server.server_fd)
			app.ipc_server.server_fd = -1
		}
		if app.ipc_server.stop_read_fd >= 0 {
			os.fd_close(app.ipc_server.stop_read_fd)
			app.ipc_server.stop_read_fd = -1
		}
		if app.ipc_server.stop_write_fd >= 0 {
			os.fd_close(app.ipc_server.stop_write_fd)
			app.ipc_server.stop_write_fd = -1
		}
		if app.ipc_server.socket_managed && app.ipc_server.socket_path.len > 0 {
			os.rm(app.ipc_server.socket_path) or {}
			app.ipc_server.socket_path = ''
			app.ipc_server.socket_managed = false
		}
	}
} $else {
	fn (mut app App) start_ipc_server(_class_name string, _wake fn ()) ! {}

	fn (mut app App) stop_ipc_server() {}
}

pub fn send_single_instance_ipc(class_name string, args ?[]string) !bool {
	return apprt.try_client_new_window(class_name, args)
}

pub struct IpcOpenRequest {
pub mut:
	working_directory ?string
	title             ?string
	command           ?configpkg.Command
}

pub fn strip_server_cli_flags(argv []string) []string {
	mut out := []string{cap: argv.len}
	for i, arg in argv {
		if i > 0 && arg == '--server' {
			continue
		}
		out << arg
	}
	return out
}

pub fn parse_ipc_open_request(ipc_args ?[]string, store &security.TrustStore, trusted_roots []string) !IpcOpenRequest {
	mut req := IpcOpenRequest{}
	raw := ipc_args or { return req }
	parsed := apprt.parse_client_launch_args(raw)!
	if wd := parsed.working_directory {
		if wd.len > 0 {
			canon := security.canonicalize_path(wd)!
			if !os.is_dir(canon) {
				return error('IPC working directory does not exist: ${canon}')
			}
			// Canonicalized explicit CLI/IPC directory; local workspace configs
			// inside it remain gated by TrustStore / trusted_roots.
			_ = store
			_ = trusted_roots
			req.working_directory = canon
		}
	}
	if title := parsed.title {
		sanitized := security.sanitize_uri_for_display(title)
		if sanitized.len > 0 {
			req.title = sanitized
		}
	}
	if cmd_args := parsed.command_args {
		if cmd_args.len > 0 {
			req.command = configpkg.Command(configpkg.DirectCmd{
				direct: cmd_args
			})
		}
	}
	return req
}

fn (mut app App) open_ipc_tab(ipc_args ?[]string) ! {
	store := configpkg.load_trust_store()
	roots := configpkg.default_trusted_config_roots()
	req := parse_ipc_open_request(ipc_args, &store, roots)!
	app.new_tab_with_options(app.active_pane(), req.working_directory, req.command, req.title)!
}
