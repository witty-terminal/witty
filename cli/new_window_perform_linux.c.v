module cli

import apprt
import os

fn perform_new_window_ipc(opts NewWindowOptions) !bool {
	class_name := opts.class or { apprt.default_ipc_class() }
	valid_class := apprt.validate_ipc_class(class_name)!
	action := apprt.IpcAction{
		new_window: apprt.IpcNewWindow{ arguments: opts.arguments }
	}
	apprt.validate_ipc_action(action)!
	socket_path := apprt.ipc_socket_path(valid_class)!
	if os.exists(socket_path) {
		if fd := apprt.connect_secure_ipc_socket(socket_path) {
			defer {
				os.fd_close(fd)
			}
			apprt.send_ipc_action(fd, action)!
			return true
		}
	}

	executable := os.executable()
	mut args := []string{}
	if class := opts.class {
		args << '--class=${class}'
	}
	if command := opts.arguments {
		args << '-e'
		args << command
	}
	os.execvp(executable, args)!
	return true
}
