module ui_runtime

import ui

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
	ui.request_refresh()
	return tab.broadcast_input
}

// In broadcast mode only the focused pane initiates a paste. This also
// prevents an explicit all: binding from multiplying deliveries in this tab.
fn (app &App) input_targets(source &Pane) []&Pane {
	if app.is_broadcast_active() {
		tab := &app.tabs[app.active_tab]
		if _ := tab.pane_by_id(source.id) {
			active := app.active_pane() or { return []&Pane{} }
			if active.id != source.id { return []&Pane{} }
			return broadcast_target_panes(tab)
		}
	}
	return [source]
}
