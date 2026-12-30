module a11y

fn test_snapshot_utf8_utf16_and_wide_char_offsets() {
	// Mix ASCII, CJK (3 UTF-8 bytes, 1 UTF-16 unit), combining mark, and emoji
	// (4 UTF-8 bytes, 2 UTF-16 units).
	lines := [
		'Hi 你好',
		'e\u0301 🚀 ok',
	]
	snap := TextSnapshot.from_lines(lines, TextPosition{ row: 1, col: 3 },
		TextPosition{ row: 0, col: 3 }, TextPosition{ row: 1, col: 4 }, 7)

	assert snap.revision == 7
	assert snap.line_count() == 2
	assert snap.line_text(0) == 'Hi 你好'
	assert snap.line_text(1) == 'e\u0301 🚀 ok'
	assert snap.char_count == 5 + 1 + 7
	// UTF-16 adds 1 extra unit for the surrogate-pair rocket emoji.
	assert snap.utf16_count == snap.char_count + 1

	assert snap.substring_char(3, 5) == '你好'
	assert snap.char_to_utf16(9) == 9
	assert snap.char_to_utf16(10) == 11
	assert snap.substring_utf16(9, 11) == '🚀'
	// Mid-surrogate offset rounds down safely without splitting UTF-8.
	assert snap.substring_utf16(9, 10) == ''
	assert snap.utf16_to_char(10) == 9
	assert snap.utf16_to_char(11) == 10

	assert snap.line_at_char(0) == 0
	assert snap.line_at_char(5) == 0
	assert snap.line_at_char(6) == 1
	assert snap.line_bounds_char(0) == TextRange{
		start: 0
		end:   6
	}
	assert snap.line_bounds_utf16(1) == TextRange{
		start: 6
		end:   14
	}
	sel := snap.selection or { panic('expected selection') }
	assert sel == TextRange{
		start: 3
		end:   10
	}
	sel_u16 := snap.selection_utf16 or { panic('expected utf16 selection') }
	assert sel_u16 == TextRange{
		start: 3
		end:   11
	}
}

fn test_diff_snapshots_minimal_delta() {
	s1 := TextSnapshot.from_lines(['hello world'], TextPosition{}, none, none, 1)
	s1_same := TextSnapshot.from_lines(['hello world'], TextPosition{}, none, none, 2)
	assert diff_snapshots(&s1, &s1_same) == none

	s2 := TextSnapshot.from_lines(['hello witty world'], TextPosition{}, none, none, 3)
	d := diff_snapshots(&s1, &s2) or { panic('expected insert delta') }
	// 'w' at index 6 matches both strings, so minimal suffix-trimmed diff starts at 7.
	assert d.offset == 7
	assert d.removed_len == 0
	assert d.inserted == 'itty w'
	assert d.removed == ''

	s3 := TextSnapshot.from_lines(['hello world'], TextPosition{}, none, none, 4)
	d2 := diff_snapshots(&s2, &s3) or { panic('expected delete delta') }
	assert d2.offset == 7
	assert d2.removed_len == 6
	assert d2.removed == 'itty w'
	assert d2.inserted == ''

	empty := TextSnapshot.from_lines([], TextPosition{}, none, none, 5)
	d3 := diff_snapshots(&empty, &s1) or { panic('expected full insert') }
	assert d3.offset == 0
	assert d3.removed_len == 0
	assert d3.inserted == 'hello world'
}

struct TestBuildCounter {
mut:
	calls int
}

fn test_engine_zero_cost_when_inactive_and_throttles_floods() {
	mut engine := AccessibilityEngine.init(50_000_000)
	mut counter := &TestBuildCounter{}
	build := fn [mut counter] () TextSnapshot {
		counter.calls++
		return TextSnapshot.from_lines(['line ${counter.calls}'],
			TextPosition{ row: 0, col: counter.calls }, none, none, u64(counter.calls))
	}

	// Inactive engine performs zero snapshot builds.
	for i in 0 .. 10 {
		assert engine.update(i64(i) * 100_000_000, build) == none
	}
	assert counter.calls == 0

	engine.set_active(true)
	ev1 := engine.update(1_000_000_000, build) or { panic('expected initial event') }
	assert ev1.revision == 1
	assert ev1.text_delta != none
	assert counter.calls == 1

	// Flood inside the 50 ms throttle window must not invoke build_snapshot.
	for i in 1 .. 500 {
		assert engine.update(1_000_000_000 + i64(i) * 50_000, build) == none
	}
	assert counter.calls == 1
	assert engine.pending_dirty

	// Flush emits once after the throttle window elapses.
	ev2 := engine.flush(1_060_000_000, build) or { panic('expected flushed event') }
	assert ev2.revision == 2
	assert counter.calls == 2
	assert !engine.pending_dirty
}

fn test_engine_caret_only_and_preferences() {
	mut engine := AccessibilityEngine.init(0)
	engine.set_active(true)
	_ = engine.update(10, fn () TextSnapshot {
		return TextSnapshot.from_lines(['prompt> '], TextPosition{ row: 0, col: 7 }, none, none, 1)
	}) or { panic('expected first event') }

	ev := engine.update(20, fn () TextSnapshot {
		return TextSnapshot.from_lines(['prompt> '], TextPosition{ row: 0, col: 8 }, none, none, 2)
	}) or { panic('expected caret event') }
	assert ev.text_delta == none
	assert ev.caret_moved
	assert ev.caret_offset == 8
	assert !ev.selection_changed

	assert engine.should_animate(true)
	assert engine.effective_min_contrast(1.0) == 1.0
	engine.set_preferences(true, true, false)
	assert !engine.should_animate(true)
	assert engine.effective_min_contrast(1.0) == wcag_aa_min_contrast
	engine.set_preferences(true, true, true)
	assert engine.effective_min_contrast(1.0) == wcag_aaa_min_contrast
	assert engine.effective_min_contrast(9.0) == 9.0
}

fn test_atspi_slices_and_uia_text_range_navigation() {
	snap := TextSnapshot.from_lines([
		'echo hello world',
		'ls 🚀 /tmp',
	], TextPosition{ row: 1, col: 4 }, TextPosition{ row: 0, col: 5 },
		TextPosition{ row: 0, col: 10 }, 1)

	assert atspi_introspection_xml.contains('org.a11y.atspi.Text')
	assert atspi_interfaces.len == 3
	assert atspi_get_text(&snap, 5, 10) == 'hello'
	assert atspi_get_text(&snap, 0, -1) == snap.text
	assert atspi_get_char_at_offset(&snap, 0) == int(`e`)

	word := atspi_get_text_at_offset(&snap, 6, .word)
	assert word.text == 'hello'
	assert word.start == 5
	assert word.end == 10

	line := atspi_get_text_at_offset(&snap, 18, .line)
	assert line.text == 'ls 🚀 /tmp'

	doc := UiaTextRange.document(&snap)
	assert doc.get_text(&snap, -1) == snap.text
	assert doc.get_text(&snap, 4) == 'echo'

	sel := UiaTextRange.selection(&snap)
	assert sel.get_text(&snap, -1) == 'hello'
	assert sel.compare(sel.clone())
	assert sel.compare_endpoints(.start, doc, .end) == -1

	mut r := UiaTextRange{
		start_utf16: 6
		end_utf16:   6
	}
	r.expand_to_enclosing_unit(&snap, .word)
	assert r.get_text(&snap, -1) == 'hello'
	r.expand_to_enclosing_unit(&snap, .line)
	assert r.get_text(&snap, -1) == 'echo hello world\n'
	assert r.move_endpoint_by_unit(&snap, .start, .line, 1) == 1
	r.expand_to_enclosing_unit(&snap, .line)
	assert r.get_text(&snap, -1) == 'ls 🚀 /tmp'
}
