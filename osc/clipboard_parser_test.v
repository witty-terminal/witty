module osc

import security

fn test_osc52_get_set_clipboard() {
	mut p := Parser.init(unsafe { nil })
	input := '52;s;?'
	for ch in input.bytes() {
		p.next(ch)
	}
	cmd := p.end(0) or {
		assert false, 'expected command'
		return
	}
	assert cmd is ClipboardContents
	assert (cmd as ClipboardContents).kind == `s`
	assert (cmd as ClipboardContents).data == '?'
}

fn test_osc52_get_set_clipboard_optional_parameter() {
	mut p := Parser.init(unsafe { nil })
	input := '52;;?'
	for ch in input.bytes() {
		p.next(ch)
	}
	cmd := p.end(0) or {
		assert false, 'expected command'
		return
	}
	assert cmd is ClipboardContents
	assert (cmd as ClipboardContents).kind == `c`
	assert (cmd as ClipboardContents).data == '?'
}

fn test_osc52_clear_clipboard() {
	mut p := Parser.init(unsafe { nil })
	input := '52;;'
	for ch in input.bytes() {
		p.next(ch)
	}
	cmd := p.end(0) or {
		assert false, 'expected command'
		return
	}
	assert cmd is ClipboardContents
	assert (cmd as ClipboardContents).kind == `c`
	assert (cmd as ClipboardContents).data == ''
}

fn test_osc52_allocating_writer_accepts_payload_larger_than_normal_buffer() {
	mut p := Parser.init(voidptr(1))
	input := '52;c;' + 'a'.repeat(max_buf + 1)
	for ch in input.bytes() {
		p.next(ch)
	}
	cmd := p.end(none) or {
		assert false, 'expected command'
		return
	}
	assert cmd is ClipboardContents
	assert (cmd as ClipboardContents).kind == `c`
	assert (cmd as ClipboardContents).data == 'a'.repeat(max_buf + 1)
}

fn test_osc52_without_allocator_falls_back_to_fixed_buffer() {
	mut p := Parser.init(unsafe { nil })
	input := '52;c;' + 'a'.repeat(max_buf + 1)
	for ch in input.bytes() {
		p.next(ch)
	}
	assert p.end(none) == none
}

fn test_osc52_rejects_payload_exceeding_security_limit() {
	mut p := Parser.init(voidptr(1))
	defer {
		p.reset()
	}
	for ch in '52;c;'.bytes() {
		p.next(ch)
	}
	assert p.writer == .allocating
	// Buffer currently holds "c;" (2 bytes); fill up to max_osc_clipboard_bytes - 1
	// so finish_zero_terminated() fits at the exact cap, then verify overflow fails.
	limit := int(security.max_osc_clipboard_bytes)
	for _ in 0 .. limit - 3 {
		p.next(`a`)
	}
	assert p.state == .s_52
	assert p.buf.len == limit - 1

	// Next byte brings buffer to exact limit, leaving no room for the NUL sentinel
	// in finish_zero_terminated(), and any byte past limit fails immediately in write_byte.
	p.next(`a`)
	assert p.state == .s_52
	assert p.buf.len == limit
	p.next(`a`)
	assert p.state == .invalid
	assert p.end(none) == none
}
