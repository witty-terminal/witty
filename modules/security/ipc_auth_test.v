module security

import os

fn test_validate_ipc_identifier_rejects_traversal_and_controls() {
	assert validate_ipc_identifier('witty-session-01')! == 'witty-session-01'
	for bad in ['', '.', '..', '../escape', 'dir/name', 'dir\\name', 'bad\x00id', 'bad\nid',
		'x'.repeat(ipc_max_session_name_len + 1)] {
		if _ := validate_ipc_identifier(bad) {
			assert false, 'expected IPC identifier rejection for ${bad}'
		}
	}
}

fn test_ipc_dir_and_socket_permissions_and_peer_uid_auth() {
	$if !windows {
		root := os.join_path(os.temp_dir(), 'witty-sec-ipc-${os.getpid()}')
		os.rmdir_all(root) or {}
		defer {
			os.rmdir_all(root) or {}
		}

		sock_dir := os.join_path(root, 'run')
		ensure_ipc_dir(sock_dir)!
		dir_stat := os.lstat(sock_dir)!
		assert (dir_stat.mode & u32(0o777)) == u32(ipc_dir_mode)

		// Group/world-accessible directory must be rejected.
		os.chmod(sock_dir, 0o750)!
		if _ := verify_ipc_dir_permissions(sock_dir) {
			assert false, 'expected 0o750 directory rejection'
		}
		os.chmod(sock_dir, ipc_dir_mode)!

		// Symlink directory must be rejected.
		link_dir := os.join_path(root, 'link-run')
		os.symlink(sock_dir, link_dir)!
		if _ := verify_ipc_dir_permissions(link_dir) {
			assert false, 'expected symlink directory rejection'
		}

		// Refusing to overwrite a regular file as a socket.
		regular_file := os.join_path(sock_dir, 'regular.sock')
		os.write_file(regular_file, 'not a socket')!
		if fd := listen_authenticated_unix_socket(regular_file) {
			os.fd_close(fd)
			assert false, 'must refuse replacing non-socket file'
		}
		os.rm(regular_file)!

		// Authenticated socket bind, connect, accept, and SO_PEERCRED / getpeereid check.
		sock_path := os.join_path(sock_dir, 'mcp.sock')
		server_fd := listen_authenticated_unix_socket(sock_path)!
		defer {
			os.fd_close(server_fd)
		}
		sock_stat := os.lstat(sock_path)!
		assert sock_stat.get_filetype() == .socket
		assert (sock_stat.mode & u32(0o777)) == u32(ipc_socket_mode)

		client_fd, server_creds := connect_authenticated_unix_socket(sock_path)!
		defer {
			os.fd_close(client_fd)
		}
		assert server_creds.uid == u32(os.getuid())

		accepted_fd, client_creds := accept_authenticated_unix_client(server_fd)!
		defer {
			os.fd_close(accepted_fd)
		}
		assert client_creds.uid == u32(os.getuid())
		$if linux {
			assert client_creds.has_pid
			assert client_creds.pid == i32(os.getpid())
		}

		// Mismatched expected UID must fail cleanly.
		mismatch_uid := u32(os.getuid()) + 1
		if _ := verify_peer_uid(accepted_fd, mismatch_uid) {
			assert false, 'expected peer UID mismatch rejection'
		}

		// Symlink pointing to valid socket must be rejected before connecting.
		sym_sock := os.join_path(sock_dir, 'sym.sock')
		os.symlink(sock_path, sym_sock)!
		if bad_fd, _ := connect_authenticated_unix_socket(sym_sock) {
			os.fd_close(bad_fd)
			assert false, 'expected symlink socket rejection'
		}

		// Overly permissive socket mode must be rejected before connecting.
		os.chmod(sock_path, 0o660)!
		if bad_fd, _ := connect_authenticated_unix_socket(sock_path) {
			os.fd_close(bad_fd)
			assert false, 'expected 0o660 socket rejection'
		}
	}
}
