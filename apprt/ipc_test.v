module apprt

import encoding.binary
import os

// Test IpcTarget sumtype with class variant.
fn test_ipc_target_class() {
	t := IpcTarget(IpcTargetClass{ class: 'my-ghostty' })
	match t {
		IpcTargetClass {
			assert t.class == 'my-ghostty'
		}
		IpcTargetDetect {
			assert false
		}
	}
}

// Test IpcTarget sumtype with detect variant.
fn test_ipc_target_detect() {
	t := IpcTarget(IpcTargetDetect{})
	match t {
		IpcTargetDetect {
			assert true
		}
		IpcTargetClass {
			assert false
		}
	}
}

// Test IpcNewWindow with arguments.
fn test_ipc_new_window_with_args() {
	nw := IpcNewWindow{ arguments: ['bash', '-c', 'echo hello'] }
	arguments := nw.arguments or { panic('expected arguments') }
	assert arguments.len == 3
	assert arguments[0] == 'bash'
}

// Test IpcNewWindow with absent arguments.
fn test_ipc_new_window_no_args() {
	nw := IpcNewWindow{}
	assert nw.arguments == none
}

// Test IpcAction retains the source union boundary around IpcNewWindow.
fn test_ipc_action() {
	a := IpcAction{
		new_window: IpcNewWindow{ arguments: ['ls'] }
	}
	arguments := a.new_window.arguments or { panic('expected arguments') }
	assert arguments.len == 1
	assert arguments[0] == 'ls'
}

fn test_ipc_target_cval() {
	class_target := IpcTarget(IpcTargetClass{ class: 'my-ghostty' }).cval()
	assert class_target.key == .class
	unsafe {
		assert cstring_to_vstring(class_target.value.class) == 'my-ghostty'
	}
	detect_target := IpcTarget(IpcTargetDetect{}).cval()
	assert detect_target.key == .detect
	unsafe {
		assert isnil(detect_target.value.class)
	}
}

fn test_ipc_new_window_cval_preserves_optional_arguments() {
	none_value := IpcNewWindow{}
	mut none_c := none_value.cval()!
	assert isnil(none_c.arguments)
	none_c.deinit()

	empty_value := IpcNewWindow{ arguments: []string{} }
	mut empty_c := empty_value.cval()!
	assert !isnil(empty_c.arguments)
	unsafe {
		assert isnil(empty_c.arguments[0])
	}
	empty_c.deinit()

	args_value := IpcNewWindow{ arguments: ['echo', 'hello'] }
	mut action_c := IpcAction{ new_window: args_value }.cval()!
	assert action_c.key == .new_window
	mut args_c := unsafe { action_c.value.new_window }
	unsafe {
		assert cstring_to_vstring(args_c.arguments[0]) == 'echo'
		assert cstring_to_vstring(args_c.arguments[1]) == 'hello'
		assert isnil(args_c.arguments[2])
	}
	args_c.deinit()
}

fn test_ipc_c_projection_sizes() {
	assert sizeof(IpcTargetKey) == 4
	assert int(IpcTargetKey.class) == 0
	assert int(IpcTargetKey.detect) == 1
	assert sizeof(IpcActionKey) == 4
	assert u32(IpcActionKey.new_window) == 0
	assert sizeof(IpcTargetCValue) == sizeof(voidptr)
	assert sizeof(IpcActionCValue) == sizeof(voidptr)
	assert sizeof(IpcTargetC) == if sizeof(voidptr) == 8 { 16 } else { 8 }
	assert sizeof(IpcActionC) == if sizeof(voidptr) == 8 { 16 } else { 8 }
}

fn test_ipc_class_and_action_validation() {
	assert validate_ipc_class('com.witty_terminal.witty')! == 'com.witty_terminal.witty'
	for bad in ['', '../evil', 'a/b', 'a\\b', 'bad\x00name', 'bad\nname', 'x'.repeat(ipc_max_class_len + 1)] {
		if _ := validate_ipc_class(bad) {
			assert false, 'expected IPC class rejection: ${bad}'
		}
	}

	// Empty present arguments or NUL bytes or oversized payloads must fail.
	if _ := validate_ipc_action(IpcAction{ new_window: IpcNewWindow{ arguments: []string{} } }) {
		assert false, 'empty arguments list must fail'
	}
	if _ := validate_ipc_action(IpcAction{ new_window: IpcNewWindow{ arguments: ['ok\x00bad'] } }) {
		assert false, 'NUL argument must fail'
	}
	oversized := 'a'.repeat(ipc_max_message_bytes)
	if _ := validate_ipc_action(IpcAction{ new_window: IpcNewWindow{ arguments: [oversized] } }) {
		assert false, 'oversized IPC action must fail'
	}

	// Disallowed action tag in frame must fail.
	mut bad_frame := [u8(0), 0, 0, 99, 0]
	if _ := decode_ipc_frame(bad_frame) {
		assert false, 'disallowed IPC action tag must fail'
	}

	// Valid roundtrip encode/decode.
	action := IpcAction{ new_window: IpcNewWindow{ arguments: ['zsh', '-l'] } }
	wire := encode_ipc_frame(action)!
	assert binary.big_endian_u32(wire[0..4]) == ipc_wire_magic
	body_len := int(binary.big_endian_u32(wire[4..8]))
	decoded := decode_ipc_frame(wire[8..8 + body_len])!
	decoded_args := decoded.new_window.arguments or { panic('expected decoded args') }
	assert decoded_args == ['zsh', '-l']
}

fn test_quick_terminal_ipc_has_no_payload() ! {
	wire := encode_ipc_frame(IpcAction{ tag: .toggle_quick_terminal })!
	assert wire[8..] == [u8(0), 0, 0, 1, 0]
	decoded := decode_ipc_frame(wire[8..])!
	assert decoded.tag == .toggle_quick_terminal
	assert decoded.new_window.arguments == none
	assert decoded.cval()!.key == .toggle_quick_terminal
	if _ := decode_ipc_frame([u8(0), 0, 0, 1, 0, 0]) {
		assert false, 'toggle must reject trailing bytes'
	}
	if _ := encode_ipc_frame(IpcAction{
		tag: .toggle_quick_terminal
		new_window: IpcNewWindow{ arguments: ['-e', 'sh'] }
	}) {
		assert false, 'toggle must reject arguments'
	}
}

fn test_quick_terminal_ipc_client_targets_selected_socket() ! {
	$if !windows {
		root := os.join_path(os.temp_dir(), 'witty-quick-ipc-${os.getpid()}')
		path := os.join_path(root, 'quick.sock')
		old := ipc_socket_override()
		set_ipc_socket_override(path)!
		defer {
			set_ipc_socket_override(old) or {}
			os.rmdir_all(root) or {}
		}
		assert !try_client_toggle_quick_terminal(default_ipc_class())!
		server := listen_secure_ipc_socket(path)!
		defer { os.fd_close(server) }
		assert try_client_toggle_quick_terminal(default_ipc_class())!
		client := accept_secure_ipc_client(server)!
		defer { os.fd_close(client) }
		action := recv_ipc_action(client)!
		assert action.tag == .toggle_quick_terminal
		assert action.new_window.arguments == none
	}
}

fn test_ipc_socket_permissions_and_peer_uid_verification() {
	$if !windows {
		root := os.join_path(os.temp_dir(), 'witty-ipc-sec-${os.getpid()}')
		os.rmdir_all(root) or {}
		defer {
			os.rmdir_all(root) or {}
		}
		sock_dir := os.join_path(root, 'run')
		ensure_secure_ipc_dir(sock_dir)!
		dir_stat := os.lstat(sock_dir)!
		assert (dir_stat.mode & u32(0o777)) == u32(ipc_dir_mode)

		// Insecure group/other permissions on IPC dir must be rejected.
		os.chmod(sock_dir, 0o755)!
		if _ := verify_secure_ipc_dir(sock_dir) {
			assert false, 'expected 0o755 IPC directory to be rejected'
		}
		os.chmod(sock_dir, ipc_dir_mode)!

		// Symlink IPC directory must be rejected.
		link_dir := os.join_path(root, 'link-run')
		os.symlink(sock_dir, link_dir)!
		if _ := verify_secure_ipc_dir(link_dir) {
			assert false, 'expected symlink IPC directory to be rejected'
		}

		// Live Unix domain socket listen, connect, SO_PEERCRED, and frame roundtrip.
		sock_path := os.join_path(sock_dir, 'witty.sock')
		server_fd := listen_secure_ipc_socket(sock_path)!
		defer {
			os.fd_close(server_fd)
		}
		sock_stat := os.lstat(sock_path)!
		assert sock_stat.get_filetype() == .socket
		assert (sock_stat.mode & u32(0o777)) == u32(ipc_socket_mode)

		client_fd := connect_secure_ipc_socket(sock_path)!
		defer {
			os.fd_close(client_fd)
		}
		accepted_fd := accept_secure_ipc_client(server_fd)!
		defer {
			os.fd_close(accepted_fd)
		}
		peer_uid := verify_ipc_peer_uid(accepted_fd)!
		assert peer_uid == u32(os.getuid())

		send_ipc_action(client_fd, IpcAction{
			new_window: IpcNewWindow{ arguments: ['nvim', 'README.md'] }
		})!
		received := recv_ipc_action(accepted_fd)!
		args := received.new_window.arguments or { panic('expected args') }
		assert args == ['nvim', 'README.md']

		// Overly permissive socket mode must be rejected by connect.
		os.chmod(sock_path, 0o666)!
		if bad_fd := connect_secure_ipc_socket(sock_path) {
			os.fd_close(bad_fd)
			assert false, 'expected 0o666 socket to be rejected'
		}
	}
}

fn test_ipc_socket_override_and_systemd_env_validation() ! {
	orig := ipc_socket_override()
	defer {
		set_ipc_socket_override(orig) or {}
	}
	set_ipc_socket_override('/tmp/witty-custom-test.sock')!
	assert ipc_socket_override() == '/tmp/witty-custom-test.sock'
	assert ipc_socket_path('com.witty_terminal.witty')! == '/tmp/witty-custom-test.sock'
	set_ipc_socket_override('')!
	assert ipc_socket_override() == ''

	if _ := set_ipc_socket_override('/' + 'a'.repeat(120) + '.sock') {
		assert false, 'expected sun_path length error'
	}

	assert parse_systemd_listen_fds_env('1234', '1', 1234)
	assert parse_systemd_listen_fds_env(' 1234 ', '2', 1234)
	assert !parse_systemd_listen_fds_env('1234', '1', 9999)
	assert !parse_systemd_listen_fds_env('1234', '0', 1234)
	assert !parse_systemd_listen_fds_env('', '1', 1234)
	assert !parse_systemd_listen_fds_env('1234', '', 1234)
}
