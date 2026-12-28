module security

import strings

pub struct TelemetryPolicy {
pub:
	enabled                bool
	upload_enabled         bool
	local_crash_dumps_only bool = true
	scrub_environment      bool = true
	scrub_command_history  bool = true
}

pub fn default_telemetry_policy() TelemetryPolicy {
	return TelemetryPolicy{
		enabled:                false
		upload_enabled:         false
		local_crash_dumps_only: true
		scrub_environment:      true
		scrub_command_history:  true
	}
}

pub fn is_telemetry_allowed(policy TelemetryPolicy, explicit_user_opt_in bool) bool {
	return policy.enabled && policy.upload_enabled && explicit_user_opt_in
}

// is_sensitive_env_key identifies environment variable names that hold
// credentials, authentication tokens, DSNs, or shell history settings.
pub fn is_sensitive_env_key(key string) bool {
	upper := key.to_upper()
	if upper in ['HISTFILE', 'HISTCONTROL', 'HISTSIZE', 'HISTFILESIZE', 'PROMPT_COMMAND',
		'ZSH_HISTORY', 'BASH_ENV', 'ENV', 'SENTRY_DSN', 'DATABASE_URL', 'REDIS_URL',
		'AUTHORIZATION', 'COOKIE', 'SET_COOKIE'] {
		return true
	}
	for marker in ['TOKEN', 'SECRET', 'PASSWORD', 'PASSWD', 'API_KEY', 'APIKEY', 'CREDENTIAL',
		'PRIVATE_KEY', 'ACCESS_KEY', 'SESSION_KEY', 'AUTH_HEADER', 'BEARER', 'OAUTH',
		'CLIENT_SECRET', 'SIGNING_KEY', 'ENCRYPTION_KEY', 'SSH_AUTH_SOCK'] {
		if upper.contains(marker) {
			return true
		}
	}
	return false
}

pub fn redact_env_map(env map[string]string, home_dir string) map[string]string {
	mut out := map[string]string{}
	for k, v in env {
		if is_sensitive_env_key(k) {
			out[k] = '[REDACTED]'
		} else {
			out[k] = redact_private_paths(redact_sensitive_log(v), home_dir)
		}
	}
	return out
}

pub fn redact_private_paths(input string, home_dir string) string {
	mut out := input
	trimmed_home := trim_trailing_slash(home_dir)
	if trimmed_home.len > 1 {
		out = out.replace(trimmed_home, '~')
		escaped_home := trimmed_home.replace('\\', '\\\\')
		if escaped_home != trimmed_home {
			out = out.replace(escaped_home, '~')
		}
	}
	out = redact_user_home_prefix(out, '/home/')
	out = redact_user_home_prefix(out, '/Users/')
	out = redact_user_home_prefix(out, 'C:\\\\Users\\\\')
	out = redact_user_home_prefix(out, 'C:\\Users\\')
	out = redact_user_home_prefix(out, 'C:/Users/')
	return out
}

fn redact_user_home_prefix(input string, prefix string) string {
	mut result := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		if input[i..].starts_with(prefix) {
			result.write_string(prefix)
			i += prefix.len
			mut end := i
			for end < input.len && !is_path_delimiter(input[end]) {
				end++
			}
			if end > i {
				result.write_string('[REDACTED]')
				i = end
			}
			continue
		}
		result.write_u8(input[i])
		i++
	}
	return result.str()
}

fn is_path_delimiter(ch u8) bool {
	return ch in [`/`, `\\`, ` `, `\t`, `\n`, `\r`, `"`, `'`, `:`, `;`, `,`, `)`, `]`, `}`]
}

// redact_sensitive_log scrubs URL userinfo credentials, authorization headers,
// known API token prefixes, and sensitive key=value / JSON pairs.
pub fn redact_sensitive_log(input string) string {
	mut out := redact_url_userinfo(input)
	out = redact_auth_schemes(out)
	out = redact_known_token_prefixes(out)
	out = redact_key_value_secrets(out)
	return out
}

fn redact_url_userinfo(input string) string {
	mut result := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		idx := input.index_after('://', i) or {
			result.write_string(input[i..])
			break
		}
		result.write_string(input[i..idx + 3])
		auth_start := idx + 3
		mut j := auth_start
		mut at_pos := -1
		for j < input.len && input[j] !in [`/`, `?`, `#`, ` `, `\t`, `\n`, `\r`, `"`, `'`] {
			if input[j] == `@` {
				at_pos = j
			}
			j++
		}
		if at_pos > auth_start {
			result.write_string('[REDACTED]@')
			i = at_pos + 1
		} else {
			i = auth_start
		}
	}
	return result.str()
}

fn redact_auth_schemes(input string) string {
	mut out := input
	for scheme in ['Bearer ', 'bearer ', 'Basic ', 'basic ', 'Token ', 'token '] {
		out = redact_after_marker(out, scheme)
	}
	return out
}

fn redact_after_marker(input string, marker string) string {
	mut result := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		if input[i..].starts_with(marker) {
			result.write_string(marker)
			i += marker.len
			for i < input.len && !is_token_terminator(input[i]) {
				i++
			}
			result.write_string('[REDACTED]')
			continue
		}
		result.write_u8(input[i])
		i++
	}
	return result.str()
}

fn redact_known_token_prefixes(input string) string {
	prefixes := ['github_pat_', 'ghp_', 'gho_', 'ghu_', 'ghs_', 'ghr_', 'xoxb-', 'xoxp-', 'xoxa-',
		'sk-ant-', 'sk-proj-', 'sk-', 'AKIA']
	mut result := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		mut matched := ''
		for p in prefixes {
			if input[i..].starts_with(p) && (i == 0 || !is_ident_char(input[i - 1])) {
				matched = p
				break
			}
		}
		if matched.len > 0 {
			mut end := i + matched.len
			for end < input.len && is_token_body_char(input[end]) {
				end++
			}
			if end - (i + matched.len) >= 8 {
				result.write_string('[REDACTED]')
				i = end
				continue
			}
		}
		result.write_u8(input[i])
		i++
	}
	return result.str()
}

fn redact_key_value_secrets(input string) string {
	sensitive_keys := ['password', 'passwd', 'secret', 'token', 'api_key', 'apikey', 'dsn',
		'credential', 'private_key', 'access_key', 'client_secret', 'authorization',
		'histfile', 'zsh_history', 'bash_exec_history', 'prompt_command', 'command_history',
		'shell_history', 'cookie', 'session_key', 'bearer']
	mut result := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		mut matched_end := -1
		mut key_slice := ''
		if is_ident_char(input[i]) && (i == 0 || !is_ident_char(input[i - 1])) {
			mut k_end := i
			for k_end < input.len && is_ident_char(input[k_end]) {
				k_end++
			}
			candidate := input[i..k_end].to_lower()
			for sk in sensitive_keys {
				if candidate.contains(sk) {
					key_slice = input[i..k_end]
					matched_end = k_end
					break
				}
			}
		}
		if matched_end > i {
			mut pos := matched_end
			if pos < input.len && input[pos] == `"` {
				pos++
			}
			for pos < input.len && input[pos] in [` `, `\t`] {
				pos++
			}
			if pos < input.len && input[pos] in [`=`, `:`] {
				sep_pos := pos
				pos++
				for pos < input.len && input[pos] in [` `, `\t`] {
					pos++
				}
				if pos < input.len && input[pos] == `"` {
					pos++
					for pos < input.len && input[pos] != `"` {
						if input[pos] == `\\` && pos + 1 < input.len {
							pos += 2
						} else {
							pos++
						}
					}
					if pos < input.len && input[pos] == `"` {
						pos++
					}
					result.write_string(input[i..sep_pos + 1])
					if input[sep_pos] == `:` {
						result.write_string('"[REDACTED]"')
					} else {
						result.write_string('"[REDACTED]"')
					}
					i = pos
					continue
				} else if pos < input.len && input[pos] == `'` {
					pos++
					for pos < input.len && input[pos] != `'` {
						pos++
					}
					if pos < input.len && input[pos] == `'` {
						pos++
					}
					result.write_string(input[i..sep_pos + 1])
					result.write_string("'[REDACTED]'")
					i = pos
					continue
				} else {
					for pos < input.len && !is_kv_terminator(input[pos]) {
						pos++
					}
					if pos > sep_pos + 1 {
						result.write_string(input[i..sep_pos + 1])
						if input[sep_pos] == `:` {
							result.write_u8(` `)
						}
						result.write_string('[REDACTED]')
						i = pos
						continue
					}
				}
			}
			_ = key_slice
		}
		result.write_u8(input[i])
		i++
	}
	return result.str()
}

fn is_ident_char(ch u8) bool {
	return (ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`)
		|| (ch >= `0` && ch <= `9`) || ch in [`_`, `-`]
}

fn is_token_body_char(ch u8) bool {
	return is_ident_char(ch) || ch in [`.`, `+`, `/`, `=`]
}

fn is_token_terminator(ch u8) bool {
	return ch in [` `, `\t`, `\n`, `\r`, `"`, `'`, `,`, `;`, `)`, `]`, `}`]
}

fn is_kv_terminator(ch u8) bool {
	return ch in [` `, `\t`, `\n`, `\r`, `,`, `;`, `&`, `)`, `]`, `}`, `"`, `'`]
}

// scrub_crash_payload removes shell history references, private home paths,
// and credentials before writing a local crash report.
pub fn scrub_crash_payload(payload string, home_dir string) string {
	mut filtered := []string{}
	for line in payload.split_into_lines() {
		upper := line.to_upper()
		if upper.contains('HISTFILE=') || upper.contains('ZSH_HISTORY=')
			|| upper.contains('BASH_EXEC_HISTORY=') || upper.contains('PROMPT_COMMAND=')
			|| upper.contains('"COMMAND_HISTORY"') || upper.contains('"SHELL_HISTORY"') {
			filtered << '[REDACTED_HISTORY_ENTRY]'
			continue
		}
		filtered << redact_private_paths(redact_sensitive_log(line), home_dir)
	}
	return filtered.join('\n')
}

// redact_agent_json_text scrubs credentials, tokens, private home paths, and
// history fields in serialized agent/MCP JSON payloads without breaking JSON
// framing.
pub fn redact_agent_json_text(json_text string, home_dir string) string {
	return redact_private_paths(redact_sensitive_log(json_text), home_dir)
}
