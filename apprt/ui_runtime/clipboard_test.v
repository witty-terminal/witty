module ui_runtime

import apprt
import os
import security

fn test_exec_clipboard_write_pipe_rejects_oversized_nul_and_controls() {
	oversized := 'a'.repeat(security.clipboard_max_payload_bytes + 1)
	assert !exec_clipboard_write_pipe('cat', []string{}, oversized)
	assert !exec_clipboard_write_pipe('cat', []string{}, 'hello\x00world')
	assert !exec_clipboard_write_pipe('cat', []string{}, 'hello\x1b]52;c;AAAA')
	assert !exec_clipboard_write_pipe('cat', []string{}, 'hello\x07bell')
}

fn test_validate_outgoing_clipboard_payload_blocks_esc_and_controls() {
	ok := validate_outgoing_clipboard_payload('line1\tcol2\nline2\r')!
	assert ok == 'line1\tcol2\nline2\r'

	for bad in ['\x1b[31mred', 'bell\x07', 'nul\x00byte', 'del\x7f'] {
		if _ := validate_outgoing_clipboard_payload(bad) {
			assert false, 'expected control/ESC byte rejection for ${bad}'
		}
	}
}

fn test_exec_clipboard_write_pipe_delivers_literal_payload_without_shell() {
	$if !windows {
		dir := os.join_path(os.temp_dir(), 'witty-clip-pipe-${os.getpid()}')
		os.mkdir_all(dir)!
		defer {
			os.rmdir_all(dir) or {}
		}
		out_path := os.join_path(dir, 'captured.txt')
		marker_path := os.join_path(dir, 'pwned')
		payload := 'literal $(touch ${marker_path}) && `touch ${marker_path}` ; echo hi'
		assert exec_clipboard_write_pipe('tee', [out_path], payload)
		assert !os.exists(marker_path)
		assert os.read_file(out_path)! == payload
	}
}

fn test_exec_clipboard_write_pipe_drains_large_stdout_and_stderr_without_deadlock() {
	$if !windows {
		dir := os.join_path(os.temp_dir(), 'witty-clip-drain-${os.getpid()}')
		os.mkdir_all(dir)!
		defer {
			os.rmdir_all(dir) or {}
		}
		out_path := os.join_path(dir, 'large.txt')
		large_payload := 'A'.repeat(256 * 1024)
		// tee writes 256 KiB to stdout (>64 KiB pipe buffer) while reading 256 KiB from stdin.
		assert exec_clipboard_write_pipe('tee', [out_path], large_payload)
		assert os.read_file(out_path)! == large_payload

		// Also verify >128 KiB on stderr does not deadlock write pipe.
		assert exec_clipboard_write_pipe('awk', ['{ n += length($0) } END { for (i = 0; i < 4096; i++) print "1234567890123456789012345678901234567890" > "/dev/stderr" }'], large_payload)
	}
}

fn test_read_clipboard_tool_bounded_reads_and_caps_oversized_output() {
	$if !windows {
		ok := read_clipboard_tool_bounded('printf', ['%s', 'hello clipboard'], false) or {
			assert false, 'expected bounded clipboard read to succeed'
			return
		}
		assert ok == 'hello clipboard'

		// Reject NUL bytes from clipboard tools.
		if _ := read_clipboard_tool_bounded('printf', ['a\\0b'], false) {
			assert false, 'expected NUL byte rejection'
		}

		// Reject output exceeding 1 MiB.
		too_big := 'x'.repeat(security.clipboard_max_payload_bytes + 16)
		if _ := read_clipboard_tool_bounded('printf', ['%s', too_big], false) {
			assert false, 'expected oversized clipboard tool output rejection'
		}

		// >128 KiB stderr must be drained cleanly without blocking stdout.
		clean := read_clipboard_tool_bounded('awk', ['BEGIN { for (i = 0; i < 4096; i++) print "1234567890123456789012345678901234567890" > "/dev/stderr"; printf "clean-stdout" }'], false) or {
			assert false, 'expected bounded read with heavy stderr to succeed'
			return
		}
		assert clean == 'clean-stdout'
	}
}

fn test_clipboard_rate_limiter_throttles_burst() {
	mut state := clipboard_limiter_mut()
	state.mu.lock()
	state.osc52_read = security.RateLimiter.new(2, 60_000)
	state.mu.unlock()

	assert allow_osc52_read()
	assert allow_osc52_read()
	assert !allow_osc52_read()
}

fn test_set_clipboard_falls_back_from_failed_wayland_to_x11() ! {
	$if linux {
		base := os.join_path(os.temp_dir(), 'witty-clip-fallback-${os.getpid()}')
		bin_dir := os.join_path(base, 'bin')
		std_out := os.join_path(base, 'x11_standard.txt')
		sel_out := os.join_path(base, 'x11_primary.txt')
		os.rmdir_all(base) or {}
		os.mkdir_all(bin_dir)!
		defer {
			os.rmdir_all(base) or {}
		}

		// Simulate wl-copy / wl-paste failing inside a dual Wayland + XWayland session.
		wl_copy := os.join_path(bin_dir, 'wl-copy')
		wl_paste := os.join_path(bin_dir, 'wl-paste')
		xclip := os.join_path(bin_dir, 'xclip')
		os.write_file(wl_copy, '#!/bin/sh\nexit 1\n')!
		os.write_file(wl_paste, '#!/bin/sh\nexit 1\n')!
		os.write_file(xclip, '#!/bin/sh\nsel=""\nwhile [ $# -gt 0 ]; do\n  case "$1" in\n    -selection) sel="$2"; shift 2 ;;\n    *) shift ;;\n  esac\ndone\nif [ "$sel" = "primary" ]; then\n  cat > "${sel_out}"\nelse\n  cat > "${std_out}"\nfi\n')!
		os.chmod(wl_copy, 0o755)!
		os.chmod(wl_paste, 0o755)!
		os.chmod(xclip, 0o755)!

		old_path := os.getenv_opt('PATH')
		old_wl := os.getenv_opt('WAYLAND_DISPLAY')
		old_disp := os.getenv_opt('DISPLAY')
		os.setenv('PATH', '${bin_dir}:${old_path or { '/usr/bin:/bin' }}', true)
		os.setenv('WAYLAND_DISPLAY', 'wayland-0', true)
		os.setenv('DISPLAY', ':0', true)
		defer {
			if v := old_path { os.setenv('PATH', v, true) } else { os.unsetenv('PATH') }
			if v := old_wl {
				os.setenv('WAYLAND_DISPLAY', v, true)
			} else {
				os.unsetenv('WAYLAND_DISPLAY')
			}
			if v := old_disp { os.setenv('DISPLAY', v, true) } else { os.unsetenv('DISPLAY') }
		}

		mut state := clipboard_limiter_mut()
		state.mu.lock()
		state.osc52_write = security.RateLimiter.new(security.clipboard_default_rate_limit_events,
			security.clipboard_default_rate_limit_window_ms)
		state.mu.unlock()

		set_clipboard(unsafe { nil }, .standard, [
			apprt.ClipboardContent{
				mime: 'text/plain'
				data: 'witty-std-copy'
			},
		], false)!
		assert os.read_file(std_out)! == 'witty-std-copy'

		set_clipboard(unsafe { nil }, .selection, [
			apprt.ClipboardContent{
				mime: 'text/plain'
				data: 'witty-sel-copy'
			},
		], false)!
		assert os.read_file(sel_out)! == 'witty-sel-copy'
	}
}

fn test_set_clipboard_falls_back_to_kde_klipper_without_wl_xclip_xsel() ! {
	$if linux {
		base := os.join_path(os.temp_dir(), 'witty-clip-klipper-${os.getpid()}')
		bin_dir := os.join_path(base, 'bin')
		captured := os.join_path(base, 'klipper.txt')
		marker := os.join_path(base, 'pwned')
		os.rmdir_all(base) or {}
		os.mkdir_all(bin_dir)!
		defer {
			os.rmdir_all(base) or {}
		}

		// Provide ONLY dbus-send (hiding wl-copy, wl-paste, xclip, xsel, qdbus6, qdbus).
		dbus_send := os.join_path(bin_dir, 'dbus-send')
		dbus_script := '#!/bin/sh\nfor arg in "$@"; do\n  case "$arg" in\n    string:*) printf "%s" "\${arg#string:}" > "${captured}" ;;\n  esac\ndone\n'
		os.write_file(dbus_send, dbus_script)!
		os.chmod(dbus_send, 0o755)!

		old_path := os.getenv_opt('PATH')
		old_wl := os.getenv_opt('WAYLAND_DISPLAY')
		old_disp := os.getenv_opt('DISPLAY')
		old_dbus := os.getenv_opt('DBUS_SESSION_BUS_ADDRESS')
		// Restrict PATH strictly to our fake bin_dir so wl-copy/xclip/xsel are hidden.
		os.setenv('PATH', bin_dir, true)
		os.setenv('WAYLAND_DISPLAY', 'wayland-0', true)
		os.setenv('DISPLAY', ':0', true)
		os.setenv('DBUS_SESSION_BUS_ADDRESS', 'unix:path=/tmp/fake-bus', true)
		defer {
			if v := old_path { os.setenv('PATH', v, true) } else { os.unsetenv('PATH') }
			if v := old_wl {
				os.setenv('WAYLAND_DISPLAY', v, true)
			} else {
				os.unsetenv('WAYLAND_DISPLAY')
			}
			if v := old_disp { os.setenv('DISPLAY', v, true) } else { os.unsetenv('DISPLAY') }
			if v := old_dbus {
				os.setenv('DBUS_SESSION_BUS_ADDRESS', v, true)
			} else {
				os.unsetenv('DBUS_SESSION_BUS_ADDRESS')
			}
		}

		assert !wayland_clipboard_available()
		assert !supports_clipboard(unsafe { nil }, .selection)
		assert supports_clipboard(unsafe { nil }, .standard)

		mut state := clipboard_limiter_mut()
		state.mu.lock()
		state.osc52_write = security.RateLimiter.new(security.clipboard_default_rate_limit_events,
			security.clipboard_default_rate_limit_window_ms)
		state.mu.unlock()

		payload := '-n literal $(touch ${marker}) && "quoted"\nline2'
		set_clipboard(unsafe { nil }, .standard, [
			apprt.ClipboardContent{
				mime: 'text/plain'
				data: payload
			},
		], false)!
		assert !os.exists(marker)
		assert os.read_file(captured)! == payload

		// Also verify klipper read strips dbus-send --print-reply=literal framing.
		os.write_file(dbus_send, '#!/bin/sh\nprintf "   hello-klipper\\n"\n')!
		assert (klipper_clipboard_read(.standard) or { '' }) == 'hello-klipper'

		// Verify qdbus6 fallback works when dbus-send fails and payload has no leading dash.
		os.write_file(dbus_send, '#!/bin/sh\nexit 1\n')!
		qdbus6 := os.join_path(bin_dir, 'qdbus6')
		os.write_file(qdbus6, '#!/bin/sh\nprintf "%s" "$4" > "${captured}"\n')!
		os.chmod(qdbus6, 0o755)!
		assert klipper_clipboard_write(.standard, 'via-qdbus6')
		assert os.read_file(captured)! == 'via-qdbus6'
		assert !klipper_clipboard_write(.standard, '-leading-dash-blocked')
	}
}
