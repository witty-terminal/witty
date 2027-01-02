module apprt

import encoding.binary
import os

$if !windows {
	#flag linux -D_GNU_SOURCE
	#include <fcntl.h>
	#include <sys/socket.h>
	#include <sys/un.h>
	#include <unistd.h>
}

pub const ipc_max_message_bytes = 64 * 1024
pub const ipc_max_arguments = 256
pub const ipc_max_class_len = 128
pub const ipc_dir_mode = 0o700
pub const ipc_socket_mode = 0o600

const ipc_wire_magic = u32(0x57495043) // "WIPC"
const ipc_max_unix_path_len = 103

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
	fn C.umask(mask u32) u32
	fn C.fcntl(fd int, cmd int, arg int) int
}

// ipc.v - Inter-process Communication to a running Witty instance
// from a separate process.
// Translated from ghostty/src/apprt/ipc.zig

// IpcTarget identifies the target instance for IPC.
// In Zig, this is a tagged union: Target = union(Key) { class: [:0]const u8, detect }
pub type IpcTarget = IpcTargetClass | IpcTargetDetect

// IpcTargetClass opens a new window in a custom instance.
// Sync with: ghostty_ipc_target_tag_e
pub struct IpcTargetClass {
pub:
	class string
}

// IpcTargetDetect auto-detects which instance to open a new window in.
pub struct IpcTargetDetect {}

// IpcTargetKey is synchronized with ghostty_ipc_target_tag_e.
pub enum IpcTargetKey as i32 {
	class
	detect
}

// IpcTargetCValue mirrors ghostty_ipc_target_u. Its only data-bearing member
// is the class pointer; detect has no payload.
pub union IpcTargetCValue {
pub:
	class &char = unsafe { nil }
}

// IpcTargetC mirrors ghostty_ipc_target_s.
pub struct IpcTargetC {
pub:
	key   IpcTargetKey
	value IpcTargetCValue
}

// cval converts a target to its C ABI projection.
pub fn (target IpcTarget) cval() IpcTargetC {
	return match target {
		IpcTargetClass {
			IpcTargetC{
				key: .class
				value: IpcTargetCValue{ class: target.class.str }
			}
		}
		IpcTargetDetect {
			IpcTargetC{
				key: .detect
			}
		}
	}
}

// IpcAction represents an IPC action to perform on a running instance.
pub struct IpcAction {
pub:
	tag        IpcActionKey
	new_window IpcNewWindow
}

// IpcNewWindow holds the arguments to pass to Witty for a new window command.
pub struct IpcNewWindow {
pub:
	// A list of command arguments to launch in the new window. If this is
	// absent, the command configured in the config or the user's default
	// shell should be launched.
	//
	// It is an error for this to be present, but zero length.
	arguments ?[]string
}

// IpcNewWindowC mirrors ghostty_ipc_action_new_window_s.
pub struct IpcNewWindowC {
pub mut:
	// Null-terminated list of C strings, or nil when arguments is absent.
	arguments &&char = unsafe { nil }
}

// deinit releases the pointer list allocated by cval. The strings remain
// owned by IpcNewWindow, matching the source contract.
pub fn (mut value IpcNewWindowC) deinit() {
	if !isnil(value.arguments) {
		unsafe { free(value.arguments) }
		value.arguments = unsafe { nil }
	}
}

// cval creates the null-terminated argv projection used by the C ABI.
pub fn (value &IpcNewWindow) cval() !IpcNewWindowC {
	argv := value.arguments or { return IpcNewWindowC{} }
	pointer_count := uint(argv.len) + 1
	if pointer_count > ~uint(0) / sizeof(voidptr) {
		return error('allocation failed')
	}
	bytes := pointer_count * sizeof(voidptr)
	raw := unsafe { malloc(bytes) }
	if isnil(raw) {
		return error('allocation failed')
	}
	mut pointers := &&char(raw)
	unsafe {
		for index, argument in argv {
			pointers[index] = argument.str
		}
		pointers[argv.len] = nil
	}
	return IpcNewWindowC{ arguments: pointers }
}

// IpcActionKey is synchronized with ghostty_ipc_action_tag_e.
pub enum IpcActionKey as u32 {
	new_window
	toggle_quick_terminal
}

// IpcActionCValue mirrors ghostty_ipc_action_u. Only new_window has a payload.
pub union IpcActionCValue {
pub:
	new_window IpcNewWindowC
}

// IpcActionC mirrors ghostty_ipc_action_s.
pub struct IpcActionC {
pub:
	key   IpcActionKey
	value IpcActionCValue
}

// cval converts an action to its C ABI projection.
pub fn (action IpcAction) cval() !IpcActionC {
	if action.tag == .toggle_quick_terminal {
		validate_ipc_action(action)!
		return IpcActionC{ key: action.tag }
	}
	return IpcActionC{
		key: action.tag
		value: IpcActionCValue{ new_window: action.new_window.cval()! }
	}
}

// validate_ipc_class enforces safe IPC instance class names with no path
// traversal, control characters, or NUL bytes.
pub fn validate_ipc_class(class string) !string {
	if class.len == 0 || class.len > ipc_max_class_len {
		return error('invalid IPC class length')
	}
	if class == '.' || class == '..' || class.contains('..') {
		return error('IPC class contains path traversal')
	}
	for ch in class.bytes() {
		if ch == 0 || ch < 0x20 || ch == 0x7f || ch == `/` || ch == `\\` {
			return error('IPC class contains disallowed character')
		}
	}
	return class
}

pub fn validate_ipc_message_bytes(data []u8) ! {
	if data.len == 0 || data.len > ipc_max_message_bytes {
		return error('IPC message size out of bounds (${data.len})')
	}
}

// validate_ipc_action enforces allowlisted actions, argument counts, and
// total payload size bounds.
pub fn validate_ipc_action(action IpcAction) ! {
	if args := action.new_window.arguments {
		if action.tag != .new_window {
			return error('only new_window accepts IPC arguments')
		}
		if args.len == 0 {
			return error('IPC new_window arguments cannot be empty when present')
		}
		if args.len > ipc_max_arguments {
			return error('IPC argument count exceeds limit (${ipc_max_arguments})')
		}
		mut total := 12
		for arg in args {
			if arg.contains_u8(0) {
				return error('IPC argument contains NUL byte')
			}
			total += 4 + arg.len
			if total > ipc_max_message_bytes {
				return error('IPC action payload exceeds ${ipc_max_message_bytes} bytes')
			}
		}
	}
}

// encode_ipc_frame serializes a validated IPC action into a bounded binary frame.
pub fn encode_ipc_frame(action IpcAction) ![]u8 {
	validate_ipc_action(action)!
	mut body := []u8{}
	// Action key (u32 big-endian).
	mut tmp4 := [4]u8{}
	binary.big_endian_put_u32(mut tmp4[..], u32(action.tag))
	body << tmp4[..]

	if args := action.new_window.arguments {
		body << u8(1)
		binary.big_endian_put_u32(mut tmp4[..], u32(args.len))
		body << tmp4[..]
		for arg in args {
			binary.big_endian_put_u32(mut tmp4[..], u32(arg.len))
			body << tmp4[..]
			body << arg.bytes()
		}
	} else {
		body << u8(0)
	}

	validate_ipc_message_bytes(body)!
	mut frame := []u8{cap: 8 + body.len}
	binary.big_endian_put_u32(mut tmp4[..], ipc_wire_magic)
	frame << tmp4[..]
	binary.big_endian_put_u32(mut tmp4[..], u32(body.len))
	frame << tmp4[..]
	frame << body
	return frame
}

// decode_ipc_frame parses and validates a framed IPC action payload.
pub fn decode_ipc_frame(body []u8) !IpcAction {
	validate_ipc_message_bytes(body)!
	if body.len < 5 {
		return error('truncated IPC frame')
	}
	action_tag := binary.big_endian_u32(body[0..4])
	if action_tag == u32(IpcActionKey.toggle_quick_terminal) {
		if body.len != 5 || body[4] != 0 {
			return error('unexpected payload for toggle_quick_terminal')
		}
		return IpcAction{ tag: .toggle_quick_terminal }
	}
	if action_tag != u32(IpcActionKey.new_window) {
		return error('disallowed IPC action tag ${action_tag}')
	}
	has_args := body[4]
	if has_args == 0 {
		if body.len != 5 {
			return error('unexpected trailing bytes in IPC frame')
		}
		return IpcAction{
			new_window: IpcNewWindow{}
		}
	}
	if has_args != 1 || body.len < 9 {
		return error('malformed IPC arguments header')
	}
	arg_count := int(binary.big_endian_u32(body[5..9]))
	if arg_count <= 0 || arg_count > ipc_max_arguments {
		return error('IPC argument count out of range')
	}
	mut pos := 9
	mut args := []string{cap: arg_count}
	for _ in 0 .. arg_count {
		if pos + 4 > body.len {
			return error('truncated IPC argument length')
		}
		arg_len := int(binary.big_endian_u32(body[pos..pos + 4]))
		pos += 4
		if arg_len < 0 || pos + arg_len > body.len {
			return error('truncated IPC argument payload')
		}
		arg_bytes := body[pos..pos + arg_len]
		if arg_bytes.contains(u8(0)) {
			return error('IPC argument contains NUL byte')
		}
		args << arg_bytes.bytestr()
		pos += arg_len
	}
	if pos != body.len {
		return error('unexpected trailing bytes in IPC frame')
	}
	action := IpcAction{
		new_window: IpcNewWindow{ arguments: args }
	}
	validate_ipc_action(action)!
	return action
}

// verify_secure_ipc_dir verifies that dir exists as a real directory (not a
// symlink), is owned by the current user, and has no group/other permissions.
pub fn verify_secure_ipc_dir(dir string) ! {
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

// ensure_secure_ipc_dir creates dir with 0o700 permissions if absent and
// verifies ownership and strict 0o700 permissions.
pub fn ensure_secure_ipc_dir(dir string) ! {
	if dir.len == 0 || dir.contains_u8(0) {
		return error('invalid IPC directory path')
	}
	if !os.exists(dir) {
		os.mkdir_all(dir)!
		$if !windows {
			os.chmod(dir, ipc_dir_mode)!
		}
	}
	verify_secure_ipc_dir(dir)!
}

// verify_secure_ipc_socket_path verifies that the socket parent directory is
// 0o700 owner-only and the socket itself is a real Unix socket owned by the
// current user with 0o600 permissions (no group/other access).
pub fn verify_secure_ipc_socket_path(socket_path string) ! {
	if socket_path.len == 0 || socket_path.contains_u8(0) {
		return error('invalid IPC socket path')
	}
	verify_secure_ipc_dir(os.dir(socket_path))!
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

// verify_ipc_peer_uid checks SO_PEERCRED / getpeereid on a connected Unix
// domain socket and rejects peers whose UID differs from os.getuid().
pub fn verify_ipc_peer_uid(fd int) !u32 {
	if fd < 0 {
		return error('invalid IPC socket fd')
	}
	$if windows {
		return u32(0)
	} $else {
		expected_uid := u32(os.getuid())
		$if linux {
			mut cred := C.ucred{}
			mut len := u32(sizeof(C.ucred))
			if C.getsockopt(fd, C.SOL_SOCKET, C.SO_PEERCRED, &cred, &len) != 0 {
				return error('failed to query SO_PEERCRED on IPC socket')
			}
			if cred.uid != expected_uid {
				return error('IPC peer UID ${cred.uid} does not match current UID ${expected_uid}')
			}
			return cred.uid
		} $else {
			mut euid := u32(0)
			mut egid := u32(0)
			if C.getpeereid(fd, &euid, &egid) != 0 {
				return error('failed to query peer credentials on IPC socket')
			}
			if euid != expected_uid {
				return error('IPC peer UID ${euid} does not match current UID ${expected_uid}')
			}
			return euid
		}
	}
}

// listen_secure_ipc_socket binds and listens on an owner-only Unix domain
// socket inside a verified 0o700 directory.
pub fn listen_secure_ipc_socket(socket_path string) !int {
	$if windows {
		return error('Unix IPC sockets are unsupported on Windows')
	} $else {
		if socket_path.len == 0 || socket_path.len > ipc_max_unix_path_len || socket_path.contains_u8(0) {
			return error('invalid IPC socket path')
		}
		ensure_secure_ipc_dir(os.dir(socket_path))!
		if existing := os.lstat(socket_path) {
			if existing.get_filetype() != .socket || existing.uid != u32(os.getuid()) {
				return error('refusing to replace non-socket or foreign IPC file')
			}
			os.rm(socket_path)!
		}
		fd := C.socket(C.AF_UNIX, C.SOCK_STREAM, 0)
		if fd < 0 {
			return error('failed to create Unix IPC socket')
		}
		flags := C.fcntl(fd, C.F_GETFD, 0)
		if flags >= 0 {
			_ = C.fcntl(fd, C.F_SETFD, flags | C.FD_CLOEXEC)
		}
		mut addr := C.sockaddr_un{}
		addr.sun_family = u16(C.AF_UNIX)
		unsafe {
			C.memcpy(&addr.sun_path[0], socket_path.str, socket_path.len)
			addr.sun_path[socket_path.len] = 0
		}
		old_umask := C.umask(0o177)
		bind_rc := C.bind(fd, unsafe { &C.sockaddr(&addr) }, u32(sizeof(C.sockaddr_un)))
		C.umask(old_umask)
		if bind_rc != 0 {
			os.fd_close(fd)
			return error('failed to bind Unix IPC socket')
		}
		os.chmod(socket_path, ipc_socket_mode) or {
			os.fd_close(fd)
			os.rm(socket_path) or {}
			return err
		}
		verify_secure_ipc_socket_path(socket_path) or {
			os.fd_close(fd)
			os.rm(socket_path) or {}
			return err
		}
		if C.listen(fd, 64) != 0 {
			os.fd_close(fd)
			os.rm(socket_path) or {}
			return error('failed to listen on Unix IPC socket')
		}
		return fd
	}
}

// accept_secure_ipc_client accepts one connection and immediately validates
// peer UID via SO_PEERCRED / getpeereid before returning the client fd.
// parse_systemd_listen_fds_env reports whether LISTEN_PID and LISTEN_FDS match
// the current process and indicate at least one socket-activated descriptor.
pub fn parse_systemd_listen_fds_env(pid_str string, fds_str string, my_pid int) bool {
	if my_pid <= 0 || pid_str.len == 0 || fds_str.len == 0 {
		return false
	}
	listen_pid := pid_str.trim_space().int()
	listen_fds := fds_str.trim_space().int()
	return listen_pid == my_pid && listen_fds >= 1
}

// systemd_listen_fd claims FD 3 (SD_LISTEN_FDS_START) when launched under
// systemd socket activation (`witty-server.socket`). Validates AF_UNIX,
// SOCK_STREAM, and SO_ACCEPTCONN, sets FD_CLOEXEC, and clears LISTEN_* env vars
// so child shells never inherit them.
pub fn systemd_listen_fd() ?int {
	$if linux {
		pid_str := os.getenv('LISTEN_PID')
		fds_str := os.getenv('LISTEN_FDS')
		if !parse_systemd_listen_fds_env(pid_str, fds_str, os.getpid()) {
			return none
		}
		fd := 3 // SD_LISTEN_FDS_START
		mut domain := 0
		mut dlen := u32(sizeof(int))
		if C.getsockopt(fd, C.SOL_SOCKET, C.SO_DOMAIN, &domain, &dlen) != 0 || domain != C.AF_UNIX {
			return none
		}
		mut sock_type := 0
		mut tlen := u32(sizeof(int))
		if C.getsockopt(fd, C.SOL_SOCKET, C.SO_TYPE, &sock_type, &tlen) != 0
			|| sock_type != C.SOCK_STREAM {
			return none
		}
		mut accepting := 0
		mut alen := u32(sizeof(int))
		if C.getsockopt(fd, C.SOL_SOCKET, C.SO_ACCEPTCONN, &accepting, &alen) != 0
			|| accepting == 0 {
			return none
		}
		flags := C.fcntl(fd, C.F_GETFD, 0)
		if flags >= 0 {
			_ = C.fcntl(fd, C.F_SETFD, flags | C.FD_CLOEXEC)
		}
		os.unsetenv('LISTEN_PID')
		os.unsetenv('LISTEN_FDS')
		os.unsetenv('LISTEN_FDNAMES')
		return fd
	} $else {
		return none
	}
}

pub fn accept_secure_ipc_client(server_fd int) !int {
	$if windows {
		return error('Unix IPC sockets are unsupported on Windows')
	} $else {
		client_fd := C.accept(server_fd, unsafe { nil }, unsafe { nil })
		if client_fd < 0 {
			return error('failed to accept IPC client')
		}
		flags := C.fcntl(client_fd, C.F_GETFD, 0)
		if flags >= 0 {
			_ = C.fcntl(client_fd, C.F_SETFD, flags | C.FD_CLOEXEC)
		}
		verify_ipc_peer_uid(client_fd) or {
			os.fd_close(client_fd)
			return err
		}
		return client_fd
	}
}

// connect_secure_ipc_socket verifies socket and parent directory permissions,
// connects, and validates the server peer UID before returning the fd.
pub fn connect_secure_ipc_socket(socket_path string) !int {
	$if windows {
		return error('Unix IPC sockets are unsupported on Windows')
	} $else {
		if socket_path.len == 0 || socket_path.len > ipc_max_unix_path_len || socket_path.contains_u8(0) {
			return error('invalid IPC socket path')
		}
		verify_secure_ipc_socket_path(socket_path)!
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
		verify_ipc_peer_uid(fd) or {
			os.fd_close(fd)
			return err
		}
		return fd
	}
}

pub fn send_ipc_action(fd int, action IpcAction) ! {
	frame := encode_ipc_frame(action)!
	mut offset := 0
	for offset < frame.len {
		written := unsafe { C.write(fd, voidptr(&frame[offset]), frame.len - offset) }
		if written < 0 {
			if C.errno == C.EINTR {
				continue
			}
			return error('failed to write IPC frame')
		}
		if written == 0 {
			return error('IPC socket closed while writing')
		}
		offset += int(written)
	}
}

pub fn recv_ipc_action(fd int) !IpcAction {
	header := read_exact_fd(fd, 8)!
	magic := binary.big_endian_u32(header[0..4])
	if magic != ipc_wire_magic {
		return error('invalid IPC frame magic')
	}
	body_len := binary.big_endian_u32(header[4..8])
	if body_len == 0 || body_len > u32(ipc_max_message_bytes) {
		return error('IPC frame length out of bounds (${body_len})')
	}
	body := read_exact_fd(fd, int(body_len))!
	return decode_ipc_frame(body)
}

fn read_exact_fd(fd int, n int) ![]u8 {
	mut buf := []u8{len: n}
	mut offset := 0
	for offset < n {
		count := unsafe { C.read(fd, voidptr(&buf[offset]), n - offset) }
		if count < 0 {
			if C.errno == C.EINTR {
				continue
			}
			return error('IPC socket read failed')
		}
		if count == 0 {
			return error('unexpected EOF reading IPC frame')
		}
		offset += int(count)
	}
	return buf
}
