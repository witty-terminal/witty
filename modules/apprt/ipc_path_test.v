module apprt

import os

fn test_ipc_socket_path_validates_class_and_bounds_length() ! {
	default_class := default_ipc_class()
	assert default_class.starts_with('com.witty_terminal.witty')

	path := ipc_socket_path(default_class)!
	assert path.ends_with('.sock')
	assert path.len <= ipc_max_unix_path_len

	long_class := 'com.example.' + 'a'.repeat(100)
	long_path := ipc_socket_path(long_class)!
	assert long_path.len <= ipc_max_unix_path_len

	for bad in ['', '.', '..', '../evil', 'bad/class', 'bad\\class', 'bad\x00class'] {
		if _ := ipc_socket_path(bad) {
			assert false, 'expected invalid IPC class error for ${bad}'
		}
	}

	$if !windows {
		sock_dir := os.join_path(os.temp_dir(), 'witty-ipc-path-test-${os.getpid()}')
		os.rmdir_all(sock_dir) or {}
		defer {
			os.rmdir_all(sock_dir) or {}
		}
		sock_path := os.join_path(sock_dir, 'test.sock')
		server_fd := listen_secure_ipc_socket(sock_path)!
		defer {
			os.fd_close(server_fd)
		}
		client_fd := connect_secure_ipc_socket(sock_path)!
		defer {
			os.fd_close(client_fd)
		}
		accepted_fd := accept_secure_ipc_client(server_fd)!
		defer {
			os.fd_close(accepted_fd)
		}
		action := IpcAction{
			new_window: IpcNewWindow{
				arguments: ['--working-directory=/tmp']
			}
		}
		send_ipc_action(client_fd, action)!
		received := recv_ipc_action(accepted_fd)!
		assert received.new_window.arguments or { []string{} } == ['--working-directory=/tmp']
	} $else {
		if _ := listen_secure_ipc_socket(os.join_path(os.temp_dir(), 'win-ipc.sock')) {
			assert false, 'expected Windows unsupported error'
		}
	}
}

fn test_client_launch_args_and_try_client_new_window() ! {
	parsed := parse_client_launch_args([
		'--class=com.example.client',
		'--working-directory=/tmp',
		'--title=Shared Tab',
		'-e',
		'nvim',
		'README.md',
	])!
	assert parsed.class or { '' } == 'com.example.client'
	assert parsed.working_directory or { '' } == '/tmp'
	assert parsed.title or { '' } == 'Shared Tab'
	assert parsed.command_args or { []string{} } == ['nvim', 'README.md']
	assert parsed.to_ipc_arguments() or { []string{} } == [
		'--working-directory=/tmp',
		'--title=Shared Tab',
		'-e',
		'nvim',
		'README.md',
	]

	// Missing server socket returns false cleanly without error.
	assert !try_client_new_window('com.example.missing-${os.getpid()}', none)!
	assert !try_client_new_window_argv(['--class=com.example.missing-${os.getpid()}'])!
}
