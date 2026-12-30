module core

fn test_hints_scan_urls_paths_hashes_and_label_selection() {
	lines := [
		'Visit https://wittyterminal.org/docs. for details',
		'Error at ./core/surface.v:42 commit deadbeef1234',
	]

	url_matches := scan_hints(lines, .url)
	assert url_matches.len == 1
	assert url_matches[0].text == 'https://wittyterminal.org/docs'
	assert url_matches[0].label == 'a'

	path_matches := scan_hints(lines, .path)
	assert path_matches.len == 1
	assert path_matches[0].text == './core/surface.v:42'

	hash_matches := scan_hints(lines, .hash)
	assert hash_matches.len == 1
	assert hash_matches[0].text == 'deadbeef1234'

	// Home-row two-keystroke selection works and Esc cancels cleanly.
	mut hs := HintsState{}
	assert hs.activate(lines, .url, .copy) == 1
	res := hs.feed_key(`a`)
	assert res.status == .matched
	assert res.action == .copy
	assert res.match_.text == 'https://wittyterminal.org/docs'
	assert !hs.active

	assert hs.activate(lines, .url, .open) == 1
	assert hs.feed_key(0x1B).status == .cancelled
	assert !hs.active

	// Multi-character labels when count > alphabet length.
	labels := generate_hint_labels(30)
	assert labels.len == 30
	assert labels[0].len == 2
	assert labels[0] != labels[29]
}

fn test_vi_copy_mode_motions_selection_and_yank() {
	lines := [
		'  hello world foo',
		'second line here',
		'third line done',
	]
	mut vi := ViCursor{}
	vi.enter(0, 0)
	assert vi.mode_badge() == '-- COPY --'

	// ^ jumps to first non-whitespace, w jumps to next word.
	vi.handle_key(`^`, false, lines, 3)
	assert vi.col == 2
	vi.handle_key(`w`, false, lines, 3)
	assert vi.col == 8
	vi.handle_key(`e`, false, lines, 3)
	assert vi.col == 12

	// Visual char selection and yank.
	vi.handle_key(`0`, false, lines, 3)
	vi.handle_key(`^`, false, lines, 3)
	vi.handle_key(`v`, false, lines, 3)
	assert vi.mode_badge() == '-- VISUAL --'
	vi.handle_key(`e`, false, lines, 3)
	y := vi.handle_key(`y`, false, lines, 3)
	assert y.action == .yank
	assert y.yanked == 'hello'

	// Visual line selection and yank.
	vi.handle_key(`j`, false, lines, 3)
	vi.handle_key(`V`, false, lines, 3)
	assert vi.mode_badge() == '-- V-LINE --'
	vi.handle_key(`j`, false, lines, 3)
	yl := vi.handle_key(`y`, false, lines, 3)
	assert yl.yanked == 'second line here\nthird line done'

	// Block selection and yank.
	vi.enter(0, 2)
	vi.handle_key(`v`, true, lines, 3)
	assert vi.mode_badge() == '-- V-BLOCK --'
	vi.handle_key(`j`, false, lines, 3)
	vi.handle_key(`l`, false, lines, 3)
	vi.handle_key(`l`, false, lines, 3)
	yb := vi.handle_key(`y`, false, lines, 3)
	assert yb.yanked == 'hel\ncon'

	// gg/G and search n/N.
	vi.handle_key(`G`, false, lines, 3)
	assert vi.row == 2
	vi.handle_key(`g`, false, lines, 3)
	vi.handle_key(`g`, false, lines, 3)
	assert vi.row == 0
	vi.search_query = 'third'
	vi.handle_key(`n`, false, lines, 3)
	assert vi.row == 2

	// Exit with q.
	assert vi.handle_key(`q`, false, lines, 3).action == .exit
	assert !vi.active
}
