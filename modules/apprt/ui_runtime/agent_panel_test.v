module ui_runtime

import agent
import apprt
import configpkg
import core
import collections
import json2
import os
import renderer
import sync
import terminal
import ui
import eventloop

struct AgentPanelHarness {
mut:
	core_app         &core.App
	rt_app           &apprt.RuntimeApp
	term             terminal.Terminal
	renderer_mailbox &collections.BlockingQueue[renderer.RendererMessage]
	renderer_wakeup  eventloop.Async
	derived          core.DerivedConfig
	surf             core.Surface
	pane             &Pane
	app              &App
	prev_app         &App
}

fn new_agent_panel_harness() !&AgentPanelHarness {
	core_app := &core.App{
		mailbox: core.MailboxQueue.create()!
	}
	rt_app := &apprt.RuntimeApp{
		config: configpkg.Config.default_config()
	}
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 80
		rows: 24
	})!
	renderer_mailbox := renderer.Mailbox.create()!
	renderer_wakeup := eventloop.Async.init()!
	derived := core.DerivedConfig.from_config(&rt_app.config)!

	mut h := &AgentPanelHarness{
		core_app:         core_app
		rt_app:           rt_app
		term:             term
		renderer_mailbox: renderer_mailbox
		renderer_wakeup:  renderer_wakeup
		derived:          derived
		pane:             unsafe { nil }
		app:              unsafe { nil }
		prev_app:         g_app
	}
	h.surf = core.Surface{
		app:             h.core_app
		rt_app:          h.rt_app
		rt_surface:      &apprt.RuntimeSurface{}
		config:          h.derived
		size:            renderer.Size{
			screen: renderer.ScreenSize{ width: 800, height: 480 }
			cell:   renderer.CellSize{ width: 10, height: 20 }
		}
		renderer_state:  core.RendererState{
			mutex:     sync.new_mutex()
			terminal_: &h.term
		}
		renderer_thread: renderer.RendererThread{
			mailbox: h.renderer_mailbox
			wakeup:  h.renderer_wakeup
		}
	}
	h.pane = &Pane{
		id:      101
		surface: &h.surf
		host:    &apprt.RuntimeSurface{
			content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
		}
		frame:   ui.rect(0, 0, 800, 480)
	}
	tree := collections.SplitTree.new[Pane](h.pane)
	h.app = &App{
		core:       h.core_app
		runtime:    h.rt_app
		tabs:       [
			Tab{
				id:     1
				tree:   tree
				active: collections.handle_root
			},
		]
		active_tab: 0
		ready:      true
	}
	g_app = h.app
	return h
}

fn (mut h AgentPanelHarness) close() {
	clear_agent_states()
	g_app = h.prev_app
	for mut tab in h.app.tabs {
		tab.tree.free()
	}
	h.derived.deinit()
	h.renderer_wakeup.deinit()
	h.renderer_mailbox.destroy()
	h.term.deinit()
	h.core_app.mailbox.destroy()
}

fn seed_panel_blocks(mut state AgentBlockState, home string) {
	state.redaction = agent.RedactionPolicy{
		home_dir:                  home
		redact_secrets:            true
		redact_private_paths:      true
		redact_env:                true
		strip_ansi_escapes:        true
		require_explicit_approval: true
	}
	state.tracker.set_cwd(os.join_path(home, 'repo'))

	state.tracker.handle_osc133_raw('A', 100, 1) or { panic(err) }
	state.tracker.handle_osc133_raw('B', 110, 1) or { panic(err) }
	state.tracker.set_command_text('echo ok')
	state.tracker.handle_osc133_raw('C', 120, 2) or { panic(err) }
	state.tracker.append_output('first ok\n')
	state.tracker.handle_osc133_raw('D;0', 170, 3) or { panic(err) }

	state.tracker.handle_osc133_raw('A', 200, 4) or { panic(err) }
	state.tracker.handle_osc133_raw('B', 210, 4) or { panic(err) }
	state.tracker.set_command_text('OPENAI_API_KEY=sk-proj-1234567890abcdef ./deploy')
	state.tracker.handle_osc133_raw('C', 220, 5) or { panic(err) }
	state.tracker.append_output('error in ${home}/repo: Authorization: Bearer secret_tok_42\n')
	state.tracker.handle_osc133_raw('D;2', 320, 7) or { panic(err) }
}

fn test_agent_panel_navigation_copy_export_and_overlay_rendering() ! {
	clear_agent_states()
	mut h := new_agent_panel_harness()!
	defer {
		h.close()
	}

	mut state := agent_state_for_pane(h.pane.id)
	seed_panel_blocks(mut state, '/home/alice')

	assert h.app.agent_overlay_view(ui.rect(0, 0, 800, 600)) == none
	assert h.app.toggle_agent_panel()
	assert state.open
	overlay := h.app.agent_overlay_view(ui.rect(0, 0, 800, 600)) or {
		assert false, 'expected agent overlay view when toggled open'
		return
	}
	assert overlay.id == 'agent-panel-overlay'
	// Rendered label must never expose raw secrets.
	block_two := state.tracker.blocks()[1]
	row_label := format_block_row_label(&block_two, true, state.redaction)
	assert !row_label.contains('sk-proj-1234567890abcdef')
	assert row_label.contains('[exit:2]')

	// Selection starts at block #2; jump_prev_prompt moves to block #1, jump_next_prompt returns to #2.
	assert state.selected_block()?.id == 2
	assert h.app.jump_prev_prompt()!
	assert state.selected_block()?.id == 1
	assert h.app.jump_next_prompt()!
	assert state.selected_block()?.id == 2
	assert h.surf.io.messages.len == 2

	// Unapproved copy or export must fail closed.
	if _ := h.app.copy_last_command_output(false) {
		assert false, 'expected unapproved copy_last_command_output to fail'
	}
	if _ := h.app.export_redacted_block_context(agent.ContextExportOptions{
		approval: agent.ExportApproval{ approved_by_user: false }
	}) {
		assert false, 'expected unapproved export_redacted_block_context to fail'
	}

	// Approved copy and export scrub secrets and private paths.
	copied := h.app.copy_last_command_output(true)!
	assert !copied.contains('secret_tok_42')
	assert !copied.contains('/home/alice')
	assert copied.contains('~/repo')
	assert copied.contains('[REDACTED]')

	exported_json := h.app.export_redacted_block_context(agent.ContextExportOptions{
		format:   .json
		approval: agent.ExportApproval{
			approved_by_user: true
			destination:      .local_clipboard
		}
	})!
	assert !exported_json.contains('sk-proj-1234567890abcdef')
	assert !exported_json.contains('secret_tok_42')
	assert !exported_json.contains('/home/alice')
	snap := json2.decode[agent.AgentContextSnapshot](exported_json)!
	assert snap.local_only
	assert snap.blocks.len == 2

	// UI control handling: filter failed, export markdown, close panel.
	assert h.app.handle_agent_panel_control('agent-filter-toggle')
	assert state.filter == .failed_only
	assert state.visible_blocks().len == 1
	assert h.app.handle_agent_panel_control('agent-export-md')
	assert state.last_export_format == .markdown
	assert state.last_exported_context.contains('## Block #2')
	assert !state.last_exported_context.contains('## Block #1')
	assert h.app.handle_agent_panel_control('agent-close')
	assert !state.open
}

fn test_agent_panel_has_zero_network_imports() {
	src := os.read_file(os.join_path(@VMODROOT, 'modules', 'apprt', 'ui_runtime', 'agent_panel.v')) or {
		os.read_file(os.join_path('apprt', 'ui_runtime', 'agent_panel.v')) or { panic(err) }
	}
	assert !src.contains('import net')
}

fn test_live_pwd_command_finished_wiring_and_destroy_pane_cleanup() ! {
	clear_agent_states()
	mut h := new_agent_panel_harness()!
	defer {
		h.close()
	}

	target := apprt.Target(apprt.SurfaceTarget{ surface: voidptr(&h.surf) })
	assert !has_agent_state(h.pane.id)
	assert !agent_panel_visible(h.pane.id)

	// Live .pwd action updates the pane's BlockTracker cwd.
	assert dispatch_action(voidptr(h.app), apprt.RuntimeAction{
		action: .pwd
		target: target
		data:   apprt.ActionValue(apprt.PwdValue{ pwd: '/tmp/live-project' })
	})!
	assert has_agent_state(h.pane.id)
	assert agent_state_for_pane(h.pane.id).tracker.current_cwd() == '/tmp/live-project'

	// Feed real OSC 133 A/B/C/D semantic prompt zones into the terminal screen.
	mut stream := h.term.vt_stream()
	defer {
		stream.deinit()
	}
	stream.next_slice('\x1b]133;A\x07$ \x1b]133;B\x07echo hello\x1b]133;C\x07\r\nhello world\r\n\x1b]133;D;7\x07'.bytes())!

	assert dispatch_action(voidptr(h.app), apprt.RuntimeAction{
		action: .command_finished
		target: target
		data:   apprt.ActionValue(apprt.CommandFinished{
			exit_code: u8(7)
			duration:  configpkg.Duration{ duration: u64(125_000_000) }
		})
	})!

	state := agent_state_for_pane(h.pane.id)
	assert state.tracker.block_count() == 1
	block := state.tracker.last_completed() or {
		assert false, 'expected completed block from live .command_finished'
		return
	}
	assert block.cwd == '/tmp/live-project'
	assert block.command == 'echo hello'
	assert block.output.contains('hello world')
	assert block.exit_code? == 7
	assert block.duration_ms == 125
	assert block.failed()

	// Closing/destroying the pane must remove its agent state from agent_registry.states.
	pane_id := h.pane.id
	h.app.destroy_pane(mut h.pane)
	assert !has_agent_state(pane_id)
	mut reg := agent_registry_mut()
	reg.mu.lock()
	leaked := pane_id in reg.states
	reg.mu.unlock()
	assert !leaked
}
