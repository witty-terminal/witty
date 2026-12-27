module cli

import apprt
import os

fn perform_new_window_ipc(opts NewWindowOptions) !bool {
	class_name := opts.class or { apprt.default_ipc_class() }
	launch := apprt.ClientLaunchArgs{
		class:             opts.class
		working_directory: opts.working_directory
		title:             opts.title
		command_args:      opts.arguments
	}
	ipc_args := launch.to_ipc_arguments()
	if apprt.try_client_new_window(class_name, ipc_args)! {
		return true
	}

	executable := os.executable()
	mut args := []string{}
	if class := opts.class {
		args << '--class=${class}'
	}
	if wd := opts.working_directory {
		if wd.len > 0 {
			args << '--working-directory=${wd}'
		}
	}
	if title := opts.title {
		if title.len > 0 {
			args << '--title=${title}'
		}
	}
	if command := opts.arguments {
		args << '-e'
		args << command
	}
	os.execvp(executable, args)!
	return true
}
