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

// next_pipe_drain_read_len returns how many immediately-available bytes to read
// into the current batch without exceeding max_batch_bytes or overflowing int.
fn next_pipe_drain_read_len(batch_len int, max_batch_bytes int, available u32) int {
	if available == 0 || max_batch_bytes <= 0 || batch_len >= max_batch_bytes {
		return 0
	}
	remaining := if batch_len < 0 { max_batch_bytes } else { max_batch_bytes - batch_len }
	return if available > u32(remaining) { remaining } else { int(available) }
}
