module security

fn test_osc52_untrusted_session_escalation_and_policy_eval() ! {
	assert effective_osc52_read_permission(.allow, false) == .allow
	assert effective_osc52_read_permission(.allow, true) == .ask
	assert effective_osc52_read_permission(.ask, true) == .ask
	assert effective_osc52_read_permission(.deny, true) == .deny

	mut limiter := RateLimiter.new(10, 1000)
	opts := ClipboardValidationOptions{
		allow_escape:         false
		reject_control_chars: true
		reject_nul:           true
	}
	res_untrusted := evaluate_clipboard_operation(.read, .allow, true, 'secret', opts,
		mut limiter, 1)!
	assert res_untrusted.decision == .ask
	assert res_untrusted.payload == 'secret'

	res_trusted := evaluate_clipboard_operation(.read, .allow, false, 'ok', opts,
		mut limiter, 2)!
	assert res_trusted.decision == .allow

	preview := sanitize_clipboard_for_display('line1\n\x1b[31mline2', 12)
	assert !preview.contains('\n')
	assert !preview.contains('\x1b')
	assert preview.ends_with('...')
}
