module osc

fn parse_osc_str(input string) ?Command {
	mut p := Parser.init(voidptr(1))
	defer { p.deinit() }
	for b in input.bytes() {
		p.next(b)
	}
	return p.end(u8(0x07))
}

fn test_osc99_desktop_notification_parsing_and_bounds() {
	cmd := parse_osc_str('99;i=job-1:p=body:d=1:u=2:c=1:w=5000;Build finished') or {
		assert false, 'expected OSC 99 notification'
		return
	}
	assert cmd is Osc99Notification
	if cmd is Osc99Notification {
		assert cmd.id == 'job-1'
		assert cmd.payload_type == .body
		assert cmd.done
		assert cmd.urgency == .high
		assert cmd.close_on_focus
		assert cmd.timeout_ms == 5000
		assert cmd.payload == 'Build finished'
	}

	// Oversized payload rejected.
	too_big := '99;i=x;' + 'a'.repeat(max_osc99_payload_length + 1)
	assert parse_osc_str(too_big) == none
}

fn test_osc5522_multi_mime_clipboard_parsing() {
	cmd := parse_osc_str('5522;type=write:mime=image/png:loc=clipboard;iVBORw0KGgo=') or {
		assert false, 'expected OSC 5522 clipboard command'
		return
	}
	assert cmd is Osc5522Clipboard
	if cmd is Osc5522Clipboard {
		assert cmd.op == .write
		assert cmd.mime == 'image/png'
		assert cmd.location == 'clipboard'
		assert cmd.payload == 'iVBORw0KGgo='
	}
}

fn test_osc7501_program_status_parsing_and_clear() {
	cmd := parse_osc_str('7501;state=running:program=cargo:title=test:progress=42;Running unit tests') or {
		assert false, 'expected OSC 7501 program status'
		return
	}
	assert cmd is Osc7501ProgramStatus
	if cmd is Osc7501ProgramStatus {
		assert cmd.state == 'running'
		assert cmd.program == 'cargo'
		assert cmd.title == 'test'
		assert cmd.progress_pct == 42
		assert cmd.message == 'Running unit tests'
		assert !cmd.clear
	}

	clr := parse_osc_str('7501;') or {
		assert false, 'expected OSC 7501 clear'
		return
	}
	if clr is Osc7501ProgramStatus {
		assert clr.clear
	} else {
		assert false
	}
}
