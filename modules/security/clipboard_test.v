module security

fn test_clipboard_payload_size_and_control_validation() {
	ok := validate_clipboard_payload('hello\tworld\nline2', ClipboardValidationOptions{})!
	assert ok == 'hello\tworld\nline2'

	oversized := 'a'.repeat(clipboard_max_payload_bytes + 1)
	if _ := validate_clipboard_payload(oversized, ClipboardValidationOptions{}) {
		assert false, 'payload > 1 MiB must be rejected'
	}
	if _ := validate_clipboard_payload('abc\x00def', ClipboardValidationOptions{}) {
		assert false, 'NUL byte must be rejected'
	}
	if _ := validate_clipboard_payload('abc\x1b]52;c;AAAA', ClipboardValidationOptions{}) {
		assert false, 'escape byte must be rejected when allow_escape=false'
	}
	sanitized := sanitize_clipboard_payload('ok\x00\x07\t\n\x1b[31mtext', 1024, false)!
	assert sanitized == 'ok\t\n[31mtext'
}

fn test_clipboard_rate_limiter_sliding_window() {
	mut rl := RateLimiter.new(3, 1000)
	assert rl.allow(100)
	assert rl.allow(200)
	assert rl.allow(300)
	assert !rl.allow(400)
	assert rl.active_count(400) == 3

	// Window expires for timestamps <= 1100 - 1000 = 100.
	assert rl.allow(1100)
	assert !rl.allow(1101)
	assert rl.allow(1201)
}

fn test_osc52_read_policy_defaults_to_ask_for_untrusted_sessions() {
	assert effective_osc52_read_permission(.ask, false) == .ask
	assert effective_osc52_read_permission(.allow, true) == .ask
	assert effective_osc52_read_permission(.deny, true) == .deny

	mut rl := RateLimiter.new(2, 1000)
	res := evaluate_clipboard_operation(.read, .allow, true, 'secret', ClipboardValidationOptions{}, mut rl, 10)!
	assert res.decision == .ask

	res2 := evaluate_clipboard_operation(.write, .allow, false, 'hello', ClipboardValidationOptions{}, mut rl, 20)!
	assert res2.decision == .allow

	res3 := evaluate_clipboard_operation(.write, .allow, false, 'again', ClipboardValidationOptions{}, mut rl, 30)!
	assert res3.decision == .rate_limited
}
