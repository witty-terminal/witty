module pty

// POSIX Pty tests: master/slave descriptors and termios mode.

fn test_pty_defaults() {
	p := Pty{}
	assert p.master == -1
	assert p.slave == -1
}

fn test_pty_open_and_close() {
	ws := Winsize{
		ws_row:    50
		ws_col:    80
		ws_xpixel: 1
		ws_ypixel: 1
	}

	mut p := Pty.open(ws) or {
		assert false, 'failed to open pty: ${err}'
		return
	}
	defer {
		p.deinit()
	}

	// Verify the file descriptors are valid (non-negative).
	assert p.master >= 0
	assert p.slave >= 0
}

fn test_pty_get_mode() {
	ws := Winsize{
		ws_row:    25
		ws_col:    80
		ws_xpixel: 1
		ws_ypixel: 1
	}

	mut p := Pty.open(ws) or {
		assert false, 'failed to open pty: ${err}'
		return
	}
	defer {
		p.deinit()
	}

	// Default mode should have canonical and echo enabled.
	mode := p.get_mode() or {
		assert false, 'failed to get mode: ${err}'
		return
	}
	// The defaults for a newly opened pty typically have canonical
	// and echo enabled, matching the Mode struct defaults.
	assert mode.canonical() == true
	assert mode.echo() == true
}

fn test_pty_close_slave() {
	ws := Winsize{
		ws_row:    25
		ws_col:    80
		ws_xpixel: 1
		ws_ypixel: 1
	}

	mut p := Pty.open(ws) or {
		assert false, 'failed to open pty: ${err}'
		return
	}
	defer {
		p.deinit()
	}

	assert p.slave >= 0
	p.close_slave()
	assert p.slave == -1
}
