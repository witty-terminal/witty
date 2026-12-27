module security

import os

$if !windows {
	#flag linux -D_GNU_SOURCE
	#include <sys/socket.h>
	#include <sys/un.h>
	#include <unistd.h>
}

pub const ipc_dir_mode = 0o700
pub const ipc_socket_mode = 0o600
pub const ipc_max_unix_path_len = 103
pub const ipc_max_session_name_len = 128

$if !windows {
	struct C.sockaddr_un {
	mut:
		sun_family u16
		sun_path   [108]u8
	}

	struct C.sockaddr {}

	$if linux {
		struct C.ucred {
			pid i32
			uid u32
			gid u32
		}
	}

	fn C.socket(domain int, typ int, protocol int) int
	fn C.bind(sockfd int, addr &C.sockaddr, addrlen u32) int
	fn C.listen(sockfd int, backlog int) int
	fn C.accept(sockfd int, addr &C.sockaddr, addrlen &u32) int
	fn C.connect(sockfd int, addr &C.sockaddr, addrlen u32) int
	fn C.getsockopt(sockfd int, level int, optname int, optval voidptr, optlen &u32) int
	fn C.getpeereid(sockfd int, euid &u32, egid &u32) int
}

pub struct PeerCredentials {
pub:
	uid     u32
	gid     u32
	pid     i32 = -1
	has_pid bool
}

// validate_ipc_identifier ensures a session or IPC socket name is bounded and
// free of path separators, traversal segments, control chars, or NUL bytes.
pub fn validate_ipc_identifier(name string) !string {
	if name.len == 0 || name.len > ipc_max_session_name_len {
		return error('invalid IPC identifier length')
	}
	if name == '.' || name == '..' || name.contains('..') {
		return error('IPC identifier contains path traversal')
	}
	for ch in name.bytes() {
		if ch == 0 || ch < 0x20 || ch == 0x7f || ch == `/` || ch == `\\` {
			return error('IPC identifier contains disallowed character')
		}
	}
	return name
}

// verify_ipc_dir_permissions enforces that dir is an existing directory (not
// a symlink), owned by os.getuid(), and has strict 0o700 or tighter permissions.
pub fn verify_ipc_dir_permissions(dir string) ! {
	if dir.len == 0 || dir.contains_u8(0) {
		return error('invalid IPC directory path')
	}
	st := os.lstat(dir)!
	if st.get_filetype() != .directory {
		return error('IPC path is not a directory')
	}
	$if !windows {
		if st.uid != u32(os.getuid()) {
			return error('IPC directory is not owned by current user')
		}
		if (st.mode & u32(0o077)) != 0 {
			return error('IPC directory has insecure group/other permissions')
		}
	}
}

// ensure_ipc_dir creates dir with 0o700 permissions if missing and verifies
// ownership and strict owner-only directory permissions.
pub fn ensure_ipc_dir(dir string) ! {
	if dir.len == 0 || dir.contains_u8(0) {
		return error('invalid IPC directory path')
	}
	if !os.exists(dir) {
		os.mkdir_all(dir)!
		$if !windows {
			os.chmod(dir, ipc_dir_mode)!
		}
	}
	verify_ipc_dir_permissions(dir)!
}

// verify_ipc_socket_permissions verifies that the parent directory is 0o700
// owner-only and the socket path is a real Unix socket (not a symlink or
// regular file) owned by os.getuid() with strict 0o600 or tighter permissions.
pub fn verify_ipc_socket_permissions(socket_path string) ! {
	if socket_path.len == 0 || socket_path.contains_u8(0) {
		return error('invalid IPC socket path')
	}
	verify_ipc_dir_permissions(os.dir(socket_path))!
	st := os.lstat(socket_path)!
	$if !windows {
		if st.get_filetype() != .socket {
			return error('IPC path is not a Unix domain socket')
		}
		if st.uid != u32(os.getuid()) {
			return error('IPC socket is not owned by current user')
		}
		if (st.mode & u32(0o077)) != 0 {
			return error('IPC socket has insecure group/other permissions')
		}
	}
}

// peer_credentials queries SO_PEERCRED on Linux or getpeereid on macOS/BSD
// for a connected Unix domain socket descriptor.
pub fn peer_credentials(fd int) !PeerCredentials {
	if fd < 0 {
		return error('invalid IPC socket fd')
	}
	$if windows {
		return PeerCredentials{}
	} $else {
		$if linux {
			mut cred := C.ucred{}
			mut len := u32(sizeof(C.ucred))
			if C.getsockopt(fd, C.SOL_SOCKET, C.SO_PEERCRED, &cred, &len) != 0 {
				return error('failed to query SO_PEERCRED on IPC socket')
			}
			return PeerCredentials{
				uid:     cred.uid
				gid:     cred.gid
				pid:     cred.pid
				has_pid: true
			}
		} $else {
			mut euid := u32(0)
			mut egid := u32(0)
			if C.getpeereid(fd, &euid, &egid) != 0 {
				return error('failed to query peer credentials on IPC socket')
			}
			return PeerCredentials{
				uid:     euid
				gid:     egid
				pid:     -1
				has_pid: false
			}
		}
	}
}

// verify_peer_uid checks peer credentials on fd and rejects any UID other
// than expected_uid.
pub fn verify_peer_uid(fd int, expected_uid u32) !PeerCredentials {
	creds := peer_credentials(fd)!
	$if !windows {
		if creds.uid != expected_uid {
			return error('IPC peer UID ${creds.uid} does not match expected UID ${expected_uid}')
		}
	}
	return creds
}

// verify_current_user_peer checks peer credentials on fd against os.getuid().
pub fn verify_current_user_peer(fd int) !PeerCredentials {
	return verify_peer_uid(fd, u32(os.getuid()))
}

// listen_authenticated_unix_socket binds and listens on an owner-only (0o600)
// Unix domain socket inside a verified 0o700 directory.
pub fn listen_authenticated_unix_socket(socket_path string) !int {
	$if windows {
		return error('Unix IPC sockets are unsupported on Windows')
	} $else {
		if socket_path.len == 0 || socket_path.len > ipc_max_unix_path_len
			|| socket_path.contains_u8(0) {
			return error('invalid IPC socket path')
		}
		ensure_ipc_dir(os.dir(socket_path))!
		if existing := os.lstat(socket_path) {
			if existing.get_filetype() != .socket || existing.uid != u32(os.getuid()) {
				return error('refusing to replace non-socket or foreign IPC path')
			}
			os.rm(socket_path)!
		}
		fd := C.socket(C.AF_UNIX, C.SOCK_STREAM, 0)
		if fd < 0 {
			return error('failed to create Unix IPC socket')
		}
		mut addr := C.sockaddr_un{}
		addr.sun_family = u16(C.AF_UNIX)
		unsafe {
			C.memcpy(&addr.sun_path[0], socket_path.str, socket_path.len)
			addr.sun_path[socket_path.len] = 0
		}
		if C.bind(fd, unsafe { &C.sockaddr(&addr) }, u32(sizeof(C.sockaddr_un))) != 0 {
			os.fd_close(fd)
			return error('failed to bind Unix IPC socket')
		}
		os.chmod(socket_path, ipc_socket_mode) or {
			os.fd_close(fd)
			os.rm(socket_path) or {}
			return err
		}
		verify_ipc_socket_permissions(socket_path) or {
			os.fd_close(fd)
			os.rm(socket_path) or {}
			return err
		}
		if C.listen(fd, 16) != 0 {
			os.fd_close(fd)
			os.rm(socket_path) or {}
			return error('failed to listen on Unix IPC socket')
		}
		return fd
	}
}

// accept_authenticated_unix_client accepts a client socket and verifies that
// the peer UID matches os.getuid(), closing the fd immediately on mismatch.
pub fn accept_authenticated_unix_client(server_fd int) !(int, PeerCredentials) {
	$if windows {
		return error('Unix IPC sockets are unsupported on Windows')
	} $else {
		client_fd := C.accept(server_fd, unsafe { nil }, unsafe { nil })
		if client_fd < 0 {
			return error('failed to accept IPC client')
		}
		creds := verify_current_user_peer(client_fd) or {
			os.fd_close(client_fd)
			return err
		}
		return client_fd, creds
	}
}

// connect_authenticated_unix_socket validates socket/dir permissions and
// non-symlink type before connecting, then verifies server peer UID.
pub fn connect_authenticated_unix_socket(socket_path string) !(int, PeerCredentials) {
	$if windows {
		return error('Unix IPC sockets are unsupported on Windows')
	} $else {
		if socket_path.len == 0 || socket_path.len > ipc_max_unix_path_len
			|| socket_path.contains_u8(0) {
			return error('invalid IPC socket path')
		}
		verify_ipc_socket_permissions(socket_path)!
		fd := C.socket(C.AF_UNIX, C.SOCK_STREAM, 0)
		if fd < 0 {
			return error('failed to create Unix IPC client socket')
		}
		mut addr := C.sockaddr_un{}
		addr.sun_family = u16(C.AF_UNIX)
		unsafe {
			C.memcpy(&addr.sun_path[0], socket_path.str, socket_path.len)
			addr.sun_path[socket_path.len] = 0
		}
		if C.connect(fd, unsafe { &C.sockaddr(&addr) }, u32(sizeof(C.sockaddr_un))) != 0 {
			os.fd_close(fd)
			return error('failed to connect to Unix IPC socket')
		}
		creds := verify_current_user_peer(fd) or {
			os.fd_close(fd)
			return err
		}
		return fd, creds
	}
}
