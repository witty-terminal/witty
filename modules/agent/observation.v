module agent

import json2
import os
import security
import strings
import terminal

pub const observation_schema_version = 'witty.terminal.observation/v1'
pub const default_history_capacity = 64

pub struct CursorSnapshot {
pub:
	row      u16
	col      u16
	visible  bool
	style    string
	blinking bool
}

pub struct DimensionsSnapshot {
pub:
	cols            u16
	rows            u16
	scrollback_rows u32
	total_rows      u32
}

pub struct CommandLifecycleSnapshot {
pub:
	has_osc133    bool
	status        string = 'unknown'
	has_exit_code bool
	exit_code     int
	duration_ms   i64
	cwd           string
	block_id      u64
}

pub struct RegionSpec {
pub:
	active    bool
	start_row int
	end_row   int = -1
	start_col int
	end_col   int = -1
}

pub struct RowDiffEntry {
pub:
	row     u16
	text    string
	wrapped bool
}

pub struct ObservationSnapshot {
pub:
	schema_version      string = observation_schema_version
	session_id          string
	pid                 int
	child_pid           int
	alive               bool
	has_child_exit_code bool
	child_exit_code     int
	sequence            u64
	dimensions          DimensionsSnapshot
	cursor              CursorSnapshot
	alternate_screen    bool
	title               string
	cwd                 string
	program_status      string
	program_status_title string
	command             CommandLifecycleSnapshot
	lines               []string
	ansi                string
	text                string
	redacted            bool
}

pub struct ObservationDiff {
pub:
	schema_version       string = observation_schema_version
	session_id           string
	base_sequence        u64
	sequence             u64
	missed_updates       bool
	full_resync_required bool
	dimensions           DimensionsSnapshot
	cursor               CursorSnapshot
	alternate_screen     bool
	title                string
	cwd                  string
	command              CommandLifecycleSnapshot
	changes              []RowDiffEntry
	full_lines           []string
}

pub struct SessionMetaSnapshot {
pub:
	session_id          string
	pid                 int
	child_pid           int
	alive               bool
	has_child_exit_code bool
	child_exit_code     int
	sequence            u64
	title               string
	cwd                 string
	program_status      string
	program_status_title string
	command             CommandLifecycleSnapshot
}

pub struct SnapshotOptions {
pub:
	include_ansi bool
	include_text bool = true
	region       RegionSpec
	redact       bool
	redaction    RedactionPolicy = default_redaction_policy()
}

pub fn parse_region_spec(raw string) !RegionSpec {
	trimmed := raw.trim_space()
	if trimmed.len == 0 {
		return RegionSpec{}
	}
	parts := trimmed.split(':')
	if parts.len != 2 {
		return error('region must use start:end or x1,y1:x2,y2 format')
	}
	if parts[0].contains(',') || parts[1].contains(',') {
		p1 := parts[0].split(',')
		p2 := parts[1].split(',')
		if p1.len != 2 || p2.len != 2 {
			return error('region coordinates must be x1,y1:x2,y2')
		}
		x1 := p1[0].int()
		y1 := p1[1].int()
		x2 := p2[0].int()
		y2 := p2[1].int()
		if x1 < 0 || y1 < 0 || x2 <= x1 || y2 <= y1 {
			return error('region coordinates out of range')
		}
		return RegionSpec{
			active:    true
			start_col: x1
			start_row: y1
			end_col:   x2
			end_row:   y2
		}
	}
	r1 := parts[0].int()
	r2 := parts[1].int()
	if r1 < 0 || r2 <= r1 {
		return error('region row range out of order')
	}
	return RegionSpec{
		active:    true
		start_row: r1
		end_row:   r2
	}
}

pub fn command_lifecycle_from_tracker(tracker &BlockTracker, fallback_cwd string) CommandLifecycleSnapshot {
	if active := tracker.active_block() {
		has_code := active.exit_code != none
		code := active.exit_code or { 0 }
		return CommandLifecycleSnapshot{
			has_osc133:    true
			status:        active.phase.str()
			has_exit_code: has_code
			exit_code:     int(code)
			duration_ms:   active.duration_ms
			cwd:           if active.cwd.len > 0 { active.cwd } else { fallback_cwd }
			block_id:      active.id
		}
	}
	if last := tracker.last_completed() {
		has_code := last.exit_code != none
		code := last.exit_code or { 0 }
		return CommandLifecycleSnapshot{
			has_osc133:    true
			status:        last.phase.str()
			has_exit_code: has_code
			exit_code:     int(code)
			duration_ms:   last.duration_ms
			cwd:           if last.cwd.len > 0 { last.cwd } else { fallback_cwd }
			block_id:      last.id
		}
	}
	return CommandLifecycleSnapshot{
		has_osc133:    false
		status:        'unknown'
		has_exit_code: false
		exit_code:     0
		duration_ms:   0
		cwd:           fallback_cwd
		block_id:      0
	}
}

fn cursor_style_name(style terminal.CursorStyle) string {
	return match style {
		.bar { 'bar' }
		.block { 'block' }
		.underline { 'underline' }
		.block_hollow { 'block_hollow' }
	}
}

// capture_observation_snapshot reads the active terminal grid, cursor, modes,
// and formatting directly from Witty's shared terminal.Terminal engine.
pub fn capture_observation_snapshot(term &terminal.Terminal, meta SessionMetaSnapshot, opts SnapshotOptions) !ObservationSnapshot {
	screen := term.screens.active
	if isnil(screen) {
		return error('terminal active screen is nil')
	}
	rows_count := int(term.rows)
	cols_count := int(term.cols)
	total_rows := screen.pages.total_rows
	scrollback_rows := if total_rows > u32(rows_count) {
		total_rows - u32(rows_count)
	} else {
		u32(0)
	}

	tl := screen.pages.get_top_left(.viewport)
	br := screen.pages.get_bottom_right(.viewport) or { screen.pages.get_top_left(.viewport) }
	mut plain_fmt := terminal.ScreenFormatter.init(screen, terminal.FormatOptions{
		emit:   .plain
		unwrap: false
		trim:   false
	})
	plain_fmt.content = terminal.ScreenContent(terminal.ScreenContentSelection{
		sel: terminal.Selection.init(tl, br, false)
	})
	raw_plain := plain_fmt.format()
	mut raw_lines := raw_plain.split('\n')
	if raw_lines.len > rows_count {
		raw_lines = raw_lines[..rows_count].clone()
	}
	for i in 0 .. raw_lines.len {
		raw_lines[i] = raw_lines[i].trim_right(' ')
	}
	for raw_lines.len < rows_count {
		raw_lines << ''
	}

	mut lines := apply_region_to_lines(raw_lines, opts.region)
	mut ansi_out := ''
	if opts.include_ansi {
		mut vt_fmt := terminal.ScreenFormatter.init(screen, terminal.FormatOptions{
			emit:   .vt
			unwrap: false
			trim:   true
		})
		vt_fmt.content = terminal.ScreenContent(terminal.ScreenContentSelection{
			sel: terminal.Selection.init(tl, br, false)
		})
		vt_fmt.extra = terminal.screen_extra_styles
		ansi_out = vt_fmt.format()
	}

	mut effective_cwd := meta.cwd
	if effective_cwd.len == 0 {
		if pwd := term.get_pwd() {
			effective_cwd = pwd
		}
	}
	mut effective_title := meta.title
	mut effective_cmd := meta.command
	mut effective_prog_status := screen.program_status.state
	mut effective_prog_title := screen.program_status.title

	if opts.redact {
		for i in 0 .. lines.len {
			lines[i] = redact_text(lines[i], opts.redaction)
		}
		effective_cwd = redact_text(effective_cwd, opts.redaction)
		effective_title = redact_text(effective_title, opts.redaction)
		effective_prog_status = redact_text(effective_prog_status, opts.redaction)
		effective_prog_title = redact_text(effective_prog_title, opts.redaction)
		effective_cmd = CommandLifecycleSnapshot{
			...effective_cmd
			cwd: effective_cwd
		}
		if ansi_out.len > 0 {
			ansi_out = redact_text(ansi_out, opts.redaction)
		}
	}

	text_out := if opts.include_text {
		trim_trailing_empty_lines(lines).join('\n')
	} else {
		''
	}

	cursor := CursorSnapshot{
		row:      u16(screen.cursor.y)
		col:      u16(screen.cursor.x)
		visible:  term.modes.get(.cursor_visible)
		style:    cursor_style_name(screen.cursor.cursor_style)
		blinking: term.modes.get(.cursor_blinking)
	}
	dims := DimensionsSnapshot{
		cols:            u16(cols_count)
		rows:            u16(rows_count)
		scrollback_rows: scrollback_rows
		total_rows:      total_rows
	}
	return ObservationSnapshot{
		schema_version:      observation_schema_version
		session_id:          meta.session_id
		pid:                 meta.pid
		child_pid:           meta.child_pid
		alive:               meta.alive
		has_child_exit_code: meta.has_child_exit_code
		child_exit_code:     meta.child_exit_code
		sequence:            meta.sequence
		dimensions:          dims
		cursor:              cursor
		alternate_screen:    term.screens.active_key == .alternate
		title:               effective_title
		cwd:                 effective_cwd
		program_status:      effective_prog_status
		program_status_title: effective_prog_title
		command:             effective_cmd
		lines:               lines
		ansi:                ansi_out
		text:                text_out
		redacted:            opts.redact
	}
}

fn apply_region_to_lines(lines []string, region RegionSpec) []string {
	if !region.active {
		return lines.clone()
	}
	start_r := if region.start_row < 0 {
		0
	} else if region.start_row > lines.len {
		lines.len
	} else {
		region.start_row
	}
	end_r := if region.end_row < 0 || region.end_row > lines.len {
		lines.len
	} else if region.end_row < start_r {
		start_r
	} else {
		region.end_row
	}
	mut out := []string{cap: end_r - start_r}
	for i in start_r .. end_r {
		line := lines[i]
		if region.end_col > region.start_col && region.start_col >= 0 {
			runes := line.runes()
			s := if region.start_col > runes.len { runes.len } else { region.start_col }
			e := if region.end_col > runes.len { runes.len } else { region.end_col }
			out << runes[s..e].string()
		} else {
			out << line
		}
	}
	return out
}

pub fn trim_trailing_empty_lines(lines []string) []string {
	mut end := lines.len
	for end > 0 && lines[end - 1].len == 0 {
		end--
	}
	return lines[..end].clone()
}

pub struct ObservationFrameRecord {
pub:
	sequence u64
	lines    []string
}

pub struct ObservationHistory {
pub:
	capacity int = default_history_capacity
mut:
	frames []ObservationFrameRecord
}

pub fn ObservationHistory.new(capacity int) ObservationHistory {
	cap_val := if capacity > 1 { capacity } else { default_history_capacity }
	return ObservationHistory{
		capacity: cap_val
		frames:   []ObservationFrameRecord{cap: cap_val}
	}
}

pub fn (mut h ObservationHistory) record(snap &ObservationSnapshot) {
	if h.frames.len > 0 && h.frames[h.frames.len - 1].sequence == snap.sequence {
		h.frames[h.frames.len - 1] = ObservationFrameRecord{
			sequence: snap.sequence
			lines:    snap.lines.clone()
		}
		return
	}
	if h.frames.len >= h.capacity {
		h.frames.delete(0)
	}
	h.frames << ObservationFrameRecord{
		sequence: snap.sequence
		lines:    snap.lines.clone()
	}
}

pub fn (h &ObservationHistory) oldest_sequence() u64 {
	if h.frames.len == 0 {
		return 0
	}
	return h.frames[0].sequence
}

pub fn (h &ObservationHistory) find(seq u64) ?ObservationFrameRecord {
	for frame in h.frames {
		if frame.sequence == seq {
			return frame
		}
	}
	return none
}

pub fn (h &ObservationHistory) diff_since(current &ObservationSnapshot, since_seq u64) ObservationDiff {
	if since_seq == current.sequence && current.sequence > 0 {
		return ObservationDiff{
			schema_version:       observation_schema_version
			session_id:           current.session_id
			base_sequence:        since_seq
			sequence:             current.sequence
			missed_updates:       false
			full_resync_required: false
			dimensions:           current.dimensions
			cursor:               current.cursor
			alternate_screen:     current.alternate_screen
			title:                current.title
			cwd:                  current.cwd
			command:              current.command
			changes:              []RowDiffEntry{}
		}
	}

	if since_seq == 0 {
		mut changes := []RowDiffEntry{}
		for i, line in current.lines {
			if line.len > 0 {
				changes << RowDiffEntry{
					row:  u16(i)
					text: line
				}
			}
		}
		return ObservationDiff{
			schema_version:       observation_schema_version
			session_id:           current.session_id
			base_sequence:        0
			sequence:             current.sequence
			missed_updates:       false
			full_resync_required: true
			dimensions:           current.dimensions
			cursor:               current.cursor
			alternate_screen:     current.alternate_screen
			title:                current.title
			cwd:                  current.cwd
			command:              current.command
			changes:              changes
		}
	}

	base := h.find(since_seq) or {
		mut changes := []RowDiffEntry{}
		for i, line in current.lines {
			if line.len > 0 {
				changes << RowDiffEntry{
					row:  u16(i)
					text: line
				}
			}
		}
		return ObservationDiff{
			schema_version:       observation_schema_version
			session_id:           current.session_id
			base_sequence:        since_seq
			sequence:             current.sequence
			missed_updates:       true
			full_resync_required: true
			dimensions:           current.dimensions
			cursor:               current.cursor
			alternate_screen:     current.alternate_screen
			title:                current.title
			cwd:                  current.cwd
			command:              current.command
			changes:              changes
			full_lines:           current.lines.clone()
		}
	}

	mut changes := []RowDiffEntry{}
	for i, line in current.lines {
		if i >= base.lines.len || base.lines[i] != line {
			changes << RowDiffEntry{
				row:  u16(i)
				text: line
			}
		}
	}
	shrunk := current.lines.len < base.lines.len
	return ObservationDiff{
		schema_version:       observation_schema_version
		session_id:           current.session_id
		base_sequence:        since_seq
		sequence:             current.sequence
		missed_updates:       false
		full_resync_required: shrunk
		dimensions:           current.dimensions
		cursor:               current.cursor
		alternate_screen:     current.alternate_screen
		title:                current.title
		cwd:                  current.cwd
		command:              current.command
		changes:              changes
		full_lines:           if shrunk { current.lines.clone() } else { []string{} }
	}
}

pub fn format_observation_json(snap &ObservationSnapshot) string {
	raw := json2.encode(*snap, escape_unicode: true, time_as_unix: true)
	if snap.redacted {
		return security.redact_agent_json_text(raw, os.home_dir())
	}
	return raw
}

pub fn format_diff_json(diff &ObservationDiff) string {
	mut changes_arr := []json2.Any{cap: diff.changes.len}
	for c in diff.changes {
		mut cm := {
			'row':  json2.Any(int(c.row))
			'text': json2.Any(c.text)
		}
		if c.wrapped {
			cm['wrapped'] = json2.Any(true)
		}
		changes_arr << json2.Any(cm)
	}
	mut cmd_map := {
		'has_osc133': json2.Any(diff.command.has_osc133)
		'status':     json2.Any(diff.command.status)
	}
	if diff.command.has_osc133 {
		cmd_map['has_exit_code'] = json2.Any(diff.command.has_exit_code)
		if diff.command.has_exit_code {
			cmd_map['exit_code'] = json2.Any(diff.command.exit_code)
		}
		cmd_map['duration_ms'] = json2.Any(diff.command.duration_ms)
		if diff.command.cwd.len > 0 {
			cmd_map['cwd'] = json2.Any(diff.command.cwd)
		}
		cmd_map['block_id'] = json2.Any(diff.command.block_id)
	}
	mut dims_map := {
		'cols': json2.Any(int(diff.dimensions.cols))
		'rows': json2.Any(int(diff.dimensions.rows))
	}
	if diff.dimensions.scrollback_rows > 0 {
		dims_map['scrollback_rows'] = json2.Any(diff.dimensions.scrollback_rows)
	}
	mut cur_map := {
		'row':     json2.Any(int(diff.cursor.row))
		'col':     json2.Any(int(diff.cursor.col))
		'visible': json2.Any(diff.cursor.visible)
	}
	if diff.cursor.style.len > 0 {
		cur_map['style'] = json2.Any(diff.cursor.style)
	}
	if diff.cursor.blinking {
		cur_map['blinking'] = json2.Any(true)
	}
	mut root := {
		'schema_version':       json2.Any(diff.schema_version)
		'session_id':           json2.Any(diff.session_id)
		'base_sequence':        json2.Any(diff.base_sequence)
		'sequence':             json2.Any(diff.sequence)
		'missed_updates':       json2.Any(diff.missed_updates)
		'full_resync_required': json2.Any(diff.full_resync_required)
		'dimensions':           json2.Any(dims_map)
		'cursor':               json2.Any(cur_map)
		'alternate_screen':     json2.Any(diff.alternate_screen)
		'command':              json2.Any(cmd_map)
		'changes':              json2.Any(changes_arr)
	}
	if diff.title.len > 0 {
		root['title'] = json2.Any(diff.title)
	}
	if diff.cwd.len > 0 {
		root['cwd'] = json2.Any(diff.cwd)
	}
	if diff.full_lines.len > 0 {
		mut fl := []json2.Any{cap: diff.full_lines.len}
		for l in diff.full_lines {
			fl << json2.Any(l)
		}
		root['full_lines'] = json2.Any(fl)
	}
	return json2.encode(root, escape_unicode: true, time_as_unix: true)
}

pub fn format_cursor_json(snap &ObservationSnapshot) string {
	return json2.encode(snap.cursor, escape_unicode: true, time_as_unix: true)
}

pub fn format_diff_text(diff &ObservationDiff) string {
	mut sb := strings.new_builder(256)
	sb.write_string('seq=${diff.sequence} base=${diff.base_sequence} missed=${diff.missed_updates} resync=${diff.full_resync_required} cursor=${diff.cursor.row},${diff.cursor.col}\n')
	for c in diff.changes {
		sb.write_string('${c.row}: ${c.text}\n')
	}
	return sb.str()
}
