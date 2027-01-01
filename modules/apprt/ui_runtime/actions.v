module ui_runtime

import apprt
import configpkg
import internal_os
import os
import osc
import security
import terminal
import ui

fn (app &App) action_pane(target apprt.Target) ?&Pane {
	if target is apprt.SurfaceTarget {
		if !isnil(app.initializing) && voidptr(app.initializing.surface) == target.surface {
			return app.initializing
		}
		for tab in app.tabs {
			mut iterator := tab.tree.iterator()
			for {
				entry := iterator.next() or { break }
				if voidptr(entry.view.surface) == target.surface { return entry.view }
			}
		}
		return none
	}
	return app.active_pane()
}

fn should_refresh_after_app_action(action apprt.ActionKey) bool {
	// .render only runs while build_screen() drains RedrawSurfaceMsg inside
	// on_frame(), immediately before render_pane() and ui2_sapp_request_present().
	return action != .render
}

fn dispatch_action(data voidptr, action apprt.RuntimeAction) !bool {
	mut app := unsafe { &App(data) }
	if app.app_action(action)! {
		if should_refresh_after_app_action(action.action) {
			ui.request_refresh()
		}
		return true
	}
	mut pane := app.action_pane(action.target) or { return false }
	result := app.pane_action(mut pane, action)!
	if result && action.action !in [.pwd, .command_finished] { ui.request_refresh() }
	return result
}

fn (mut app App) app_action(event apprt.RuntimeAction) !bool {
	data := event.data
	match event.action {
		.quit, .close_window, .close_all_windows {
			app.confirm_close()
		}
		.new_window { app.new_window(app.action_pane(event.target))! }
		.new_tab { app.new_tab(app.action_pane(event.target))! }
		.close_tab {
			if data is apprt.CloseTabMode { app.close_tab(app.active_tab, data) }
		}
		.goto_tab {
			if data is apprt.GotoTab && app.tabs.len > 0 {
				index := match data {
					.previous { (app.active_tab + app.tabs.len - 1) % app.tabs.len }
					.next { (app.active_tab + 1) % app.tabs.len }
					.last { app.tabs.len - 1 }
					else { int(data) }
				}
				if index >= 0 && index < app.tabs.len {
					app.select_pane(index, app.tabs[index].active)
				}
			}
		}
		.move_tab {
			if data is apprt.MoveTab && app.tabs.len > 1 {
				i := app.active_tab
				j := ((i + data.amount) % app.tabs.len + app.tabs.len) % app.tabs.len
				tab := app.tabs[i]
				app.tabs.delete(i)
				app.tabs.insert(j, tab)
				app.active_tab = j
			}
		}
		.new_split {
			if data is apprt.SplitDirection { app.new_split(data)! }
		}
		.goto_split {
			if data is apprt.GotoSplit { app.goto_split(data) }
		}
		.resize_split {
			if data is apprt.ResizeSplit { app.resize_split(data) }
		}
		.equalize_splits {
			if app.tabs.len > 0 {
				mut tree := &app.tabs[app.active_tab].tree
				replacement := tree.equalize()
				tree.free()
				unsafe { *tree = replacement }
			}
		}
		.toggle_split_zoom {
			if app.tabs.len > 0 {
				mut tab := &app.tabs[app.active_tab]
				if tab.tree.is_split() {
					if tab.tree.zoomed == none {
						tab.tree.zoom(tab.active)
					} else {
						tab.tree.zoom(none)
					}
				}
			}
		}
		.toggle_fullscreen { return toggle_fullscreen() }
		.toggle_maximize { return ui.toggle_maximize_window() }
		.toggle_quick_terminal {
			return toggle_quick_terminal_platform(&app.runtime.config)
		}
		.open_config {
			path := configpkg.open_path()!
			internal_os.open(.text, path)!
		}
		.reload_config {
			if data is apprt.ReloadConfig {
				mut config := if data.soft {
					app.runtime.config.clone()
				} else {
					configpkg.Config.load_argv(internal_os.process_args())!
				}
				if theme_name := app.theme_override {
					if !data.soft {
						config.theme = configpkg.ThemePair{
							light: theme_name
							dark:  theme_name
						}
						config.finalize()!
					}
				}
				if app.screenshot != '' {
					config.wait_after_command = true
					config.window_show_tab_bar = .never
				}
				app.core.update_config(mut app.runtime, &config)!
				if summary := config.untrusted_summary() {
					app.dialog = Dialog{
						title:   'Untrusted configuration'
						message: summary
						button:  'Trust & Reload'
						action:  .trust_config
					}
				} else if text := config_diagnostics(&config) {
					app.dialog = Dialog{ title: 'Configuration', message: text }
				}
			}
		}
		.toggle_broadcast_input {
			target := app.action_pane(event.target) or { return false }
			active := app.active_pane() or { return false }
			if target.id != active.id { return false }
			_ = app.toggle_broadcast_input()
		}
		.toggle_command_palette {
			app.palette = !app.palette
			app.palette_mode = .commands
			app.palette_selected = 0
			if app.palette {
				app.palette_query = ''
				ui.focus('palette-query')
			} else {
				ui.focus('')
			}
		}
		.config_change {
			if app.ready && event.target is apprt.AppTarget {
				configure_window_background(&app.runtime.config)
			}
		}
		.render {}
		.open_url {
			if data is apprt.OpenUrl {
				app.handle_open_url(data)!
			}
		}
		.desktop_notification {
			if data is apprt.DesktopNotificationValue {
				app.toast = '${data.title}  ${data.body}'
				if app.toast_timer != ui.TimerId(0) { ui.cancel_timer(app.toast_timer) }
				app.toast_timer = ui.after(4, fn () { g_app.toast = '' })
			}
		}
		else { return false }
	}
	return true
}

fn (mut app App) pane_action(mut pane Pane, event apprt.RuntimeAction) !bool {
	data := event.data
	match event.action {
		.set_title {
			if data is apprt.SetTitle {
				pane.title = data.title.clone()
				pane.host.title = pane.title
				if current := app.active_pane() {
					if current.id == pane.id { set_window_title(pane.title) }
				}
			}
		}
		.present_terminal { app.focus_pane_id(pane.id) }
		.inspector {
			if data is apprt.InspectorAction {
				app.set_inspector(mut pane, match data {
					.toggle { !pane.inspector }
					.show { true }
					.hide { false }
				})!
			}
		}
		.render_inspector {}
		.start_search {
			if data is apprt.StartSearch {
				pane.query = data.needle.clone()
				pane.search = true
				ui.focus('find-query')
				pane.find_pending = ui.focused_id() != 'find-query'
			}
		}
		.end_search {
			pane.search = false
			pane.find_pending = false
			ui.focus('')
		}
		.search_total {
			if data is apprt.SearchTotal { pane.matches = data.total }
		}
		.search_selected {
			if data is apprt.SearchSelected { pane.selected = data.selected }
		}
		.readonly {
			if data is apprt.Readonly { pane.readonly = data == .on }
		}
		.progress_report {
			if data is osc.ProgressReport {
				pane.progress = if data.state == .remove { none } else { data.progress }
			}
		}
		.mouse_shape {
			if data is terminal.MouseShape {
				pane.set_mouse_shape(data)
				if app.pointer_in_pane && app.pointer_pane_id == pane.id {
					if current := app.active_pane() {
						if current.id == pane.id {
							update_mouse_cursor(pane.cursor)
						}
					}
				}
			}
		}
		.mouse_over_link {
			if data is apprt.MouseOverLink {
				pane.hover_url = security.sanitize_uri_for_display(data.url)
			}
		}
		.scrollbar {
			if data is terminal.Scrollbar { pane.scrollbar = data }
		}
		.mouse_visibility {
			if data is apprt.MouseVisibility { set_mouse_visible(data == .visible) }
		}
		.show_child_exited {
			if app.screenshot == '' {
				app.toast = 'Terminal process exited'
			}
		}
		.pwd {
			if data is apprt.PwdValue {
				mut state := agent_state_for_pane(pane.id)
				state.tracker.set_cwd(data.pwd)
				if state.open { ui.request_refresh() }
			}
		}
		.command_finished {
			if data is apprt.CommandFinished {
				record_finished_command(mut pane, data)
				if agent_panel_visible(pane.id) { ui.request_refresh() }
			}
		}
		.ring_bell {
			app.toast = 'Terminal bell'
			if app.toast_timer != ui.TimerId(0) { ui.cancel_timer(app.toast_timer) }
			app.toast_timer = ui.after(1, fn () { g_app.toast = '' })
		}
		else { return false }
	}
	return true
}

// set_inspector shows or hides the pane's terminal inspector beneath its
// terminal, starting or stopping the core's inspection data collection.
fn (mut app App) set_inspector(mut pane Pane, show bool) ! {
	if show == pane.inspector {
		return
	}
	if show {
		pane.surface.activate_inspector()!
	} else {
		pane.surface.deactivate_inspector()
	}
	pane.inspector = show
}

fn (mut app App) handle_open_url(data apprt.OpenUrl) ! {
	if data.kind in [.text, .html] && os.is_abs_path(data.url) && !data.url.starts_with('//') {
		canon := security.canonicalize_path(data.url)!
		internal_os.open(data.kind, canon)!
		return
	}
	validated := security.validate_open_uri(data.url, security.UriValidationConfig{
		allow_file_scheme:     true
		file_scheme_confirmed: false
	}) or {
		if err.msg() == 'file URI requires explicit user confirmation' {
			_ = security.validate_open_uri(data.url, security.UriValidationConfig{
				allow_file_scheme:     true
				file_scheme_confirmed: true
			}) or {
				app.toast = 'Blocked unsafe URL: ${security.sanitize_uri_for_display(data.url)}'
				return err
			}
			app.dialog = Dialog{
				title:    'Open local file?'
				message:  security.sanitize_uri_for_display(data.url)
				button:   'Open'
				action:   .open_file
				open_url: data
			}
			return
		}
		app.toast = 'Blocked unsafe URL: ${security.sanitize_uri_for_display(data.url)}'
		return err
	}
	internal_os.open(data.kind, validated.normalized)!
}
