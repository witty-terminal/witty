module termio

import crash
import internal_os
import log
import os
import pty
import time

#include "@VMODROOT/modules/termio/exec_reader_nix.h"

fn C.witty_pty_ring_create(slot_cap uint) voidptr
fn C.witty_pty_ring_free(ring voidptr)
fn C.witty_pty_ring_acquire_slot(ring voidptr, out_buf &&u8) int
fn C.witty_pty_ring_commit_slot(ring voidptr, len uint)
fn C.witty_pty_ring_finish(ring voidptr)
fn C.witty_pty_ring_consumer_idle(ring voidptr) int
fn C.witty_pty_ring_consume_begin(ring voidptr, out_buf &&u8, out_len &uint) int
fn C.witty_pty_ring_consume_end(ring voidptr)
fn C.witty_pty_ring_consume_end_n(ring voidptr, count u64)
fn C.witty_pty_ring_peek_at(ring voidptr, offset u64, out_buf &&u8, out_len &uint) int
fn C.witty_pty_ring_has_more(ring voidptr) int
fn C.witty_pty_ring_idle_fd(ring voidptr) int
fn C.witty_pty_ring_set_producer_polling(ring voidptr, polling int)
fn C.witty_pty_ring_drain_idle_pipe(ring voidptr)
fn C.witty_pty_ring_notify_consumer_idle(ring voidptr)
fn C.witty_pty_ring_consumer_waiting(ring voidptr) int
fn C.witty_atomic_load_i32(ptr &i32) i32
fn C.witty_atomic_store_i32(ptr &i32, val i32)
fn C.witty_atomic_exchange_i32(ptr &i32, val i32) i32

pub const pty_read_buf_size = 65536
pub const pty_batch_max_bytes = 262144
const pty_coalesce_drain_max_bytes = 524288
const pty_wakeup_coalesce_ns = i64(16_000_000)

fn spawn_reader(fd pty.Fd, quit internal_os.PipeFd, io &Termio) thread {
	return spawn thread_main_posix(fd, quit, io)
}

fn reader_consumer_main(ring voidptr, io &Termio) {
	$if macos {
		internal_os.set_qos_class(.user_initiated) or {}
	}
	mut tio := unsafe { io }
	mut last_wakeup_ns := i64(0)
	mut pending_wakeup := false

	for {
		mut buf_ptr := unsafe { &u8(nil) }
		mut buf_len := uint(0)
		if C.witty_pty_ring_has_more(ring) == 0 {
			C.witty_pty_ring_notify_consumer_idle(ring)
		}
		if C.witty_pty_ring_consume_begin(ring, &buf_ptr, &buf_len) == 0 {
			break
		}

		// Coalesce multiple queued ring slots up to 1 MiB under a single
		// renderer_state.mutex acquisition when the inspector is inactive,
		// eliminating per-64 KiB lock roundtrips and timer sleep penalties.
		mut slots_consumed := u64(1)
		mut total_bytes := int(buf_len)
		tio.renderer_state.mutex.lock()
		if !isnil(tio.renderer_state.inspector) {
			if buf_len > 0 {
				slice := unsafe { buf_ptr.vbytes(int(buf_len)) }
				tio.process_output_locked(slice, false)
			}
		} else {
			tio.reset_cursor_blink_throttled()
			if buf_len > 0 {
				slice := unsafe { buf_ptr.vbytes(int(buf_len)) }
				tio.process_output_locked_no_cursor(slice)
			}
			for total_bytes < pty_coalesce_drain_max_bytes {
				mut next_ptr := unsafe { &u8(nil) }
				mut next_len := uint(0)
				if C.witty_pty_ring_peek_at(ring, slots_consumed, &next_ptr, &next_len) == 0 {
					break
				}
				slots_consumed += 1
				if next_len > 0 {
					next_slice := unsafe { next_ptr.vbytes(int(next_len)) }
					tio.process_output_locked_no_cursor(next_slice)
					total_bytes += int(next_len)
				}
			}
		}
		tio.renderer_state.mutex.unlock()
		C.witty_pty_ring_consume_end_n(ring, slots_consumed)

		if total_bytes > 0 {
			more := C.witty_pty_ring_has_more(ring) != 0
			now := i64(time.sys_mono_now())
			mut notify_writer := tio.mark_pty_output_activity(now)
			if C.witty_atomic_load_i32(&tio.termios_quiesced) != 0
				&& C.witty_atomic_exchange_i32(&tio.termios_quiesced, 0) != 0 {
				notify_writer = true
			}
			if notify_writer {
				tio.mailbox.notify()
			}
			mut sent_wakeup := false
			// Wake immediately when the ring drains (sub-ms interactive latency)
			// or when the coalescing window has elapsed during sustained floods.
			if !more || last_wakeup_ns == 0 || (now - last_wakeup_ns) >= pty_wakeup_coalesce_ns {
				tio.terminal_stream.handler.queue_render() or {
					panic('unreachable: renderer wakeup failed while consuming pty batch: ${err}')
				}
				last_wakeup_ns = now
				pending_wakeup = false
				sent_wakeup = true
			} else {
				pending_wakeup = true
			}

			// Under sustained floods, briefly deschedule once per 16 ms frame
			// boundary so a waiting renderer thread can win the futex handoff
			// without starving across consecutive coalesced batches.
			if more && sent_wakeup {
				time.sleep(20 * time.microsecond)
			}
		}
	}

	if pending_wakeup {
		tio.terminal_stream.handler.queue_render() or {
			panic('unreachable: renderer wakeup failed while flushing pty batch: ${err}')
		}
	}
}

pub fn thread_main_posix(fd int, quit int, io &Termio) {
	// Always close our end of the pipe when we exit.
	defer {
		C.close(quit)
	}

	$if macos || ios {
		internal_os.set_thread_name('io-reader')
		internal_os.set_qos_class(.user_initiated) or {}
	}

	has_crash_state := io != unsafe { nil }
	if has_crash_state {
		crash.set_thread_state(crash.ThreadState{
			kind:    .io
			surface: io.surface_mailbox.surface
		})
	}
	defer {
		if has_crash_state {
			crash.clear_thread_state()
		}
	}

	mut tio := unsafe { io }
	ring := if tio != unsafe { nil } {
		C.witty_pty_ring_create(uint(pty_batch_max_bytes))
	} else {
		unsafe { nil }
	}
	if tio != unsafe { nil } && ring == unsafe { nil } {
		panic('failed to allocate pty reader ring buffer')
	}
	if ring != unsafe { nil } {
		consumer := spawn reader_consumer_main(ring, tio)
		defer {
			C.witty_pty_ring_finish(ring)
			consumer.wait()
			C.witty_pty_ring_free(ring)
		}
		thread_main_posix_loop(fd, quit, ring, io)
	} else {
		thread_main_posix_loop(fd, quit, unsafe { nil }, io)
	}
}

fn thread_main_posix_loop(fd int, quit int, ring voidptr, io &Termio) {

	// Set the fd to non-blocking so we can try to read in a tight loop
	// and only fall back to poll when there's no data.
	flags := C.fcntl(fd, f_getfl, 0)
	if flags >= 0 {
		if C.fcntl(fd, f_setfl, flags | o_nonblock) < 0 {
			log.warn('read thread failed to set flags err=${os.posix_get_error_msg(C.errno)}')
			log.warn("this isn't a fatal error, but may cause performance issues")
		}
	} else {
		log.warn('read thread failed to get flags err=${os.posix_get_error_msg(C.errno)}')
		log.warn("this isn't a fatal error, but may cause performance issues")
	}

	// Build up the list of fds we're going to poll. We watch for data
	// on the pty fd, our quit notification pipe, and the idle-parser wake pipe.
	idle_fd := if ring != unsafe { nil } { C.witty_pty_ring_idle_fd(ring) } else { -1 }
	mut pollfds := [3]PollFd{}
	pollfds[0] = PollFd{
		fd:      i32(fd)
		events:  pollin
		revents: 0
	}
	pollfds[1] = PollFd{
		fd:      i32(quit)
		events:  pollin
		revents: 0
	}
	pollfds[2] = PollFd{
		fd:      i32(idle_fd)
		events:  pollin
		revents: 0
	}
	bridge_count := if idle_fd >= 0 { u32(3) } else { u32(2) }

	mut drain_buf := if ring == unsafe { nil } {
		[]u8{len: pty_read_buf_size}
	} else {
		[]u8{}
	}
	mut saw_eof := false
	mut render_deferral := PtyRenderDeferral{}
	defer {
		// The last batch of a closing PTY must still reach the screen.
		if render_deferral.take_pending() && io != unsafe { nil } {
			mut tio := unsafe { io }
			tio.terminal_stream.handler.queue_render() or {
				log.warn('renderer wakeup failed while closing the pty reader: ${err}')
			}
		}
	}
	for {
		// Inner loop: drain non-blocking reads directly into preallocated ring
		// slots so PTY I/O overlaps with VT parsing and renderer mutex handoffs.
		for {
			mut slot_ptr := unsafe { &u8(nil) }
			if ring != unsafe { nil } {
				if C.witty_pty_ring_acquire_slot(ring, &slot_ptr) == 0 {
					return
				}
			} else {
				slot_ptr = unsafe { &drain_buf[0] }
			}

			// Adaptive batch target: if the consumer is idle, commit after the
			// first 64 KiB read so parsing begins immediately in parallel;
			// while the consumer is busy, coalesce up to 256 KiB per slot.
			batch_limit := if ring != unsafe { nil }
				&& C.witty_pty_ring_consumer_idle(ring) != 0 {
				pty_read_buf_size
			} else {
				pty_batch_max_bytes
			}

			mut batch_len := 0
			mut retries_left := 0
			mut eof := false
			mut mid_write := false
			for batch_len < batch_limit {
				remaining := batch_limit - batch_len
				chunk_limit := if ring == unsafe { nil } && remaining > drain_buf.len {
					drain_buf.len
				} else if remaining < pty_read_buf_size {
					remaining
				} else {
					pty_read_buf_size
				}
				dest := unsafe {
					if ring != unsafe { nil } {
						slot_ptr + batch_len
					} else {
						&drain_buf[0]
					}
				}
				n := C.witty_read_retry(fd, dest, uint(chunk_limit))
				if n < 0 {
					match C.witty_read_error_kind() {
						// No more data: commit immediately when the parser is idle (zero
						// latency for interactive typing and CSI 6n DSR), or bridge up to
						// 1 ms while the parser is busy, waking immediately via idle_pipe
						// if the parser finishes and waits for data.
						1 {
							// Darwin often wakes the writer between short PTY reads.
							// Give it a bounded chance to refill before sleeping.
							$if macos {
								if retries_left > 0 {
									retries_left--
									continue
								}
							}
							if ring == unsafe { nil } || batch_len == 0 || batch_len >= batch_limit
								|| C.witty_pty_ring_consumer_idle(ring) != 0 {
								break
							}
							if idle_fd >= 0 {
								C.witty_pty_ring_set_producer_polling(ring, 1)
								if C.witty_pty_ring_consumer_waiting(ring) != 0 {
									C.witty_pty_ring_set_producer_polling(ring, 0)
									break
								}
								pollfds[0].revents = 0
								pollfds[1].revents = 0
								pollfds[2].revents = 0
								bridge_res := C.witty_posix_poll(&pollfds[0], bridge_count,
									1)
								C.witty_pty_ring_set_producer_polling(ring, 0)
								if bridge_res > 0 {
									if (pollfds[1].revents & pollin) != 0 {
										log.info('read thread got quit signal')
										return
									}
									if (pollfds[2].revents & pollin) != 0 {
										C.witty_pty_ring_drain_idle_pipe(ring)
										break
									}
									if (pollfds[0].revents & pollin) != 0 {
										continue
									}
								}
							}
							break
						}
						// The pty is closed. Flush buffered bytes and shut down cleanly.
						2 {
							if ring != unsafe { nil } && batch_len > 0 {
								C.witty_pty_ring_commit_slot(ring, uint(batch_len))
							}
							log.info('io reader exiting')
							return
						}
						// The pinned implementation treats all other read errors as
						// unreachable because continuing would hide an IO failure.
						else {
							log.error('io reader error err=${os.posix_get_error_msg(C.errno)}')
							panic('unexpected pty read error')
						}
					}
				}
				if n == 0 {
					// EOF - this happens on macOS when the child process dies.
					eof = true
					saw_eof = true
					break
				}
				saw_eof = false
				$if macos {
					// A full 1 KiB PTY buffer usually has another writer chunk
					// behind it. Short interactive reads should flush promptly.
					retries_left = if n >= 1024 {
						20
					} else if batch_len > 0 {
						4
					} else {
						0
					}
					mid_write = n == pty_full_read_bytes
				}
				batch_len += int(n)
				if ring != unsafe { nil } && C.witty_pty_ring_consumer_waiting(ring) != 0 {
					break
				}
			}

			if ring != unsafe { nil } && batch_len > 0 {
				$if macos {
					// A drained, short batch can be parsed immediately. Head == tail
					// guarantees the consumer has finished all earlier data. This
					// uncommitted slot stays private until the next read.
					if batch_len <= 32768 && C.witty_pty_ring_consumer_idle(ring) != 0 {
						mut tio := unsafe { io }
						// Parse every piece as it arrives, but show the screen
						// once the write that is still queued has come through.
						now := i64(time.sys_mono_now())
						tio.process_output_batch_at(unsafe { slot_ptr.vbytes(batch_len) },
							now, render_deferral.should_wake(mid_write && !eof, now))
					} else {
						C.witty_pty_ring_commit_slot(ring, uint(batch_len))
					}
				} $else {
					C.witty_pty_ring_commit_slot(ring, uint(batch_len))
				}
			}

			if eof {
				break
			}
			if batch_len >= batch_limit {
				// Check quit pipe between full batches so continuous output floods
				// still exit promptly when the surface closes.
				pollfds[1].revents = 0
				if C.witty_posix_poll(&pollfds[1], u32(1), 0) > 0
					&& (pollfds[1].revents & pollin) != 0 {
					log.info('read thread got quit signal')
					return
				}
				continue
			}
			break
		}

		// Wait for data with no timeout, unless a renderer wake-up is being held
		// for the rest of a write. That wait is short, and ends the hold.
		pollfds[0].revents = 0
		pollfds[1].revents = 0
		poll_timeout := if render_deferral.pending() { pty_render_defer_poll_ms } else { -1 }
		poll_result := C.witty_posix_poll(&pollfds[0], u32(2), poll_timeout)
		if poll_result < 0 {
			errno := C.errno
			if errno == C.EINTR {
				continue
			}
			log.warn('poll failed on read thread, exiting early err=${os.posix_get_error_msg(errno)}')
			return
		}
		if poll_result == 0 {
			if render_deferral.take_pending() {
				mut tio := unsafe { io }
				tio.terminal_stream.handler.queue_render() or {
					panic('unreachable: renderer wakeup failed after a held pty batch: ${err}')
				}
			}
			continue
		}

		// If our quit fd is readable, we're done.
		if pollfds[1].revents & pollin != 0 {
			log.info('read thread got quit signal')
			return
		}

		// If the pty fd has HUP, exit only after confirming no readable/unread
		// bytes remain in the kernel buffer (macOS sets POLLHUP alongside unread data).
		if pollfds[0].revents & pollhup != 0 {
			if saw_eof {
				log.info('pty fd closed, read thread exiting')
				return
			}
			if (pollfds[0].revents & pollin) == 0 {
				for {
					mut slot_ptr := unsafe { &u8(nil) }
					if ring != unsafe { nil } {
						if C.witty_pty_ring_acquire_slot(ring, &slot_ptr) == 0 {
							return
						}
					} else {
						slot_ptr = unsafe { &drain_buf[0] }
					}
					mut batch_len := 0
					mut drained := false
					for batch_len < pty_batch_max_bytes {
						remaining := pty_batch_max_bytes - batch_len
						chunk_limit := if ring == unsafe { nil } && remaining > drain_buf.len {
							drain_buf.len
						} else if remaining < pty_read_buf_size {
							remaining
						} else {
							pty_read_buf_size
						}
						dest := unsafe {
							if ring != unsafe { nil } {
								slot_ptr + batch_len
							} else {
								&drain_buf[0]
							}
						}
						n := C.witty_read_retry(fd, dest, uint(chunk_limit))
						if n <= 0 {
							drained = true
							break
						}
						batch_len += int(n)
					}
					if ring != unsafe { nil } && batch_len > 0 {
						C.witty_pty_ring_commit_slot(ring, uint(batch_len))
					}
					if drained {
						break
					}
				}
				log.info('pty fd closed, read thread exiting')
				return
			}
		}
	}
}
