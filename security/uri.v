module security

import net.urllib
import strings

pub const default_max_uri_len = 4096
pub const hard_max_uri_len = 8192

pub struct UriValidationConfig {
pub:
	allow_file_scheme     bool
	file_scheme_confirmed bool
	max_uri_len           int = default_max_uri_len
}

pub struct ValidatedUri {
pub:
	scheme     string
	normalized string
	requires_confirmation bool
}

// validate_open_uri enforces strict scheme allowlisting for OSC 8 hyperlinks
// and open-URL actions. Only http, https, mailto, and user-confirmed file
// URIs are permitted.
pub fn validate_open_uri(raw_uri string, cfg UriValidationConfig) !ValidatedUri {
	if raw_uri.len == 0 {
		return error('empty URI')
	}
	trimmed := raw_uri.trim_space()
	if trimmed.len == 0 {
		return error('empty URI')
	}
	effective_max := if cfg.max_uri_len > 0 && cfg.max_uri_len <= hard_max_uri_len {
		cfg.max_uri_len
	} else {
		default_max_uri_len
	}
	if trimmed.len > effective_max {
		return error('URI exceeds maximum allowed length (${effective_max})')
	}
	for b in trimmed.bytes() {
		if b == 0 {
			return error('URI contains NUL byte')
		}
		if b < 0x20 || b == 0x7f {
			return error('URI contains control character')
		}
	}

	scheme := extract_uri_scheme(trimmed) or {
		return error('URI is missing an explicit allowed scheme')
	}

	if scheme in ['javascript', 'data', 'vbscript', 'smb', 'blob', 'about', 'shell', 'exec',
		'ms-msdt', 'search-ms'] {
		return error('URI scheme "${scheme}" is blocked')
	}

	match scheme {
		'http', 'https' {
			if !trimmed.to_lower().starts_with('${scheme}://') {
				return error('malformed ${scheme} URI')
			}
			after_scheme := trimmed[scheme.len + 3..]
			if after_scheme.len == 0 || after_scheme.starts_with('/') || after_scheme.starts_with('\\') {
				return error('${scheme} URI is missing host')
			}
			parsed := urllib.parse(trimmed) or {
				return error('invalid ${scheme} URI: ${err}')
			}
			if parsed.host.len == 0 || parsed.hostname().len == 0 {
				return error('${scheme} URI is missing host')
			}
			return ValidatedUri{
				scheme:                scheme
				normalized:            trimmed
				requires_confirmation: false
			}
		}
		'mailto' {
			rest := trimmed[scheme.len + 1..]
			if rest.len == 0 || rest.starts_with('//') {
				return error('malformed mailto URI')
			}
			recipient := rest.all_before('?')
			if recipient.len == 0 || !recipient.contains('@') {
				return error('mailto URI requires a recipient address')
			}
			return ValidatedUri{
				scheme:                'mailto'
				normalized:            trimmed
				requires_confirmation: false
			}
		}
		'file' {
			if !cfg.allow_file_scheme {
				return error('file URI scheme is disabled')
			}
			if !trimmed.to_lower().starts_with('file://') {
				return error('malformed file URI')
			}
			parsed := urllib.parse(trimmed) or {
				return error('invalid file URI: ${err}')
			}
			host := parsed.hostname().to_lower()
			if host.len > 0 && host != 'localhost' {
				return error('remote file URI host "${host}" is blocked')
			}
			if parsed.path.len == 0 {
				return error('file URI is missing path')
			}
			if !cfg.file_scheme_confirmed {
				return error('file URI requires explicit user confirmation')
			}
			return ValidatedUri{
				scheme:                'file'
				normalized:            trimmed
				requires_confirmation: true
			}
		}
		else {
			return error('URI scheme "${scheme}" is not allowlisted')
		}
	}
}

fn extract_uri_scheme(uri string) ?string {
	colon := uri.index(':') or { return none }
	if colon == 0 {
		return none
	}
	raw_scheme := uri[..colon]
	for i, ch in raw_scheme.bytes() {
		if i == 0 {
			if !((ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`)) {
				return none
			}
		} else {
			valid := (ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`)
				|| (ch >= `0` && ch <= `9`) || ch in [`+`, `-`, `.`]
			if !valid {
				return none
			}
		}
	}
	return raw_scheme.to_lower()
}

// sanitize_uri_for_display strips control characters and Unicode bidirectional
// override characters before showing a URI in hover previews or prompts.
pub fn sanitize_uri_for_display(raw_uri string) string {
	mut sb := strings.new_builder(raw_uri.len)
	for r in raw_uri.runes() {
		code := u32(r)
		if code < 0x20 || code == 0x7f || (code >= 0x80 && code <= 0x9f) {
			continue
		}
		if (code >= 0x202a && code <= 0x202e) || (code >= 0x2066 && code <= 0x2069) {
			continue
		}
		sb.write_rune(r)
	}
	return sb.str()
}
