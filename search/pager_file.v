module search

$if !freestanding && !wasm32_emscripten {
	import os

	// write_scrollback_temp_file persists scrollback content (including ANSI styles)
	// into a private temporary file with 0600 permissions for external pagers.
	pub fn write_scrollback_temp_file(content string, prefix string) !string {
		safe_prefix := if prefix.len > 0 { prefix } else { 'witty-scrollback' }
		path := os.join_path(os.temp_dir(), '${safe_prefix}-${os.getpid()}.txt')
		os.write_file(path, content)!
		os.chmod(path, 0o600) or {}
		return path
	}
}
