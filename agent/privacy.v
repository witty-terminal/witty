module agent

import os
import security
import strings

pub enum ExportDestination as u8 {
	local_clipboard
	local_file
	local_stdout
	local_agent_pipe
}

pub struct RedactionPolicy {
pub:
	home_dir                  string
	redact_secrets            bool = true
	redact_private_paths      bool = true
	redact_env                bool = true
	strip_ansi_escapes        bool = true
	require_explicit_approval bool = true
}

pub fn default_redaction_policy() RedactionPolicy {
	return RedactionPolicy{
		home_dir:                  os.home_dir()
		redact_secrets:            true
		redact_private_paths:      true
		redact_env:                true
		strip_ansi_escapes:        true
		require_explicit_approval: true
	}
}

pub struct ExportApproval {
pub:
	approved_by_user bool
	destination      ExportDestination = .local_clipboard
	note             string
}

// validate_local_export enforces the explicit user-approval trust boundary
// before any command block or context snapshot is copied or written locally.
pub fn validate_local_export(policy RedactionPolicy, approval ExportApproval) ! {
	if policy.require_explicit_approval && !approval.approved_by_user {
		return error('local context export requires explicit user approval')
	}
}

// strip_ansi_and_control removes ANSI/VT escape sequences (CSI, OSC, DCS/APC)
// and disallowed C0/DEL control bytes while preserving newlines and tabs.
pub fn strip_ansi_and_control(input string) string {
	mut sb := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		b := input[i]
		if b == 0x1b {
			if i + 1 >= input.len {
				break
			}
			next := input[i + 1]
			if next == `[` {
				// CSI: ESC [ ... final byte 0x40..0x7e
				i += 2
				for i < input.len && (input[i] < 0x40 || input[i] > 0x7e) {
					i++
				}
				if i < input.len {
					i++
				}
				continue
			}
			if next == `]` || next == `P` || next == `X` || next == `^` || next == `_` {
				// OSC / DCS / SOS / PM / APC terminated by BEL (0x07) or ST (ESC \)
				i += 2
				for i < input.len {
					if input[i] == 0x07 {
						i++
						break
					}
					if input[i] == 0x1b && i + 1 < input.len && input[i + 1] == `\\` {
						i += 2
						break
					}
					i++
				}
				continue
			}
			// 2-byte ESC sequence
			i += 2
			continue
		}
		if b == `\r` {
			if i + 1 < input.len && input[i + 1] == `\n` {
				sb.write_u8(`\n`)
				i += 2
				continue
			}
			sb.write_u8(`\n`)
			i++
			continue
		}
		if b == `\n` || b == `\t` {
			sb.write_u8(b)
			i++
			continue
		}
		if b < 0x20 || b == 0x7f {
			i++
			continue
		}
		sb.write_u8(b)
		i++
	}
	return sb.str()
}

// redact_shell_env_assignments scrubs shell/env assignments (e.g. export KEY=val,
// HISTFILE=/path, MY_TOKEN=xyz) whenever security.is_sensitive_env_key(KEY) is true.
pub fn redact_shell_env_assignments(input string) string {
	mut sb := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		if is_env_ident_start(input[i]) && (i == 0 || !is_env_ident_char(input[i - 1])) {
			mut k_end := i + 1
			for k_end < input.len && is_env_ident_char(input[k_end]) {
				k_end++
			}
			if k_end < input.len && input[k_end] == `=` {
				key := input[i..k_end]
				if security.is_sensitive_env_key(key) {
					sb.write_string(key)
					sb.write_u8(`=`)
					mut pos := k_end + 1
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
						sb.write_string('"[REDACTED]"')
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
						sb.write_string("'[REDACTED]'")
						i = pos
						continue
					} else {
						for pos < input.len && !is_shell_value_terminator(input[pos]) {
							pos++
						}
						sb.write_string('[REDACTED]')
						i = pos
						continue
					}
				}
			}
		}
		sb.write_u8(input[i])
		i++
	}
	return sb.str()
}

fn is_env_ident_start(ch u8) bool {
	return (ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`) || ch == `_`
}

fn is_env_ident_char(ch u8) bool {
	return is_env_ident_start(ch) || (ch >= `0` && ch <= `9`)
}

fn is_shell_value_terminator(ch u8) bool {
	return ch in [` `, `\t`, `\n`, `\r`, `;`, `&`, `|`, `)`, `]`, `}`]
}

// redact_text applies ANSI/control stripping, sensitive env assignment scrubbing,
// secret/token redaction, and private home-directory path redaction.
pub fn redact_text(input string, policy RedactionPolicy) string {
	mut out := if policy.strip_ansi_escapes {
		strip_ansi_and_control(input)
	} else {
		input
	}
	if policy.redact_env {
		out = redact_shell_env_assignments(out)
	}
	if policy.redact_secrets {
		out = security.redact_sensitive_log(out)
	}
	if policy.redact_private_paths {
		home := if policy.home_dir.len > 0 { policy.home_dir } else { os.home_dir() }
		out = security.redact_private_paths(out, home)
	}
	return out
}

// redact_block returns a sanitized copy of a CommandBlock safe for local
// inspection or user-approved export.
pub fn redact_block(block CommandBlock, policy RedactionPolicy) CommandBlock {
	raw_output := block.finalized_output()
	redacted_cwd := if policy.redact_private_paths {
		home := if policy.home_dir.len > 0 { policy.home_dir } else { os.home_dir() }
		security.redact_private_paths(security.sanitize_uri_for_display(block.cwd), home)
	} else {
		security.sanitize_uri_for_display(block.cwd)
	}
	return CommandBlock{
		id:                 block.id
		aid:                security.sanitize_uri_for_display(block.aid)
		phase:              block.phase
		cwd:                redacted_cwd
		command:            redact_text(block.command, policy)
		output:             redact_text(raw_output, policy)
		output_total_bytes: block.output_total_bytes
		output_truncated:   block.output_truncated
		exit_code:          block.exit_code
		started_at_ms:      block.started_at_ms
		finished_at_ms:     block.finished_at_ms
		duration_ms:        block.duration_ms
		prompt_row:         block.prompt_row
		output_start_row:   block.output_start_row
		end_row:            block.end_row
	}
}

// redact_blocks applies redact_block across a slice of command blocks.
pub fn redact_blocks(blocks []CommandBlock, policy RedactionPolicy) []CommandBlock {
	mut out := []CommandBlock{cap: blocks.len}
	for b in blocks {
		out << redact_block(b, policy)
	}
	return out
}

// validate_clipboard_export validates a redacted output string before placing it
// onto the local system clipboard.
pub fn validate_clipboard_export(text string) !string {
	return security.validate_clipboard_payload(text, security.ClipboardValidationOptions{
		allow_escape:         false
		reject_control_chars: true
		reject_nul:           true
	})
}
