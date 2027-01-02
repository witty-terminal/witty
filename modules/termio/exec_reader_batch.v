module termio

const pty_batch_coalesce_max_bytes = 524288
const pty_batch_wakeup_coalesce_ns = i64(16_000_000)

// PtyWakeupCoalescer throttles renderer wakeups during sustained output floods
// while keeping immediate wakeups whenever the pipe drains to preserve
// interactive keypress-to-echo latency.
struct PtyWakeupCoalescer {
mut:
	last_wakeup_ns i64
	pending_wakeup bool
}

fn (mut c PtyWakeupCoalescer) should_wake(has_more bool, now_ns i64, window_ns i64) bool {
	if !has_more || c.last_wakeup_ns == 0 || (now_ns - c.last_wakeup_ns) >= window_ns {
		c.last_wakeup_ns = now_ns
		c.pending_wakeup = false
		return true
	}
	c.pending_wakeup = true
	return false
}

fn (mut c PtyWakeupCoalescer) take_pending_flush() bool {
	if !c.pending_wakeup {
		return false
	}
	c.pending_wakeup = false
	return true
}

// Darwin hands a blocked writer's data to the PTY reader in 1 KiB pieces a few
// microseconds apart. A read that fills one means the rest of that write is
// still queued, so a frame drawn now would show a half-written screen and be
// redrawn moments later.
const pty_full_read_bytes = 1024

// A write that takes longer than this to arrive is drawn as it comes in.
const pty_render_defer_max_ns = i64(4_000_000)

// How long the reader waits for the next piece before it wakes the renderer.
const pty_render_defer_poll_ms = 1

// PtyRenderDeferral holds back the renderer wake-up of a batch that ends
// mid-write. Short reads, such as a typed character's echo, are never held.
struct PtyRenderDeferral {
mut:
	// When the held wake-up was first skipped. Zero while none is held.
	since_ns i64
}

// should_wake reports whether the batch just parsed wakes the renderer now.
// When it returns false the caller owes one wake-up, which a later call or
// take_pending hands back.
fn (mut d PtyRenderDeferral) should_wake(mid_write bool, now_ns i64) bool {
	if mid_write {
		if d.since_ns == 0 {
			d.since_ns = now_ns
			return false
		}
		if now_ns - d.since_ns < pty_render_defer_max_ns {
			return false
		}
	}
	d.since_ns = 0
	return true
}

@[inline]
fn (d &PtyRenderDeferral) pending() bool {
	return d.since_ns != 0
}

// take_pending reports a held wake-up once, for the reader to send when the
// PTY goes quiet or closes.
fn (mut d PtyRenderDeferral) take_pending() bool {
	if d.since_ns == 0 {
		return false
	}
	d.since_ns = 0
	return true
}

// next_pipe_drain_read_len returns how many immediately-available bytes to read
// into the current batch without exceeding max_batch_bytes or overflowing int.
fn next_pipe_drain_read_len(batch_len int, max_batch_bytes int, available u32) int {
	if available == 0 || max_batch_bytes <= 0 || batch_len >= max_batch_bytes {
		return 0
	}
	remaining := if batch_len < 0 { max_batch_bytes } else { max_batch_bytes - batch_len }
	return if available > u32(remaining) { remaining } else { int(available) }
}
