module agent

import apprt
import json2
import os
import security
import sync

$if !windows && !wasm32_emscripten && !freestanding {
	#include "@VMODROOT/modules/internal_os/posix_poll.h"
	#include <sys/socket.h>
	fn C.shutdown(sockfd int, how int) int
	fn C.witty_posix_poll(fds voidptr, nfds u32, timeout int) int

	struct DaemonPollFd {
	mut:
		fd      i32
		events  i16
		revents i16
	}
}

pub const max_daemon_sessions = 256

pub fn daemon_socket_path() !string {
	dir := apprt.ipc_socket_dir()
	path := os.join_path(dir, 'daemon.sock')
	if path.len > 103 {
		return error('session daemon socket path exceeds sun_path limit')
	}
	return path
}

pub fn daemon_is_running() bool {
	$if windows {
		return false
	} $else {
		sock_path := daemon_socket_path() or { return false }
		if !os.exists(sock_path) {
			return false
		}
		resp := send_unix_session_rpc(sock_path, SessionRpcRequest{ op: 'daemon_ping' }) or {
			return false
		}
		return resp.ok
	}
}

pub fn send_daemon_rpc(req SessionRpcRequest) !SessionRpcResponse {
	$if windows {
		return error('Unix session daemon IPC is unsupported on Windows')
	} $else {
		sock_path := daemon_socket_path()!
		return send_unix_session_rpc(sock_path, req)
	}
}

@[heap]
pub struct SessionPoolDaemon {
pub mut:
	socket_path  string
	server_fd    int = -1
	running      bool
	max_sessions int = max_daemon_sessions
mut:
	mu       sync.Mutex
	sessions map[string]&HeadlessSession
	worker   ?thread
}

pub fn start_session_pool_daemon() !&SessionPoolDaemon {
	return start_session_pool_daemon_at(daemon_socket_path()!, max_daemon_sessions)
}

pub fn start_session_pool_daemon_at(sock_path string, max_sessions int) !&SessionPoolDaemon {
	$if windows {
		return error('Unix session daemon IPC is unsupported on Windows')
	} $else {
		fd := security.listen_authenticated_unix_socket(sock_path)!
		limit := if max_sessions > 0 { max_sessions } else { max_daemon_sessions }
		mut d := &SessionPoolDaemon{
			socket_path:  sock_path
			server_fd:    fd
			running:      true
			max_sessions: limit
			sessions:     map[string]&HeadlessSession{}
		}
		d.worker = spawn session_daemon_accept_loop(mut d)
		return d
	}
}

pub fn (mut d SessionPoolDaemon) session_count() int {
	d.mu.lock()
	defer {
		d.mu.unlock()
	}
	return d.sessions.len
}

pub fn (mut d SessionPoolDaemon) poll_all() {
	mut active := []&HeadlessSession{}
	d.mu.lock()
	for _, s in d.sessions {
		active << s
	}
	d.mu.unlock()
	for mut s in active {
		_ = s.poll()
	}
}

pub fn (mut d SessionPoolDaemon) stop() {
	d.running = false
	$if !windows && !wasm32_emscripten && !freestanding {
		if d.server_fd >= 0 {
			C.shutdown(d.server_fd, C.SHUT_RDWR)
		}
	}
	if w := d.worker {
		w.wait()
		d.worker = none
	}
	if d.server_fd >= 0 {
		os.fd_close(d.server_fd)
		d.server_fd = -1
	}
	mut to_close := []&HeadlessSession{}
	d.mu.lock()
	for _, s in d.sessions {
		to_close << s
	}
	d.sessions.clear()
	d.mu.unlock()
	for mut s in to_close {
		s.close()
	}
	if d.socket_path.len > 0 {
		os.rm(d.socket_path) or {}
		d.socket_path = ''
	}
}

fn session_daemon_accept_loop(mut d SessionPoolDaemon) {
	$if !windows && !wasm32_emscripten && !freestanding {
		for d.running && d.server_fd >= 0 {
			mut pfd := DaemonPollFd{
				fd:     i32(d.server_fd)
				events: i16(C.POLLIN)
			}
			rc := C.witty_posix_poll(&pfd, 1, 50)
			if rc == 0 {
				continue
			}
			if rc < 0 {
				if !d.running {
					break
				}
				continue
			}
			if !d.running {
				break
			}
			client_fd, _ := security.accept_authenticated_unix_client(d.server_fd) or {
				if !d.running {
					break
				}
				continue
			}
			if !handle_pool_rpc_client(mut d, client_fd) {
				os.fd_close(client_fd)
			}
		}
	}
}

fn daemon_subscribe_worker(mut d SessionPoolDaemon, mut target HeadlessSession, client_fd int, req SessionRpcRequest) {
	defer {
		os.fd_close(client_fd)
	}
	stream_session_events_with_flag(mut target, &d.running, client_fd, req)
}

fn handle_pool_rpc_client(mut d SessionPoolDaemon, client_fd int) bool {
	raw_line := read_fd_line_bounded(client_fd, max_rpc_request_bytes) or {
		resp := SessionRpcResponse{ ok: false, error: err.msg() }
		write_fd_line_bounded(client_fd, json2.encode(resp,
			escape_unicode: true
			time_as_unix:   true
		)) or {}
		return false
	}
	req := json2.decode[SessionRpcRequest](raw_line) or {
		resp := SessionRpcResponse{ ok: false, error: 'invalid JSON request: ${err}' }
		write_fd_line_bounded(client_fd, json2.encode(resp,
			escape_unicode: true
			time_as_unix:   true
		)) or {}
		return false
	}
	security.validate_mcp_payload('session.' + req.op, uint(raw_line.len), security.AgentResourceLimits{}) or {
		resp := SessionRpcResponse{ ok: false, error: err.msg() }
		write_fd_line_bounded(client_fd, json2.encode(resp,
			escape_unicode: true
			time_as_unix:   true
		)) or {}
		return false
	}
	if req.op == 'subscribe' {
		sid := validate_session_id(req.session_id) or {
			resp := SessionRpcResponse{ ok: false, error: err.msg() }
			write_fd_line_bounded(client_fd, json2.encode(resp,
				escape_unicode: true
				time_as_unix:   true
			)) or {}
			return false
		}
		d.mu.lock()
		mut target := d.sessions[sid] or {
			d.mu.unlock()
			resp := SessionRpcResponse{ ok: false, error: 'session not found: ${sid}' }
			write_fd_line_bounded(client_fd, json2.encode(resp,
				escape_unicode: true
				time_as_unix:   true
			)) or {}
			return false
		}
		d.mu.unlock()
		spawn daemon_subscribe_worker(mut d, mut target, client_fd, req)
		return true
	}
	resp := dispatch_pool_rpc(mut d, req)
	encoded := json2.encode(resp, escape_unicode: true, time_as_unix: true)
	if encoded.len > max_rpc_response_bytes {
		err_resp := SessionRpcResponse{ ok: false, error: 'response exceeds ${max_rpc_response_bytes} byte cap' }
		write_fd_line_bounded(client_fd, json2.encode(err_resp,
			escape_unicode: true
			time_as_unix:   true
		)) or {}
		return false
	}
	write_fd_line_bounded(client_fd, encoded) or {}
	return false
}

pub fn dispatch_pool_rpc(mut d SessionPoolDaemon, req SessionRpcRequest) SessionRpcResponse {
	match req.op {
		'daemon_ping' {
			return SessionRpcResponse{ ok: true }
		}
		'daemon_stop' {
			d.running = false
			return SessionRpcResponse{ ok: true }
		}
		'daemon_list' {
			mut entries := []SessionListEntry{}
			d.mu.lock()
			mut targets := []&HeadlessSession{cap: d.sessions.len}
			for _, s in d.sessions {
				targets << s
			}
			d.mu.unlock()
			for mut s in targets {
				info := s.inspect()
				entries << SessionListEntry{
					session_id:       info.session_id
					pid:              info.pid
					child_pid:        info.child_pid
					compact_pages:    info.compact_pages
					alive:            info.alive
					sequence:         info.sequence
					cols:             info.dimensions.cols
					rows:             info.dimensions.rows
					alternate_screen: info.alternate_screen
					title:            info.title
					cwd:              info.cwd
					command:          info.command
					socket_path:      d.socket_path
				}
			}
			entries.sort_with_compare(fn (a &SessionListEntry, b &SessionListEntry) int {
				return compare_strings(a.session_id, b.session_id)
			})
			return SessionRpcResponse{ ok: true, sessions: entries }
		}
		'daemon_create' {
			sid := validate_session_id(req.session_id) or {
				return SessionRpcResponse{ ok: false, error: err.msg() }
			}
			d.mu.lock()
			if sid in d.sessions {
				d.mu.unlock()
				return SessionRpcResponse{ ok: false, error: 'session already exists: ${sid}' }
			}
			if d.sessions.len >= d.max_sessions {
				d.mu.unlock()
				return SessionRpcResponse{
					ok:    false
					error: 'session pool limit reached (${d.max_sessions})'
				}
			}
			d.mu.unlock()

			cols := if req.cols > 0 { req.cols } else { default_agent_cols }
			rows := if req.rows > 0 { req.rows } else { default_agent_rows }
			sb := if req.scrollback_limit > 0 {
				req.scrollback_limit
			} else {
				default_agent_scrollback_limit
			}
			mut sess := HeadlessSession.start(HeadlessConfig{
				session_id:        sid
				command:           req.command
				working_directory: req.working_directory
				cols:              cols
				rows:              rows
				scrollback_limit:  sb
				agent_mode:        req.agent_mode
				term:              req.term
			}) or { return SessionRpcResponse{ ok: false, error: err.msg() } }

			d.mu.lock()
			if sid in d.sessions || d.sessions.len >= d.max_sessions {
				d.mu.unlock()
				sess.close()
				return SessionRpcResponse{ ok: false, error: 'session pool conflict for ${sid}' }
			}
			d.sessions[sid] = sess
			d.mu.unlock()

			return SessionRpcResponse{ ok: true, inspect: sess.inspect() }
		}
		else {}
	}

	if req.session_id.len == 0 {
		return SessionRpcResponse{ ok: false, error: 'missing session_id for daemon RPC op: ${req.op}' }
	}
	sid := validate_session_id(req.session_id) or {
		return SessionRpcResponse{ ok: false, error: err.msg() }
	}
	d.mu.lock()
	mut target := d.sessions[sid] or {
		d.mu.unlock()
		return SessionRpcResponse{ ok: false, error: 'session not found: ${sid}' }
	}
	if req.op == 'close' {
		d.sessions.delete(sid)
		d.mu.unlock()
		target.close()
		return SessionRpcResponse{ ok: true }
	}
	d.mu.unlock()
	resp, should_close := dispatch_session_request(mut target, req)
	if should_close {
		d.mu.lock()
		d.sessions.delete(sid)
		d.mu.unlock()
	}
	return resp
}
