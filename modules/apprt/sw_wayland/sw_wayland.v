module sw_wayland

import apprt
import buildcfg
import configpkg
import core
import os
import os.filelock
import time

// is_supported reports whether the native Wayland wl_shm software backend
// can run in the current OS/environment without OpenGL or EGL.
pub fn is_supported() bool {
	$if linux && !vinix ? {
		return os.getenv('WAYLAND_DISPLAY').trim_space().len > 0
	} $else {
		return false
	}
}

pub fn default_window_class() string {
	debug := buildcfg.mode_string in ['Debug', 'ReleaseSafe']
	return if debug { 'com.witty_terminal.witty-debug' } else { 'com.witty_terminal.witty' }
}

pub fn effective_window_app_id(config &configpkg.Config) string {
	return config.class or { default_window_class() }
}

pub fn effective_window_title(config &configpkg.Config) string {
	if title := config.title {
		if title.len > 0 {
			return title
		}
	}
	return 'Witty'
}

pub fn effective_window_opaque(config &configpkg.Config) bool {
	return config.background_opacity >= 1.0
}

pub fn effective_window_blur(config &configpkg.Config) bool {
	return config.background_opacity < 1.0 && config.background_blur !is configpkg.BackgroundBlurFalse
}

// run starts Witty's native Wayland wl_shm software runtime on Linux.
// It uses the same entrypoint contract as apprt/ui_runtime.run.
pub fn run(mut terminal_app core.App, path string, delay f64) ! {
	$if linux && !vinix ? {
		run_wayland_software(mut terminal_app, path, delay, false, '', false)!
	} $else {
		_ = terminal_app
		_ = path
		_ = delay
		return error('apprt/sw_wayland is only supported on Linux')
	}
}

// run_server starts Witty's native Wayland wl_shm runtime in shared-process mode.
pub fn run_server(mut terminal_app core.App, class_override string) ! {
	$if linux && !vinix ? {
		run_wayland_software(mut terminal_app, '', 0, true, class_override, false)!
	} $else {
		_ = terminal_app
		_ = class_override
		return error('apprt/sw_wayland is only supported on Linux')
	}
}

// A UI runtime using a different display connection can own a dedicated
// Wayland Quick Terminal process. Keep the session alive between IPC toggles.
pub fn run_quick_terminal(mut terminal_app core.App, class_name string) ! {
	$if linux && !vinix ? {
		// Repeated shortcuts can start two clients before either has bound
		// its socket. Only one may create the listener and own the PTY.
		path := apprt.ipc_socket_path(class_name)!
		apprt.ensure_secure_ipc_dir(os.dir(path))!
		mut owner := filelock.new(path + '.lock')
		if !owner.try_acquire() {
			for _ in 0 .. 100 {
				if apprt.try_client_toggle_quick_terminal(class_name)! { return }
				time.sleep(20 * time.millisecond)
			}
			return error('Quick Terminal did not start listening')
		}
		defer { owner.release() }
		if apprt.try_client_toggle_quick_terminal(class_name)! { return }
		run_wayland_software(mut terminal_app, '', 0, true, class_name, true)!
	} $else {
		_ = terminal_app
		_ = class_name
		return error('Quick Terminal layer-shell requires Linux Wayland')
	}
}
