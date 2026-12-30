module ui_runtime

import configpkg
import ui

// zwlr_layer_shell_v1 anchor bitmask values.
pub const wlr_layer_anchor_top = u32(1)
pub const wlr_layer_anchor_bottom = u32(2)
pub const wlr_layer_anchor_left = u32(4)
pub const wlr_layer_anchor_right = u32(8)

// quick_terminal_layer_anchor maps a configured QuickTerminalPosition to the
// corresponding zwlr_layer_shell_v1 edge anchor bitmask.
pub fn quick_terminal_layer_anchor(pos configpkg.QuickTerminalPosition) u32 {
	return match pos {
		.top { wlr_layer_anchor_top | wlr_layer_anchor_left | wlr_layer_anchor_right }
		.bottom { wlr_layer_anchor_bottom | wlr_layer_anchor_left | wlr_layer_anchor_right }
		.left { wlr_layer_anchor_left | wlr_layer_anchor_top | wlr_layer_anchor_bottom }
		.right { wlr_layer_anchor_right | wlr_layer_anchor_top | wlr_layer_anchor_bottom }
		.center { 0 }
	}
}

// quick_terminal_rect calculates the dropdown rectangle for Linux Wayland
// layer-shell and Windows Win32 Quick Terminal surfaces.
pub fn quick_terminal_rect(screen_w int, screen_h int, pos configpkg.QuickTerminalPosition, size configpkg.QuickTerminalSize) ui.Rect {
	sw := if screen_w > 0 { u32(screen_w) } else { u32(1280) }
	sh := if screen_h > 0 { u32(screen_h) } else { u32(720) }
	dims := size.calculate(pos, configpkg.QuickTerminalDimensions{
		width:  sw
		height: sh
	})
	w := if dims.width > 0 && dims.width <= sw { dims.width } else { sw }
	h := if dims.height > 0 && dims.height <= sh { dims.height } else { sh }
	mut x := f64(0)
	mut y := f64(0)
	match pos {
		.top {
			x = f64(sw - w) / 2.0
			y = 0
		}
		.bottom {
			x = f64(sw - w) / 2.0
			y = f64(sh - h)
		}
		.left {
			x = 0
			y = f64(sh - h) / 2.0
		}
		.right {
			x = f64(sw - w)
			y = f64(sh - h) / 2.0
		}
		.center {
			x = f64(sw - w) / 2.0
			y = f64(sh - h) / 2.0
		}
	}
	return ui.rect(x, y, f64(w), f64(h))
}

fn broadcast_target_panes(tab &Tab) []&Pane {
	mut out := []&Pane{}
	mut iterator := tab.tree.iterator()
	for {
		entry := iterator.next() or { break }
		if !isnil(entry.view) {
			out << entry.view
		}
	}
	return out
}

pub fn (app &App) is_broadcast_active() bool {
	if app.tabs.len == 0 || app.active_tab < 0 || app.active_tab >= app.tabs.len {
		return false
	}
	return app.tabs[app.active_tab].broadcast_input
}

pub fn (app &App) broadcast_pane_count() int {
	if app.tabs.len == 0 || app.active_tab < 0 || app.active_tab >= app.tabs.len {
		return 0
	}
	return broadcast_target_panes(&app.tabs[app.active_tab]).len
}

pub fn (mut app App) toggle_broadcast_input() bool {
	if app.tabs.len == 0 || app.active_tab < 0 || app.active_tab >= app.tabs.len {
		return false
	}
	mut tab := &app.tabs[app.active_tab]
	tab.broadcast_input = !tab.broadcast_input
	count := broadcast_target_panes(tab).len
	app.toast = if tab.broadcast_input {
		'Broadcast ON (${count} panes)'
	} else {
		'Broadcast OFF'
	}
	ui.request_refresh()
	return tab.broadcast_input
}
