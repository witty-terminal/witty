module apprt

import security

// browser.v - Browser application runtime stubs and URI security boundary.
// Translated from ghostty/src/apprt/browser.zig

// BrowserApp is the browser app runtime stub.
pub struct BrowserApp {}

// BrowserWindow is the browser window runtime stub.
pub struct BrowserWindow {}

// validate_browser_open_uri enforces strict scheme allowlisting for external
// URIs opened from the browser runtime, blocking javascript:, data:,
// vbscript:, smb://, and unconfirmed file:// URIs.
pub fn validate_browser_open_uri(raw_uri string, file_scheme_confirmed bool) !security.ValidatedUri {
	return security.validate_open_uri(raw_uri, security.UriValidationConfig{
		allow_file_scheme:     file_scheme_confirmed
		file_scheme_confirmed: file_scheme_confirmed
	})
}

pub fn (b &BrowserWindow) open_url(raw_uri string, file_scheme_confirmed bool) !security.ValidatedUri {
	_ = b
	return validate_browser_open_uri(raw_uri, file_scheme_confirmed)
}
