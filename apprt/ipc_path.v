@[has_globals]
module apprt

import buildcfg
import crypto.sha256
import os

__global g_ipc_socket_override = ''

// set_ipc_socket_override configures an explicit Unix domain socket path
// (for example via `--socket=/path/to/witty.sock`). Passing '' clears it.
pub fn set_ipc_socket_override(path string) ! {
	if path.len == 0 {
		g_ipc_socket_override = ''
		return
	}
	if path.len > ipc_max_unix_path_len || path.contains_u8(0) {
		return error('IPC socket path invalid or exceeds sun_path limit')
	}
	g_ipc_socket_override = path
}

pub fn ipc_socket_override() string {
	return g_ipc_socket_override
}

// default_ipc_class returns the canonical application instance class used for
// single-instance Unix domain socket IPC.
pub fn default_ipc_class() string {
	debug := buildcfg.mode_string in ['Debug', 'ReleaseSafe']
	return if debug { 'com.witty_terminal.witty-debug' } else { 'com.witty_terminal.witty' }
}

// ipc_socket_dir returns the owner-private runtime directory for Witty's
// single-instance Unix domain sockets.
pub fn ipc_socket_dir() string {
	if runtime_dir := os.getenv_opt('XDG_RUNTIME_DIR') {
		if runtime_dir.len > 0 && os.is_dir(runtime_dir) {
			candidate := os.join_path(runtime_dir, 'witty')
			if candidate.len + 40 <= ipc_max_unix_path_len {
				return candidate
			}
		}
	}
	return os.join_path(os.temp_dir(), 'witty-ipc-${os.getuid()}')
}

// ipc_socket_path validates class with validate_ipc_class and builds a
// bounded Unix socket path inside ipc_socket_dir(), or returns the explicit
// override configured by set_ipc_socket_override().
pub fn ipc_socket_path(class string) !string {
	valid := validate_ipc_class(class)!
	if g_ipc_socket_override.len > 0 {
		return g_ipc_socket_override
	}
	dir := ipc_socket_dir()
	direct := os.join_path(dir, '${valid}.sock')
	if direct.len <= ipc_max_unix_path_len {
		return direct
	}
	digest := sha256.sum(valid.bytes()).hex()[..16]
	hashed := os.join_path(dir, 'w-${digest}.sock')
	if hashed.len > ipc_max_unix_path_len {
		return error('IPC socket path exceeds sun_path limit')
	}
	return hashed
}
