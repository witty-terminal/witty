@[has_globals]
module ui_runtime

import agent
import apprt
import input
import math
import osc
import security
import sync
import terminal
import time
import ui

pub enum AgentBlockFilter as u8 {
	all
	failed_only
}

@[heap]
pub struct AgentBlockState {
pub mut:
	pane_id               int
	open                  bool
	filter                AgentBlockFilter      = .all
	selected_index        int                   = -1
	tracker               agent.BlockTracker    = agent.BlockTracker.new(agent.BlockTrackerConfig{})
	redaction             agent.RedactionPolicy = agent.default_redaction_policy()
	last_copied_output    string
	last_exported_context string
	last_export_format    agent.ContextExportFormat = .json
	last_status           string
}

struct AgentStateRegistry {
mut:
	mu     sync.Mutex
	states map[int]&AgentBlockState
}

const agent_registry = &AgentStateRegistry{}

fn agent_registry_mut() &AgentStateRegistry {
	return unsafe { &AgentStateRegistry(agent_registry) }
}

pub fn AgentBlockState.new(pane_id int) &AgentBlockState {
	return &AgentBlockState{
		pane_id:   pane_id
		tracker:   agent.BlockTracker.new(agent.BlockTrackerConfig{})
		redaction: agent.default_redaction_policy()
	}
}

// agent_state_for_pane returns the AgentBlockState associated with pane_id,
// creating one lazily so additive UI hooks require no changes to Pane.
pub fn agent_state_for_pane(pane_id int) &AgentBlockState {
	mut reg := agent_registry_mut()
	reg.mu.lock()
	defer {
		reg.mu.unlock()
	}
	if state := reg.states[pane_id] {
		return state
	}
	created := AgentBlockState.new(pane_id)
	reg.states[pane_id] = created
	return created
}

pub fn remove_agent_state(pane_id int) {
	mut reg := agent_registry_mut()
	reg.mu.lock()
	defer {
		reg.mu.unlock()
	}
	reg.states.delete(pane_id)
}

pub fn has_agent_state(pane_id int) bool {
	mut reg := agent_registry_mut()
	reg.mu.lock()
	defer {
		reg.mu.unlock()
	}
	return pane_id in reg.states
}

pub fn agent_panel_visible(pane_id int) bool {
	mut reg := agent_registry_mut()
	reg.mu.lock()
	defer {
		reg.mu.unlock()
	}
	if state := reg.states[pane_id] {
		return state.open
	}
	return false
}

pub fn clear_agent_states() {
	mut reg := agent_registry_mut()
	reg.mu.lock()
	defer {
		reg.mu.unlock()
	}
	reg.states.clear()
}

pub fn (mut s AgentBlockState) toggle() bool {
	s.open = !s.open
	if s.open {
		blocks := s.visible_blocks()
		if blocks.len > 0 && (s.selected_index < 0 || s.selected_index >= blocks.len) {
			s.selected_index = blocks.len - 1
		}
	}
	return s.open
}

pub fn (mut s AgentBlockState) set_filter(filter AgentBlockFilter) {
	s.filter = filter
	blocks := s.visible_blocks()
	if blocks.len == 0 {
		s.selected_index = -1
	} else {
		s.selected_index = blocks.len - 1
	}
}

pub fn (s &AgentBlockState) visible_blocks() []agent.CommandBlock {
	return match s.filter {
		.all { s.tracker.blocks() }
		.failed_only { s.tracker.failed_blocks(s.tracker.config.max_blocks) }
	}
}

fn (s &AgentBlockState) effective_selected_index(blocks []agent.CommandBlock) int {
	if blocks.len == 0 {
		return -1
	}
	if s.selected_index < 0 || s.selected_index >= blocks.len {
		return blocks.len - 1
	}
	return s.selected_index
}

pub fn (s &AgentBlockState) selected_block() ?agent.CommandBlock {
	blocks := s.visible_blocks()
	idx := s.effective_selected_index(blocks)
	if idx < 0 || idx >= blocks.len {
		return none
	}
	return blocks[idx]
}

// jump_prev_prompt moves selection to the previous tracked command block.
pub fn (mut s AgentBlockState) jump_prev_prompt() ?agent.CommandBlock {
	blocks := s.visible_blocks()
	if blocks.len == 0 {
		s.selected_index = -1
		return none
	}
	if s.selected_index < 0 || s.selected_index >= blocks.len {
		s.selected_index = blocks.len - 1
	} else if s.selected_index > 0 {
		s.selected_index--
	}
	return blocks[s.selected_index]
}

// jump_next_prompt moves selection to the next tracked command block.
pub fn (mut s AgentBlockState) jump_next_prompt() ?agent.CommandBlock {
	blocks := s.visible_blocks()
	if blocks.len == 0 {
		s.selected_index = -1
		return none
	}
	if s.selected_index < 0 {
		s.selected_index = blocks.len - 1
	} else if s.selected_index + 1 < blocks.len {
		s.selected_index++
	}
	return blocks[s.selected_index]
}

// copy_last_command_output returns the redacted output of the selected (or
// latest) command block after enforcing explicit user approval and clipboard
// payload validation.
pub fn (mut s AgentBlockState) copy_last_command_output(approved bool) !string {
	approval := agent.ExportApproval{
		approved_by_user: approved
		destination:      .local_clipboard
	}
	agent.validate_local_export(s.redaction, approval)!
	raw_output := if selected := s.selected_block() {
		agent.redact_block(selected, s.redaction).output
	} else {
		agent.export_last_block_output(&s.tracker, s.redaction, approval)!
	}
	validated := agent.validate_clipboard_export(raw_output)!
	s.last_copied_output = validated
	s.last_status = 'Copied redacted command output (${validated.len} bytes)'
	return validated
}

// export_redacted_block_context builds a provider-independent, local-first
// redacted context snapshot in the requested format after verifying explicit
// user approval.
pub fn (mut s AgentBlockState) export_redacted_block_context(opts agent.ContextExportOptions) !string {
	mut effective := opts
	if effective.redaction.home_dir.len == 0 && s.redaction.home_dir.len > 0 {
		effective = agent.ContextExportOptions{
			...opts
			redaction: s.redaction
		}
	}
	if effective.failed_only == false && s.filter == .failed_only {
		effective = agent.ContextExportOptions{
			...effective
			failed_only: true
		}
	}
	exported := agent.export_context(&s.tracker, effective)!
	s.last_exported_context = exported
	s.last_export_format = effective.format
	s.last_status = 'Exported local redacted context (${effective.format})'
	return exported
}

// toggle_agent_panel toggles the command-block inspector overlay for the active pane.
pub fn (mut app App) toggle_agent_panel() bool {
	pane := app.active_pane() or { return false }
	mut state := agent_state_for_pane(pane.id)
	opened := state.toggle()
	ui.request_refresh()
	return opened
}

// record_finished_command captures a completed command block from a live
// terminal surface's semantic prompt zones and CommandFinished payload.
pub fn record_finished_command(mut pane Pane, finished apprt.CommandFinished) {
	mut state := agent_state_for_pane(pane.id)
	mut cmd_text := ''
	mut out_text := ''
	mut prompt_row := i64(0)
	mut output_row := i64(0)
	mut end_row := i64(0)

	if !isnil(pane.surface) && !isnil(pane.surface.renderer_state.mutex)
		&& !isnil(pane.surface.renderer_state.terminal_) {
		pane.surface.renderer_state.mutex.lock()
		t := pane.surface.renderer_state.terminal_
		if pwd := t.get_pwd() {
			if pwd.len > 0 {
				state.tracker.set_cwd(pwd)
			}
		}
		screen := t.screens.active
		if br := screen.pages.get_bottom_right(.screen) {
			limit := br.up(512) or { screen.pages.get_top_left(.screen) }
			mut pit := screen.cursor.page_pin.prompt_iterator(.left_up, limit)
			if prompt_pin := pit.next() {
				if pt := screen.pages.point_from_pin(.screen, prompt_pin) {
					prompt_row = i64(pt.coord().y)
					output_row = prompt_row
					end_row = prompt_row
				}
				if in_hl := screen.pages.highlight_semantic_content(prompt_pin, .input) {
					cmd_text = screen.dump_string(terminal.DumpStringOptions{
						tl:     in_hl.start
						br:     in_hl.end
						unwrap: true
					}) or { '' }
				}
				if out_hl := screen.pages.highlight_semantic_content(prompt_pin, .output) {
					if pt := screen.pages.point_from_pin(.screen, out_hl.start) {
						output_row = i64(pt.coord().y)
					}
					if pt := screen.pages.point_from_pin(.screen, out_hl.end) {
						end_row = i64(pt.coord().y)
					}
					mut bounded_end := out_hl.end
					if end_row > output_row + 512 {
						if capped := out_hl.start.down(512) {
							bounded_end = capped
						}
					}
					out_text = screen.dump_string(terminal.DumpStringOptions{
						tl:     out_hl.start
						br:     bounded_end
						unwrap: true
					}) or { '' }
				}
			}
		}
		pane.surface.renderer_state.mutex.unlock()
	}

	duration_ms := i64(finished.duration.duration / 1_000_000)
	now_ms := i64(time.sys_mono_now() / 1_000_000)
	start_ms := if now_ms >= duration_ms && now_ms - duration_ms > 0 {
		now_ms - duration_ms
	} else {
		i64(1)
	}
	finish_ms := start_ms + duration_ms

	if state.tracker.active_block() == none {
		state.tracker.handle_osc133(osc.SemanticPrompt{
			action: .fresh_line_new_prompt
		}, start_ms, prompt_row)
		state.tracker.handle_osc133(osc.SemanticPrompt{
			action: .end_prompt_start_input
		}, start_ms, prompt_row)
	}
	if cmd_text.len > 0 {
		state.tracker.set_command_text(cmd_text)
	}
	state.tracker.handle_osc133(osc.SemanticPrompt{
		action: .end_input_start_output
	}, start_ms, output_row)
	if out_text.len > 0 {
		state.tracker.append_output(out_text)
	}
	exit_opts := if code := finished.exit_code {
		'${code}'
	} else {
		''
	}
	state.tracker.handle_osc133(osc.SemanticPrompt{
		action:              .end_command
		options_unvalidated: exit_opts
	}, finish_ms, end_row)
}

// jump_prev_prompt navigates backward in tracked command blocks and forwards
// ActionJumpToPrompt{-1} to the active terminal surface.
pub fn (mut app App) jump_prev_prompt() !bool {
	mut pane := app.active_pane() or { return false }
	mut state := agent_state_for_pane(pane.id)
	_ = state.jump_prev_prompt()
	if !isnil(pane.surface) {
		pane.surface.perform_binding_action(input.ActionJumpToPrompt{ value: -1 })!
	}
	ui.request_refresh()
	return true
}

// jump_next_prompt navigates forward in tracked command blocks and forwards
// ActionJumpToPrompt{+1} to the active terminal surface.
pub fn (mut app App) jump_next_prompt() !bool {
	mut pane := app.active_pane() or { return false }
	mut state := agent_state_for_pane(pane.id)
	_ = state.jump_next_prompt()
	if !isnil(pane.surface) {
		pane.surface.perform_binding_action(input.ActionJumpToPrompt{ value: 1 })!
	}
	ui.request_refresh()
	return true
}

// copy_last_command_output redacts and copies the active/selected block output
// to the local clipboard when explicitly approved by the user.
pub fn (mut app App) copy_last_command_output(approved bool) !string {
	pane := app.active_pane() or { return error('no active pane') }
	mut state := agent_state_for_pane(pane.id)
	text := state.copy_last_command_output(approved)!
	if !isnil(pane.host) && ui.clipboard_supported() {
		set_clipboard(pane.host, .standard, [
			apprt.ClipboardContent{
				mime: 'text/plain'
				data: text
			},
		], false) or {
			// Headless / test environments may not have an active display clipboard.
		}
	}
	app.toast = state.last_status
	ui.request_refresh()
	return text
}

// export_redacted_block_context produces a provider-independent, local-first
// redacted context export for the active pane.
pub fn (mut app App) export_redacted_block_context(opts agent.ContextExportOptions) !string {
	pane := app.active_pane() or { return error('no active pane') }
	mut state := agent_state_for_pane(pane.id)
	exported := state.export_redacted_block_context(opts)!
	app.toast = state.last_status
	ui.request_refresh()
	return exported
}

pub fn format_block_row_label(block &agent.CommandBlock, selected bool, policy agent.RedactionPolicy) string {
	redacted := agent.redact_block(*block, policy)
	prefix := if selected { '> ' } else { '  ' }
	exit_tag := if code := redacted.exit_code {
		if code == 0 { '[ok]' } else { '[exit:${code}]' }
	} else {
		'[${redacted.phase}]'
	}
	cmd := if redacted.command.len > 0 { redacted.command } else { '(empty command)' }
	raw_label := '${prefix}#${redacted.id} ${exit_tag} ${cmd} (${redacted.duration_ms}ms)'
	cleaned := security.sanitize_uri_for_display(raw_label)
	if cleaned.len > 96 {
		return cleaned[..93] + '...'
	}
	return cleaned
}

// agent_panel_view builds the UI overlay element for an AgentBlockState.
pub fn agent_panel_view(state &AgentBlockState, bounds ui.Rect) ui.Element {
	width := math.max(1, math.min(bounds.width - 24, 580))
	height := math.max(1, math.min(bounds.height - 24, 420))
	blocks := state.visible_blocks()
	selected_idx := state.effective_selected_index(blocks)

	mut rows := []ui.Element{cap: blocks.len}
	selected_style := ui.BoxStyle{ bg: 0x4c566a, radius: 4 }
	for i, b in blocks {
		is_sel := i == selected_idx
		row_style := if is_sel { selected_style } else { control }
		label := format_block_row_label(&b, is_sel, state.redaction)
		rows << ui.button('agent-block-${b.id}', label,
			ui.rect(0, f64(i) * 32, width - 24, 30), row_style, foreground)
	}
	if rows.len == 0 {
		rows << ui.label('agent-empty', 'No tracked OSC 133 command blocks yet',
			ui.rect(8, 8, width - 40, 28), foreground)
	}

	filter_label := if state.filter == .failed_only { 'Filter: Failed' } else { 'Filter: All' }
	preview := if sel := state.selected_block() {
		redacted := agent.redact_block(sel, state.redaction)
		if redacted.output.len > 0 {
			security.sanitize_clipboard_for_display(redacted.output, 160)
		} else {
			'No captured output for block #${redacted.id}'
		}
	} else {
		'Local-first OSC 133 command block inspector (secret-redacted)'
	}

	return ui.view('agent-panel-overlay', bounds, ui.BoxStyle{ bg: 0x141518 }, [
		ui.view('agent-panel', ui.rect((bounds.width - width) / 2, 16, width, height), panel, [
			ui.label('agent-panel-title', 'Command Blocks (${blocks.len}) - Local Redacted Context',
				ui.rect(12, 10, width - 92, 26), ui.TextStyle{ ...foreground, bold: true }),
			ui.button('agent-close', 'Close', ui.rect(width - 72, 10, 60, 26), control, foreground),
			ui.button('agent-prev-prompt', 'Prev', ui.rect(12, 42, 62, 26), control, foreground),
			ui.button('agent-next-prompt', 'Next', ui.rect(80, 42, 62, 26), control, foreground),
			ui.button('agent-filter-toggle', filter_label, ui.rect(148, 42, 106, 26), control, foreground),
			ui.button('agent-copy-output', 'Copy Output', ui.rect(260, 42, 102, 26), control, foreground),
			ui.button('agent-export-json', 'Export JSON', ui.rect(368, 42, 98, 26), control, foreground),
			ui.button('agent-export-md', 'Export MD', ui.rect(472, 42, 96, 26), control, foreground),
			ui.scroll('agent-block-list', ui.rect(12, 76, width - 24, height - 150), 0x25272b, rows),
			ui.label('agent-preview', preview, ui.rect(12, height - 64, width - 24, 52),
				ui.TextStyle{ ...foreground, lines: 2, valign: .top }),
		]),
	])
}

// agent_overlay_view returns the command-block inspector overlay element for
// the active pane when toggled open, ready to be appended in screen().
pub fn (app &App) agent_overlay_view(bounds ui.Rect) ?ui.Element {
	pane := app.active_pane() or { return none }
	state := agent_state_for_pane(pane.id)
	if !state.open {
		return none
	}
	return agent_panel_view(state, bounds)
}

// handle_agent_panel_control handles clicks on agent-* UI overlay controls.
// Returns true if the control id belonged to the agent panel.
pub fn (mut app App) handle_agent_panel_control(id string) bool {
	if !id.starts_with('agent-') {
		return false
	}
	pane := app.active_pane() or { return true }
	mut state := agent_state_for_pane(pane.id)
	match id {
		'agent-close' {
			state.open = false
		}
		'agent-prev-prompt' {
			app.jump_prev_prompt() or { app.toast = 'Prev prompt failed: ${err}' }
		}
		'agent-next-prompt' {
			app.jump_next_prompt() or { app.toast = 'Next prompt failed: ${err}' }
		}
		'agent-filter-toggle' {
			next_filter := if state.filter == .all {
				AgentBlockFilter.failed_only
			} else {
				AgentBlockFilter.all
			}
			state.set_filter(next_filter)
		}
		'agent-copy-output' {
			_ = app.copy_last_command_output(true) or {
				app.toast = 'Copy failed: ${err}'
				''
			}
		}
		'agent-export-json' {
			_ = app.export_redacted_block_context(agent.ContextExportOptions{
				format:    .json
				redaction: state.redaction
				approval:  agent.ExportApproval{
					approved_by_user: true
					destination:      .local_clipboard
				}
			}) or {
				app.toast = 'Export failed: ${err}'
				''
			}
		}
		'agent-export-md' {
			_ = app.export_redacted_block_context(agent.ContextExportOptions{
				format:    .markdown
				redaction: state.redaction
				approval:  agent.ExportApproval{
					approved_by_user: true
					destination:      .local_clipboard
				}
			}) or {
				app.toast = 'Export failed: ${err}'
				''
			}
		}
		else {
			if id.starts_with('agent-block-') {
				target_id := id.all_after('agent-block-').u64()
				blocks := state.visible_blocks()
				for i, b in blocks {
					if b.id == target_id {
						state.selected_index = i
						break
					}
				}
			}
		}
	}
	ui.request_refresh()
	return true
}
