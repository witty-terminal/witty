module apprt

fn test_browser_open_url_enforces_uri_allowlist() ! {
	win := BrowserWindow{}

	https := win.open_url('https://witty.sh/docs', false)!
	assert https.scheme == 'https'

	mailto := win.open_url('mailto:security@witty.sh', false)!
	assert mailto.scheme == 'mailto'

	for blocked in ['javascript:alert(1)', 'data:text/html,<script>', 'vbscript:msgbox(1)',
		'smb://server/share', 'file:///etc/passwd'] {
		if _ := win.open_url(blocked, false) {
			assert false, 'expected blocked URI: ${blocked}'
		}
	}

	confirmed := win.open_url('file:///tmp/safe.txt', true)!
	assert confirmed.scheme == 'file'
	assert confirmed.requires_confirmation
}
