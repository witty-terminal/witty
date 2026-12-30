module ui_runtime

import configpkg
import datastruct
import input

fn test_quick_terminal_win_flags() {
	mods := input.Mods.init(false, true, true, false, false, false, input.SideInfo{})
	assert quick_terminal_win_hotkey_mods(mods) == (win_mod_norepeat | win_mod_control | win_mod_alt)
	mods_all := input.Mods.init(true, true, true, true, false, false, input.SideInfo{})
	assert quick_terminal_win_hotkey_mods(mods_all) == (win_mod_norepeat | win_mod_shift | win_mod_control | win_mod_alt | win_mod_win)
	assert quick_terminal_win_swp_flags(true) == win_swp_showwindow
	assert quick_terminal_win_swp_flags(false) == win_swp_hidewindow
}

fn test_quick_terminal_rect_and_layer_anchor() ! {
	mut sz := configpkg.QuickTerminalSize{}
	sz.parse_cli('50%')!

	top := quick_terminal_rect(1920, 1080, .top, sz)
	assert top.x == 0 && top.y == 0
	assert top.width == 1920 && top.height == 540
	assert quick_terminal_layer_anchor(.top) == (wlr_layer_anchor_top | wlr_layer_anchor_left | wlr_layer_anchor_right)

	bottom := quick_terminal_rect(1920, 1080, .bottom, sz)
	assert bottom.y == 540 && bottom.height == 540
	assert quick_terminal_layer_anchor(.bottom) == (wlr_layer_anchor_bottom | wlr_layer_anchor_left | wlr_layer_anchor_right)

	left := quick_terminal_rect(1920, 1080, .left, sz)
	assert left.x == 0 && left.width == 960 && left.height == 1080
	assert quick_terminal_layer_anchor(.left) == (wlr_layer_anchor_left | wlr_layer_anchor_top | wlr_layer_anchor_bottom)

	right := quick_terminal_rect(1920, 1080, .right, sz)
	assert right.x == 960 && right.width == 960 && right.height == 1080
	assert quick_terminal_layer_anchor(.right) == (wlr_layer_anchor_right | wlr_layer_anchor_top | wlr_layer_anchor_bottom)

	center := quick_terminal_rect(1920, 1080, .center, sz)
	assert center.x > 0 && center.y > 0
	assert quick_terminal_layer_anchor(.center) == 0
}

fn test_broadcast_target_panes_tracks_split_and_close() {
	mut p1 := &Pane{
		id:      1
		surface: unsafe { nil }
		host:    unsafe { nil }
	}
	mut p2 := &Pane{
		id:      2
		surface: unsafe { nil }
		host:    unsafe { nil }
	}
	mut tab := Tab{
		id:   1
		tree: datastruct.SplitTree.new[Pane](p1)
	}
	defer {
		tab.tree.free()
	}
	assert !tab.broadcast_input
	assert broadcast_target_panes(&tab).len == 1

	mut insert := datastruct.SplitTree.new[Pane](p2)
	defer {
		insert.free()
	}
	split := tab.tree.split_(tab.active, .right, 0.5, &insert)
	tab.tree.free()
	tab.tree = split
	tab.broadcast_input = true
	targets := broadcast_target_panes(&tab)
	assert targets.len == 2
	assert targets.any(it.id == 1)
	assert targets.any(it.id == 2)

	tab.broadcast_input = false
	assert !tab.broadcast_input
}
