module search

import os

fn test_search_literal_case_and_regex_modes() {
	lines := [
		'INFO server started on port 8080',
		'Error: failed to connect to 127.0.0.1:5432',
		'error: retry attempt 2 succeeded',
	]

	// Case-insensitive literal search finds both Error and error.
	ci := search_lines(lines, 'error', SearchModeFlags{})
	assert ci.error_msg == ''
	assert ci.matches.len == 2
	assert ci.matches[0].row == 1
	assert ci.matches[1].row == 2

	// Case-sensitive literal search finds only lowercase error.
	cs := search_lines(lines, 'error', SearchModeFlags{ case_sensitive: true })
	assert cs.error_msg == ''
	assert cs.matches.len == 1
	assert cs.matches[0].row == 2

	// Regex mode finds port numbers.
	re_res := search_lines(lines, r'\d{4}', SearchModeFlags{ use_regex: true })
	assert re_res.error_msg == ''
	assert re_res.matches.len == 2
	assert re_res.matches[0].text == '8080'
	assert re_res.matches[1].text == '5432'

	// Invalid regex returns clean error without panicking.
	bad := search_lines(lines, '[unclosed', SearchModeFlags{ use_regex: true })
	assert bad.error_msg.contains('invalid regex')
	assert bad.matches.len == 0

	// Scrollbar tick computation maps and deduplicates positions.
	ticks := compute_scrollbar_match_ticks(re_res.matches, 3, 101)
	assert ticks == [0, 50]
}

fn test_write_scrollback_temp_file_preserves_ansi() ! {
	content := '\x1b[31merror line\x1b[0m\nnormal line\n'
	path := write_scrollback_temp_file(content, 'witty-test-pager')!
	defer { os.rm(path) or {} }
	got := os.read_file(path)!
	assert got == content
}
