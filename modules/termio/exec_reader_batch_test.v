module termio

fn test_next_pipe_drain_read_len_bounds() {
	assert next_pipe_drain_read_len(0, 524288, 0) == 0
	assert next_pipe_drain_read_len(524288, 524288, 4096) == 0
	assert next_pipe_drain_read_len(600000, 524288, 4096) == 0
	assert next_pipe_drain_read_len(100, 0, 4096) == 0
	assert next_pipe_drain_read_len(65536, 524288, 12345) == 12345
	assert next_pipe_drain_read_len(500000, 524288, 65536) == 24288
	assert next_pipe_drain_read_len(0, 524288, u32(0xffffffff)) == 524288
	assert next_pipe_drain_read_len(-1, 524288, 1024) == 1024
}

fn test_pty_wakeup_coalescer_throttles_floods_and_flushes_on_drain() {
	window := pty_batch_wakeup_coalesce_ns
	mut c := PtyWakeupCoalescer{}

	// First batch always wakes immediately even if more data is queued.
	assert c.should_wake(true, 1_000_000_000, window)
	assert !c.take_pending_flush()

	// Sustained flood within the 16 ms window suppresses redundant wakeups.
	assert !c.should_wake(true, 1_004_000_000, window)
	assert !c.should_wake(true, 1_015_999_999, window)

	// Once the 16 ms window elapses, wake again and clear pending flag.
	assert c.should_wake(true, 1_016_000_000, window)
	assert !c.take_pending_flush()

	// Interactive drain (!has_more) always wakes immediately inside the window.
	assert c.should_wake(false, 1_017_000_000, window)
	assert !c.take_pending_flush()

	// Pending wakeup is reported once and cleared for shutdown flush safety.
	assert !c.should_wake(true, 1_018_000_000, window)
	assert c.take_pending_flush()
	assert !c.take_pending_flush()
}

fn test_pty_render_deferral_holds_wakeups_only_mid_write() {
	mut d := PtyRenderDeferral{}

	// A short read, such as a typed character's echo, wakes at once.
	assert d.should_wake(false, 1_000_000_000)
	assert !d.pending()

	// Full reads of one large write are parsed without waking the renderer.
	assert !d.should_wake(true, 2_000_000_000)
	assert d.pending()
	assert !d.should_wake(true, 2_000_020_000)
	assert !d.should_wake(true, 2_000_900_000)

	// The short read that ends the write sends the single wake-up.
	assert d.should_wake(false, 2_001_000_000)
	assert !d.pending()
	assert !d.take_pending()
}

fn test_pty_render_deferral_is_bounded() {
	mut d := PtyRenderDeferral{}

	// A flood of full reads still wakes the renderer once per window.
	assert !d.should_wake(true, 5_000_000_000)
	assert !d.should_wake(true, 5_000_000_000 + pty_render_defer_max_ns - 1)
	assert d.should_wake(true, 5_000_000_000 + pty_render_defer_max_ns)
	assert !d.pending()
	assert !d.should_wake(true, 5_010_000_000)
	assert !d.should_wake(true, 5_010_000_000 + pty_render_defer_max_ns - 1)
	assert d.should_wake(true, 5_010_000_000 + pty_render_defer_max_ns)

	// A write that ends on a full read is flushed by the reader exactly once.
	assert !d.should_wake(true, 6_000_000_000)
	assert d.take_pending()
	assert !d.take_pending()
	assert !d.pending()
}
