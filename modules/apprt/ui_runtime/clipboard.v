module ui_runtime

import apprt
import input
import os
import security
import sync
import ui

$if !windows {
	#include <fcntl.h>
	#include "@VMODROOT/modules/internal_os/posix_poll.h"
	#include <unistd.h>

	struct ClipboardPollFd {
	mut:
		fd      i32
		events  i16
		revents i16
	}

	fn C.witty_posix_poll(fds voidptr, nfds u32, timeout int) int
	fn C.fcntl(fd i32, cmd i32, arg ...voidptr) i32
	fn C.read(fd int, buf voidptr, count uint) int
	fn C.write(fd int, buf voidptr, count uint) int
}

struct ClipboardLimiterState {
mut:
	mu          sync.Mutex
	osc52_read  security.RateLimiter = security.RateLimiter.new(security.clipboard_default_rate_limit_events,
		security.clipboard_default_rate_limit_window_ms)
	osc52_write security.RateLimiter = security.RateLimiter.new(security.clipboard_default_rate_limit_events,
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

fn validate_outgoing_clipboard_payload(data string) !string {
	return security.validate_clipboard_payload(data, security.ClipboardValidationOptions{
		allow_escape:         false
		reject_control_chars: true
		reject_nul:           true
	})
}

$if !windows {
	fn set_fd_nonblocking(fd int) {
		if fd < 0 {
			return
		}
		flags := C.fcntl(i32(fd), i32(C.F_GETFL), unsafe { nil })
		if flags >= 0 {
			_ = C.fcntl(i32(fd), i32(C.F_SETFL), unsafe { voidptr(uint(flags | C.O_NONBLOCK)) })
		}
	}

	fn drain_nonblocking_fd(fd int) bool {
		if fd < 0 {
			return false
		}
		mut sink := [4096]u8{}
		for {
			n := C.read(fd, &sink[0], uint(sink.len))
			if n > 0 {
				continue
			}
			if n == 0 {
				return false
			}
			err_code := C.errno
			if err_code == C.EINTR {
				continue
			}
			if err_code == C.EAGAIN || err_code == C.EWOULDBLOCK {
				return true
			}
			return false
		}
		return false
	}

	fn close_process_pipes(mut process os.Process) {
		for i in 0 .. 3 {
			if process.stdio_fd[i] != -1 {
				os.fd_close(process.stdio_fd[i])
				process.stdio_fd[i] = -1
			}
		}
	}
}

fn exec_clipboard_write_pipe(executable string, args []string, payload string) bool {
	_ := validate_outgoing_clipboard_payload(payload) or { return false }

	exe := resolve_executable_path(executable) or { return false }
	mut process := os.new_process(exe)
	process.set_args(args)
	process.set_redirect_stdio()
	process.run()
	if process.status == .aborted {
		process.close()
		return false
	}

	mut write_ok := true
	$if windows {
		process.stdin_write(payload)
	} $else {
		set_fd_nonblocking(process.stdio_fd[0])
		set_fd_nonblocking(process.stdio_fd[1])
		set_fd_nonblocking(process.stdio_fd[2])

		mut offset := 0
		if payload.len == 0 && process.stdio_fd[0] != -1 {
			os.fd_close(process.stdio_fd[0])
			process.stdio_fd[0] = -1
		}

		for {
			mut pollfds := [3]ClipboardPollFd{}
			mut nfds := 0
			mut stdin_slot := -1
			mut stdout_slot := -1
			mut stderr_slot := -1

			if process.stdio_fd[0] != -1 && offset < payload.len {
				stdin_slot = nfds
				pollfds[nfds] = ClipboardPollFd{
					fd:     i32(process.stdio_fd[0])
					events: i16(C.POLLOUT)
				}
				nfds++
			}
			if process.stdio_fd[1] != -1 {
				stdout_slot = nfds
				pollfds[nfds] = ClipboardPollFd{
					fd:     i32(process.stdio_fd[1])
					events: i16(C.POLLIN)
				}
				nfds++
			}
			if process.stdio_fd[2] != -1 {
				stderr_slot = nfds
				pollfds[nfds] = ClipboardPollFd{
					fd:     i32(process.stdio_fd[2])
					events: i16(C.POLLIN)
				}
				nfds++
			}
			if nfds == 0 {
				break
			}

			timeout_ms := if process.stdio_fd[0] == -1 { 20 } else { 100 }
			ready := C.witty_posix_poll(voidptr(&pollfds[0]), u32(nfds), timeout_ms)
			if ready < 0 {
				if C.errno == C.EINTR {
					continue
				}
				write_ok = false
				break
			}

			if stdout_slot >= 0 && (pollfds[stdout_slot].revents & i16(C.POLLIN | C.POLLHUP | C.POLLERR)) != 0 {
				if !drain_nonblocking_fd(process.stdio_fd[1]) {
					os.fd_close(process.stdio_fd[1])
					process.stdio_fd[1] = -1
				}
			}
			if stderr_slot >= 0 && (pollfds[stderr_slot].revents & i16(C.POLLIN | C.POLLHUP | C.POLLERR)) != 0 {
				if !drain_nonblocking_fd(process.stdio_fd[2]) {
					os.fd_close(process.stdio_fd[2])
					process.stdio_fd[2] = -1
				}
			}
			if stdin_slot >= 0 && (pollfds[stdin_slot].revents & i16(C.POLLOUT | C.POLLERR | C.POLLHUP)) != 0 {
				for offset < payload.len {
					n := unsafe {
						C.write(process.stdio_fd[0], voidptr(&u8(payload.str) + offset),
							uint(payload.len - offset))
					}
					if n > 0 {
						offset += int(n)
						continue
					}
					err_code := C.errno
					if err_code == C.EINTR {
						continue
					}
					if err_code == C.EAGAIN || err_code == C.EWOULDBLOCK {
						break
					}
					write_ok = false
					break
				}
				if !write_ok || offset >= payload.len {
					os.fd_close(process.stdio_fd[0])
					process.stdio_fd[0] = -1
				}
				if !write_ok {
					break
				}
			}
			if process.stdio_fd[0] == -1 && !process.is_alive() {
				_ = drain_nonblocking_fd(process.stdio_fd[1])
				_ = drain_nonblocking_fd(process.stdio_fd[2])
				break
			}
		}
		close_process_pipes(mut process)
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
		set_fd_nonblocking(process.stdio_fd[1])
		set_fd_nonblocking(process.stdio_fd[2])

		mut tmp := [4096]u8{}
		for process.stdio_fd[1] != -1 || process.stdio_fd[2] != -1 {
			mut pollfds := [2]ClipboardPollFd{}
			mut nfds := 0
			mut stdout_slot := -1
			mut stderr_slot := -1

			if process.stdio_fd[1] != -1 {
				stdout_slot = nfds
				pollfds[nfds] = ClipboardPollFd{
					fd:     i32(process.stdio_fd[1])
					events: i16(C.POLLIN)
				}
				nfds++
			}
			if process.stdio_fd[2] != -1 {
				stderr_slot = nfds
				pollfds[nfds] = ClipboardPollFd{
					fd:     i32(process.stdio_fd[2])
					events: i16(C.POLLIN)
				}
				nfds++
			}
			if nfds == 0 {
				break
			}

			ready := C.witty_posix_poll(voidptr(&pollfds[0]), u32(nfds), 100)
			if ready < 0 {
				if C.errno == C.EINTR {
					continue
				}
				break
			}

			if stderr_slot >= 0 && (pollfds[stderr_slot].revents & i16(C.POLLIN | C.POLLHUP | C.POLLERR)) != 0 {
				if !drain_nonblocking_fd(process.stdio_fd[2]) {
					os.fd_close(process.stdio_fd[2])
					process.stdio_fd[2] = -1
				}
			}

			if stdout_slot >= 0 && (pollfds[stdout_slot].revents & i16(C.POLLIN | C.POLLHUP | C.POLLERR)) != 0 {
				for {
					n := C.read(process.stdio_fd[1], &tmp[0], uint(tmp.len))
					if n > 0 {
						if buf.len + int(n) > security.clipboard_max_payload_bytes {
							exceeded = true
							break
						}
						buf << tmp[..int(n)]
						continue
					}
					if n == 0 {
						os.fd_close(process.stdio_fd[1])
						process.stdio_fd[1] = -1
						break
					}
					err_code := C.errno
					if err_code == C.EINTR {
						continue
					}
					if err_code == C.EAGAIN || err_code == C.EWOULDBLOCK {
						break
					}
					os.fd_close(process.stdio_fd[1])
					process.stdio_fd[1] = -1
					break
				}
				if exceeded {
					break
				}
			}
		}
		close_process_pipes(mut process)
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

fn exec_clipboard_tool_argv(executable string, args []string) bool {
	exe := resolve_executable_path(executable) or { return false }
	mut process := os.new_process(exe)
	process.set_args(args)
	process.set_redirect_stdio()
	process.run()
	if process.status == .aborted {
		process.close()
		return false
	}
	$if !windows {
		if process.stdio_fd[0] != -1 {
			os.fd_close(process.stdio_fd[0])
			process.stdio_fd[0] = -1
		}
		set_fd_nonblocking(process.stdio_fd[1])
		set_fd_nonblocking(process.stdio_fd[2])

		for process.stdio_fd[1] != -1 || process.stdio_fd[2] != -1 {
			mut pollfds := [2]ClipboardPollFd{}
			mut nfds := 0
			mut stdout_slot := -1
			mut stderr_slot := -1

			if process.stdio_fd[1] != -1 {
				stdout_slot = nfds
				pollfds[nfds] = ClipboardPollFd{
					fd:     i32(process.stdio_fd[1])
					events: i16(C.POLLIN)
				}
				nfds++
			}
			if process.stdio_fd[2] != -1 {
				stderr_slot = nfds
				pollfds[nfds] = ClipboardPollFd{
					fd:     i32(process.stdio_fd[2])
					events: i16(C.POLLIN)
				}
				nfds++
			}
			if nfds == 0 {
				break
			}
			ready := C.witty_posix_poll(voidptr(&pollfds[0]), u32(nfds), 100)
			if ready < 0 {
				if C.errno == C.EINTR {
					continue
				}
				process.signal_kill()
				close_process_pipes(mut process)
				process.wait()
				process.close()
				return false
			}
			if stdout_slot >= 0 && (pollfds[stdout_slot].revents & i16(C.POLLIN | C.POLLHUP | C.POLLERR)) != 0 {
				if !drain_nonblocking_fd(process.stdio_fd[1]) {
					os.fd_close(process.stdio_fd[1])
					process.stdio_fd[1] = -1
				}
			}
			if stderr_slot >= 0 && (pollfds[stderr_slot].revents & i16(C.POLLIN | C.POLLHUP | C.POLLERR)) != 0 {
				if !drain_nonblocking_fd(process.stdio_fd[2]) {
					os.fd_close(process.stdio_fd[2])
					process.stdio_fd[2] = -1
				}
			}
			if !process.is_alive() {
				_ = drain_nonblocking_fd(process.stdio_fd[1])
				_ = drain_nonblocking_fd(process.stdio_fd[2])
				break
			}
		}
		close_process_pipes(mut process)
	}
	process.wait()
	ok := process.status == .exited && process.code == 0
	process.close()
	return ok
}

const klipper_max_argv_bytes = 120_000

fn has_dbus_session() bool {
	return os.getenv('DBUS_SESSION_BUS_ADDRESS').len > 0 || os.getenv('XDG_RUNTIME_DIR').len > 0
}

fn klipper_available() bool {
	return has_dbus_session()
		&& (has_executable('dbus-send') || has_executable('qdbus6') || has_executable('qdbus'))
}

fn klipper_clipboard_read(clipboard apprt.Clipboard) ?string {
	if clipboard != .standard || !has_dbus_session() {
		return none
	}
	for tool in ['qdbus6', 'qdbus'] {
		if has_executable(tool) {
			if raw := read_clipboard_tool_bounded(tool, [
				'org.kde.klipper',
				'/klipper',
				'org.kde.klipper.klipper.getClipboardContents',
			], true) {
				return if raw.ends_with('\n') { raw[..raw.len - 1] } else { raw }
			}
		}
	}
	if has_executable('dbus-send') {
		if raw := read_clipboard_tool_bounded('dbus-send', [
			'--session',
			'--print-reply=literal',
			'--dest=org.kde.klipper',
			'/klipper',
			'org.kde.klipper.klipper.getClipboardContents',
		], true) {
			trimmed := if raw.ends_with('\n') { raw[..raw.len - 1] } else { raw }
			return if trimmed.starts_with('   ') { trimmed[3..] } else { trimmed }
		}
	}
	return none
}

fn klipper_clipboard_write(clipboard apprt.Clipboard, text string) bool {
	if clipboard != .standard || !has_dbus_session() || text.len > klipper_max_argv_bytes {
		return false
	}
	_ := validate_outgoing_clipboard_payload(text) or { return false }
	// Prefer dbus-send with string: prefix so arbitrary payloads (including
	// leading dashes, newlines, or shell metacharacters) are never parsed as
	// CLI options or interpreted by a shell.
	if has_executable('dbus-send') {
		if exec_clipboard_tool_argv('dbus-send', [
			'--session',
			'--type=method_call',
			'--print-reply',
			'--dest=org.kde.klipper',
			'/klipper',
			'org.kde.klipper.klipper.setClipboardContents',
			'string:${text}',
		]) {
			return true
		}
	}
	if !text.starts_with('-') {
		for tool in ['qdbus6', 'qdbus'] {
			if has_executable(tool) {
				if exec_clipboard_tool_argv(tool, [
					'org.kde.klipper',
					'/klipper',
					'org.kde.klipper.klipper.setClipboardContents',
					text,
				]) {
					return true
				}
			}
		}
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
		if clipboard == .standard && klipper_available() {
			return true
		}
	}
	return ui.clipboard_supported()
}

fn is_untrusted_clipboard_session() bool {
	return os.getenv('SSH_CONNECTION').len > 0 || os.getenv('SSH_CLIENT').len > 0
		|| os.getenv('SSH_TTY').len > 0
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
		}
		if text == '' && os.getenv('DISPLAY').len > 0 {
			text = x11_clipboard_read(clipboard) or { '' }
		}
		if text == '' && clipboard == .standard {
			text = klipper_clipboard_read(clipboard) or { '' }
		}
	}

	text = security.validate_clipboard_payload(text, security.ClipboardValidationOptions{
		allow_escape:         !is_osc52_read
		reject_control_chars: is_osc52_read
		reject_nul:           true
	})!

	// Escalate OSC 52 reads in untrusted/SSH sessions to interactive confirmation.
	if is_osc52_read
		&& security.effective_osc52_read_permission(.allow, is_untrusted_clipboard_session()) == .ask {
		mut app := g_app
		app.dialog = Dialog{
			title:     'Allow reading the clipboard (remote session)?'
			message:   security.sanitize_clipboard_for_display(text, 512)
			button:    'Allow'
			action:    .clipboard
			pane_id:   pane.id
			clipboard: request
		}
		ui.request_refresh()
		return true
	}

	mut app := g_app
	app.deliver_clipboard(pane, request, text)!
	return true
}

// Check the whole broadcast before writing anything. Even if the focused
// terminal uses bracketed paste, another pane may be running a plain shell.
fn (mut app App) deliver_clipboard(source &Pane, request apprt.ClipboardRequest, text string) ! {
	paste := request.tag() == .paste
	targets := if paste { app.input_targets(source) } else { [source] }
	if targets.len == 0 { return }
	broadcast := paste && app.is_broadcast_active()
		&& app.tabs[app.active_tab].pane_by_id(source.id) != none
	mut confirm := broadcast && (!input.is_safe(text) || text.contains('\r'))
	if !confirm {
		for target in targets {
			mut pane := unsafe { target }
			pane.surface.complete_clipboard_request(request, text, false) or {
				if err.msg() !in ['UnauthorizedPaste', 'UnsafePaste', 'BracketedPaste'] { return err }
				confirm = true
				break
			}
		}
	}
	if !confirm { return }
	app.dialog = Dialog{
		title:     if broadcast {
			'Broadcast paste to ${targets.len} panes?'
		} else if paste {
			'Paste into terminal?'
		} else {
			'Allow reading the clipboard?'
		}
		message:   security.sanitize_clipboard_for_display(text, 512)
		button:    if paste { 'Paste' } else { 'Allow' }
		action:    .clipboard
		pane_id:   source.id
		panes:     targets.map(it.id)
		clipboard: request
		payload:   text
		broadcast: broadcast
	}
	ui.request_refresh()
}

// Keep the preview separate from the validated payload. Never extend consent
// to a newly created pane, a different tab, or a changed routing mode.
fn (app &App) confirm_clipboard(dialog Dialog) ! {
	request := dialog.clipboard or { return }
	if request.tag() != .paste {
		mut pane := app.pane_by_id(dialog.pane_id) or { return }
		pane.surface.complete_clipboard_request(request, dialog.payload, true)!
		return
	}
	source := app.active_pane() or { return }
	if source.id != dialog.pane_id || app.is_broadcast_active() != dialog.broadcast { return }
	targets := app.input_targets(source)
	if targets.map(it.id) != dialog.panes { return }
	for target in targets {
		mut pane := unsafe { target }
		pane.surface.complete_clipboard_request(request, dialog.payload, true)!
	}
}

fn set_clipboard(data voidptr, clipboard apprt.Clipboard, contents []apprt.ClipboardContent, confirm bool) ! {
	pane := unsafe { &Pane(data) }
	for content in contents {
		if !content.mime.starts_with('text/plain') { continue }
		if !allow_osc52_write() {
			return error('clipboard write rate limit exceeded')
		}
		validated := validate_outgoing_clipboard_payload(content.data)!
		if confirm {
			mut app := g_app
			app.dialog = Dialog{
				title:     'Allow writing to the clipboard?'
				message:   security.sanitize_clipboard_for_display(validated, 512)
				payload:   validated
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
				}
				if !ok && os.getenv('DISPLAY').len > 0 {
					ok = x11_clipboard_write(clipboard, validated)
				}
				if !ok && clipboard == .standard {
					ok = klipper_clipboard_write(clipboard, validated)
				}
			}
			if !ok { return error('could not update the system clipboard') }
		}
		return
	}
}
