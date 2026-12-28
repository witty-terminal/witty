module security

fn test_default_telemetry_policy_disabled() {
	policy := default_telemetry_policy()
	assert !policy.enabled
	assert !policy.upload_enabled
	assert policy.local_crash_dumps_only
	assert !is_telemetry_allowed(policy, false)
	assert !is_telemetry_allowed(policy, true)
}

fn test_redacts_credentials_tokens_and_private_paths() {
	raw := 'err url=https://alice:s3cr3t@example.com/db Authorization: Bearer my_secret_tok password="hunter2" token=ghp_1234567890abcdef1234 path=/home/alice/.ssh/id_rsa'
	redacted := redact_private_paths(redact_sensitive_log(raw), '/home/alice')
	assert !redacted.contains('s3cr3t')
	assert !redacted.contains('my_secret_tok')
	assert !redacted.contains('hunter2')
	assert !redacted.contains('ghp_1234567890abcdef1234')
	assert !redacted.contains('/home/alice')
	assert redacted.contains('[REDACTED]')

	at_user := 'url=https://alice@corp.example:s3cr3t_pass@db.example.com/app?email=bob@example.com'
	redacted_at := redact_sensitive_log(at_user)
	assert !redacted_at.contains('s3cr3t_pass')
	assert !redacted_at.contains('alice@corp.example')
	assert redacted_at.contains('https://[REDACTED]@db.example.com/app?email=bob@example.com')
}

fn test_redact_env_map_and_crash_payload_scrubbing() {
	env := {
		'PATH':           '/usr/bin:/home/bob/bin'
		'GITHUB_TOKEN':   'ghp_abcdefghijklmnopqrstuvwxyz'
		'SENTRY_DSN':     'https://public@o1.ingest.sentry.io/1'
		'OPENAI_API_KEY': 'sk-proj-1234567890abcdef'
		'HISTFILE':       '/home/bob/.zsh_history'
		'LANG':           'en_US.UTF-8'
	}
	redacted_env := redact_env_map(env, '/home/bob')
	assert redacted_env['GITHUB_TOKEN'] == '[REDACTED]'
	assert redacted_env['SENTRY_DSN'] == '[REDACTED]'
	assert redacted_env['OPENAI_API_KEY'] == '[REDACTED]'
	assert redacted_env['HISTFILE'] == '[REDACTED]'
	assert redacted_env['PATH'] == '/usr/bin:~/bin'
	assert redacted_env['LANG'] == 'en_US.UTF-8'

	crash_dump := 'HISTFILE=/home/bob/.bash_history\nPROMPT_COMMAND=secret_cmd\npath=/home/bob/work/app\ntoken=xoxb-123456789012-abcdef\n{"msg":"token=abc123456"}'
	scrubbed := scrub_crash_payload(crash_dump, '/home/bob')
	assert !scrubbed.contains('.bash_history')
	assert !scrubbed.contains('secret_cmd')
	assert !scrubbed.contains('/home/bob')
	assert !scrubbed.contains('xoxb-123456789012-abcdef')
	assert !scrubbed.contains('abc123456')
	assert scrubbed.contains('{"msg":"token=[REDACTED]"}')
	assert scrubbed.contains('[REDACTED_HISTORY_ENTRY]')
}

fn test_redact_agent_json_text_scrubs_credentials_history_and_escaped_paths() {
	raw_json := '{"cwd":"C:\\\\Users\\\\alice\\\\repo","home":"/home/alice","command_history":"export AWS_SECRET=abc","env":{"GITHUB_TOKEN":"ghp_1234567890abcdef","HISTFILE":"/home/alice/.zsh_history","PROMPT_COMMAND":"evil"}}'
	scrubbed := redact_agent_json_text(raw_json, 'C:\\Users\\alice')
	assert !scrubbed.contains('ghp_1234567890abcdef')
	assert !scrubbed.contains('/home/alice')
	assert !scrubbed.contains('C:\\\\Users\\\\alice')
	assert !scrubbed.contains('export AWS_SECRET=abc')
	assert !scrubbed.contains('.zsh_history')
	assert !scrubbed.contains('evil')
	assert scrubbed.contains('"cwd":"~\\\\repo"')
	assert scrubbed.contains('"[REDACTED]"')
}
