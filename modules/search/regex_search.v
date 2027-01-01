module search

import regex

// SearchModeFlags configures case sensitivity and regex evaluation.
pub struct SearchModeFlags {
pub:
	case_sensitive bool
	use_regex      bool
}

// SearchMatchSpan identifies a single match inside a line list.
pub struct SearchMatchSpan {
pub:
	row       int
	start_col int
	end_col   int
	text      string
}

// SearchRunResult carries matches plus any non-fatal regex compile error.
pub struct SearchRunResult {
pub:
	matches   []SearchMatchSpan
	error_msg string
}

// search_lines searches lines using either literal substring or regex mode.
// Invalid regex patterns return a non-empty error_msg without panicking.
pub fn search_lines(lines []string, query string, flags SearchModeFlags) SearchRunResult {
	if query.len == 0 || lines.len == 0 {
		return SearchRunResult{}
	}
	if flags.use_regex {
		mut re := regex.regex_opt(query) or {
			return SearchRunResult{
				error_msg: 'invalid regex: ${err.msg()}'
			}
		}
		if !flags.case_sensitive {
			re.flag = 0
		}
		mut matches := []SearchMatchSpan{}
		for row_idx, line in lines {
			hay := if flags.case_sensitive { line } else { line.to_lower() }
			mut pat := query
			if !flags.case_sensitive {
				pat = query.to_lower()
				re = regex.regex_opt(pat) or {
					return SearchRunResult{
						error_msg: 'invalid regex: ${err.msg()}'
					}
				}
			}
			mut pos := 0
			for pos < hay.len {
				start, end := re.find(hay[pos..])
				if start < 0 || end <= start {
					break
				}
				abs_s := pos + start
				abs_e := pos + end
				matches << SearchMatchSpan{
					row:       row_idx
					start_col: abs_s
					end_col:   abs_e
					text:      line[abs_s..abs_e]
				}
				pos = abs_e
			}
		}
		return SearchRunResult{
			matches: matches
		}
	}

	needle := if flags.case_sensitive { query } else { query.to_lower() }
	mut matches := []SearchMatchSpan{}
	for row_idx, line in lines {
		hay := if flags.case_sensitive { line } else { line.to_lower() }
		mut pos := 0
		for pos <= hay.len - needle.len {
			idx := hay[pos..].index(needle) or { break }
			abs_s := pos + idx
			abs_e := abs_s + needle.len
			matches << SearchMatchSpan{
				row:       row_idx
				start_col: abs_s
				end_col:   abs_e
				text:      line[abs_s..abs_e]
			}
			pos = abs_e
		}
	}
	return SearchRunResult{
		matches: matches
	}
}

// compute_scrollbar_match_ticks maps match rows onto sorted, deduplicated
// vertical tick coordinates in [0, track_height - 1].
pub fn compute_scrollbar_match_ticks(matches []SearchMatchSpan, total_rows int, track_height int) []int {
	if matches.len == 0 || total_rows <= 0 || track_height <= 0 {
		return []int{}
	}
	mut ticks := []int{cap: matches.len}
	mut last := -1
	for m in matches {
		if m.row < 0 || m.row >= total_rows {
			continue
		}
		pos := if total_rows == 1 {
			0
		} else {
			int((i64(m.row) * i64(track_height - 1)) / i64(total_rows - 1))
		}
		if pos != last {
			ticks << pos
			last = pos
		}
	}
	ticks.sort()
	mut dedup := []int{cap: ticks.len}
	for t in ticks {
		if dedup.len == 0 || dedup[dedup.len - 1] != t {
			dedup << t
		}
	}
	return dedup
}
