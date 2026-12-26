module ui_runtime

import os
import security

fn test_exec_clipboard_write_pipe_rejects_oversized_and_nul() {
	oversized := 'a'.repeat(security.clipboard_max_payload_bytes + 1)
	assert !exec_clipboard_write_pipe('cat', []string{}, oversized)
	assert !exec_clipboard_write_pipe('cat', []string{}, 'hello\x00world')
}

fn test_exec_clipboard_write_pipe_delivers_literal_payload_without_shell() {
	$if !windows {
		dir := os.join_path(os.temp_dir(), 'witty-clip-pipe-${os.getpid()}')
		os.mkdir_all(dir)!
		defer {
			os.rmdir_all(dir) or {}
		}
		out_path := os.join_path(dir, 'captured.txt')
		marker_path := os.join_path(dir, 'pwned')
		payload := 'literal $(touch ${marker_path}) && `touch ${marker_path}` ; echo hi'
		assert exec_clipboard_write_pipe('tee', [out_path], payload)
		assert !os.exists(marker_path)
		assert os.read_file(out_path)! == payload
	}
}

fn test_read_clipboard_tool_bounded_reads_and_caps_oversized_output() {
	$if !windows {
		ok := read_clipboard_tool_bounded('printf', ['%s', 'hello clipboard'], false) or {
			assert false, 'expected bounded clipboard read to succeed'
			return
		}
		assert ok == 'hello clipboard'

		// Reject NUL bytes from clipboard tools.
		if _ := read_clipboard_tool_bounded('printf', ['a\\0b'], false) {
			assert false, 'expected NUL byte rejection'
		}

		// Reject output exceeding 1 MiB.
		too_big := 'x'.repeat(security.clipboard_max_payload_bytes + 16)
		if _ := read_clipboard_tool_bounded('printf', ['%s', too_big], false) {
			assert false, 'expected oversized clipboard tool output rejection'
		}
	}
}

fn test_clipboard_rate_limiter_throttles_burst() {
	mut state := clipboard_limiter_mut()
	state.mu.lock()
	state.osc52_read = security.RateLimiter.new(2, 60_000)
	state.mu.unlock()

	assert allow_osc52_read()
	assert allow_osc52_read()
	assert !allow_osc52_read()
}
