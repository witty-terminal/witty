module ui_runtime

import configpkg
import input
import log
import math
import themepkg
import ui

enum PaletteMode {
	commands
	themes
}

enum PaletteSpecialAction {
	none
	switch_theme
	save_session
	restore_session
	toggle_agent_panel
	toggle_broadcast_input
}

struct PaletteEntry {
	id          string
	title       string
	description string
	special     PaletteSpecialAction
	cmd_index   int = -1
	theme_name  string
}

fn (app &App) filtered_palette_entries() []PaletteEntry {
	query := app.palette_query.to_lower()
	mut entries := []PaletteEntry{}
	if app.palette_mode == .themes {
		for i, name in app.theme_names {
			if query.len > 0 && !name.to_lower().contains(query) {
				continue
			}
			entries << PaletteEntry{
				id:          'palette-theme-${i}'
				title:       name
				description: 'Apply theme'
				theme_name:  name
			}
		}
		return entries
	}

	builtins := [
		PaletteEntry{
			id:          'palette-builtin-theme'
			title:       'Switch Theme...'
			description: 'Preview and switch color theme live'
			special:     .switch_theme
		},
		PaletteEntry{
			id:          'palette-builtin-save-session'
			title:       'Save Session'
			description: 'Save current tabs, splits, and working directories'
			special:     .save_session
		},
		PaletteEntry{
			id:          'palette-builtin-restore-session'
			title:       'Restore Session'
			description: 'Restore saved tabs and splits with trust checks'
			special:     .restore_session
		},
		PaletteEntry{
			id:          'palette-builtin-agent-panel'
			title:       'Toggle Command Blocks'
			description: 'Inspect redacted OSC 133 command blocks for the active pane'
			special:     .toggle_agent_panel
		},
		PaletteEntry{
			id:          'palette-builtin-broadcast'
			title:       'Toggle Broadcast Input'
			description: 'Mirror keyboard and paste input to all panes in the active tab'
			special:     .toggle_broadcast_input
		},
	]
	for b in builtins {
		if query.len == 0 || b.title.to_lower().contains(query)
			|| b.description.to_lower().contains(query) {
			entries << b
		}
	}
	for i, command in app.runtime.config.command_palette_entry.items {
		if query.len > 0 && !command.title.to_lower().contains(query)
			&& !command.description.to_lower().contains(query) {
			continue
		}
		entries << PaletteEntry{
			id:          'palette-command-${i}'
			title:       command.title
			description: command.description
			cmd_index:   i
		}
	}
	return entries
}

fn (app &App) palette_view(bounds ui.Rect) ui.Element {
	width := math.max(1, math.min(bounds.width - 24, 460))
	height := math.max(1, math.min(bounds.height - 24, 340))
	entries := app.filtered_palette_entries()
	selected := if entries.len == 0 {
		0
	} else {
		int(math.max(0, math.min(app.palette_selected, entries.len - 1)))
	}
	mut rows := []ui.Element{cap: entries.len}
	selected_style := ui.BoxStyle{ bg: 0x4c566a, radius: 4 }
	for i, entry in entries {
		row_style := if i == selected { selected_style } else { control }
		rows << ui.button(entry.id, entry.title,
			ui.rect(0, f64(rows.len) * 32, width - 24, 30), row_style, foreground)
	}
	placeholder := if app.palette_mode == .themes {
		'Filter themes'
	} else {
		'Find a command'
	}
	return ui.view('palette-overlay', bounds, ui.BoxStyle{ bg: 0x141518 }, [
		ui.view('palette', ui.rect((bounds.width - width) / 2, 12, width, height), panel, [
			ui.text_field_with_change_and_submit('palette-query', 'palette-submit', placeholder,
				app.palette_query, ui.rect(12, 12, width - 24, 32), control, foreground, 0),
			ui.scroll('palette-items', ui.rect(12, 52, width - 24, height - 64), 0x25272b, rows),
		]),
	])
}

fn (mut app App) palette_move_selection(delta int) {
	entries := app.filtered_palette_entries()
	if entries.len == 0 {
		app.palette_selected = 0
		return
	}
	app.palette_selected = ((app.palette_selected + delta) % entries.len + entries.len) % entries.len
	ui.request_refresh()
}

fn (mut app App) palette_execute_selected() {
	entries := app.filtered_palette_entries()
	if entries.len == 0 {
		return
	}
	idx := int(math.max(0, math.min(app.palette_selected, entries.len - 1)))
	app.execute_palette_entry(entries[idx])
}

fn (mut app App) switch_theme(theme_name string) ! {
	mut next := app.runtime.config.clone()
	next.theme = configpkg.ThemePair{
		light: theme_name
		dark:  theme_name
	}
	next.finalize()!
	app.core.update_config(mut app.runtime, &next)!
	app.theme_override = theme_name
	app.toast = 'Theme: ${theme_name}'
}

fn (mut app App) execute_palette_entry(entry PaletteEntry) {
	match entry.special {
		.switch_theme {
			app.palette_mode = .themes
			app.palette_query = ''
			app.palette_selected = 0
			app.theme_names = themepkg.list_themes()
			ui.focus('palette-query')
			ui.request_refresh()
			return
		}
		.save_session {
			app.palette = false
			ui.focus('')
			path := default_session_path() or {
				app.toast = 'Session save failed: ${err}'
				return
			}
			save_session(path, app.capture_session()) or {
				app.toast = 'Session save failed: ${err}'
				return
			}
			app.toast = 'Session saved'
			return
		}
		.restore_session {
			app.palette = false
			ui.focus('')
			path := default_session_path() or {
				app.toast = 'Session restore failed: ${err}'
				return
			}
			state := load_session(path) or {
				app.toast = 'Session restore failed: ${err}'
				return
			}
			store := configpkg.load_trust_store()
			app.restore_session_from_state(state, &store, default_session_trusted_roots()) or {
				app.toast = 'Session restore failed: ${err}'
			}
			return
		}
		.toggle_agent_panel {
			app.palette = false
			ui.focus('')
			app.toggle_agent_panel()
			return
		}
		.toggle_broadcast_input {
			app.palette = false
			ui.focus('')
			_ = app.toggle_broadcast_input()
			return
		}
		.none {}
	}
	if app.palette_mode == .themes && entry.theme_name.len > 0 {
		app.palette = false
		app.palette_mode = .commands
		ui.focus('')
		app.switch_theme(entry.theme_name) or {
			app.toast = 'Theme switch failed: ${err}'
			log.warn(err.msg())
		}
		return
	}
	commands := app.runtime.config.command_palette_entry.items
	if entry.cmd_index < 0 || entry.cmd_index >= commands.len {
		return
	}
	action := commands[entry.cmd_index].action
	app.palette = false
	ui.focus('')
	if action.scope() == .app {
		app.core.perform_action(mut app.runtime, action) or { log.warn(err.msg()) }
	} else if current := app.active_pane() {
		mut pane := unsafe { current }
		pane.surface.perform_binding_action(action) or { log.warn(err.msg()) }
	}
}

fn (mut app App) select_command(id string) {
	if id == 'palette-query' {
		app.palette_query = ui.text(id).clone()
		app.palette_selected = 0
		return
	}
	if id == 'palette-submit' {
		app.palette_execute_selected()
		return
	}
	for entry in app.filtered_palette_entries() {
		if entry.id == id {
			app.execute_palette_entry(entry)
			return
		}
	}
}

fn context_view(frame ui.Rect, bounds ui.Rect) ui.Element {
	labels := ['Copy', 'Paste', 'Find…', 'New Tab', 'Split Right']
	mut rows := []ui.Element{}
	for i, label in labels {
		rows << ui.button('context-${i}', label,
			ui.rect(4, f64(i) * 31 + 4, frame.width - 8, 29), control, foreground)
	}
	return ui.view('', bounds, ui.BoxStyle{ transparent: true }, [
		ui.button('context-dismiss', '', bounds, ui.BoxStyle{ transparent: true }, foreground),
		ui.view('context-menu', frame, panel, rows),
	])
}

fn (mut app App) select_context_item(id string) {
	app.context_menu = none
	mut pane := app.active_pane() or { return }
	action := match id {
		'context-0' { input.Action(input.ActionCopyToClipboard{}) }
		'context-1' { input.Action(input.ActionPasteFromClipboard{}) }
		'context-2' { input.Action(input.ActionStartSearch{}) }
		'context-3' {
			app.new_tab(pane) or { log.warn(err.msg()) }
			return
		}
		'context-4' {
			app.new_split(.right) or { log.warn(err.msg()) }
			return
		}
		else { return }
	}
	pane.surface.perform_binding_action(action) or { log.warn(err.msg()) }
}
