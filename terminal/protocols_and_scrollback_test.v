module terminal

import osc

struct DecrqcraCaptureH {
mut:
	last_decrqcra ?ActionDecrqcra
	last_ext      u16
	last_status   string
	last_note     string
	last_clip     string
}

pub fn (mut self DecrqcraCaptureH) vt(action ActionKey, value ActionValue) ! {
	match action {
		.decrqcra {
			if value is ActionDecrqcra {
				self.last_decrqcra = value
			}
		}
		.xtchecksum {
			if value is u16 {
				self.last_ext = value
			}
		}
		.program_status {
			if value is osc.Osc7501ProgramStatus {
				self.last_status = value.state
			}
		}
		.kitty_notification {
			if value is osc.Osc99Notification {
				self.last_note = value.payload
			}
		}
		.kitty_clipboard {
			if value is osc.Osc5522Clipboard {
				self.last_clip = value.mime
			}
		}
		else {}
	}
}

pub fn (mut self DecrqcraCaptureH) vt_print(value ActionPrint) ! {
	_ = value
}

pub fn (mut self DecrqcraCaptureH) deinit() {}

fn test_decrqcra_and_xtchecksum_deterministic_checksum() ! {
	mut t := Terminal.init(Options{ cols: 10, rows: 4 })!
	defer { t.deinit() }
	for ch in 'AB'.bytes() {
		t.print(u32(ch))!
	}

	s1 := t.screens.active.rect_checksum(1, 1, 1, 2, 0)
	assert s1 == u16(`A` + `B`)
	assert format_decrqcra_response(7, s1) == '\x1bP7!~${s1:04X}\x1b\\'

	// Negate mode produces two's complement.
	s_neg := t.screens.active.rect_checksum(1, 1, 1, 2, xtchecksum_negate)
	assert u16((u32(s1) + u32(s_neg)) & 0xFFFF) == 0

	// Dispatch through Stream parses DECRQCRA + XTCHECKSUM + OSC 99/5522/7501.
	mut s := Stream.init_alloc[DecrqcraCaptureH](voidptr(1), DecrqcraCaptureH{})
	defer { s.deinit() }
	s.next_slice('\x1b[2#y\x1b[7;1;1;1;1;2*y\x1b]99;i=1;Hello\x07\x1b]5522;type=write:mime=text/html;PGI+\x07\x1b]7501;state=running;ok\x07'.bytes())!
	assert s.handler.last_ext == 2
	req := s.handler.last_decrqcra or {
		assert false, 'expected DECRQCRA action'
		return
	}
	assert req.pid == 7
	assert req.top == 1
	assert req.left == 1
	assert req.bottom == 1
	assert req.right == 2
	assert s.handler.last_note == 'Hello'
	assert s.handler.last_clip == 'text/html'
	assert s.handler.last_status == 'running'
}

fn test_scrollback_limit_lines_bounds_history() ! {
	mut t := Terminal.init(Options{ cols: 20, rows: 3, max_scrollback: 1_000_000 })!
	defer { t.deinit() }
	mut screen := t.screens.active
	screen.set_scrollback_limit_lines(2)
	for i in 0 .. 12 {
		for ch in 'line ${i}'.bytes() {
			t.print(u32(ch))!
		}
		t.carriage_return()
		t.linefeed()!
		screen.enforce_scrollback_lines()
	}
	history_rows := if screen.pages.total_rows > u32(screen.pages.rows) {
		screen.pages.total_rows - u32(screen.pages.rows)
	} else {
		u32(0)
	}
	assert history_rows <= 2
}
