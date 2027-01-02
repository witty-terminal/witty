module terminal

fn test_drag_resize_stash_rapid_width_changes_and_mid_drag_output() ! {
	mut t := Terminal.init(Options{ cols: 40, rows: 4, max_scrollback: 1_000_000 })!
	defer { t.deinit() }
	mut screen := t.screens.active
	screen.resize_stash.delay_ms = 100

	// Generate enough output to span multiple scrollback pages.
	for i in 0 .. 400 {
		line := 'row-${i:03d}-abcdefghijklmnopqrstuvwxyz\r\n'
		for b in line.bytes() {
			t.print(u32(b))!
		}
	}
	before_total := screen.pages.total_rows
	assert before_total > 100

	// Rapid drag sequence: 40 -> 30 -> 25 -> 50.
	t0 := i64(1_000_000_000)
	screen.resize_interactive(30, 4, t0)!
	assert screen.resize_stash.active
	screen.resize_interactive(25, 4, t0 + 16_000_000)!

	// Mid-drag PTY output arrives cleanly while history is stashed.
	for b in 'mid-drag-output\r\n'.bytes() {
		t.print(u32(b))!
	}

	// Not ready to settle yet before delay_ms elapses.
	assert !(screen.settle_drag_resize(t0 + 50_000_000)!)

	screen.resize_interactive(50, 4, t0 + 60_000_000)!
	assert !(screen.settle_drag_resize(t0 + 100_000_000)!)

	// Settle timer fires after 100 ms idle and reflows history once.
	assert screen.settle_drag_resize(t0 + 161_000_000)!
	assert !screen.resize_stash.active
	assert !screen.resize_stash.has_stashed_history()
	assert screen.pages.cols == 50
	assert screen.pages.total_rows >= 100
}

fn test_drag_resize_stash_zero_delay_reflows_immediately() ! {
	mut t := Terminal.init(Options{ cols: 40, rows: 4, max_scrollback: 1_000_000 })!
	defer { t.deinit() }
	mut screen := t.screens.active
	screen.resize_stash.delay_ms = 0
	screen.resize_interactive(20, 4, 1_000_000)!
	assert !screen.resize_stash.active
	assert !screen.resize_stash.has_stashed_history()
	assert screen.pages.cols == 20
}
