module ui_runtime

import terminal
import tmux

fn test_tmux_sync_bridge_lifecycle_and_layout_diffs() {
	layout1 := tmux.Layout.parse('80x24,0,0{40x24,0,0,1,39x24,41,0,2}') or { panic(err) }
	layout2 := tmux.Layout.parse('80x24,0,0[80x12,0,0,1,80x11,0,13,3]') or { panic(err) }

	assert collect_layout_pane_ids(layout1) == [u64(1), u64(2)]
	assert collect_layout_pane_ids(layout2) == [u64(1), u64(3)]

	mut bridge := TmuxSyncBridge{}
	ops1 := bridge.sync_windows([
		terminal.TmuxViewerWindow{
			id:     1
			width:  80
			height: 24
			layout: layout1
		},
	])
	assert ops1.len == 1
	assert ops1[0] is TmuxOpenTab
	open := ops1[0] as TmuxOpenTab
	assert open.window_id == 1
	assert open.pane_ids == [u64(1), u64(2)]

	// Identical snapshot produces zero ops.
	ops_noop := bridge.sync_windows([
		terminal.TmuxViewerWindow{
			id:     1
			width:  80
			height: 24
			layout: layout1
		},
	])
	assert ops_noop.len == 0

	// Layout change emits TmuxSetLayout; new window emits TmuxOpenTab.
	ops2 := bridge.sync_windows([
		terminal.TmuxViewerWindow{
			id:     1
			width:  80
			height: 24
			layout: layout2
		},
		terminal.TmuxViewerWindow{
			id:     2
			width:  80
			height: 24
			layout: layout1
		},
	])
	assert ops2.len == 2
	assert ops2[0] is TmuxSetLayout
	assert ops2[1] is TmuxOpenTab

	// Removing window 1 closes only tab 1.
	ops3 := bridge.sync_windows([
		terminal.TmuxViewerWindow{
			id:     2
			width:  80
			height: 24
			layout: layout1
		},
	])
	assert ops3.len == 1
	assert ops3[0] is TmuxCloseTab
	assert (ops3[0] as TmuxCloseTab).window_id == 1

	// Detach closes remaining tabs cleanly with no orphans.
	detach_ops := bridge.detach()
	assert detach_ops.len == 1
	assert detach_ops[0] is TmuxCloseTab
	assert (detach_ops[0] as TmuxCloseTab).window_id == 2
	assert !bridge.attached
	assert bridge.tabs.len == 0
}

fn test_tmux_control_command_formatting() {
	assert format_tmux_refresh_client_size(120, 40) == 'refresh-client -C 120,40\n'
	assert format_tmux_select_pane(7) == 'select-pane -t %7\n'
	assert format_tmux_kill_pane(9) == 'kill-pane -t %9\n'
	assert format_tmux_send_keys(3, 'ls\n'.bytes()) == 'send-keys -H -t %3 6c 73 0a\n'
	assert format_tmux_send_keys(3, []u8{}) == ''
}
