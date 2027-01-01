module agent

fn test_redacts_secrets_tokens_env_keys_and_private_paths() {
	policy := RedactionPolicy{
		home_dir:                  '/home/alice'
		redact_secrets:            true
		redact_private_paths:      true
		redact_env:                true
		strip_ansi_escapes:        true
		require_explicit_approval: true
	}

	raw_cmd := '\x1b[32mexport GITHUB_TOKEN=ghp_1234567890abcdef1234 HISTFILE=/home/alice/.zsh_history CUSTOM_SECRET="hunter2"\x1b[0m && curl https://alice:pass123@api.example.com/v1 -H "Authorization: Bearer tok_99999"'
	redacted_cmd := redact_text(raw_cmd, policy)
	assert !redacted_cmd.contains('\x1b')
	assert !redacted_cmd.contains('ghp_1234567890abcdef1234')
	assert !redacted_cmd.contains('.zsh_history')
	assert !redacted_cmd.contains('hunter2')
	assert !redacted_cmd.contains('pass123')
	assert !redacted_cmd.contains('tok_99999')
	assert !redacted_cmd.contains('/home/alice')
	assert redacted_cmd.contains('GITHUB_TOKEN=[REDACTED]')
	assert redacted_cmd.contains('HISTFILE=[REDACTED]')
	assert redacted_cmd.contains('CUSTOM_SECRET="[REDACTED]"')
	assert redacted_cmd.contains('https://[REDACTED]@api.example.com/v1')
}

fn test_redact_block_preserves_safe_metadata_and_strips_osc_escapes() {
	policy := RedactionPolicy{
		home_dir:                  '/Users/bob'
		redact_secrets:            true
		redact_private_paths:      true
		redact_env:                true
		strip_ansi_escapes:        true
		require_explicit_approval: true
	}
	block := CommandBlock{
		id:          42
		aid:         'aid\x1b[31m-1'
		phase:       .completed
		cwd:         '/Users/bob/src/witty'
		command:     'OPENAI_API_KEY=sk-proj-1234567890abcdef ./run'
		output:      '\x1b]0;title\x07output in /Users/bob/src/witty\nSSH_AUTH_SOCK=/tmp/agent.sock\n'
		exit_code:   1
		duration_ms: 420
	}
	redacted := redact_block(block, policy)
	assert redacted.id == 42
	assert redacted.exit_code? == 1
	assert redacted.duration_ms == 420
	assert redacted.cwd == '~/src/witty'
	assert !redacted.aid.contains('\x1b')
	assert !redacted.command.contains('sk-proj-1234567890abcdef')
	assert !redacted.output.contains('title')
	assert !redacted.output.contains('/Users/bob')
	assert !redacted.output.contains('/tmp/agent.sock')
	assert redacted.output.contains('~/src/witty')
	assert redacted.output.contains('SSH_AUTH_SOCK=[REDACTED]')
}

fn test_explicit_approval_and_clipboard_validation_boundaries() {
	policy := default_redaction_policy()
	if _ := validate_local_export(policy, ExportApproval{
		approved_by_user: false
		destination:      .local_clipboard
	}) {
		assert false, 'expected unapproved export to fail'
	}
	validate_local_export(policy, ExportApproval{
		approved_by_user: true
		destination:      .local_clipboard
	}) or { panic(err) }

	if _ := validate_clipboard_export('bad\x1b[31mtext') {
		assert false, 'expected escape byte in clipboard export to be rejected'
	}
	if _ := validate_clipboard_export('bad\x00text') {
		assert false, 'expected NUL byte in clipboard export to be rejected'
	}
	ok := validate_clipboard_export('clean output\nline 2\n') or { panic(err) }
	assert ok == 'clean output\nline 2\n'
}
