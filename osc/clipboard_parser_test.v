module osc

import lib_allocator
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
	// Feed right up to max_osc_clipboard_bytes; feeding one more byte must invalidate.
	// Jump buffer length near the cap via write_to_allocating boundary simulation.
	assert p.writer == .allocating
	// Allocate a buffer at max_osc_clipboard_bytes - 1 to avoid 2M byte-by-byte loop overhead.
	cap := security.max_osc_clipboard_bytes
	raw := p.allocator.remap_bytes(p.allocated_buffer, p.allocated_capacity, 0, cap, 0)
	assert !isnil(raw)
	p.allocated_buffer = raw
	p.allocated_capacity = cap
	unsafe {
		(&u8(p.allocated_buffer))[0] = `c`
		(&u8(p.allocated_buffer))[1] = `;`
	}
	p.buf = lib_allocator.borrowed_array[u8](p.allocated_buffer, int(cap), int(cap))
	// Next byte exceeds security.max_osc_clipboard_bytes (length + 1 > cap).
	p.next(`a`)
	assert p.state == .invalid
	assert p.end(none) == none
}
