module security

import strings
import time

pub const clipboard_max_payload_bytes = 1024 * 1024 // 1 MiB
pub const clipboard_default_rate_limit_events = 10
pub const clipboard_default_rate_limit_window_ms = i64(1000)

pub enum ClipboardPermission as u8 {
	ask
	allow
	deny
}

pub enum ClipboardOperation as u8 {
	read
	write
	paste
}

pub struct ClipboardValidationOptions {
pub:
	max_bytes             int  = clipboard_max_payload_bytes
	reject_nul            bool = true
	reject_control_chars  bool = true
	allow_newlines        bool = true
	allow_tabs            bool = true
	allow_escape          bool
}

pub struct RateLimiter {
pub:
	max_events int
	window_ms  i64
mut:
	timestamps []i64
}

pub fn RateLimiter.new(max_events int, window_ms i64) RateLimiter {
	cap_val := if max_events > 0 { max_events } else { 1 }
	return RateLimiter{
		max_events: cap_val
		window_ms:  if window_ms > 0 { window_ms } else { 1000 }
		timestamps: []i64{cap: cap_val}
	}
}

pub fn (mut rl RateLimiter) allow(now_ms i64) bool {
	if rl.max_events <= 0 {
		return false
	}
	cutoff := now_ms - rl.window_ms
	mut keep_from := 0
	for keep_from < rl.timestamps.len && rl.timestamps[keep_from] <= cutoff {
		keep_from++
	}
	if keep_from > 0 {
		rl.timestamps = rl.timestamps[keep_from..].clone()
	}
	if rl.timestamps.len >= rl.max_events {
		return false
	}
	rl.timestamps << now_ms
	return true
}

pub fn (mut rl RateLimiter) allow_now() bool {
	now_ms := i64(time.sys_mono_now() / 1_000_000)
	return rl.allow(now_ms)
}

pub fn (rl &RateLimiter) active_count(now_ms i64) int {
	cutoff := now_ms - rl.window_ms
	mut count := 0
	for ts in rl.timestamps {
		if ts > cutoff {
			count++
		}
	}
	return count
}

// validate_clipboard_payload enforces payload size bounds (<= 1 MiB by default)
// and rejects NUL bytes and disallowed control characters.
pub fn validate_clipboard_payload(data string, opts ClipboardValidationOptions) !string {
	limit := if opts.max_bytes > 0 && opts.max_bytes <= clipboard_max_payload_bytes {
		opts.max_bytes
	} else {
		clipboard_max_payload_bytes
	}
	if data.len > limit {
		return error('clipboard payload exceeds maximum allowed size (${limit} bytes)')
	}
	for b in data.bytes() {
		if b == 0 {
			if opts.reject_nul {
				return error('clipboard payload contains NUL byte')
			}
			continue
		}
		if b == `\t` && opts.allow_tabs {
			continue
		}
		if (b == `\n` || b == `\r`) && opts.allow_newlines {
			continue
		}
		if b == 0x1b && opts.allow_escape {
			continue
		}
		if (b < 0x20 || b == 0x7f) && opts.reject_control_chars {
			return error('clipboard payload contains disallowed control byte 0x${b:02x}')
		}
	}
	return data
}

// sanitize_clipboard_payload strips NUL bytes and disallowed C0/DEL control bytes
// while rejecting payloads above max_bytes.
pub fn sanitize_clipboard_payload(data string, max_bytes int, allow_escape bool) !string {
	limit := if max_bytes > 0 && max_bytes <= clipboard_max_payload_bytes {
		max_bytes
	} else {
		clipboard_max_payload_bytes
	}
	if data.len > limit {
		return error('clipboard payload exceeds maximum allowed size (${limit} bytes)')
	}
	mut sb := strings.new_builder(data.len)
	for b in data.bytes() {
		if b == 0 || b == 0x7f {
			continue
		}
		if b < 0x20 && b != `\t` && b != `\n` && b != `\r` && !(b == 0x1b && allow_escape) {
			continue
		}
		sb.write_u8(b)
	}
	return sb.str()
}

// sanitize_clipboard_for_display prepares untrusted clipboard text for UI
// confirmation dialogs by stripping control/bidi characters and bounding length.
pub fn sanitize_clipboard_for_display(data string, max_preview_bytes int) string {
	cleaned := sanitize_uri_for_display(data.replace('\r', ' ').replace('\n', ' '))
	cap_val := if max_preview_bytes > 0 { max_preview_bytes } else { 512 }
	if cleaned.len <= cap_val {
		return cleaned
	}
	return cleaned[..cap_val] + '...'
}

// effective_osc52_read_permission ensures untrusted sessions never silently
// auto-allow OSC 52 clipboard reads without prompting.
pub fn effective_osc52_read_permission(configured ClipboardPermission, untrusted_session bool) ClipboardPermission {
	if configured == .deny {
		return .deny
	}
	if untrusted_session && configured == .allow {
		return .ask
	}
	return configured
}

pub enum ClipboardDecisionKind as u8 {
	allow
	ask
	deny
	rate_limited
}

pub struct ClipboardPolicyDecision {
pub:
	decision ClipboardDecisionKind
	payload  string
	reason   string
}

pub fn evaluate_clipboard_operation(op ClipboardOperation, configured ClipboardPermission, untrusted_session bool, data string, opts ClipboardValidationOptions, mut limiter RateLimiter, now_ms i64) !ClipboardPolicyDecision {
	perm := match op {
		.read { effective_osc52_read_permission(configured, untrusted_session) }
		.write, .paste { configured }
	}
	if perm == .deny {
		return ClipboardPolicyDecision{
			decision: .deny
			reason:   'clipboard operation denied by policy'
		}
	}
	if !limiter.allow(now_ms) {
		return ClipboardPolicyDecision{
			decision: .rate_limited
			reason:   'clipboard operation rate limit exceeded'
		}
	}
	validated := validate_clipboard_payload(data, opts)!
	return ClipboardPolicyDecision{
		decision: if perm == .ask { ClipboardDecisionKind.ask } else { ClipboardDecisionKind.allow }
		payload:  validated
	}
}
