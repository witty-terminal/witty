module security

fn test_allowlisted_uris_pass() {
	http_res := validate_open_uri('http://example.com/path?a=1', UriValidationConfig{})!
	assert http_res.scheme == 'http'
	assert !http_res.requires_confirmation

	https_res := validate_open_uri('https://witty-terminal.github.io/docs#sec', UriValidationConfig{})!
	assert https_res.scheme == 'https'

	mail_res := validate_open_uri('mailto:security@witty.invalid', UriValidationConfig{})!
	assert mail_res.scheme == 'mailto'
}

fn test_dangerous_schemes_and_malformed_uris_rejected() {
	blocked := [
		'',
		'   ',
		'javascript:alert(1)',
		'JaVaScRiPt:alert(1)',
		'data:text/html,<script>alert(1)</script>',
		'vbscript:msgbox(1)',
		'smb://192.0.2.1/share/evil.exe',
		'shell://open',
		'http:///etc/passwd',
		'https://',
		'mailto://evil/host',
		'mailto:invalid',
		'https://example.com/\x00evil',
		'https://example.com/\nevil',
		'https://example.com/\x1bevil',
		'-oProxyCommand=evil',
		'/usr/bin/id',
	]
	for raw in blocked {
		if _ := validate_open_uri(raw, UriValidationConfig{}) {
			assert false, 'expected URI to be rejected: ${raw}'
		}
	}
}

fn test_file_scheme_requires_explicit_enable_and_confirmation() {
	if _ := validate_open_uri('file:///tmp/test.txt', UriValidationConfig{}) {
		assert false, 'file:// must be rejected by default'
	}
	if _ := validate_open_uri('file:///tmp/test.txt', UriValidationConfig{
		allow_file_scheme:     true
		file_scheme_confirmed: false
	}) {
		assert false, 'unconfirmed file:// must be rejected'
	}
	if _ := validate_open_uri('file://remote-host/share/test.txt', UriValidationConfig{
		allow_file_scheme:     true
		file_scheme_confirmed: true
	}) {
		assert false, 'remote file:// host must be rejected'
	}
	ok := validate_open_uri('file:///tmp/test.txt', UriValidationConfig{
		allow_file_scheme:     true
		file_scheme_confirmed: true
	})!
	assert ok.scheme == 'file'
	assert ok.requires_confirmation
}

fn test_oversized_uri_rejected_and_display_sanitized() {
	long_uri := 'https://example.com/' + 'a'.repeat(default_max_uri_len)
	if _ := validate_open_uri(long_uri, UriValidationConfig{}) {
		assert false, 'oversized URI must be rejected'
	}
	spoofed := 'https://example.com/\u202eevil\x07\x1b[31m'
	cleaned := sanitize_uri_for_display(spoofed)
	assert !cleaned.contains('\u202e')
	assert !cleaned.contains('\x07')
	assert !cleaned.contains('\x1b')
}

fn test_html_and_osc8_uri_allowlist_and_escaping() {
	policy := HtmlUriPolicy{}
	ok := validate_html_or_osc8_uri('https://example.com/q?a=1&b=2', policy)!
	assert ok.scheme == 'https'
	assert sanitize_html_href('https://example.com/q?a=1&b="2"', policy) == 'https://example.com/q?a=1&amp;b=&quot;2&quot;'

	for bad in ['javascript:alert(1)', 'data:text/html,hi', '//evil.example/a',
		'&#106;avascript:alert(1)', 'java&colon;script:alert(1)', 'file:///etc/passwd'] {
		if _ := validate_html_or_osc8_uri(bad, policy) {
			assert false, 'expected HTML/OSC-8 URI rejection for ${bad}'
		}
		assert sanitize_html_href(bad, policy) == ''
	}

	// Local file:// allowed only when policy.allow_file is explicitly true.
	file_ok := validate_html_or_osc8_uri('file:///tmp/report.html', HtmlUriPolicy{
		allow_file: true
	})!
	assert file_ok.scheme == 'file'
	assert file_ok.requires_confirmation
}
