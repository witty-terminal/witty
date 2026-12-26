module ui_runtime

import os
import security

fn test_exec_clipboard_write_pipe_rejects_oversized_nul_and_controls() {
	oversized := 'a'.repeat(security.clipboard_max_payload_bytes + 1)
	assert !exec_clipboard_write_pipe('cat', []string{}, oversized)
	assert !exec_clipboard_write_pipe('cat', []string{}, 'hello\x00world')
	assert !exec_clipboard_write_pipe('cat', []string{}, 'hello\x1b]52;c;AAAA')
	assert !exec_clipboard_write_pipe('cat', []string{}, 'hello\x07bell')
}

fn test_validate_outgoing_clipboard_payload_blocks_esc_and_controls() {
	ok := validate_outgoing_clipboard_payload('line1\tcol2\nline2\r')!
	assert ok == 'line1\tcol2\nline2\r'

	for bad in ['\x1b[31mred', 'bell\x07', 'nul\x00byte', 'del\x7f'] {
		if _ := validate_outgoing_clipboard_payload(bad) {
			assert false, 'expected control/ESC byte rejection for ${bad}'
		}
	}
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

fn test_exec_clipboard_write_pipe_drains_large_stdout_and_stderr_without_deadlock() {
	$if !windows {
		dir := os.join_path(os.temp_dir(), 'witty-clip-drain-${os.getpid()}')
		os.mkdir_all(dir)!
		defer {
			os.rmdir_all(dir) or {}
		}
		out_path := os.join_path(dir, 'large.txt')
		large_payload := 'A'.repeat(256 * 1024)
		// tee writes 256 KiB to stdout (>64 KiB pipe buffer) while reading 256 KiB from stdin.
		assert exec_clipboard_write_pipe('tee', [out_path], large_payload)
		assert os.read_file(out_path)! == large_payload

		// Also verify >128 KiB on stderr does not deadlock write pipe.
		assert exec_clipboard_write_pipe('awk', ['{ n += length($0) } END { for (i = 0; i < 4096; i++) print "1234567890123456789012345678901234567890" > "/dev/stderr" }'], large_payload)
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

		// >128 KiB stderr must be drained cleanly without blocking stdout.
		clean := read_clipboard_tool_bounded('awk', ['BEGIN { for (i = 0; i < 4096; i++) print "1234567890123456789012345678901234567890" > "/dev/stderr"; printf "clean-stdout" }'], false) or {
			assert false, 'expected bounded read with heavy stderr to succeed'
			return
		}
		assert clean == 'clean-stdout'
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
