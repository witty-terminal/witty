module synthetic

import encoding.base64
import kitty
import osc
import security
import terminal
import terminfo
import tmux

fn test_compat_ansi_vt100_vt220_and_dec_private_modes() ! {
	mut t := terminal.Terminal.init(terminal.Options{
		rows: 24
		cols: 80
	})!
	defer {
		t.deinit()
	}

	mut s := t.vt_stream()
	defer {
		s.deinit()
	}

	// ANSI/ECMA-48 cursor addressing, SGR 24-bit color + curly underline, DECSTBM,
	// DECSC/DECRC, and DEC private modes (?1, ?7, ?25, ?69, ?1000, ?1006, ?1049, ?2004, ?2026).
	s.next_slice('\x1b[?1h\x1b[?25l\x1b[?69h\x1b[?1000h\x1b[?1006h\x1b[?2004h\x1b[?2026h'.bytes())!
	assert t.modes.get(.cursor_keys)
	assert !t.modes.get(.cursor_visible)
	assert t.modes.get(.enable_left_and_right_margin)
	assert t.modes.get(.mouse_event_normal)
	assert t.modes.get(.mouse_format_sgr)
	assert t.modes.get(.bracketed_paste)
	assert t.modes.get(.synchronized_output)

	// Write styled text on primary screen, save cursor, switch to alt screen (?1049h),
	// write on alt screen, restore primary (?1049l).
	s.next_slice('\x1b[2;5H\x1b[38;2;12;34;56;4:3mPRIMARY\x1b[0m'.bytes())!
	s.next_slice('\x1b[?1049h\x1b[1;1HALT_SCREEN\x1b[?1049l'.bytes())!
	assert t.screens.active_key == .primary
	assert t.screens.active.cursor.x == 11
	assert t.screens.active.cursor.y == 1

	// Reset tested DEC private modes.
	s.next_slice('\x1b[?1l\x1b[?25h\x1b[?69l\x1b[?1000l\x1b[?1006l\x1b[?2004l\x1b[?2026l'.bytes())!
	assert !t.modes.get(.cursor_keys)
	assert t.modes.get(.cursor_visible)
	assert !t.modes.get(.bracketed_paste)
	assert !t.modes.get(.synchronized_output)
}

fn test_compat_kitty_keyboard_protocol_flags_and_stack() ! {
	mut t := terminal.Terminal.init(terminal.Options{
		rows: 10
		cols: 40
	})!
	defer {
		t.deinit()
	}

	mut s := t.vt_stream()
	defer {
		s.deinit()
	}

	// Push disambiguate + report_events (1 + 2 = 3), then OR report_all (8 -> 11).
	s.next_slice('\x1b[>3u'.bytes())!
	flags1 := t.screens.active.kitty_keyboard.current()
	assert flags1.disambiguate()
	assert flags1.report_events()
	assert !flags1.report_all()

	s.next_slice('\x1b[=8;2u'.bytes())!
	flags2 := t.screens.active.kitty_keyboard.current()
	assert flags2.int() == 11
	assert flags2.report_all()

	// Alternate screen maintains an independent Kitty keyboard flag stack.
	s.next_slice('\x1b[?1049h'.bytes())!
	assert t.screens.active.kitty_keyboard.current() == kitty.key_flags_disabled
	s.next_slice('\x1b[=31;1u'.bytes())!
	assert t.screens.active.kitty_keyboard.current() == kitty.key_flags_all
	s.next_slice('\x1b[?1049l'.bytes())!
	assert t.screens.active.kitty_keyboard.current().int() == 11

	// Pop 1 stack entry restores disabled flags.
	s.next_slice('\x1b[<1u'.bytes())!
	assert t.screens.active.kitty_keyboard.current() == kitty.key_flags_disabled
}

fn test_compat_kitty_graphics_and_security_boundaries() ! {
	mut t := terminal.Terminal.init(terminal.Options{
		rows: 10
		cols: 20
	})!
	defer {
		t.deinit()
	}
	t.width_px = 200
	t.height_px = 200

	// Direct single-shot transmit + virtual placement (U=1).
	cmd := terminal.CommandParser.parse_string('a=T,f=24,t=d,i=42,p=7,s=1,v=1,c=2,r=2,U=1;////')!
	resp := t.kitty_graphics(&cmd) or { return error('expected kitty graphics response') }
	assert resp.ok()
	assert resp.id == 42

	// Non-direct mediums (t=f, t=t, t=s) must be rejected by default via security guard.
	encoded := base64.encode_str('/tmp/tty-graphics-protocol-should-not-read')
	for medium in ['f', 't', 's'] {
		blocked := terminal.CommandParser.parse_string('a=t,f=24,t=${medium},i=99,s=1,v=1;${encoded}')!
		blocked_resp := t.kitty_graphics(&blocked) or { return error('expected error response') }
		assert !blocked_resp.ok()
		assert blocked_resp.message == 'EINVAL: unsupported medium'
	}

	// APC parser enforces security.max_apc_payload_bytes.
	mut apc := terminal.CommandParser.init()
	for b in 'a=t,f=24;'.bytes() {
		apc.feed(b)!
	}
	security.validate_apc_payload(security.max_apc_payload_bytes)!
	if _ := security.validate_apc_payload(security.max_apc_payload_bytes + 1) {
		return error('expected APC limit rejection')
	}
}

fn test_compat_sixel_dcs_safely_ignored_without_grid_corruption() ! {
	mut t := terminal.Terminal.init(terminal.Options{
		rows: 5
		cols: 20
	})!
	defer {
		t.deinit()
	}

	mut s := t.vt_stream()
	defer {
		s.deinit()
	}

	// Sixel DCS sequence must not leak raw data characters into terminal cells.
	s.next_slice('AB\x1bP0;1;0q"1;1;2;2#0;2;100;0;0!2~-$\x1b\\CD'.bytes())!
	assert t.screens.active.cursor.x == 4
	assert t.screens.active.cursor.y == 0
}

fn test_compat_osc_protocols_and_payload_limits() ! {
	mut p := osc.Parser.init(voidptr(1))
	defer {
		p.deinit()
	}

	sequences := [
		'0;witty-title',
		'2;window-title',
		'4;1;rgb:ff/00/80',
		'7;file://localhost/tmp/witty',
		'8;id=link1;https://wittyterminal.org/docs',
		'8;;',
		'10;forestgreen',
		'11;#102030',
		'12;?',
		'21;foreground=#ffffff;cursor=?',
		'22;pointer',
		'52;c;SGVsbG8=',
		'66;s=2;witty',
		'133;A;cl=line',
		'133;B',
		'133;C',
		'133;D;0;aid=42',
		'777;notify;Title;Body',
	]

	for seq in sequences {
		p.reset()
		for b in seq.bytes() {
			p.next(b)
		}
		cmd := p.end(0x07) or { return error('failed to parse OSC: ${seq}') }
		assert cmd.key() != .invalid
	}
}

fn test_compat_terminfo_and_tmux_control_mode() ! {
	encoded := terminfo.witty.encode()
	assert encoded.starts_with('xterm-witty|witty|Witty,')
	assert encoded.contains('\tSync=\\E[?2026%?%p1%{1}%-%tl%eh%;,')

	mut cp := tmux.ControlParser{}
	defer {
		cp.deinit()
	}
	for b in '%begin 1 2 3\n0 %0\n%end 1 2 3\n'.bytes() {
		res := cp.put(b)!
		if n := res.notification {
			assert n is tmux.NotifBlockEnd
			assert (n as tmux.NotifBlockEnd).data == '0 %0'
		}
	}
}
