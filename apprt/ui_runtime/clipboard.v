module ui_runtime

import apprt
import os
import security
import sync
import ui

struct ClipboardLimiterState {
mut:
	mu           sync.Mutex
	osc52_read   security.RateLimiter = security.RateLimiter.new(security.clipboard_default_rate_limit_events,
		security.clipboard_default_rate_limit_window_ms)
	osc52_write  security.RateLimiter = security.RateLimiter.new(security.clipboard_default_rate_limit_events,
		security.clipboard_default_rate_limit_window_ms)
}

const clipboard_limiter = &ClipboardLimiterState{}

fn clipboard_limiter_mut() &ClipboardLimiterState {
	return unsafe { &ClipboardLimiterState(clipboard_limiter) }
}

fn allow_osc52_read() bool {
	mut state := clipboard_limiter_mut()
	state.mu.lock()
	defer {
		state.mu.unlock()
	}
	return state.osc52_read.allow_now()
}

fn allow_osc52_write() bool {
	mut state := clipboard_limiter_mut()
	state.mu.lock()
	defer {
		state.mu.unlock()
	}
	return state.osc52_write.allow_now()
}

fn has_executable(name string) bool {
	return (os.find_abs_path_of_executable(name) or { '' }).len > 0
}

fn resolve_executable_path(name string) ?string {
	if os.is_abs_path(name) && os.is_executable(name) {
		return name
	}
	found := os.find_abs_path_of_executable(name) or { return none }
	if found.len == 0 {
		return none
	}
	return found
}

fn write_all_fd(fd int, data string) bool {
	if fd < 0 {
		return false
	}
	$if windows {
		return false
	} $else {
		mut offset := 0
		for offset < data.len {
			remaining := data.len - offset
			written := unsafe { C.write(fd, voidptr(&u8(data.str) + offset), remaining) }
			if written < 0 {
				if C.errno == C.EINTR {
					continue
				}
				return false
			}
			if written == 0 {
				return false
			}
			offset += int(written)
		}
		return true
	}
}

fn exec_clipboard_write_pipe(executable string, args []string, payload string) bool {
	_ := security.validate_clipboard_payload(payload, security.ClipboardValidationOptions{
		allow_escape:         true
		reject_control_chars: false
		reject_nul:           true
	}) or { return false }

	exe := resolve_executable_path(executable) or { return false }
	mut process := os.new_process(exe)
	process.set_args(args)
	process.set_redirect_stdio()
	process.run()
	if process.status == .aborted {
		process.close()
		return false
	}

	mut write_ok := false
	$if windows {
		process.stdin_write(payload)
		write_ok = true
	} $else {
		write_ok = write_all_fd(process.stdio_fd[0], payload)
		if process.stdio_fd[0] != -1 {
			os.fd_close(process.stdio_fd[0])
			process.stdio_fd[0] = -1
		}
	}

	if !write_ok {
		process.signal_kill()
		process.wait()
		process.close()
		return false
	}
	process.wait()
	ok := process.status == .exited && process.code == 0
	process.close()
	return ok
}

fn read_clipboard_tool_bounded(executable string, args []string, allow_escape bool) ?string {
	exe := resolve_executable_path(executable) or { return none }
	mut process := os.new_process(exe)
	process.set_args(args)
	process.set_redirect_stdio()
	process.run()
	if process.status == .aborted {
		process.close()
		return none
	}

	mut buf := []u8{}
	mut exceeded := false
	$if windows {
		out := process.stdout_slurp()
		if out.len > security.clipboard_max_payload_bytes {
			exceeded = true
		} else {
			buf << out.bytes()
		}
	} $else {
		if process.stdio_fd[0] != -1 {
			os.fd_close(process.stdio_fd[0])
			process.stdio_fd[0] = -1
		}
		for {
			chunk, count := os.fd_read(process.stdio_fd[1], 4096)
			if count <= 0 {
				break
			}
			if buf.len + count > security.clipboard_max_payload_bytes {
				exceeded = true
				break
			}
			buf << chunk.bytes()
		}
		for i in 1 .. 3 {
			if process.stdio_fd[i] != -1 {
				os.fd_close(process.stdio_fd[i])
				process.stdio_fd[i] = -1
			}
		}
	}

	if exceeded {
		process.signal_kill()
		process.wait()
		process.close()
		return none
	}
	process.wait()
	exit_ok := process.status == .exited && process.code == 0
	process.close()
	if !exit_ok {
		return none
	}
	return security.validate_clipboard_payload(buf.bytestr(), security.ClipboardValidationOptions{
		allow_escape:         allow_escape
		reject_control_chars: !allow_escape
		reject_nul:           true
	}) or { return none }
}

pub fn wayland_clipboard_available() bool {
	return os.getenv('WAYLAND_DISPLAY').len > 0 && has_executable('wl-copy')
		&& has_executable('wl-paste')
}

fn wayland_clipboard_read(clipboard apprt.Clipboard) ?string {
	if os.getenv('WAYLAND_DISPLAY').len == 0 {
		return none
	}
	mut args := ['--no-newline']
	if clipboard == .selection {
		args << '--primary'
	}
	return read_clipboard_tool_bounded('wl-paste', args, true)
}

fn wayland_clipboard_write(clipboard apprt.Clipboard, text string) bool {
	if os.getenv('WAYLAND_DISPLAY').len == 0 {
		return false
	}
	mut args := []string{}
	if clipboard == .selection {
		args << '--primary'
	}
	return exec_clipboard_write_pipe('wl-copy', args, text)
}

fn x11_clipboard_read(clipboard apprt.Clipboard) ?string {
	if os.getenv('DISPLAY').len == 0 {
		return none
	}
	sel := if clipboard == .selection { 'primary' } else { 'clipboard' }
	if has_executable('xclip') {
		return read_clipboard_tool_bounded('xclip', ['-o', '-selection', sel], true)
	}
	if has_executable('xsel') {
		flag := if clipboard == .selection { '--primary' } else { '--clipboard' }
		return read_clipboard_tool_bounded('xsel', ['--output', flag], true)
	}
	return none
}

fn x11_clipboard_write(clipboard apprt.Clipboard, text string) bool {
	if os.getenv('DISPLAY').len == 0 {
		return false
	}
	sel := if clipboard == .selection { 'primary' } else { 'clipboard' }
	if has_executable('xclip') {
		return exec_clipboard_write_pipe('xclip', ['-i', '-selection', sel], text)
	}
	if has_executable('xsel') {
		flag := if clipboard == .selection { '--primary' } else { '--clipboard' }
		return exec_clipboard_write_pipe('xsel', ['--input', flag], text)
	}
	return false
}

fn supports_clipboard(_ voidptr, clipboard apprt.Clipboard) bool {
	$if !linux {
		if clipboard != .standard { return false }
	}
	$if linux {
		if wayland_clipboard_available() {
			return true
		}
	}
	return ui.clipboard_supported()
}

fn clipboard_request(data voidptr, clipboard apprt.Clipboard, request apprt.ClipboardRequest) !bool {
	mut pane := unsafe { &Pane(data) }
	is_osc52_read := request.tag() != .paste
	if is_osc52_read && !allow_osc52_read() {
		return error('clipboard read rate limit exceeded')
	}

	mut text := if clipboard == .standard {
		ui.clipboard_text() or { '' }
	} else {
		ui.primary_selection_text() or { '' }
	}
	$if linux {
		if text == '' && os.getenv('WAYLAND_DISPLAY').len > 0 {
			text = wayland_clipboard_read(clipboard) or { '' }
		} else if text == '' && os.getenv('DISPLAY').len > 0 {
			text = x11_clipboard_read(clipboard) or { '' }
		}
	}

	text = security.validate_clipboard_payload(text, security.ClipboardValidationOptions{
		allow_escape:         !is_osc52_read
		reject_control_chars: is_osc52_read
		reject_nul:           true
	})!

	pane.surface.complete_clipboard_request(request, text, false) or {
		if err.msg() !in ['UnauthorizedPaste', 'UnsafePaste', 'BracketedPaste'] { return err }
		mut app := g_app
		app.dialog = Dialog{
			title:     if request.tag() == .paste {
				'Paste into terminal?'
			} else {
				'Allow reading the clipboard?'
			}
			message:   security.sanitize_clipboard_for_display(text, 512)
			button:    if request.tag() == .paste { 'Paste' } else { 'Allow' }
			action:    .clipboard
			pane_id:   pane.id
			clipboard: request
		}
		ui.request_refresh()
	}
	return true
}

fn set_clipboard(data voidptr, clipboard apprt.Clipboard, contents []apprt.ClipboardContent, confirm bool) ! {
	pane := unsafe { &Pane(data) }
	for content in contents {
		if !content.mime.starts_with('text/plain') { continue }
		if !allow_osc52_write() {
			return error('clipboard write rate limit exceeded')
		}
		validated := security.validate_clipboard_payload(content.data, security.ClipboardValidationOptions{
			allow_escape:         !confirm
			reject_control_chars: confirm
			reject_nul:           true
		})!
		if confirm {
			mut app := g_app
			app.dialog = Dialog{
				title:     'Allow writing to the clipboard?'
				message:   security.sanitize_clipboard_for_display(validated, 512)
				button:    'Allow'
				action:    .clipboard
				pane_id:   pane.id
				clipboard: apprt.ClipboardRequestOsc52Write{ clipboard: clipboard }
			}
			ui.request_refresh()
		} else {
			mut ok := if clipboard == .standard {
				ui.set_clipboard_text(validated)
			} else {
				ui.set_primary_selection(validated)
			}
			$if linux {
				if !ok && os.getenv('WAYLAND_DISPLAY').len > 0 {
					ok = wayland_clipboard_write(clipboard, validated)
				} else if !ok && os.getenv('DISPLAY').len > 0 {
					ok = x11_clipboard_write(clipboard, validated)
				}
			}
			if !ok { return error('could not update the system clipboard') }
		}
		return
	}
}
