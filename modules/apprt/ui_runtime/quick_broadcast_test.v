module ui_runtime

import configpkg
import collections
import input

fn test_quick_terminal_win_flags() {
	mods := input.Mods.init(false, true, true, false, false, false, input.SideInfo{})
	assert quick_terminal_win_hotkey_mods(mods) == (win_mod_norepeat | win_mod_control | win_mod_alt)
	mods_all := input.Mods.init(true, true, true, true, false, false, input.SideInfo{})
	assert quick_terminal_win_hotkey_mods(mods_all) == (win_mod_norepeat | win_mod_shift | win_mod_control | win_mod_alt | win_mod_win)
}

fn test_quick_terminal_rect() ! {
	mut sz := configpkg.QuickTerminalSize{}
	sz.parse_cli('50%')!

	top := quick_terminal_rect(1920, 1080, .top, sz)
	assert top.x == 0 && top.y == 0
	assert top.width == 1920 && top.height == 540

	bottom := quick_terminal_rect(1920, 1080, .bottom, sz)
	assert bottom.y == 540 && bottom.height == 540

	left := quick_terminal_rect(1920, 1080, .left, sz)
	assert left.x == 0 && left.width == 960 && left.height == 1080

	right := quick_terminal_rect(1920, 1080, .right, sz)
	assert right.x == 960 && right.width == 960 && right.height == 1080

	center := quick_terminal_rect(1920, 1080, .center, sz)
	assert center.x > 0 && center.y > 0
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
		tree: collections.SplitTree.new[Pane](p1)
	}
	defer {
		tab.tree.free()
	}
	assert !tab.broadcast_input
	assert broadcast_target_panes(&tab).len == 1

	tab.broadcast_input = true
	mut insert := collections.SplitTree.new[Pane](p2)
	defer {
		insert.free()
	}
	split := tab.tree.split_(tab.active, .right, 0.5, &insert)
	tab.tree.free()
	tab.tree = split
	targets := broadcast_target_panes(&tab)
	assert targets.len == 2
	assert targets.any(it.id == 1)
	assert targets.any(it.id == 2)

	mut iter := tab.tree.iterator()
	for {
		entry := iter.next() or { break }
		if entry.view.id != p2.id { continue }
		remaining := tab.tree.remove(entry.handle)
		tab.tree.free()
		tab.tree = remaining
		break
	}
	assert tab.broadcast_input
	assert broadcast_target_panes(&tab).map(it.id) == [p1.id]
	tab.broadcast_input = false
	assert !tab.broadcast_input
}
