module pty

// Tests for Pty: open, get size, set size.

fn test_winsize_defaults() {
	ws := Winsize{}
	assert ws.ws_row == 100
	assert ws.ws_col == 80
	assert ws.ws_xpixel == 800
	assert ws.ws_ypixel == 600
}

fn test_mode_defaults() {
	m := Mode{}
	assert m.canonical() == true
	assert m.echo() == true
	assert sizeof(Mode) == 1
}

fn test_pty_get_size() {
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

	// Initial size should match what we gave it.
	got := p.get_size() or {
		assert false, 'failed to get size: ${err}'
		return
	}
	assert got.ws_row == 50
	assert got.ws_col == 80
}

fn test_pty_set_size() {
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

	// Set a new size.
	new_ws := Winsize{
		ws_row:    100
		ws_col:    120
		ws_xpixel: 2
		ws_ypixel: 2
	}
	p.set_size(new_ws) or {
		assert false, 'failed to set size: ${err}'
		return
	}

	// Read back the new size.
	got := p.get_size() or {
		assert false, 'failed to get size after set: ${err}'
		return
	}
	assert got.ws_row == 100
	assert got.ws_col == 120
}
