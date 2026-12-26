module apprt

import buildcfg
import crypto.sha256
import os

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
// bounded Unix socket path inside ipc_socket_dir().
pub fn ipc_socket_path(class string) !string {
	valid := validate_ipc_class(class)!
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
