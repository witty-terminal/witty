module agent

import osc
import strings

pub const default_max_blocks = 128
pub const hard_max_blocks = 4096
pub const default_max_command_bytes = 4096
pub const hard_max_command_bytes = 64 * 1024
pub const default_max_block_output_bytes = 64 * 1024
pub const hard_max_block_output_bytes = 1024 * 1024
pub const default_max_total_output_bytes = 4 * 1024 * 1024
pub const hard_max_total_output_bytes = 16 * 1024 * 1024
const truncation_marker = '\n...[truncated]...\n'

pub enum BlockPhase as u8 {
	idle
	prompt
	input
	running
	completed
	cancelled
}

pub struct BlockTrackerConfig {
pub:
	max_blocks             int  = default_max_blocks
	max_command_bytes      int  = default_max_command_bytes
	max_block_output_bytes int  = default_max_block_output_bytes
	max_total_output_bytes int  = default_max_total_output_bytes
	keep_tail_on_overflow  bool = true
}

pub fn (cfg BlockTrackerConfig) normalized() BlockTrackerConfig {
	max_b := clamp_int(cfg.max_blocks, 1, hard_max_blocks, default_max_blocks)
	max_cmd := clamp_int(cfg.max_command_bytes, 64, hard_max_command_bytes, default_max_command_bytes)
	max_out := clamp_int(cfg.max_block_output_bytes, 64, hard_max_block_output_bytes, default_max_block_output_bytes)
	max_total := clamp_int(cfg.max_total_output_bytes, max_out, hard_max_total_output_bytes,
		default_max_total_output_bytes)
	return BlockTrackerConfig{
		max_blocks:             max_b
		max_command_bytes:      max_cmd
		max_block_output_bytes: max_out
		max_total_output_bytes: max_total
		keep_tail_on_overflow:  cfg.keep_tail_on_overflow
	}
}

fn clamp_int(val int, min_val int, max_val int, fallback int) int {
	if val <= 0 {
		return fallback
	}
	if val < min_val {
		return min_val
	}
	if val > max_val {
		return max_val
	}
	return val
}

pub struct CommandBlock {
pub mut:
	id                 u64
	aid                string
	phase              BlockPhase = .idle
	cwd                string
	command            string
	output             string
	output_total_bytes u64
	output_truncated   bool
	exit_code          ?i32
	started_at_ms      i64
	finished_at_ms     i64
	duration_ms        i64
	prompt_row         i64
	output_start_row   i64
	end_row            i64
	head_buf           string
	tail_buf           string
}

pub fn (b &CommandBlock) failed() bool {
	if code := b.exit_code {
		return code != 0
	}
	return false
}

pub fn (b &CommandBlock) finalized_output() string {
	if !b.output_truncated {
		return b.output
	}
	if b.tail_buf.len == 0 {
		return b.head_buf
	}
	return b.head_buf + truncation_marker + b.tail_buf
}

pub struct BlockTracker {
pub:
	config BlockTrackerConfig
mut:
	next_id     u64 = 1
	cwd         string
	active      ?CommandBlock
	completed   []CommandBlock
	total_bytes int
	evicted_cnt u64
}

pub fn BlockTracker.new(cfg BlockTrackerConfig) BlockTracker {
	norm := cfg.normalized()
	return BlockTracker{
		config:    norm
		completed: []CommandBlock{cap: norm.max_blocks}
	}
}

pub fn (t &BlockTracker) current_cwd() string {
	return t.cwd
}

pub fn (t &BlockTracker) block_count() int {
	return t.completed.len
}

pub fn (t &BlockTracker) total_output_bytes() int {
	return t.total_bytes
}

pub fn (t &BlockTracker) evicted_count() u64 {
	return t.evicted_cnt
}

pub fn (t &BlockTracker) active_block() ?CommandBlock {
	return t.active
}

pub fn (t &BlockTracker) blocks() []CommandBlock {
	return t.completed.clone()
}

pub fn (t &BlockTracker) recent_blocks(limit int) []CommandBlock {
	if limit <= 0 || t.completed.len == 0 {
		return []CommandBlock{}
	}
	start := if t.completed.len > limit { t.completed.len - limit } else { 0 }
	return t.completed[start..].clone()
}

pub fn (t &BlockTracker) failed_blocks(limit int) []CommandBlock {
	if limit <= 0 || t.completed.len == 0 {
		return []CommandBlock{}
	}
	mut out := []CommandBlock{}
	for i := t.completed.len - 1; i >= 0 && out.len < limit; i-- {
		if t.completed[i].failed() {
			out << t.completed[i]
		}
	}
	// Restore chronological order.
	out.reverse_in_place()
	return out
}

pub fn (t &BlockTracker) last_completed() ?CommandBlock {
	if t.completed.len == 0 {
		return none
	}
	return t.completed[t.completed.len - 1]
}

pub fn (t &BlockTracker) block_by_id(id u64) ?CommandBlock {
	if active := t.active {
		if active.id == id {
			return active
		}
	}
	for b in t.completed {
		if b.id == id {
			return b
		}
	}
	return none
}

// set_cwd updates the tracked current working directory from an OSC 7 payload
// (file:// URI or plain filesystem path), stripping control bytes.
pub fn (mut t BlockTracker) set_cwd(raw_cwd string) {
	parsed := parse_osc7_cwd(raw_cwd)
	if parsed.len == 0 {
		return
	}
	t.cwd = parsed
	if mut active := t.active {
		active.cwd = parsed
		t.active = active
	}
}

// handle_osc133_raw parses a raw OSC 133 payload (e.g. "A", "B", "C", "D;0")
// and advances the command/block lifecycle state machine.
pub fn (mut t BlockTracker) handle_osc133_raw(payload string, now_ms i64, row i64) ! {
	trimmed := payload.trim_space()
	if trimmed.len == 0 {
		return error('empty OSC 133 payload')
	}
	action := match trimmed[0] {
		`L` { osc.SemanticAction.fresh_line }
		`A` { osc.SemanticAction.fresh_line_new_prompt }
		`N` { osc.SemanticAction.new_command }
		`P` { osc.SemanticAction.prompt_start }
		`B` { osc.SemanticAction.end_prompt_start_input }
		`I` { osc.SemanticAction.end_prompt_start_input_terminate_eol }
		`C` { osc.SemanticAction.end_input_start_output }
		`D` { osc.SemanticAction.end_command }
		else { return error('unknown OSC 133 action: ${trimmed[0..1]}') }
	}
	if trimmed.len > 1 && trimmed[1] != `;` {
		return error('malformed OSC 133 options separator')
	}
	if action == .fresh_line && trimmed.len > 1 {
		return error('OSC 133;L does not accept options')
	}
	opts := if trimmed.len > 2 { trimmed[2..] } else { '' }
	t.handle_osc133(osc.SemanticPrompt{
		action:              action
		options_unvalidated: opts
	}, now_ms, row)
}

// handle_osc133 advances the command/block lifecycle state machine for an
// osc.SemanticPrompt event.
pub fn (mut t BlockTracker) handle_osc133(cmd osc.SemanticPrompt, now_ms i64, row i64) {
	opts := cmd.options_unvalidated
	aid := osc.read_aid(opts) or { '' }
	match cmd.action {
		.fresh_line {
			// OSC 133;L only ensures a fresh line; it does not start or finish blocks.
		}
		.fresh_line_new_prompt, .prompt_start, .new_command {
			if mut active := t.active {
				if active.phase == .running || (active.phase == .input && active.command.len > 0) {
					t.finalize_active(.cancelled, none, now_ms, row)
				} else {
					t.active = none
				}
			}
			id := t.next_id
			t.next_id++
			t.active = CommandBlock{
				id:            id
				aid:           aid
				phase:         .prompt
				cwd:           t.cwd
				started_at_ms: now_ms
				prompt_row:    row
				end_row:       row
			}
		}
		.end_prompt_start_input, .end_prompt_start_input_terminate_eol {
			mut active := t.active or {
				id := t.next_id
				t.next_id++
				CommandBlock{
					id:            id
					aid:           aid
					phase:         .input
					cwd:           t.cwd
					started_at_ms: now_ms
					prompt_row:    row
					end_row:       row
				}
			}
			if active.phase == .running {
				t.finalize_active(.cancelled, none, now_ms, row)
				id := t.next_id
				t.next_id++
				active = CommandBlock{
					id:            id
					aid:           aid
					phase:         .input
					cwd:           t.cwd
					started_at_ms: now_ms
					prompt_row:    row
					end_row:       row
				}
			} else {
				active.phase = .input
				if aid.len > 0 && active.aid.len == 0 {
					active.aid = aid
				}
				active.command = ''
				active.end_row = row
			}
			t.active = active
		}
		.end_input_start_output {
			mut active := t.active or {
				id := t.next_id
				t.next_id++
				CommandBlock{
					id:         id
					aid:        aid
					phase:      .running
					cwd:        t.cwd
					prompt_row: row
				}
			}
			if active.phase == .running {
				// Duplicate 133;C closes the prior running block before starting the new one.
				t.finalize_active(.cancelled, none, now_ms, row)
				id := t.next_id
				t.next_id++
				active = CommandBlock{
					id:         id
					aid:        aid
					phase:      .running
					cwd:        t.cwd
					prompt_row: row
				}
			}
			active.phase = .running
			if aid.len > 0 && active.aid.len == 0 {
				active.aid = aid
			}
			active.started_at_ms = now_ms
			active.output_start_row = row
			active.end_row = row
			t.active = active
		}
		.end_command {
			if t.active == none {
				return
			}
			mut exit_code := osc.read_exit_code(opts)
			if exit_code == none {
				if err_opt := osc.read_err(opts) {
					if err_opt.len > 0 {
						exit_code = osc.read_exit_code(err_opt)
					}
				}
			}
			t.finalize_active(.completed, exit_code, now_ms, row)
		}
	}
}

// set_command_text sets the command line text for the active block when in
// prompt or input phase.
pub fn (mut t BlockTracker) set_command_text(cmd string) {
	mut active := t.active or { return }
	if active.phase !in [.prompt, .input] {
		return
	}
	cleaned := sanitize_command_line(cmd)
	if cleaned.len > t.config.max_command_bytes {
		active.command = cleaned[..t.config.max_command_bytes]
	} else {
		active.command = cleaned
	}
	t.active = active
}

// append_input records typed command characters while the active block is in
// the input (133;B/I) phase, handling basic backspace/CR editing and bounding
// length to max_command_bytes.
pub fn (mut t BlockTracker) append_input(text string) {
	mut active := t.active or { return }
	if active.phase !in [.prompt, .input] {
		return
	}
	mut buf := active.command.bytes()
	for b in text.bytes() {
		if b == 0x08 || b == 0x7f {
			if buf.len > 0 {
				buf.pop()
			}
			continue
		}
		if b == `\r` || b == `\n` {
			continue
		}
		if b < 0x20 && b != `\t` {
			continue
		}
		if buf.len < t.config.max_command_bytes {
			buf << b
		}
	}
	active.command = buf.bytestr()
	t.active = active
}

// append_output records output bytes for the currently running command block
// (133;C .. 133;D), strictly enforcing max_block_output_bytes so floods never OOM.
pub fn (mut t BlockTracker) append_output(chunk string) {
	if chunk.len == 0 {
		return
	}
	mut active := t.active or { return }
	if active.phase != .running {
		return
	}
	active.output_total_bytes += u64(chunk.len)
	cap := t.config.max_block_output_bytes
	if !active.output_truncated {
		if active.output.len + chunk.len <= cap {
			active.output += chunk
			t.active = active
			return
		}
		// Transition into bounded head (+ optional rolling tail) truncation mode.
		active.output_truncated = true
		combined := active.output + chunk
		active.output = ''
		if !t.config.keep_tail_on_overflow || cap < truncation_marker.len + 32 {
			active.head_buf = truncate_utf8_prefix(combined, cap)
			active.tail_buf = ''
			t.active = active
			return
		}
		usable := cap - truncation_marker.len
		head_cap := usable / 2
		tail_cap := usable - head_cap
		active.head_buf = truncate_utf8_prefix(combined, head_cap)
		if combined.len > head_cap {
			tail_start := if combined.len - head_cap > tail_cap {
				combined.len - tail_cap
			} else {
				head_cap
			}
			active.tail_buf = combined[tail_start..]
		}
		t.active = active
		return
	}

	if !t.config.keep_tail_on_overflow || cap < truncation_marker.len + 32 {
		t.active = active
		return
	}
	usable := cap - truncation_marker.len
	head_cap := usable / 2
	tail_cap := usable - head_cap
	if tail_cap <= 0 {
		t.active = active
		return
	}
	if chunk.len >= tail_cap {
		active.tail_buf = chunk[chunk.len - tail_cap..]
	} else {
		merged := active.tail_buf + chunk
		if merged.len > tail_cap {
			active.tail_buf = merged[merged.len - tail_cap..]
		} else {
			active.tail_buf = merged
		}
	}
	t.active = active
}

fn (mut t BlockTracker) finalize_active(phase BlockPhase, exit_code ?i32, now_ms i64, row i64) {
	mut active := t.active or { return }
	active.phase = phase
	active.exit_code = exit_code
	active.finished_at_ms = now_ms
	active.end_row = row
	if active.started_at_ms > 0 && now_ms >= active.started_at_ms {
		active.duration_ms = now_ms - active.started_at_ms
	} else {
		active.duration_ms = 0
	}
	active.output = active.finalized_output()
	if active.output.len > t.config.max_block_output_bytes {
		active.output = truncate_utf8_prefix(active.output, t.config.max_block_output_bytes)
		active.output_truncated = true
	}
	active.head_buf = ''
	active.tail_buf = ''
	active.command = active.command.trim_space()
	t.active = none

	t.push_completed(active)
}

fn (mut t BlockTracker) push_completed(block CommandBlock) {
	if t.completed.len >= t.config.max_blocks {
		evicted := t.completed[0]
		t.completed.delete(0)
		t.total_bytes -= evicted.output.len
		if t.total_bytes < 0 {
			t.total_bytes = 0
		}
		t.evicted_cnt++
	}
	t.completed << block
	t.total_bytes += block.output.len
	// Enforce aggregate memory cap by evicting oldest blocks when more than one exists.
	for t.total_bytes > t.config.max_total_output_bytes && t.completed.len > 1 {
		evicted := t.completed[0]
		t.completed.delete(0)
		t.total_bytes -= evicted.output.len
		if t.total_bytes < 0 {
			t.total_bytes = 0
		}
		t.evicted_cnt++
	}
}

fn truncate_utf8_prefix(s string, max_bytes int) string {
	if max_bytes <= 0 {
		return ''
	}
	if s.len <= max_bytes {
		return s
	}
	mut end := max_bytes
	for end > 0 && (s[end] & 0xc0) == 0x80 {
		end--
	}
	return s[..end]
}

fn sanitize_command_line(raw string) string {
	mut sb := strings.new_builder(raw.len)
	for b in raw.bytes() {
		if b == 0 || b == 0x7f {
			continue
		}
		if b == `\r` || b == `\n` {
			sb.write_u8(` `)
			continue
		}
		if b < 0x20 && b != `\t` {
			continue
		}
		sb.write_u8(b)
	}
	return sb.str().trim_space()
}

fn parse_osc7_cwd(raw string) string {
	trimmed := raw.trim_space()
	if trimmed.len == 0 {
		return ''
	}
	mut path := trimmed
	if trimmed.starts_with('file://') {
		rest := trimmed[7..]
		slash_idx := rest.index_u8(`/`)
		if slash_idx < 0 {
			return ''
		}
		path = rest[slash_idx..]
	}
	decoded := percent_decode_safe(path) or { return '' }
	mut sb := strings.new_builder(decoded.len)
	for b in decoded.bytes() {
		if b == 0 || b < 0x20 || b == 0x7f {
			continue
		}
		sb.write_u8(b)
	}
	return sb.str()
}

fn percent_decode_safe(input string) !string {
	mut sb := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		if input[i] == `%` && i + 2 < input.len {
			hi := hex_nibble(input[i + 1])
			lo := hex_nibble(input[i + 2])
			if hi >= 0 && lo >= 0 {
				val := u8((hi << 4) | lo)
				if val == 0 {
					return error('NUL byte in percent-encoded path')
				}
				sb.write_u8(val)
				i += 3
				continue
			}
		}
		sb.write_u8(input[i])
		i++
	}
	return sb.str()
}

fn hex_nibble(ch u8) int {
	if ch >= `0` && ch <= `9` {
		return int(ch - `0`)
	}
	if ch >= `a` && ch <= `f` {
		return int(ch - `a` + 10)
	}
	if ch >= `A` && ch <= `F` {
		return int(ch - `A` + 10)
	}
	return -1
}
