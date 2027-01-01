module termio

import crash
import internal_os
import log
import pty
import time

#insert "@VMODROOT/modules/termio/exec_reader_windows.h"

fn C.ReadFile(handle voidptr, buffer voidptr, size u32, count &u32, overlapped voidptr) bool
fn C.WriteFile(handle voidptr, buffer voidptr, size u32, count &u32, overlapped voidptr) bool
fn C.CancelIoEx(handle voidptr, overlapped voidptr) bool
fn C.witty_pty_peek(handle voidptr, available &u32) bool
fn C.witty_atomic_load_i32(ptr &i32) i32
fn C.witty_atomic_store_i32(ptr &i32, val i32)
fn C.TerminateProcess(handle voidptr, code u32) bool
fn C.GetLastError() u32
fn C.CloseHandle(handle voidptr) bool
fn C.Sleep(ms u32)

// The pinned compiler takes the address of bare voidptr aliases in spawn
// arguments. Copy the handles into the thread payload before this frame exits.
struct WindowsReader {
	fd   pty.Fd
	quit internal_os.PipeFd
	done &WindowsReaderQuitFlag = unsafe { nil }
}

fn run_windows_reader(reader WindowsReader, io &Termio) {
	thread_main_windows_with_done(reader.fd, reader.quit, io, reader.done)
}

fn spawn_reader_windows(fd pty.Fd, quit internal_os.PipeFd, io &Termio, done &WindowsReaderQuitFlag) thread {
	return spawn run_windows_reader(WindowsReader{
		fd:   fd
		quit: quit
		done: done
	}, io)
}

fn spawn_reader(fd pty.Fd, quit internal_os.PipeFd, io &Termio) thread {
	return spawn_reader_windows(fd, quit, io, unsafe { nil })
}

// src/termio/Exec.zig ReadThread.threadMainWindows: blocking reads are only
// interrupted by CancelIoEx; an aborted read checks the separate quit pipe.
pub fn thread_main_windows(fd pty.Fd, quit internal_os.PipeFd, io &Termio) {
	thread_main_windows_with_done(fd, quit, io, unsafe { nil })
}

fn thread_main_windows_with_done(fd pty.Fd, quit internal_os.PipeFd, io &Termio, done &WindowsReaderQuitFlag) {
	mut done_flag := unsafe { done }
	defer {
		if done_flag != unsafe { nil } {
			C.witty_atomic_store_i32(&done_flag.done, 1)
		}
	}
	defer { C.CloseHandle(quit) }
	if io != unsafe { nil } {
		crash.set_thread_state(crash.ThreadState{
			kind:    .io
			surface: io.surface_mailbox.surface
		})
	}
	defer { if io != unsafe { nil } { crash.clear_thread_state() } }
	mut tio := unsafe { io }
	mut buf := []u8{len: pty_batch_coalesce_max_bytes}
	mut coalescer := PtyWakeupCoalescer{}
	for {
		mut quit_bytes := u32(0)
		if !C.witty_pty_peek(quit, &quit_bytes) {
			log.error('quit pipe reader error err=${C.GetLastError()}')
			panic('unexpected quit pipe read error')
		}
		if quit_bytes > 0 {
			log.info('read thread got quit signal')
			break
		}
		mut n := u32(0)
		if !C.ReadFile(fd, unsafe { &buf[0] }, u32(buf.len), &n, unsafe { nil }) {
			code := C.GetLastError()
			if code == 995 { continue } // ERROR_OPERATION_ABORTED
			if code in [38, 109, 232] { break } // EOF or closed pipe
			log.error('io reader error err=${code}')
			panic('unexpected pty read error')
		}
		if n == 0 { break }

		// Drain immediately-available bytes up to 512 KiB via PeekNamedPipe so
		// sustained ConPTY floods coalesce under a single renderer lock and
		// wakeup window while idle reads return immediately.
		mut batch_len := int(n)
		mut has_more := false
		mut saw_eof := false
		mut saw_abort := false
		for batch_len < pty_batch_coalesce_max_bytes {
			mut avail := u32(0)
			if !C.witty_pty_peek(fd, &avail) || avail == 0 {
				break
			}
			to_read := next_pipe_drain_read_len(batch_len, pty_batch_coalesce_max_bytes, avail)
			if to_read <= 0 {
				has_more = true
				break
			}
			mut extra_n := u32(0)
			if !C.ReadFile(fd, unsafe { &buf[batch_len] }, u32(to_read), &extra_n, unsafe { nil }) {
				code := C.GetLastError()
				if code == 995 { // ERROR_OPERATION_ABORTED
					saw_abort = true
					break
				}
				if code in [38, 109, 232] { // EOF or closed pipe
					saw_eof = true
					break
				}
				log.error('io reader error err=${code}')
				panic('unexpected pty read error')
			}
			if extra_n == 0 {
				saw_eof = true
				break
			}
			batch_len += int(extra_n)
		}
		if !saw_eof && !saw_abort && batch_len >= pty_batch_coalesce_max_bytes {
			mut trailing := u32(0)
			if C.witty_pty_peek(fd, &trailing) && trailing > 0 {
				has_more = true
			}
		}

		if tio != unsafe { nil } && batch_len > 0 {
			slice := unsafe { (&buf[0]).vbytes(batch_len) }
			tio.renderer_state.mutex.lock()
			if !isnil(tio.renderer_state.inspector) {
				tio.process_output_locked(slice, false)
			} else {
				tio.reset_cursor_blink_throttled()
				tio.process_output_locked_no_cursor(slice)
			}
			tio.renderer_state.mutex.unlock()

			now := i64(time.sys_mono_now())
			if tio.mark_pty_output_activity(now) && !isnil(tio.mailbox.spsc.queue) {
				tio.mailbox.notify()
			}
			if coalescer.should_wake(has_more, now, pty_batch_wakeup_coalesce_ns) {
				tio.terminal_stream.handler.queue_render() or {
					panic('unreachable: renderer wakeup failed while consuming pty batch: ${err}')
				}
				if has_more {
					// Yield to the renderer thread without risking a coarse Windows timer sleep.
					C.Sleep(u32(0))
				}
			}
		}
		if saw_eof {
			break
		}
	}
	if tio != unsafe { nil } && coalescer.take_pending_flush() {
		tio.terminal_stream.handler.queue_render() or {
			panic('unreachable: renderer wakeup failed while flushing pty batch: ${err}')
		}
	}
}
