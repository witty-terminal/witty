module ui_runtime

import apprt
import log
import os
import sync

struct IpcServerState {
mut:
	server_fd    int = -1
	stop_read_fd int = -1
	stop_write_fd int = -1
	socket_path  string
	running      bool
	mu           &sync.Mutex = unsafe { nil }
	pending      []apprt.IpcAction
	worker       ?thread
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
	#include "@VMODROOT/apprt/ui_runtime/ipc_nix.h"

	fn C.shutdown(sockfd int, how int) int
	fn C.witty_ipc_open_stop_pipe(read_fd &int, write_fd &int) int
	fn C.witty_ipc_signal_stop_pipe(write_fd int)
	fn C.witty_ipc_wait_accept(server_fd int, stop_read_fd int) int

	fn (mut app App) start_ipc_server(class_name string, wake fn ()) ! {
		valid_class := apprt.validate_ipc_class(class_name)!
		sock_path := apprt.ipc_socket_path(valid_class)!
		fd := apprt.listen_secure_ipc_socket(sock_path)!
		mut rfd := -1
		mut wfd := -1
		if C.witty_ipc_open_stop_pipe(&rfd, &wfd) != 0 {
			os.fd_close(fd)
			return error('failed to open IPC stop pipe')
		}
		app.ipc_server.init_sync()
		app.ipc_server.server_fd = fd
		app.ipc_server.stop_read_fd = rfd
		app.ipc_server.stop_write_fd = wfd
		app.ipc_server.socket_path = sock_path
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
		if app.ipc_server.socket_path.len > 0 {
			os.rm(app.ipc_server.socket_path) or {}
			app.ipc_server.socket_path = ''
		}
	}
} $else {
	fn (mut app App) start_ipc_server(_class_name string, _wake fn ()) ! {}

	fn (mut app App) stop_ipc_server() {}
}

pub fn send_single_instance_ipc(class_name string, args ?[]string) !bool {
	valid_class := apprt.validate_ipc_class(class_name)!
	action := apprt.IpcAction{
		new_window: apprt.IpcNewWindow{ arguments: args }
	}
	apprt.validate_ipc_action(action)!
	sock_path := apprt.ipc_socket_path(valid_class)!
	fd := apprt.connect_secure_ipc_socket(sock_path)!
	defer {
		os.fd_close(fd)
	}
	apprt.send_ipc_action(fd, action)!
	return true
}
