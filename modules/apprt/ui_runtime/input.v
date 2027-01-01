module ui_runtime

import apprt
import input
import internal_os
import log
import math
import terminal
import ui

fn (mut app App) dispatch_key(event input.KeyEvent) {
	if app.core.key_event(mut app.runtime, event) { return }
	mut current := app.active_pane() or { return }
	id := current.id
	_, mirror := current.surface.route_key(event, true) or {
		log.warn(err.msg())
		return
	}
	if !mirror || !app.is_broadcast_active() { return }
	// Bindings can close panes or switch tabs. Resolve peers after dispatch.
	active := app.active_pane() or { return }
	if active.id != id { return }
	for mut peer in broadcast_target_panes(&app.tabs[app.active_tab]) {
		if peer.id != id {
			peer.surface.route_key(event, false) or { log.warn(err.msg()) }
		}
	}
}

pub fn (mut app App) flush_pending_key(text string) {
	if mut pending := app.pending_key {
		app.pending_key = none
		pending.utf8 = text
		app.dispatch_key(pending)
	}
}

pub fn (mut app App) update_preedit(text ?string) {
	if current := app.active_pane() {
		mut pane := unsafe { current }
		if text == none && !pane.has_preedit {
			return
		}
		pane.has_preedit = text != none
		pane.surface.preedit_callback(text) or { log.warn(err.msg()) }
		if pane.has_preedit {
			app.sync_ime_cursor_rect()
		}
	}
}

fn (app &App) sync_ime_cursor_rect() {
	if !app.focused {
		ui.clear_ime_cursor_rect()
		return
	}
	pane := app.active_pane() or { return }
	if !pane.has_preedit {
		return
	}
	pos := pane.surface.ime_point()
	ui.set_ime_cursor_rect(pane.frame.x + pos.x, pane.frame.y + pos.y,
		math.max(2.0, pos.width), math.max(1.0, pos.height))
}

fn on_ime_event(ev ui.ImeEvent) {
	mut app := g_app
	if app == unsafe { nil } || !app.ready || app.dialog != none || app.palette
		|| app.context_menu != none || ui.focused_id() == 'find-query'
		|| ui.focused_id().starts_with('insp-') {
		return
	}
	match ev.kind {
		.preedit {
			app.update_preedit(if ev.text.len > 0 { ?string(ev.text) } else { none })
		}
		.commit {
			app.update_preedit(none)
			if ev.text.len > 0 {
				app.dispatch_key(input.KeyEvent{ utf8: ev.text })
			}
		}
		.clear {
			app.update_preedit(none)
		}
	}
}

pub fn scroll_mods_from_deltas(dx f64, dy f64) input.ScrollMods {
	has_fractional := (dx != 0 && math.trunc(dx) != dx) || (dy != 0 && math.trunc(dy) != dy)
	return input.ScrollMods.init(has_fractional, .none_)
}

pub fn scale_scroll_deltas(dx f64, dy f64, scroll_mods input.ScrollMods) (f64, f64) {
	if scroll_mods.precision() {
		// Sokol normalizes precision trackpad/Wayland deltas by ~0.1x; scale back
		// toward pixels for Surface.scroll_callback's precision pixel accumulator.
		return dx * 10.0, dy * 10.0
	}
	return dx, dy
}

fn native_scroll_deltas(dx f64, dy f64, precise bool, scale f64) (f64, f64, input.ScrollMods) {
	// Cell sizes are in framebuffer pixels. Wheel lines are independent of DPI.
	factor := if precise { scale } else { 1.0 }
	return dx * factor, dy * factor, input.ScrollMods.init(precise, .none_)
}

fn window_scroll_deltas(dx f64, dy f64, scale f64) (f64, f64, input.ScrollMods) {
	$if macos {
		// gg divides both axes by the display scale, so even one wheel
		// notch can look like a fractional trackpad delta.
		if x, y, precise := internal_os.current_scroll() {
			return native_scroll_deltas(x, y, precise, scale)
		}
	}
	mods := scroll_mods_from_deltas(dx, dy)
	x, y := scale_scroll_deltas(dx, dy, mods)
	return x, y, mods
}

fn (mut app App) apply_scrollbar_drag(mut pane Pane, y f64) {
	row := scrollbar_row_for_y(pane, y - app.scrollbar_drag_offset)
	pane.surface.perform_binding_action(input.ActionScrollToRow{ value: row }) or {
		log.warn(err.msg())
		return
	}
	if pane.scrollbar.total > pane.scrollbar.len {
		max_offset := pane.scrollbar.total - pane.scrollbar.len
		clamped := if row < 0 {
			uint(0)
		} else if uint(row) > max_offset {
			max_offset
		} else {
			uint(row)
		}
		pane.scrollbar = terminal.Scrollbar{
			total:  pane.scrollbar.total
			offset: clamped
			len:    pane.scrollbar.len
		}
	}
	ui.request_refresh()
}

fn (app &App) pane_at(x f64, y f64) ?&Pane {
	if app.tabs.len == 0 { return none }
	tab := &app.tabs[app.active_tab]
	mut iterator := tab.tree.iterator()
	for {
		entry := iterator.next() or { break }
		if zoomed := tab.tree.zoomed {
			if entry.handle != zoomed { continue }
		}
		frame := entry.view.frame
		if x >= frame.x && y >= frame.y && x < frame.x + frame.width && y < frame.y + frame.height {
			return entry.view
		}
	}
	return none
}

enum PointerPhase {
	move
	down
	up
	scroll
}

fn (app &App) cursor_for_pointer(x f64, y f64) (PaneCursor, int, bool) {
	if app.dialog != none || app.palette || app.context_menu != none || app.over_find(x, y) {
		return default_arrow_cursor(), 0, false
	}
	if active := app.active_pane() {
		if agent_panel_visible(active.id) {
			return default_arrow_cursor(), 0, false
		}
	}
	if app.scrollbar_dragging {
		return default_arrow_cursor(), 0, false
	}
	pane := if app.mouse_buttons != 0 {
		app.pane_by_id(app.mouse_pane) or { return default_arrow_cursor(), 0, false }
	} else {
		app.pane_at(x, y) or { return default_arrow_cursor(), 0, false }
	}
	if app.mouse_buttons == 0 && app.runtime.config.scrollbar != .never {
		if track := pane.scrollbar_track() {
			if rect_contains(track, x, y) {
				return default_arrow_cursor(), 0, false
			}
		}
	}
	return pane.cursor, pane.id, true
}

fn (mut app App) sync_pointer_cursor(x f64, y f64) PaneCursor {
	cursor, pane_id, in_pane := app.cursor_for_pointer(x, y)
	app.pointer_in_pane = in_pane
	app.pointer_pane_id = pane_id
	update_mouse_cursor(cursor)
	return cursor
}

fn (mut app App) pointer_event(phase PointerPhase, button input.MouseButton, x f64, y f64, dx f64, dy f64, mods input.Mods) bool {
	if app.dialog != none || app.palette || app.context_menu != none || app.over_find(x, y) {
		if phase == .move {
			app.sync_pointer_cursor(x, y)
		}
		return false
	}
	if app.scrollbar_dragging {
		if mut drag_pane := app.pane_by_id(app.scrollbar_drag_pane) {
			if phase == .move {
				app.sync_pointer_cursor(x, y)
				app.apply_scrollbar_drag(mut drag_pane, y)
				return true
			}
			if phase == .up && button == .left {
				app.apply_scrollbar_drag(mut drag_pane, y)
				app.scrollbar_dragging = false
				app.scrollbar_drag_pane = 0
				app.mouse_buttons &= ~(u32(1) << int(button))
				return true
			}
		} else {
			app.scrollbar_dragging = false
			app.scrollbar_drag_pane = 0
		}
	}
	mut pane := if app.mouse_buttons != 0 {
		app.pane_by_id(app.mouse_pane) or {
			if phase == .move {
				app.sync_pointer_cursor(x, y)
			}
			return false
		}
	} else {
		app.pane_at(x, y) or {
			if phase == .move {
				app.sync_pointer_cursor(x, y)
			}
			return false
		}
	}
	if app.runtime.config.scrollbar != .never {
		if track := pane.scrollbar_track() {
			if rect_contains(track, x, y) {
				if phase == .down && button == .left {
					ui.focus('')
					app.focus_pane_id(pane.id)
					thumb := pane.scrollbar_frame() or { ui.rect(track.x, y, track.width, 12) }
					app.scrollbar_drag_offset = if rect_contains(thumb, x, y) {
						y - thumb.y
					} else {
						thumb.height * 0.5
					}
					app.scrollbar_dragging = true
					app.scrollbar_drag_pane = pane.id
					app.mouse_pane = pane.id
					app.mouse_buttons |= u32(1) << int(button)
					app.apply_scrollbar_drag(mut pane, y)
					return true
				}
				if phase == .move && app.mouse_buttons == 0 {
					app.sync_pointer_cursor(x, y)
					return true
				}
			}
		}
	}
	if phase == .down {
		ui.focus('')
		app.focus_pane_id(pane.id)
		if button == .right && !pane.surface.mouse_captured() {
			bounds := ui.bounds()
			app.context_menu = ui.rect(math.max(0, math.min(x, bounds.width - 180)),
				math.max(0, math.min(y, bounds.height - 160)), 180, 160)
			app.pointer_in_pane = false
			app.pointer_pane_id = 0
			update_mouse_cursor(default_arrow_cursor())
			ui.request_refresh()
			return true
		}
		app.mouse_pane = pane.id
		app.mouse_buttons |= u32(1) << int(button)
	}
	scale := pane.host.content_scale.x
	pos := apprt.CursorPos{ x: f32(x - pane.frame.x) * scale, y: f32(y - pane.frame.y) * scale }
	pane.host.cursor_pos = pos
	pane.surface.cursor_pos_callback(pos, mods) or { log.warn(err.msg()) }
	if phase == .move {
		app.sync_pointer_cursor(x, y)
	}
	if phase in [.down, .up] {
		state := if phase == .down { input.MouseButtonState.press } else { .release }
		pane.surface.mouse_button_callback(state, button, mods) or { log.warn(err.msg()) }
		if phase == .up {
			app.mouse_buttons &= ~(u32(1) << int(button))
			app.sync_pointer_cursor(x, y)
		}
	} else if phase == .scroll {
		scaled_dx, scaled_dy, scroll_mods := window_scroll_deltas(dx, dy, scale)
		pane.surface.scroll_callback(scaled_dx, scaled_dy, scroll_mods) or {
			log.warn(err.msg())
		}
	}
	return true
}
