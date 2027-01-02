module core

import input
import inspector as inspectorpkg
import apprt
import terminal
import configpkg
import highlight
import search as searchpkg
import termio as termiopkg
import math
import time
import sync
import osc
import crash
import oniguruma
import renderer as rendererpkg
import eventloop
import font
import os
import security

fn clipboard_set_failure_probe(_ voidptr, _ apprt.Clipboard, _ []apprt.ClipboardContent, _ bool) ! {
	return error('clipboard unavailable')
}

fn test_surface_private_source_tag_layouts_and_ordinals() {
	assert sizeof(MouseReportAction) == 1
	assert [MouseReportAction.press, .release, .motion].map(u8(it)) == [u8(0), 1, 2]
	assert sizeof(WriteScreenLoc) == 1
	assert [WriteScreenLoc.screen, .history, .selection].map(u8(it)) == [u8(0), 1, 2]
	assert sizeof(KeySequenceQueued) == 1
	assert [KeySequenceQueued.flush, .drop].map(u8(it)) == [u8(0), 1]
	assert sizeof(KeySequenceMemory) == 1
	assert [KeySequenceMemory.retain, .free].map(u8(it)) == [u8(0), 1]
	assert sizeof(ScrollDirection) == 1
	assert [ScrollDirection.down_left, .up_right].map(u8(it)) == [u8(0), 1]
}

fn test_input_effect_source_layout_and_ordinals() {
	assert sizeof(apprt.InputEffect) == 1
	assert [apprt.InputEffect.ignored, .consumed, .closed].map(u8(it)) == [u8(0), 1, 2]
}

fn test_desktop_notification_digest_matches_source_wyhash_stream() {
	// Ghostty updates one Wyhash state with title and then body, which is
	// equivalent to hashing their concatenated bytes.
	assert desktop_notification_digest('Compiler', 'Build failed') == u64(0x7bd2dcc36d0783fa)
	assert desktop_notification_digest('', '') == u64(0x0409638ee2bde459)
}

fn test_apprt_color_change_matches_source_supported_targets() {
	palette := apprt_color_change(osc.ColoredTarget{
		target: osc.ColorTargetPalette{ index: 42 }
		color:  osc.RGB{ r: 1, g: 2, b: 3 }
	}) or { panic('palette color change must be supported') }
	assert int(palette.kind) == 42
	assert palette.r == 1
	assert palette.g == 2
	assert palette.b == 3

	dynamic := apprt_color_change(osc.ColoredTarget{
		target: osc.ColorTargetDynamic{ color: .cursor }
		color:  osc.RGB{ r: 4, g: 5, b: 6 }
	}) or { panic('cursor color change must be supported') }
	assert dynamic.kind == .cursor
	assert dynamic.r == 4
	assert dynamic.g == 5
	assert dynamic.b == 6

	assert apprt_color_change(osc.ColoredTarget{
		target: osc.ColorTargetDynamic{ color: .pointer_foreground }
	}) == none
	assert apprt_color_change(osc.ColoredTarget{
		target: osc.ColorTargetSpecial{ color: .bold }
	}) == none
}

fn test_surface_crash_thread_state_carries_main_surface() {
	surface := &Surface{}
	state := surface.crash_thread_state()
	assert state.kind == crash.ThreadType.main
	assert state.surface == voidptr(surface)
}

// Test helper: sets up a 10x5 cell grid with 10x20px cells and 5px padding on all sides.
fn make_test_size() rendererpkg.Size {
	return rendererpkg.Size{
		cell:    rendererpkg.CellSize{ width: 10, height: 20 }
		padding: rendererpkg.Padding{ left: 5, top: 5, right: 5, bottom: 5 }
		screen:  rendererpkg.ScreenSize{ width: 110, height: 110 }
	}
}

// Test helper: creates a Surface with an initialized terminal (avoids nil deref).
fn make_test_surface() Surface {
	mut t := terminal.Terminal.init(terminal.Options{ cols: 80, rows: 24 }) or { panic(err) }
	return Surface{
		renderer_state:  RendererState{
			mutex:     sync.new_mutex()
			terminal_: &t
		}
		renderer_thread: make_test_renderer_thread()
	}
}

// surface_active_pin resolves an active-area point on the surface's screen.
fn surface_active_pin(surf &Surface, x u16, y u32) Pin {
	return surf.renderer_state.terminal_.screens.active.pages.pin(terminal.Point.new(.active,
		terminal.Coordinate{ x: x, y: y })) or { panic('no active pin') }
}

// make_test_renderer_thread provides the mailbox and wakeup state a surface
// sends to, without starting the renderer worker.
fn make_test_renderer_thread() rendererpkg.RendererThread {
	return rendererpkg.RendererThread{
		mailbox: rendererpkg.Mailbox.create() or { panic(err) }
		wakeup:  eventloop.Async.init() or { panic(err) }
	}
}

fn pop_renderer_message(mut surface Surface) rendererpkg.RendererMessage {
	return surface.renderer_thread.mailbox.pop() or { panic('missing renderer message') }
}

fn pop_surface_core_message(mut app App) SurfaceMessageMsg {
	message := app.mailbox.pop() or { panic('missing surface message') }
	match message {
		SurfaceMessageMsg {
			return message
		}
		else {
			panic('unexpected app mailbox message')
		}
	}
}

fn test_search_callback_routes_owned_results_and_ui_state() {
	mut app := App{
		mailbox: MailboxQueue.create() or { panic(err) }
	}
	defer {
		app.mailbox.destroy()
	}
	mut surface := Surface{
		app:             &app
		renderer_thread: make_test_renderer_thread()
	}

	search_callback(searchpkg.EventViewportMatches{
		matches: [highlight.Flattened.empty()]
	}, voidptr(&surface))
	assert app.mailbox.len() == 0
	viewport := pop_renderer_message(mut surface)
	assert viewport is rendererpkg.SearchViewportMatchesMessage
	if viewport is rendererpkg.SearchViewportMatchesMessage {
		assert viewport.matches.len == 1
	}

	search_callback(searchpkg.EventSelectedMatch{
		selected: searchpkg.ThreadSelectedMatch{
			idx:       4
			highlight: highlight.Flattened.empty()
		}
	}, voidptr(&surface))
	selected_render := pop_renderer_message(mut surface)
	assert selected_render is rendererpkg.SearchSelectedMatchMessage
	if selected_render is rendererpkg.SearchSelectedMatchMessage {
		assert selected_render.match_ != none
	}
	selected := pop_surface_core_message(mut app)
	assert voidptr(selected.surface) == voidptr(&surface)
	assert selected.message.kind() == .search_selected
	assert (selected.message as apprt.SurfaceMessageSearchSelected).selected? == 4

	search_callback(searchpkg.EventTotalMatches{
		total: 9
	}, voidptr(&surface))
	total := pop_surface_core_message(mut app)
	assert total.message.kind() == .search_total
	assert (total.message as apprt.SurfaceMessageSearchTotal).total? == 9

	search_callback(searchpkg.EventQuit{}, voidptr(&surface))
	cleared_match := pop_renderer_message(mut surface)
	assert cleared_match is rendererpkg.SearchSelectedMatchMessage
	if cleared_match is rendererpkg.SearchSelectedMatchMessage {
		assert cleared_match.match_ == none
	}
	cleared_viewport := pop_renderer_message(mut surface)
	assert cleared_viewport is rendererpkg.SearchViewportMatchesMessage
	if cleared_viewport is rendererpkg.SearchViewportMatchesMessage {
		assert cleared_viewport.matches.len == 0
	}
	assert surface.renderer_thread.mailbox.pop() == none
	cleared_total := pop_surface_core_message(mut app)
	cleared_selected := pop_surface_core_message(mut app)
	assert cleared_total.message.kind() == .search_total
	assert (cleared_total.message as apprt.SurfaceMessageSearchTotal).total == none
	assert cleared_selected.message.kind() == .search_selected
	assert (cleared_selected.message as apprt.SurfaceMessageSearchSelected).selected == none
}

fn test_derived_config_uses_selection_and_clipboard_maps() {
	mut cfg := configpkg.Config.default_config()
	cfg.selection_word_chars.parse_cli('._')!
	cfg.clipboard_codepoint_map.parse_cli('U+2500=U+002D')!
	cfg.link_previews = .osc8
	mut derived := DerivedConfig.from_config(&cfg)!
	defer { derived.deinit() }
	assert derived.selection_word_chars == [u32(0), u32(`.`), u32(`_`)]
	assert derived.clipboard_codepoint_map.map.list.len == 1
	assert derived.clipboard_codepoint_map.map.list[0].range_start == 0x2500
	assert derived.link_previews == configpkg.LinkPreviews.osc8
}

fn test_surface_command_uses_initial_command_only_for_first_surface() {
	mut cfg := configpkg.Config.default_config()
	cfg.command = configpkg.Command(configpkg.DirectCmd{ direct: ['regular'] })
	cfg.initial_command = configpkg.Command(configpkg.DirectCmd{ direct: ['initial', 'arg'] })
	first := surface_command(&cfg, true) or { panic('missing first command') }
	later := surface_command(&cfg, false) or { panic('missing regular command') }
	assert first.string_val() == 'initial arg'
	assert later.string_val() == 'regular'
}

fn test_surface_initial_title_follows_command_kind() {
	mut cfg := configpkg.Config.default_config()
	direct := configpkg.Command(configpkg.DirectCmd{ direct: ['echo', 'hello'] })
	shell := configpkg.Command(configpkg.ShellCmd{ shell: 'echo hello' })
	assert (surface_initial_title(&cfg, direct) or { '' }) == 'echo'
	assert surface_initial_title(&cfg, shell) == none
	cfg.title = 'configured'
	assert (surface_initial_title(&cfg, direct) or { '' }) == 'configured'
}

fn test_surface_initial_title_uses_full_xdg_command_on_linux() {
	$if linux {
		mut cfg := configpkg.Config.default_config()
		cfg.xdg_terminal_exec = true
		command := configpkg.Command(configpkg.DirectCmd{ direct: ['echo', 'hello world'] })
		assert (surface_initial_title(&cfg, command) or { '' }) == 'echo hello world'
	}
}

fn test_derived_config_preserves_complete_font_configuration() {
	mut cfg := configpkg.Config.default_config()
	cfg.load_string('font-style-bold = Heavy\nfont-variation = wght=350\nfont-codepoint-map = U+E000-U+E001=Symbols\nfont-synthetic-style = no-bold,italic,bold-italic\nadjust-cell-width = 10%\nfreetype-load-flags = no-hinting,force-autohint\n')
	assert cfg.diagnostics.len == 0
	derived := DerivedConfig.from_config(&cfg)!
	assert derived.font.font_style_bold.name_value()? == 'Heavy'
	assert derived.font.font_variation.len == 1
	assert derived.font.font_variation[0].id.str() == 'wght'
	assert derived.font.font_variation[0].value == 350
	assert derived.font.font_codepoint_map.entries.len == 1
	assert derived.font.font_codepoint_map.entries[0].descriptor.family? == 'Symbols'
	assert !derived.font.font_synthetic_style.bold()
	modifier := derived.font.adjust_cell_width or { panic('missing cell-width modifier') }
	assert modifier is font.MetricsModifierPercent
	assert modifier.value == 1.1
	assert !derived.font.freetype_load_flags.hinting()
	assert derived.font.freetype_load_flags.force_autohint()
}

fn test_derived_config_preserves_macos_surface_options() {
	mut cfg := configpkg.Config.default_config()
	cfg.load_string('macos-non-native-fullscreen = visible-menu\nmacos-option-as-alt = right\n')
	assert cfg.diagnostics.len == 0
	derived := DerivedConfig.from_config(&cfg)!
	assert derived.macos_non_native_fullscreen == .visible_menu
	assert derived.macos_option_as_alt? == .right
}

fn test_derived_config_preserves_right_click_action() {
	mut cfg := configpkg.Config.default_config()
	cfg.right_click_action = .copy_or_paste
	derived := DerivedConfig.from_config(&cfg)!
	assert derived.right_click_action == .copy_or_paste
}

fn test_toggle_fullscreen_uses_configured_macos_mode() {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := make_test_surface()
	surf.rt_app = &runtime
	surf.config.macos_non_native_fullscreen = .padded_notch
	assert surf.perform_binding_action(input.ActionToggleFullscreen{})!
	assert runtime.actions.len == 1
	assert runtime.actions[0].action == .toggle_fullscreen
	match runtime.actions[0].target {
		apprt.SurfaceTarget {
			assert runtime.actions[0].target.surface == voidptr(&surf)
		}
		apprt.AppTarget {
			assert false, 'surface binding must retain its surface target'
		}
	}
	assert action_value[apprt.Fullscreen](runtime.actions[0].data) == .macos_non_native_padded_notch
}

fn test_binding_actions_use_canonical_runtime_payloads() {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := make_test_surface()
	surf.rt_app = &runtime
	surf.size.screen = rendererpkg.ScreenSize{ width: 800, height: 600 }

	assert surf.perform_binding_action(input.ActionNewSplit{ value: .auto_ })!
	assert action_value[apprt.SplitDirection](runtime.actions.last().data) == apprt.SplitDirection.right
	surf.size.screen = rendererpkg.ScreenSize{ width: 600, height: 800 }
	assert surf.perform_binding_action(input.ActionNewSplit{ value: .auto_ })!
	assert action_value[apprt.SplitDirection](runtime.actions.last().data) == apprt.SplitDirection.down

	assert surf.perform_binding_action(input.ActionCloseTab{ value: .other })!
	assert action_value[apprt.CloseTabMode](runtime.actions.last().data) == apprt.CloseTabMode.other
	assert surf.perform_binding_action(input.ActionGotoSplit{ value: .left })!
	assert action_value[apprt.GotoSplit](runtime.actions.last().data) == apprt.GotoSplit.left
	assert surf.perform_binding_action(input.ActionGotoWindow{ value: .next })!
	assert action_value[apprt.GotoWindow](runtime.actions.last().data) == apprt.GotoWindow.next
	assert surf.perform_binding_action(input.ActionResizeSplit{ value: input.SplitResizeParameter{ direction: .right, amount: 7 } })!
	assert action_value[apprt.ResizeSplit](runtime.actions.last().data).direction == apprt.ResizeSplitDirection.right
	assert action_value[apprt.ResizeSplit](runtime.actions.last().data).amount == 7
	assert surf.perform_binding_action(input.ActionInspector{ value: .show })!
	assert action_value[apprt.InspectorAction](runtime.actions.last().data) == apprt.InspectorAction.show
	assert surf.perform_binding_action(input.ActionPreviousTab{})!
	assert action_value[apprt.GotoTab](runtime.actions.last().data) == apprt.GotoTab.previous
	assert surf.perform_binding_action(input.ActionGotoTab{ value: 7 })!
	assert int(action_value[apprt.GotoTab](runtime.actions.last().data)) == 7
}

fn test_surface_key_binding_applies_modifier_remap() {
	mut cfg := configpkg.Config.default_config()
	cfg.keybind.set = input.Set{}
	cfg.keybind.set.put(input.Trigger{
		key:  input.TriggerKeyUnicode{ codepoint: u32(`q`) }
		mods: input.Mods.init(false, false, false, true, false, false, input.SideInfo{})
	}, input.ActionQuit{})
	cfg.key_remap.parse('ctrl=super')!
	cfg.key_remap.finalize()

	mut surf := make_test_surface()
	surf.config = DerivedConfig.from_config(&cfg)!
	flags := surf.key_event_is_binding(input.KeyEvent{
		key:    .key_q
		action: .press
		mods:   input.Mods.init(false, true, false, false, false, false, input.SideInfo.init(.left, .left, .left, .left))
		utf8:   'q'
	}) or {
		assert false, 'remapped binding was not found'
		return
	}
	assert !flags.global()
}

fn test_surface_inspector_records_owned_key_and_pty_data() {
	mut surf := make_test_surface()
	surf.activate_inspector()!

	mut event := input.KeyEvent{
		action:              .press
		key:                 .key_x
		utf8:                'x'
		unshifted_codepoint: u32(`x`)
	}
	assert surf.key_callback(event)! == .consumed
	event.utf8 = 'changed'

	insp := surf.inspector or {
		assert false, 'inspector unexpectedly inactive'
		return
	}
	assert insp.key_events.len == 1
	assert insp.key_events[0].event.utf8 == 'x'
	assert insp.key_events[0].pty == [u8(`x`)]

	surf.deactivate_inspector()
}

fn test_all_binding_performs_on_every_surface() ! {
	mut app := App{
		mailbox: MailboxQueue.create()!
	}
	mut runtime_a := apprt.RuntimeApp{
		actions_handled: true
	}
	mut runtime_b := apprt.RuntimeApp{
		actions_handled: true
	}
	mut a := make_test_surface()
	a.app = &app
	a.rt_app = &runtime_a
	mut b := make_test_surface()
	b.app = &app
	b.rt_app = &runtime_b
	app.surfaces = SurfaceList([&SurfaceRef{
		core_surface: &a
	}, &SurfaceRef{
		core_surface: &b
	}])
	a.config.keybind.set.parse_and_put('all:f3=toggle_fullscreen')!

	assert a.key_callback(input.KeyEvent{ action: .press, key: .f3 })! == .consumed
	assert runtime_a.actions.any(it.action == .toggle_fullscreen)
	assert runtime_b.actions.any(it.action == .toggle_fullscreen)
}

fn test_surface_inspector_records_consumed_binding() {
	mut surf := make_test_surface()
	surf.config.keybind.set.put(input.Trigger{
		key: input.TriggerKeyPhysical{ key: .f1 }
	}, input.ActionScrollToTop{})
	surf.config.keybind.set.put(input.Trigger{
		key: input.TriggerKeyPhysical{ key: .f2 }
	}, input.ActionIgnore{})
	surf.activate_inspector()!
	defer {
		surf.deactivate_inspector()
	}

	assert surf.key_callback(input.KeyEvent{ action: .press, key: .f1 })! == .consumed
	// Ghostty returns the ignored effect before recording a consumed binding.
	assert surf.key_callback(input.KeyEvent{ action: .press, key: .f2 })! == .ignored
	insp := surf.inspector or {
		assert false, 'inspector unexpectedly inactive'
		return
	}
	assert insp.key_events.len == 2
	assert insp.key_events[0].binding.len == 1
	assert insp.key_events[0].binding[0].tag() == .scroll_to_top
	assert insp.key_events[0].pty.len == 0
	assert insp.key_events[1].binding.len == 0
}

fn test_surface_inspector_records_mouse_position() {
	mut surf := make_test_surface()
	surf.size = make_test_size()
	surf.activate_inspector()!
	defer {
		surf.deactivate_inspector()
	}

	surf.cursor_pos_callback(apprt.CursorPos{ x: 25, y: 45 }, none)!

	insp := surf.inspector or {
		assert false, 'inspector unexpectedly inactive'
		return
	}
	assert insp.mouse.last_xpos == 25
	assert insp.mouse.last_ypos == 45
	point := insp.mouse.last_point or {
		assert false, 'inspector mouse point was not recorded'
		return
	}
	assert point.x == 2
	assert point.y == 2
}

fn test_surface_mouse_buttons_use_canonical_enum_indices() {
	mut surf := make_test_surface()
	assert surf.mouse.click_state.len == input.mouse_button_max

	surf.mouse_button_callback(.press, .ten, input.Mods{})!
	assert surf.mouse.click_state[int(input.MouseButton.unknown)] == .release
	assert surf.mouse.click_state[int(input.MouseButton.ten)] == .press

	surf.mouse_button_callback(.release, .ten, input.Mods{})!
	assert surf.mouse.click_state[int(input.MouseButton.ten)] == .release
}

fn test_left_click_uses_source_multi_click_selection_state_machine() {
	mut runtime := apprt.RuntimeSurface{ cursor_pos: apprt.CursorPos{ x: 15, y: 15 } }
	mut surf := make_test_surface()
	surf.rt_surface = &runtime
	surf.size = make_test_size()
	surf.config.mouse_interval = u64(10 * time.second)
	surf.renderer_state.terminal_.print_string('one two')!

	assert !surf.mouse_button_callback(.press, .left, input.Mods{})!
	assert surf.mouse.left_click_count == 1
	assert surf.mouse.left_click_screen == .primary
	surf.mouse_button_callback(.release, .left, input.Mods{})!

	assert !surf.mouse_button_callback(.press, .left, input.Mods{})!
	assert surf.mouse.left_click_count == 2
	selection := surf.renderer_state.terminal_.screens.active.selection or {
		assert false, 'double click did not select a word'
		return
	}
	assert selection.contains(surf.renderer_state.terminal_.screens.active, surface_active_pin(&surf,
		1, 0))
	surf.mouse_button_callback(.release, .left, input.Mods{})!

	assert !surf.mouse_button_callback(.press, .left, input.Mods{})!
	assert surf.mouse.left_click_count == 3
	line := surf.renderer_state.terminal_.screens.active.selection or {
		assert false, 'triple click did not select a line'
		return
	}
	assert line.start().y == 0
	assert line.end().y == 0
}

fn test_right_click_context_menu_selects_word_without_consuming() {
	mut runtime := apprt.RuntimeSurface{ cursor_pos: apprt.CursorPos{ x: 15, y: 15 } }
	mut surf := make_test_surface()
	surf.rt_surface = &runtime
	surf.size = make_test_size()
	surf.config.right_click_action = .context_menu
	surf.renderer_state.terminal_.print_string('hello world')!

	assert !surf.mouse_button_callback(.press, .right, input.Mods{})!
	selection := surf.renderer_state.terminal_.screens.active.selection or {
		assert false, 'right click did not select a word'
		return
	}
	assert selection.contains(surf.renderer_state.terminal_.screens.active, surface_active_pin(&surf,
		1, 0))
}

fn test_right_click_copy_or_paste_requests_paste_without_selection() {
	mut runtime := apprt.RuntimeSurface{ cursor_pos: apprt.CursorPos{ x: 15, y: 15 } }
	mut surf := make_test_surface()
	surf.rt_surface = &runtime
	surf.size = make_test_size()
	surf.config.right_click_action = .copy_or_paste

	assert surf.mouse_button_callback(.press, .right, input.Mods{})!
	assert runtime.requests.len == 1
	assert runtime.requests[0].clipboard == .standard
	assert runtime.requests[0].request is apprt.ClipboardRequestPaste
}

fn test_mouse_shift_capture_uses_terminal_override_then_config_default() {
	mut surf := make_test_surface()
	surf.config.mouse_shift_capture = .false_
	surf.renderer_state.terminal_.flags.set_mouse_shift_capture(.null_)
	assert !surf.mouse_shift_capture(false)

	surf.config.mouse_shift_capture = .true_
	assert surf.mouse_shift_capture(false)

	surf.renderer_state.terminal_.flags.set_mouse_shift_capture(.false_)
	assert !surf.mouse_shift_capture(false)
	surf.config.mouse_shift_capture = .false_
	surf.renderer_state.terminal_.flags.set_mouse_shift_capture(.true_)
	assert surf.mouse_shift_capture(false)

	surf.config.mouse_shift_capture = .never
	assert !surf.mouse_shift_capture(false)
	surf.config.mouse_shift_capture = .always
	surf.renderer_state.terminal_.flags.set_mouse_shift_capture(.false_)
	assert surf.mouse_shift_capture(false)
}

fn test_surface_pwd_returns_an_owned_copy() {
	mut surf := make_test_surface()
	surf.renderer_state.terminal_.set_pwd('/first')!
	pwd := surf.pwd() or {
		assert false, 'surface pwd was missing'
		return
	}
	surf.renderer_state.terminal_.set_pwd('/second')!
	assert pwd == '/first'
	assert surf.pwd()? == '/second'
}

fn test_text_binding_decodes_zig_escapes_before_writing() {
	mut surf := make_test_surface()
	assert surf.perform_binding_action(input.ActionText{ value: 'line\\n\\x41' })!
	assert surf.io.messages.len == 1
	assert surf.io.messages[0].kind() == .write_small
	assert surf.io.messages[0].write_slice().bytestr() == 'line\nA'
}

fn test_long_text_binding_uses_allocated_write() {
	mut surf := make_test_surface()
	text := 'x'.repeat(129)
	assert surf.perform_binding_action(input.ActionText{ value: text })!
	assert surf.io.messages.len == 1
	assert surf.io.messages[0].kind() == .write_alloc
	assert surf.io.messages[0].write_slice().bytestr() == text
}

fn test_oversized_csi_binding_is_rejected_without_truncation() {
	mut surf := make_test_surface()
	action := input.ActionCsi{ value: 'x'.repeat(127) }
	surf.perform_binding_action(action) or {
		assert err.msg() == 'binding sequence exceeds 128 bytes'
		assert surf.io.messages.len == 0
		return
	}
	assert false, 'oversized CSI binding unexpectedly succeeded'
}

fn test_csi_binding_accepts_exact_fixed_buffer_size_without_truncation() {
	mut surf := make_test_surface()
	action := input.ActionCsi{ value: 'x'.repeat(126) }
	assert surf.perform_binding_action(action)!
	assert surf.io.messages.len == 1
	assert surf.io.messages[0].kind() == .write_alloc
	assert surf.io.messages[0].write_slice().len == 128
}

fn test_invalid_text_binding_is_handled_without_writing() {
	mut surf := make_test_surface()
	assert surf.perform_binding_action(input.ActionText{ value: '\\q' })!
	assert surf.io.messages.len == 0
}

fn test_cursor_key_binding_selects_sequence_from_terminal_mode() {
	mut surf := make_test_surface()
	action := input.ActionCursorKey{ value: input.CursorKey{ normal: '\x1b[A', application: '\x1bOA' } }
	assert surf.perform_binding_action(action)!
	assert surf.io.messages.last().write_slice().bytestr() == '\x1b[A'

	surf.renderer_state.terminal_.modes.set(.cursor_keys, true)
	assert surf.perform_binding_action(action)!
	assert surf.io.messages.last().write_slice().bytestr() == '\x1bOA'
}

fn test_grid_size_basic() {
	s := make_test_size()
	g := s.grid()
	// usable: 110 - 5 - 5 = 100 width, 110 - 5 - 5 = 100 height
	// cols = 100 / 10 = 10, rows = 100 / 20 = 5
	assert g.columns == 10
	assert g.rows == 5
}

fn test_grid_size_large_padding() {
	s := rendererpkg.Size{
		cell:    rendererpkg.CellSize{ width: 10, height: 10 }
		padding: rendererpkg.Padding{ left: 50, top: 50, right: 50, bottom: 50 }
		screen:  rendererpkg.ScreenSize{ width: 100, height: 100 }
	}
	g := s.grid()
	// Ghostty's renderer grid always retains at least one cell per axis.
	assert g.columns == 1
	assert g.rows == 1
}

fn test_screen_size_equals() {
	a := rendererpkg.ScreenSize{ width: 100, height: 200 }
	b := rendererpkg.ScreenSize{ width: 100, height: 200 }
	c := rendererpkg.ScreenSize{ width: 100, height: 201 }
	assert a.equals(b) == true
	assert a.equals(c) == false
}

fn test_coordinate_eql() {
	a := Coordinate{ x: 5, y: 10 }
	b := Coordinate{ x: 5, y: 10 }
	c := Coordinate{ x: 5, y: 11 }
	assert a.eql(b) == true
	assert a.eql(c) == false
}

fn test_scroll_amount_direction() {
	up := ScrollAmount{ delta: 5 }
	down := ScrollAmount{ delta: -3 }
	zero := ScrollAmount{ delta: 0 }

	assert up.direction() == .up_right
	assert down.direction() == .down_left
	assert zero.direction() == .up_right // zero is non-negative
}

fn test_scroll_amount_magnitude() {
	up := ScrollAmount{ delta: 5 }
	down := ScrollAmount{ delta: -3 }
	zero := ScrollAmount{ delta: 0 }

	assert up.magnitude() == 5
	assert down.magnitude() == 3
	assert zero.magnitude() == 0
}

fn test_pos_to_viewport_basic() {
	mut surf := Surface{
		size: make_test_size()
	}
	// Cell at (15, 25): subtract 5px padding -> (10, 20) -> cell (1, 1)
	coord := surf.pos_to_viewport(15.0, 25.0)
	assert coord.x == 1
	assert coord.y == 1
}

fn test_pos_to_viewport_origin() {
	mut surf := Surface{
		size: make_test_size()
	}
	// At padding boundary: (5, 5) -> (0, 0) -> cell (0, 0)
	coord := surf.pos_to_viewport(5.0, 5.0)
	assert coord.x == 0
	assert coord.y == 0
}

fn test_pos_to_viewport_negative() {
	mut surf := Surface{
		size: make_test_size()
	}
	// Negative coords should clamp to 0
	coord := surf.pos_to_viewport(-10.0, -10.0)
	assert coord.x == 0
	assert coord.y == 0
}

fn test_pos_to_viewport_last_cell() {
	mut surf := Surface{
		size: make_test_size()
	}
	// Last cell: x = 5 + 9*10 = 95, y = 5 + 4*20 = 85
	coord := surf.pos_to_viewport(95.0, 85.0)
	assert coord.x == 9
	assert coord.y == 4
}

fn test_pos_to_viewport_clamps_to_grid() {
	surf := Surface{
		size: make_test_size()
	}
	coord := surf.pos_to_viewport(10000.0, 10000.0)
	assert coord.x == 9
	assert coord.y == 4
}

fn test_input_effect_values() {
	assert apprt.InputEffect.ignored != apprt.InputEffect.consumed
	assert apprt.InputEffect.consumed != apprt.InputEffect.closed
	assert apprt.InputEffect.ignored != apprt.InputEffect.closed
}

fn test_needs_confirm_quit_readonly() {
	surf := Surface{
		readonly: true
	}
	assert surf.needs_confirm_quit() == true
}

fn test_needs_confirm_quit_child_exited() {
	surf := Surface{
		child_exited: true
	}
	assert surf.needs_confirm_quit() == false
}

fn test_needs_confirm_quit_config_always() {
	surf := Surface{
		config: DerivedConfig{
			confirm_close_surface: .always
		}
	}
	assert surf.needs_confirm_quit() == true
}

fn test_needs_confirm_quit_config_false() {
	surf := Surface{
		config: DerivedConfig{
			confirm_close_surface: .false_
		}
	}
	assert surf.needs_confirm_quit() == false
}

fn test_needs_confirm_quit_config_true_nil_mutex_and_nil_terminal() {
	surf := Surface{
		config: DerivedConfig{
			confirm_close_surface: .true_
		}
	}
	assert surf.needs_confirm_quit() == true
}

fn test_needs_confirm_quit_config_true_handles_nil_screen_with_mutex() {
	mut mu := sync.new_mutex()
	mut term := terminal.Terminal{}
	surf := Surface{
		config:         DerivedConfig{
			confirm_close_surface: .true_
		}
		renderer_state: RendererState{
			mutex:     mu
			terminal_: &term
		}
	}
	// With nil active screen, cursor_is_at_prompt returns false so confirm is required.
	assert surf.needs_confirm_quit() == true
}

fn resize_stress_worker(mu &sync.Mutex, term &terminal.Terminal) {
	mut m := unsafe { mu }
	mut t := unsafe { term }
	for i in 0 .. 50 {
		m.lock()
		t.resize(u16(40 + (i % 40)), u16(12 + (i % 12))) or {}
		m.unlock()
	}
}

fn test_needs_confirm_quit_config_true_locks_renderer_state_mutex() {
	mu := sync.new_mutex()
	mut term := terminal.Terminal.init(terminal.Options{ cols: 80, rows: 24 })!
	defer {
		term.deinit()
	}
	surf := Surface{
		config:         DerivedConfig{
			confirm_close_surface: .true_
		}
		renderer_state: RendererState{
			mutex:     mu
			terminal_: &term
		}
	}
	// Run concurrent resizes under the mutex while calling needs_confirm_quit.
	done := spawn resize_stress_worker(mu, &term)
	for _ in 0 .. 50 {
		_ = surf.needs_confirm_quit()
	}
	done.wait()
}

fn test_scaled_padding() {
	cfg := DerivedConfig{
		window_padding_top:    10
		window_padding_bottom: 20
		window_padding_left:   15
		window_padding_right:  5
	}
	// At 72 DPI, scaling factor is 1.0 (72/72)
	p := cfg.scaled_padding(72.0, 72.0)
	assert p.top == 10
	assert p.bottom == 20
	assert p.left == 15
	assert p.right == 5
}

fn test_scaled_padding_2x() {
	cfg := DerivedConfig{
		window_padding_top:    10
		window_padding_bottom: 20
		window_padding_left:   15
		window_padding_right:  5
	}
	// At 144 DPI, scaling factor is 2.0 (144/72)
	p := cfg.scaled_padding(144.0, 144.0)
	assert p.top == 20
	assert p.bottom == 40
	assert p.left == 30
	assert p.right == 10
}

fn test_preedit_width() {
	p := Preedit{
		codepoints: [
			PreeditCodepoint{ codepoint: 0x3042, wide: true }, // あ (wide)
			PreeditCodepoint{ codepoint: 0x61, wide: false }, // a (narrow)
			PreeditCodepoint{ codepoint: 0x4e16, wide: true }, // 世 (wide)
		]
	}
	assert p.width() == 5 // 2 + 1 + 2
}

fn test_preedit_width_empty() {
	p := Preedit{
		codepoints: []
	}
	assert p.width() == 0
}

fn test_preedit_callback_uses_unicode_width_table() {
	mut surf := make_test_surface()
	text := 'a' + rune(0x0301).str() + rune(0x4e16).str()
	surf.preedit_callback(text)!
	preedit := surf.renderer_state.preedit or {
		assert false, 'preedit was not installed'
		return
	}
	// The combining acute accent has width zero and is omitted. The CJK
	// character width comes from the pinned generated Unicode table.
	assert preedit.codepoints.len == 2
	assert preedit.codepoints[0].codepoint == `a`
	assert !preedit.codepoints[0].wide
	assert preedit.codepoints[1].codepoint == 0x4e16
	assert preedit.codepoints[1].wide
}

fn test_hide_show_mouse() {
	mut surf := Surface{}
	assert surf.mouse.hidden == false

	surf.hide_mouse()
	assert surf.mouse.hidden == true

	// Calling hide again should be a no-op
	surf.hide_mouse()
	assert surf.mouse.hidden == true

	surf.show_mouse()
	assert surf.mouse.hidden == false

	// Calling show again should be a no-op
	surf.show_mouse()
	assert surf.mouse.hidden == false
}

fn test_mouse_pressure_callback_no_change() ! {
	mut surf := make_test_surface()
	surf.mouse.pressure_stage = .normal
	// Same stage should be a no-op
	surf.mouse_pressure_callback(.normal, 0.5)!
	assert surf.mouse.pressure_stage == .normal
}

fn test_mouse_pressure_callback_change() ! {
	mut surf := make_test_surface()
	surf.mouse.pressure_stage = .none_
	surf.mouse_pressure_callback(.deep, 0.9)!
	assert surf.mouse.pressure_stage == .deep
}

fn test_mouse_pressure_deep_selects_word_at_original_click_pin() ! {
	mut surf := make_test_surface()
	surf.config.selection_word_chars = [u32(` `)]
	surf.renderer_state.terminal_.print_string('left right') or { panic(err) }
	surf.mouse.click_state[int(input.MouseButton.left)] = .press
	surf.mouse.left_click_pin = surf.renderer_state.terminal_.screens.active.pages.track_pin(surface_active_pin(&surf,
		1, 0))!

	surf.mouse_pressure_callback(.deep, 0.9)!
	selection := surf.renderer_state.terminal_.screens.active.selection or {
		assert false, 'deep pressure should select the clicked word'
		return
	}
	assert selection.start().x == 0
	assert selection.end().x == 3
}

fn test_focus_callback_same_state() ! {
	mut surf := make_test_surface()
	surf.focused = true
	// Same focus state should be a no-op
	surf.focus_callback(true)!
	assert surf.focused == true
}

fn test_focus_callback_change() ! {
	mut surf := make_test_surface()
	surf.focused = true
	surf.focus_callback(false)!
	assert surf.focused == false
}

fn test_focus_callback_releases_pressed_key_and_modifiers() ! {
	mut runtime_surface := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_surface = &runtime_surface
	surf.focused = true
	surf.pressed_key = KeyEvent{
		key:    .key_a
		action: .press
		mods:   input.Mods.init(true, true, false, false, false, false, input.SideInfo{})
		utf8:   ''
	}
	surf.focus_callback(false)!
	assert surf.pressed_key == none
	assert surf.mouse.mods.empty()
}

fn test_key_release_preserves_held_modifiers_for_focus_loss() ! {
	mut runtime_surface := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_surface = &runtime_surface
	surf.pressed_key = KeyEvent{
		key:  .key_a
		mods: input.Mods.init(true, false, false, false, false, false, input.SideInfo{})
	}
	effect := surf.key_callback(KeyEvent{
		key:    .key_a
		action: .release
		mods:   input.Mods.init(true, false, false, false, false, false, input.SideInfo{})
	})!
	assert effect == .ignored
	pending := surf.pressed_key or {
		assert false, 'held modifier state was discarded'
		return
	}
	assert pending.key == .unidentified
	assert pending.mods.shift()
}

fn test_modifier_key_updates_mouse_shape() ! {
	mut runtime := apprt.RuntimeApp{}
	mut surf := make_test_surface()
	surf.rt_app = &runtime
	surf.config.mouse_shift_capture = .always
	surf.renderer_state.terminal_.flags.set_mouse_event(.normal)
	effect := surf.key_callback(KeyEvent{
		key:  .shift_left
		mods: input.Mods.init(true, false, false, false, false, false, input.SideInfo{})
	})!
	assert effect == .ignored
	assert runtime.actions.len == 1
	assert runtime.actions[0].action == .mouse_shape
	assert action_value[terminal.MouseShape](runtime.actions[0].data) == .text
}

fn test_modifier_key_refreshes_link_hover() ! {
	mut runtime_app := apprt.RuntimeApp{}
	mut runtime_surface := apprt.RuntimeSurface{
		cursor_pos: apprt.CursorPos{ x: 6, y: 6 }
	}
	mut surf := make_test_surface()
	surf.size = make_test_size()
	surf.rt_app = &runtime_app
	surf.rt_surface = &runtime_surface
	surf.config.link_previews = .true_
	surf.config.links = [DerivedConfigLink{
		regex:     oniguruma.Regex.init(r'http://a', oniguruma.Options{}, oniguruma.Encoding.utf8(),
			oniguruma.Syntax.default_(), none)!
		action:    .open
		highlight: input.LinkHighlightHover{}
	}]
	defer { surf.config.links[0].regex.deinit() }
	mut stream := surf.renderer_state.terminal_.vt_stream()
	stream.next_slice('http://a'.bytes())!

	mods := input.ctrl_or_super_mods(input.Mods{})
	key := if mods.super_() { input.Key.meta_left } else { input.Key.control_left }
	effect := surf.key_callback(KeyEvent{
		key:  key
		mods: mods
	})!
	assert effect == .ignored
	assert surf.mouse.over_link
	assert runtime_app.actions.len == 2
	assert runtime_app.actions[0].action == .mouse_shape
	assert action_value[terminal.MouseShape](runtime_app.actions[0].data) == .pointer
	assert runtime_app.actions[1].action == .mouse_over_link
	assert action_value[apprt.MouseOverLink](runtime_app.actions[1].data).url == 'http://a'
}

fn test_focus_callback_always_reveals_mouse() ! {
	mut runtime := apprt.RuntimeApp{}
	mut surf := make_test_surface()
	surf.rt_app = &runtime
	surf.focused = true
	surf.mouse.hidden = true
	surf.focus_callback(false)!
	assert !surf.mouse.hidden
	assert runtime.actions.len == 1
	assert runtime.actions[0].action == .mouse_visibility
	assert action_value[apprt.MouseVisibility](runtime.actions[0].data) == .visible
}

fn test_content_scale_callback_unchanged_dpi_is_noop() ! {
	mut surf := make_test_surface()
	surf.font_size.xdpi = u16(default_dpi)
	surf.font_size.ydpi = u16(default_dpi)
	surf.content_scale_callback(apprt.ContentScale{ x: 1, y: 1 })!
	assert surf.font_size.xdpi == u16(default_dpi)
	assert surf.font_size.ydpi == u16(default_dpi)
}

fn test_compute_font_dpi_fractional_and_text_scaling() {
	base := f64(default_dpi)
	// Exact rounding on fractional display scales (1.25, 1.5, 2.0).
	for scale in [f32(1.0), 1.25, 1.5, 2.0] {
		xdpi, ydpi := compute_font_dpi(apprt.ContentScale{ x: scale, y: scale }, 1.0)
		expected := u16(math.round(f64(scale) * base))
		assert xdpi == expected
		assert ydpi == expected
	}
	// Combined Hyprland 1.25 display scale * 1.1818 GTK text-scaling-factor.
	xdpi, ydpi := compute_font_dpi(apprt.ContentScale{ x: 1.25, y: 1.25 }, 1.1818)
	expected_combined := u16(math.round(1.25 * base * 1.1818))
	assert xdpi == expected_combined
	assert ydpi == expected_combined

	// Invalid / non-positive text scaling factor falls back to 1.0.
	bx, by := compute_font_dpi(apprt.ContentScale{ x: 1.25, y: 1.25 }, 0.0)
	assert bx == u16(math.round(1.25 * base))
	assert by == bx
	nx, ny := compute_font_dpi(apprt.ContentScale{ x: 1.25, y: 1.25 }, f32(math.nan()))
	assert nx == u16(math.round(1.25 * base))
	assert ny == nx
}

fn test_size_callback_no_change() ! {
	mut surf := make_test_surface()
	surf.size = rendererpkg.Size{
		screen: rendererpkg.ScreenSize{ width: 800, height: 600 }
		cell:   rendererpkg.CellSize{ width: 10, height: 20 }
	}
	// Same size should be a no-op (no error)
	surf.size_callback(apprt.SurfaceSize{ width: 800, height: 600 })!
}

fn test_color_scheme_callback_no_change() ! {
	mut surf := make_test_surface()
	surf.config_conditional_state = ConditionalState{ theme: .dark }
	// Same scheme should be a no-op
	surf.color_scheme_callback(.dark)!
	assert surf.config_conditional_state.theme == .dark
}

fn test_color_scheme_callback_change() ! {
	mut runtime := apprt.RuntimeApp{}
	mut surf := make_test_surface()
	surf.rt_app = &runtime
	surf.config_conditional_state = ConditionalState{ theme: .dark }
	surf.color_scheme_callback(.light)!
	assert surf.config_conditional_state.theme == .light
	assert runtime.actions.len == 1
	assert runtime.actions[0].action == .reload_config
	assert action_value[apprt.ReloadConfig](runtime.actions[0].data).soft
}

fn test_secure_input_actions_preserve_on_off_and_toggle() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := make_test_surface()
	surf.rt_app = &runtime

	assert surf.perform_binding_action(input.ActionToggleSecureInput{})!
	assert action_value[apprt.SecureInput](runtime.actions.last().data) == .toggle
	runtime.actions.clear()

	surf.password_input(true)!
	assert action_value[apprt.SecureInput](runtime.actions.last().data) == .on
	surf.password_input(false)!
	assert action_value[apprt.SecureInput](runtime.actions.last().data) == .off
}

fn test_surface_binding_reload_requests_hard_app_reload() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := make_test_surface()
	surf.rt_app = &runtime

	assert surf.perform_binding_action(input.ActionReloadConfig{})!
	assert runtime.actions.len == 1
	assert runtime.actions[0].target is apprt.AppTarget
	assert runtime.actions[0].action == .reload_config
	assert !action_value[apprt.ReloadConfig](runtime.actions[0].data).soft
}

fn test_child_exited_no_wait() {
	mut app_runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surface_runtime := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_app = &app_runtime
	surf.rt_surface = &surface_runtime
	surf.config = DerivedConfig{
		wait_after_command:               false
		abnormal_command_exit_runtime_ms: 500
	}
	assert surf.child_exited == false
	surf.child_exited_handler(apprt.ChildExited{ runtime_ms: 1000, exit_code: 0 })
	assert surf.child_exited == true
	assert app_runtime.actions.len == 1
	assert app_runtime.actions[0].action == .show_child_exited
	assert action_value[apprt.ChildExited](app_runtime.actions[0].data).runtime_ms == 1000
	assert action_value[apprt.ChildExited](app_runtime.actions[0].data).exit_code == 0
	assert surface_runtime.closed
}

fn test_child_exited_abnormal_native_banner_stops_fallback() {
	mut app_runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surface_runtime := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_app = &app_runtime
	surf.rt_surface = &surface_runtime
	surf.config = DerivedConfig{
		wait_after_command:               false
		abnormal_command_exit_runtime_ms: 500
	}
	surf.child_exited_handler(apprt.ChildExited{ runtime_ms: 100, exit_code: 127 })
	assert app_runtime.actions.len == 1
	assert action_value[apprt.ChildExited](app_runtime.actions[0].data) == apprt.ChildExited{
		exit_code:  127
		runtime_ms: 100
	}
	assert !surface_runtime.closed
}

fn test_child_exited_abnormal_terminal_fallback() {
	mut app_runtime := apprt.RuntimeApp{}
	mut surface_runtime := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_app = &app_runtime
	surf.rt_surface = &surface_runtime
	surf.config = DerivedConfig{
		abnormal_command_exit_runtime_ms: 500
	}
	surf.io.impl.backend.exec.subprocess.args = ['missing-command', '--flag']
	surf.child_exited_handler(apprt.ChildExited{ runtime_ms: 100, exit_code: 127 })
	mut terminal_state := surf.renderer_state.terminal_
	text := terminal_state.plain_string() or { panic(err) }
	assert text.contains('Witty failed to launch the requested command:')
	assert text.contains('missing-command --flag')
	assert text.contains('Runtime: 100 ms')
	$if !macos {
		assert text.contains('Exit Code: 127')
	}
	assert text.contains('Press any key to close the window.')
	assert !terminal_state.modes.get(.cursor_visible)
	assert !surface_runtime.closed
}

fn test_child_exited_retains_u64_runtime() ! {
	mut app_runtime := apprt.RuntimeApp{}
	mut surface_runtime := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_app = &app_runtime
	surf.rt_surface = &surface_runtime
	surf.config = DerivedConfig{
		wait_after_command:               true
		abnormal_command_exit_runtime_ms: 500
	}
	// Truncating this runtime to 32 bits would make it look like a 100 ms
	// abnormal exit.
	surf.handle_message(apprt.ChildExited{
		runtime_ms: (u64(1) << 32) + 100
		exit_code:  127
	})!
	mut terminal_state := surf.renderer_state.terminal_
	text := terminal_state.plain_string() or { panic(err) }
	assert text.contains('Process exited. Press any key to close the terminal.')
	assert !text.contains('Witty failed to launch the requested command:')
	assert !terminal_state.modes.get(.cursor_visible)
	assert !surface_runtime.closed
}

fn test_selection_scroll_tick_inactive() ! {
	mut surf := Surface{
		selection_scroll_active: false
	}
	// Should return immediately without error
	surf.selection_scroll_tick()!
}

fn test_selection_scroll_tick_no_click() ! {
	mut surf := Surface{
		selection_scroll_active: true
	}
	surf.mouse.left_click_count = 0
	// Should return immediately without error
	surf.selection_scroll_tick()!
}

fn test_selection_scroll_stops_after_screen_switch() ! {
	mut runtime := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_surface = &runtime
	surf.selection_scroll_active = true
	surf.mouse.left_click_count = 1
	surf.mouse.left_click_screen = .primary
	surf.renderer_state.terminal_.switch_screen(.alternate)!

	surf.selection_scroll_tick()!
	assert surf.io.messages.len == 1
	assert surf.io.messages[0].kind() == .selection_scroll
	assert !(surf.io.messages[0] as termiopkg.MessageSelectionScroll).value
}

fn test_complete_clipboard_paste_empty() ! {
	mut surf := Surface{}
	// Empty data should return immediately
	surf.complete_clipboard_paste('', true)!
}

fn test_complete_clipboard_paste_encodes_non_bracketed_newlines() ! {
	mut surf := make_test_surface()
	surf.complete_clipboard_paste('one\ntwo', true)!
	assert surf.io.messages.len == 1
	assert surf.io.messages[0].kind() == .write_alloc
	assert surf.io.messages[0].write_slice().bytestr() == 'one\rtwo'
}

fn test_complete_clipboard_paste_encodes_bracketed_fences() ! {
	mut surf := make_test_surface()
	surf.renderer_state.terminal_.modes.set(.bracketed_paste, true)
	surf.complete_clipboard_paste('one\ntwo', true)!
	assert surf.io.messages.len == 3
	assert surf.io.messages.map(it.write_slice().bytestr()).join('') == '\x1b[200~one\ntwo\x1b[201~'
}

fn test_complete_clipboard_paste_rejects_unsafe_text() {
	mut surf := make_test_surface()
	surf.config.clipboard_paste_protection = true
	surf.complete_clipboard_paste('one\ntwo', false) or {
		assert err.msg() == 'UnsafePaste'
		assert surf.io.messages.len == 0
		return
	}
	assert false, 'expected UnsafePaste'
}

fn test_runtime_clipboard_request_preserves_source_and_request() ! {
	mut runtime := apprt.RuntimeSurface{}
	request := apprt.ClipboardRequestOsc52Read{
		clipboard: .primary
	}
	assert runtime.clipboard_request(.standard, request)!
	assert runtime.requests.len == 1
	assert runtime.requests[0].clipboard == .standard
	assert runtime.requests[0].request == apprt.ClipboardRequest(request)
}

fn test_complete_clipboard_request_osc52_read() ! {
	mut surf := make_test_surface()
	surf.config.clipboard_read = .allow
	surf.complete_clipboard_request(apprt.ClipboardRequestOsc52Read{
		clipboard: .selection
	}, 'hello', false)!
	assert surf.io.messages.len == 1
	assert surf.io.messages[0].write_slice().bytestr() == '\x1b]52;s;aGVsbG8=\x1b\\'
}

fn test_complete_clipboard_read_osc52_replies_to_empty_clipboard() ! {
	mut surf := make_test_surface()
	surf.config.clipboard_read = .allow
	surf.complete_clipboard_read_osc52('', .primary, false)!
	assert surf.io.messages.len == 1
	assert surf.io.messages[0].write_slice().bytestr() == '\x1b]52;p;\x1b\\'
}

fn test_start_clipboard_request_rejects_denied_osc52_read() ! {
	mut runtime := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_surface = &runtime
	surf.config.clipboard_read = .deny
	assert !surf.start_clipboard_request(.standard, apprt.ClipboardRequestOsc52Read{
		clipboard: .standard
	})!
	assert runtime.requests.len == 0
}

fn test_complete_clipboard_request_osc52_read_requires_confirmation() {
	mut surf := make_test_surface()
	surf.config.clipboard_read = .ask
	surf.complete_clipboard_request(apprt.ClipboardRequestOsc52Read{
		clipboard: .standard
	}, 'hello', false) or {
		assert err.msg() == 'UnauthorizedPaste'
		assert surf.io.messages.len == 0
		return
	}
	assert false, 'expected UnauthorizedPaste'
}

fn test_complete_clipboard_request_osc52_write() ! {
	mut surf := make_test_surface()
	mut runtime := apprt.RuntimeSurface{}
	surf.rt_surface = &runtime
	surf.complete_clipboard_request(apprt.ClipboardRequestOsc52Write{
		clipboard: .primary
	}, 'hello', true)!
	assert runtime.clipboards[.primary][0].mime == 'text/plain'
	assert runtime.clipboards[.primary][0].data == 'hello'
}

fn test_end_key_sequence_no_queued() {
	mut runtime := apprt.RuntimeApp{}
	mut surf := Surface{ rt_app: &runtime }
	// With no queued items, should just clear sequence_set
	surf.keyboard.sequence_queued = []
	surf.end_key_sequence(.flush, .retain)
	assert surf.keyboard.sequence_set == none
	assert runtime.actions.len == 1
	assert runtime.actions[0].action == .key_sequence
	assert action_value[apprt.KeySequence](runtime.actions[0].data) is apprt.KeySequenceEnd
}

fn test_end_key_sequence_flush_preserves_allocated_write() {
	mut runtime := apprt.RuntimeApp{}
	mut surf := Surface{ rt_app: &runtime }
	data := 'x'.repeat(80)
	surf.keyboard.sequence_queued << termiopkg.WriteReq.init(data.bytes())

	surf.end_key_sequence(.flush, .retain)

	assert surf.keyboard.sequence_queued.len == 0
	assert surf.io.messages.len == 1
	assert surf.io.messages[0].kind() == .write_alloc
	assert surf.io.messages[0].write_slice().bytestr() == data
}

fn test_deactivate_all_key_tables_empty() ! {
	mut surf := Surface{}
	// Empty table stack should return false
	result := surf.deactivate_all_key_tables()!
	assert result == false
}

fn test_deactivate_all_key_tables_action_payload() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := Surface{ rt_app: &runtime }
	surf.keyboard.table_stack << KeyTableEntry{ name: 'copy-mode' }
	assert surf.deactivate_all_key_tables()!
	assert surf.keyboard.table_stack.len == 0
	assert runtime.actions.len == 1
	assert runtime.actions[0].action == .key_table
	assert action_value[apprt.KeyTable](runtime.actions[0].data).tag() == .deactivate_all
}

fn test_deactivate_key_table_action_payload() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := Surface{ rt_app: &runtime }
	surf.keyboard.table_stack << KeyTableEntry{ name: 'copy-mode' }
	assert surf.perform_binding_action(input.ActionDeactivateKeyTable{})!
	assert surf.keyboard.table_stack.len == 0
	assert runtime.actions.len == 1
	assert runtime.actions[0].action == .key_table
	assert action_value[apprt.KeyTable](runtime.actions[0].data).tag() == .deactivate
}

fn test_balance_padding_if_needed_disabled() {
	mut surf := Surface{
		config: DerivedConfig{
			window_padding_balance: .false_
		}
	}
	// Should return immediately without modifying padding
	original_padding := surf.size.padding
	surf.balance_padding_if_needed()
	assert surf.size.padding.top == original_padding.top
}

fn test_balance_padding_basic() {
	mut s := rendererpkg.Size{
		screen:  rendererpkg.ScreenSize{ width: 120, height: 120 }
		cell:    rendererpkg.CellSize{ width: 10, height: 20 }
		padding: rendererpkg.Padding{}
	}
	explicit := rendererpkg.Padding{ left: 5, top: 5, right: 5, bottom: 5 }
	s.set_padding(explicit, .true_)
	// The explicit padding is installed before calculating the 11x5 grid.
	// Balancing the remaining 10x20 pixels produces 5 horizontal and 10
	// vertical pixels, exactly as renderer.Size.balancePadding does.
	assert s.padding == rendererpkg.Padding{ left: 5, right: 5, top: 10, bottom: 10 }
}

fn test_pin_eql() {
	a := Pin{ x: 3, y: 7 }
	b := Pin{ x: 3, y: 7 }
	c := Pin{ x: 4, y: 7 }
	assert a.eql(b) == true
	assert a.eql(c) == false
}

fn test_pin_before() {
	a := Pin{ x: 0, y: 0 }
	b := Pin{ x: 1, y: 0 }
	c := Pin{ x: 0, y: 1 }
	assert a.before(b) == true
	assert b.before(a) == false
	assert a.before(c) == true
	assert c.before(a) == false
}

fn test_terminal_selection_eql() {
	s1 := TermSelection.init(Pin{ x: 0, y: 0 }, Pin{ x: 5, y: 2 }, false)
	s2 := TermSelection.init(Pin{ x: 0, y: 0 }, Pin{ x: 5, y: 2 }, false)
	s3 := TermSelection.init(Pin{ x: 0, y: 0 }, Pin{ x: 5, y: 3 }, false)
	assert s1.eql(s2) == true
	assert s1.eql(s3) == false
}

fn test_closing_action() {
	assert closing_action(input.ActionCloseSurface{}) == true
	assert closing_action(input.ActionCloseWindow{}) == true
	assert closing_action(input.ActionCloseTab{}) == true
	assert closing_action(input.ActionIgnore{}) == false
	assert closing_action(input.ActionReset{}) == false
}

fn test_has_selection() {
	mut surf := make_test_surface()
	assert surf.has_selection() == false

	surf.renderer_state.terminal_.screens.active.select(TermSelection.init(surface_active_pin(&surf,
		0, 0), surface_active_pin(&surf, 5, 0), false)) or { panic(err) }
	assert surf.has_selection() == true
}

fn test_selection_string_distinguishes_no_selection_from_empty_selection() ! {
	mut surf := make_test_surface()
	assert surf.selection_string()!.value == none

	surf.renderer_state.terminal_.screens.active.select(TermSelection.init(surface_active_pin(&surf,
		0, 0), surface_active_pin(&surf, 0, 0), false))!
	selection_result := surf.selection_string()!
	selection := selection_result.value or {
		assert false, 'an existing empty selection must not become none'
		return
	}
	assert selection == ''
}

fn test_osc52_base64_validation_and_noncanonical_padding() {
	assert decode_osc52_base64('aGVsbG8=')? == 'hello'
	assert decode_osc52_base64('Zh==')? == 'f'
	assert decode_osc52_base64('AA!A') == none
	assert decode_osc52_base64('Zg=') == none
	assert decode_osc52_base64('Zg===') == none
	assert decode_osc52_base64('====') == none
}

fn test_clipboard_write_ignores_invalid_base64() ! {
	mut runtime := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_surface = &runtime

	surf.clipboard_write('AA!A', .standard)!
	assert runtime.clipboards.len == 0
	surf.clipboard_write('aGVsbG8=', .standard)!
	assert runtime.clipboards[.standard][0].data == 'hello'
	surf.clipboard_write('', .standard)!
	assert runtime.clipboards[.standard][0].data == ''
}

fn test_clipboard_write_absorbs_runtime_failure_and_honors_deny() ! {
	mut failing_runtime := apprt.RuntimeSurface{ set_clipboard_fn: clipboard_set_failure_probe }
	mut surf := make_test_surface()
	surf.rt_surface = &failing_runtime
	surf.clipboard_write('aGVsbG8=', .standard)!

	mut denied_runtime := apprt.RuntimeSurface{}
	surf.rt_surface = &denied_runtime
	surf.config.clipboard_write = .deny
	surf.clipboard_write('aGVsbG8=', .standard)!
	assert denied_runtime.clipboards.len == 0
}

fn test_surface_dump_text_public_wrapper_and_text_lifecycle() {
	mut runtime := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_surface = &runtime
	surf.size = make_test_size()
	surf.renderer_state.mutex = sync.new_mutex()
	defer {
		surf.renderer_state.mutex.destroy()
		surf.renderer_state.mutex = unsafe { nil }
	}

	mut stream := surf.renderer_state.terminal_.vt_stream()
	stream.next_slice('hello'.bytes())!
	mut dumped := surf.dump_text(TermSelection.init(surface_active_pin(&surf, 0, 0), surface_active_pin(&surf,
		4, 0), false))!
	assert dumped.text == 'hello'
	dumped.deinit()
	assert dumped.text == ''
	assert dumped.viewport == none
}

// Our screen size is 10x5 cells that are 10x20 px, with 5px padding on
// all sides. Returns the click and drag pins with their pixel x positions.
fn mouse_selection_test_input(screen &terminal.Screen, click_x f64, click_y u32, drag_x f64, drag_y u32) (Pin, Pin, u32, u32) {
	size := make_test_size()
	click_pin := screen.pages.pin(terminal.Point.new(.viewport, terminal.Coordinate{
		x: u16(math.floor(click_x))
		y: click_y
	})) or { panic('unreachable') }
	drag_pin := screen.pages.pin(terminal.Point.new(.viewport, terminal.Coordinate{
		x: u16(math.floor(drag_x))
		y: drag_y
	})) or { panic('unreachable') }

	cell_width_f64 := f64(size.cell.width)
	click_x_pos := u32(math.floor(click_x * cell_width_f64)) + size.padding.left
	drag_x_pos := u32(math.floor(drag_x * cell_width_f64)) + size.padding.left
	return click_pin, drag_pin, click_x_pos, drag_x_pos
}

// We hold both ctrl and alt for rectangular select so that this test is
// platform agnostic.
fn mouse_selection_test_mods(rect bool) input.Mods {
	mods := input.Mods.init(false, rect, rect, false, false, false, input.SideInfo{})
	assert rect == is_rectangle_select_state(mods)
	return mods
}

fn check_mouse_selection(click_x f64, click_y u32, drag_x f64, drag_y u32, start_x u16, start_y u32, end_x u16, end_y u32, rect bool) {
	mut screen := terminal.Screen.init(10, 5, 0) or { panic(err) }
	defer { screen.deinit() }
	mods := mouse_selection_test_mods(rect)
	click_pin, drag_pin, click_x_pos, drag_x_pos := mouse_selection_test_input(&screen,
		click_x, click_y, drag_x, drag_y)

	start_pin := screen.pages.pin(terminal.Point.new(.viewport, terminal.Coordinate{
		x: start_x
		y: start_y
	})) or { panic('unreachable') }
	end_pin := screen.pages.pin(terminal.Point.new(.viewport, terminal.Coordinate{
		x: end_x
		y: end_y
	})) or { panic('unreachable') }

	sel := mouse_selection(click_pin, drag_pin, click_x_pos, drag_x_pos, mods, make_test_size()) or {
		assert false, 'expected a selection'
		return
	}
	assert !sel.tracked()
	assert sel.rectangle == rect
	assert sel.start().eql(start_pin)
	assert sel.end().eql(end_pin)
}

// Like `check_mouse_selection` but checks that the resulting selection is none.
fn mouse_selection_is_null(click_x f64, click_y u32, drag_x f64, drag_y u32, rect bool) {
	mut screen := terminal.Screen.init(10, 5, 0) or { panic(err) }
	defer { screen.deinit() }
	mods := mouse_selection_test_mods(rect)
	click_pin, drag_pin, click_x_pos, drag_x_pos := mouse_selection_test_input(&screen,
		click_x, click_y, drag_x, drag_y)
	assert mouse_selection(click_pin, drag_pin, click_x_pos, drag_x_pos, mods, make_test_size()) == none
}

fn test_surface_selection_logic() {
	// -- LTR
	// single cell selection
	check_mouse_selection(3.0, 3, 3.9, 3, 3, 3, 3, 3, false)
	// including click and drag pin cells
	check_mouse_selection(3.0, 3, 5.9, 3, 3, 3, 5, 3, false)
	// including click pin cell but not drag pin cell
	check_mouse_selection(3.0, 3, 5.0, 3, 3, 3, 4, 3, false)
	// including drag pin cell but not click pin cell
	check_mouse_selection(3.9, 3, 5.9, 3, 4, 3, 5, 3, false)
	// including neither click nor drag pin cells
	check_mouse_selection(3.9, 3, 5.0, 3, 4, 3, 4, 3, false)
	// empty selection (single cell on only left half)
	mouse_selection_is_null(3.0, 3, 3.1, 3, false)
	// empty selection (single cell on only right half)
	mouse_selection_is_null(3.8, 3, 3.9, 3, false)
	// empty selection (between two cells, not crossing threshold)
	mouse_selection_is_null(3.9, 3, 4.0, 3, false)

	// -- RTL
	// single cell selection
	check_mouse_selection(3.9, 3, 3.0, 3, 3, 3, 3, 3, false)
	// including click and drag pin cells
	check_mouse_selection(5.9, 3, 3.0, 3, 5, 3, 3, 3, false)
	// including click pin cell but not drag pin cell
	check_mouse_selection(5.9, 3, 3.9, 3, 5, 3, 4, 3, false)
	// including drag pin cell but not click pin cell
	check_mouse_selection(5.0, 3, 3.0, 3, 4, 3, 3, 3, false)
	// including neither click nor drag pin cells
	check_mouse_selection(5.0, 3, 3.9, 3, 4, 3, 4, 3, false)
	// empty selection (single cell on only left half)
	mouse_selection_is_null(3.1, 3, 3.0, 3, false)
	// empty selection (single cell on only right half)
	mouse_selection_is_null(3.9, 3, 3.8, 3, false)
	// empty selection (between two cells, not crossing threshold)
	mouse_selection_is_null(4.0, 3, 3.9, 3, false)

	// -- Wrapping
	// LTR, wrap excluded cells
	check_mouse_selection(9.9, 2, 0.0, 4, 0, 3, 9, 3, false)
	// RTL, wrap excluded cells
	check_mouse_selection(0.0, 4, 9.9, 2, 9, 3, 0, 3, false)
}

fn test_surface_rectangle_selection_logic() {
	// -- LTR
	// single column selection
	check_mouse_selection(3.0, 2, 3.9, 4, 3, 2, 3, 4, true)
	// including click and drag pin columns
	check_mouse_selection(3.0, 2, 5.9, 4, 3, 2, 5, 4, true)
	// including click pin column but not drag pin column
	check_mouse_selection(3.0, 2, 5.0, 4, 3, 2, 4, 4, true)
	// including drag pin column but not click pin column
	check_mouse_selection(3.9, 2, 5.9, 4, 4, 2, 5, 4, true)
	// including neither click nor drag pin columns
	check_mouse_selection(3.9, 2, 5.0, 4, 4, 2, 4, 4, true)
	// empty selection (single column on only left half)
	mouse_selection_is_null(3.0, 2, 3.1, 4, true)
	// empty selection (single column on only right half)
	mouse_selection_is_null(3.8, 2, 3.9, 4, true)
	// empty selection (between two columns, not crossing threshold)
	mouse_selection_is_null(3.9, 2, 4.0, 4, true)

	// -- RTL
	// single column selection
	check_mouse_selection(3.9, 2, 3.0, 4, 3, 2, 3, 4, true)
	// including click and drag pin columns
	check_mouse_selection(5.9, 2, 3.0, 4, 5, 2, 3, 4, true)
	// including click pin column but not drag pin column
	check_mouse_selection(5.9, 2, 3.9, 4, 5, 2, 4, 4, true)
	// including drag pin column but not click pin column
	check_mouse_selection(5.0, 2, 3.0, 4, 4, 2, 3, 4, true)
	// including neither click nor drag pin columns
	check_mouse_selection(5.0, 2, 3.9, 4, 4, 2, 4, 4, true)
	// empty selection (single column on only left half)
	mouse_selection_is_null(3.1, 2, 3.0, 4, true)
	// empty selection (single column on only right half)
	mouse_selection_is_null(3.9, 2, 3.8, 4, true)
	// empty selection (between two columns, not crossing threshold)
	mouse_selection_is_null(4.0, 2, 3.9, 4, true)

	// -- Wrapping
	// LTR, do not wrap
	check_mouse_selection(9.9, 2, 0.0, 4, 9, 2, 0, 4, true)
	// RTL, do not wrap
	check_mouse_selection(0.0, 4, 9.9, 2, 0, 4, 9, 2, true)
}

fn encode_test_key(mut surf Surface, ev KeyEvent) ?termiopkg.WriteReq {
	mut inspector_event := inspectorpkg.KeyEvent{}
	return surf.encode_key(ev, false, mut inspector_event)
}

fn test_encode_key_copies_pty_data_to_inspector_event() {
	mut surf := make_test_surface()
	mut inspector_event := inspectorpkg.KeyEvent{}
	req := surf.encode_key(KeyEvent{
		key:    .key_a
		action: .press
		utf8:   'a'
	}, true, mut inspector_event) or {
		assert false, 'expected write req'
		return
	}
	assert inspector_event.pty == req.slice()
}

fn test_encode_key_text() {
	mut surf := make_test_surface()
	ev := KeyEvent{
		key:    .key_a
		action: .press
		utf8:   'a'
	}
	req := encode_test_key(mut surf, ev) or {
		assert false, 'expected write req'
		return
	}
	assert req.slice().len > 0
	assert req.slice()[0] == u8(`a`)
}

fn test_encode_key_escape() {
	mut surf := make_test_surface()
	ev := KeyEvent{
		key:    .escape
		action: .press
		utf8:   ''
	}
	req := encode_test_key(mut surf, ev) or {
		assert false, 'expected write req'
		return
	}
	assert req.slice().len == 1
	assert req.slice()[0] == 0x1b
}

fn test_encode_key_no_output() {
	mut surf := make_test_surface()
	ev := KeyEvent{
		key:    .shift_left
		action: .press
		utf8:   ''
	}
	req := encode_test_key(mut surf, ev)
	assert req == none
}

fn test_encode_key_honors_ignore_keypad_with_numlock_mode() {
	mut surf := make_test_surface()
	surf.renderer_state.terminal_.modes.set(.keypad_keys, true)
	surf.renderer_state.terminal_.modes.set(.ignore_keypad_with_numlock, true)
	req := encode_test_key(mut surf, KeyEvent{
		key:  .numpad_1
		utf8: '1'
	}) or {
		assert false, 'expected write req'
		return
	}
	assert req.slice().bytestr() == '1'
}

fn test_scroll_callback_uses_precision_multiplier_and_accumulates_pixels() {
	mut surf := make_test_surface()
	surf.config.smooth_scrollback = false
	surf.size.cell = rendererpkg.CellSize{ width: 10, height: 10 }
	surf.config.mouse_scroll_multiplier = configpkg.MouseScrollMultiplier{
		precision: 2
		discrete:  3
	}
	surf.scroll_callback(0, 2, input.ScrollMods.init(true, .none_))!
	assert surf.mouse.pending_scroll_y == 4
	surf.scroll_callback(0, 3, input.ScrollMods.init(true, .none_))!
	assert surf.mouse.pending_scroll_y == 0
}

fn test_scroll_callback_blocked_precision_does_not_consume_discrete_tick() ! {
	mut surf := make_test_surface()
	surf.size.cell = rendererpkg.CellSize{ width: 10, height: 10 }
	surf.config.mouse_scroll_multiplier = configpkg.MouseScrollMultiplier{ precision: 1, discrete: 1 }
	mut t := surf.renderer_state.terminal_
	t.scroll_up(3)!
	precise := input.ScrollMods.init(true, .none_)
	discrete := input.ScrollMods.init(false, .none_)
	bottom := t.screens.active.pages.scrollbar().offset
	assert bottom == 3

	// Blocked at the bottom, then reverse with one wheel tick.
	surf.scroll_callback(0, -6, precise)!
	surf.scroll_callback(0, 1, discrete)!
	assert t.screens.active.pages.scrollbar().offset == bottom - 1
	assert surf.mouse.pending_scroll_y == 0

	// Reach the top with a whole-row movement and six excess pixels.
	surf.scroll_callback(0, 26, precise)!
	assert t.screens.active.pages.scrollbar().offset == 0
	assert t.smooth_scroll.viewport_offset_px == 0
	surf.scroll_callback(0, -1, discrete)!
	assert t.screens.active.pages.scrollbar().offset == 1
	assert surf.mouse.pending_scroll_y == 0
}

fn test_scroll_callback_clamps_reversal_and_honors_native_momentum() ! {
	mut surf := make_test_surface()
	surf.size.cell = rendererpkg.CellSize{ width: 10, height: 10 }
	surf.config.mouse_scroll_multiplier = configpkg.MouseScrollMultiplier{ precision: 1, discrete: 1 }
	mut t := surf.renderer_state.terminal_
	t.scroll_up(3)!
	precise := input.ScrollMods.init(true, .none_)
	surf.scroll_callback(0, -6, precise)!
	assert t.smooth_scroll.viewport_offset_px == 0
	surf.scroll_callback(0, 4, precise)!
	assert t.smooth_scroll.viewport_offset_px == -4
	surf.config.scroll_momentum = false
	surf.scroll_callback(0, 3, input.ScrollMods.init(true, .changed))!
	assert t.smooth_scroll.viewport_offset_px == -4
	surf.config.scroll_momentum = true
	surf.scroll_callback(0, 7, input.ScrollMods.init(true, .changed))!
	assert t.smooth_scroll.viewport_offset_px == -1
	surf.scroll_callback(0, 1, input.ScrollMods.init(false, .none_))!
	assert t.smooth_scroll.viewport_offset_px == 0
	surf.config.smooth_scrollback = false
	surf.scroll_callback(0, 2, precise)!
	assert t.smooth_scroll.viewport_offset_px == 0
}

fn test_scroll_callback_preserves_partial_cells_across_sgr_wheel_reports() {
	mut runtime := apprt.RuntimeSurface{ cursor_pos: apprt.CursorPos{ x: 15, y: 25 } }
	mut surf := make_test_surface()
	surf.rt_surface = &runtime
	surf.size = make_test_size()
	surf.config.mouse_reporting = true
	surf.renderer_state.terminal_.flags.set_mouse_event(.normal)
	surf.renderer_state.terminal_.flags.set_mouse_format(.sgr)
	precise := input.ScrollMods.init(true, .none_)
	surf.scroll_callback(16, -32, precise)!
	assert surf.mouse.pending_scroll_x == 6
	assert surf.mouse.pending_scroll_y == -12
	surf.scroll_callback(4, -8, precise)!
	assert surf.mouse.pending_scroll_x == 0
	assert surf.mouse.pending_scroll_y == 0
	assert surf.io.messages.len == 4
	for i in [0, 2] {
		assert surf.io.messages[i].write_slice().bytestr() == '\x1b[<65;2;2M'
		assert surf.io.messages[i + 1].write_slice().bytestr() == '\x1b[<66;2;2M'
	}
}

fn test_scroll_callback_alternate_screen_emits_cursor_sequences() {
	mut surf := make_test_surface()
	surf.size.cell = rendererpkg.CellSize{ width: 10, height: 10 }
	mut term := surf.renderer_state.terminal_
	term.switch_screen(.alternate)!
	term.modes.set(.cursor_keys, true)
	surf.scroll_callback(0, 0.1, input.ScrollMods{})!
	assert surf.io.messages.len == 3
	for msg in surf.io.messages {
		assert msg.kind() == .write_stable
		assert msg.write_slice().bytestr() == '\x1bOA'
	}
}

fn test_scroll_callback_reports_horizontal_wheel_buttons() {
	mut runtime := apprt.RuntimeSurface{}
	mut surf := make_test_surface()
	surf.rt_surface = &runtime
	surf.size = make_test_size()
	surf.config.mouse_reporting = true
	surf.renderer_state.terminal_.flags.set_mouse_event(.normal)
	surf.scroll_callback(2, 0, input.ScrollMods{})!
	assert surf.io.messages.len == 2
	for msg in surf.io.messages {
		assert msg.kind() in [.write_small, .write_alloc]
		assert msg.write_slice().len > 0
	}
}

fn test_copy_selection_to_standard_clipboard() ! {
	mut surf := make_test_surface()
	mut runtime := apprt.RuntimeSurface{}
	surf.rt_surface = &runtime
	surf.renderer_state.terminal_.print_string('hello') or { panic(err) }
	start := surface_active_pin(&surf, 0, 0)
	end := surface_active_pin(&surf, 4, 0)
	surf.copy_selection_to_clipboards(terminal.Selection.init(start, end, false), [
		.standard,
	], .plain)!
	contents := runtime.clipboards[.standard]
	assert contents.len == 1
	assert contents[0].mime == 'text/plain'
	assert contents[0].data == 'hello'
}

fn test_copy_selection_mixed_to_requested_clipboards() ! {
	mut surf := make_test_surface()
	mut runtime := apprt.RuntimeSurface{}
	surf.rt_surface = &runtime
	surf.renderer_state.terminal_.print_string('hello') or { panic(err) }
	start := surface_active_pin(&surf, 0, 0)
	end := surface_active_pin(&surf, 4, 0)
	surf.copy_selection_to_clipboards(terminal.Selection.init(start, end, false), [
		.standard,
		.selection,
	], .mixed)!
	for loc in [apprt.Clipboard.standard, .selection] {
		contents := runtime.clipboards[loc]
		assert contents.len == 2
		assert contents[0].mime == 'text/plain'
		assert contents[0].data == 'hello'
		assert contents[1].mime == 'text/html'
		assert contents[1].data.contains('hello')
	}
}

fn test_copy_url_to_clipboard_uses_configured_trailing_space_policy() ! {
	mut surf := make_test_surface()
	surf.size = make_test_size()
	surf.config.clipboard_trim_trailing_spaces = false
	surf.config.links = [DerivedConfigLink{
		regex:     oniguruma.Regex.init(r'http://a   ', oniguruma.Options{}, oniguruma.Encoding.utf8(),
			oniguruma.Syntax.default_(), none)!
		action:    .open
		highlight: input.LinkHighlightHover{}
	}]
	defer { surf.config.links[0].regex.deinit() }
	surf.mouse.over_link = true
	mut runtime := apprt.RuntimeSurface{
		cursor_pos: apprt.CursorPos{ x: 6, y: 6 }
	}
	surf.rt_surface = &runtime
	mut stream := surf.renderer_state.terminal_.vt_stream()
	stream.next_slice('http://a   '.bytes())!

	assert surf.perform_binding_action(input.ActionCopyUrlToClipboard{})!
	contents := runtime.clipboards[.standard]
	assert contents.len == 1
	assert contents[0].data == 'http://a   '
}

fn test_copy_url_to_clipboard_absorbs_runtime_failure() ! {
	mut surf := make_test_surface()
	surf.size = make_test_size()
	surf.config.links = [DerivedConfigLink{
		regex:     oniguruma.Regex.init(r'http://a', oniguruma.Options{}, oniguruma.Encoding.utf8(),
			oniguruma.Syntax.default_(), none)!
		action:    .open
		highlight: input.LinkHighlightHover{}
	}]
	defer { surf.config.links[0].regex.deinit() }
	surf.mouse.over_link = true
	mut runtime := apprt.RuntimeSurface{
		cursor_pos:       apprt.CursorPos{ x: 6, y: 6 }
		set_clipboard_fn: clipboard_set_failure_probe
	}
	surf.rt_surface = &runtime
	mut stream := surf.renderer_state.terminal_.vt_stream()
	stream.next_slice('http://a'.bytes())!

	assert !surf.perform_binding_action(input.ActionCopyUrlToClipboard{})!
}

fn test_copy_title_to_clipboard_absorbs_runtime_failure_as_handled() ! {
	mut surf := make_test_surface()
	mut runtime := apprt.RuntimeSurface{
		title:            'title'
		set_clipboard_fn: clipboard_set_failure_probe
	}
	surf.rt_surface = &runtime

	assert surf.perform_binding_action(input.ActionCopyTitleToClipboard{})!
}

fn test_mouse_link_preview_forwards_untrimmed_url() ! {
	mut surf := make_test_surface()
	surf.size = make_test_size()
	surf.config.link_previews = .true_
	surf.config.links = [DerivedConfigLink{
		regex:     oniguruma.Regex.init(r'http://a   ', oniguruma.Options{}, oniguruma.Encoding.utf8(),
			oniguruma.Syntax.default_(), none)!
		action:    .open
		highlight: input.LinkHighlightHover{}
	}]
	defer { surf.config.links[0].regex.deinit() }
	mut runtime := apprt.RuntimeApp{}
	surf.rt_app = &runtime
	mut stream := surf.renderer_state.terminal_.vt_stream()
	stream.next_slice('http://a   '.bytes())!

	surf.mouse_refresh_links(apprt.CursorPos{ x: 6, y: 6 }, Coordinate{ x: 0, y: 0 }, false)!
	assert surf.mouse.over_link
	assert surf.renderer_state.terminal_.screens.active.dirty.hyperlink_hover()
	assert runtime.actions.len == 2
	assert runtime.actions[0].action == .mouse_shape
	assert runtime.actions[1].action == .mouse_over_link
	assert action_value[apprt.MouseOverLink](runtime.actions[1].data).url == 'http://a   '
}

fn test_process_links_does_not_apply_clipboard_trimming() ! {
	mut surf := make_test_surface()
	surf.size = make_test_size()
	surf.config.clipboard_trim_trailing_spaces = true
	surf.config.links = [DerivedConfigLink{
		regex:     oniguruma.Regex.init(r'http://a   ', oniguruma.Options{}, oniguruma.Encoding.utf8(),
			oniguruma.Syntax.default_(), none)!
		action:    .open
		highlight: input.LinkHighlightHover{}
	}]
	defer { surf.config.links[0].regex.deinit() }
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	surf.rt_app = &runtime
	mut stream := surf.renderer_state.terminal_.vt_stream()
	stream.next_slice('http://a   '.bytes())!

	assert surf.process_links(apprt.CursorPos{ x: 6, y: 6 })!
	assert runtime.actions.len == 1
	assert runtime.actions[0].action == .open_url
	assert action_value[apprt.OpenUrl](runtime.actions[0].data).url == 'http://a   '
}

fn test_clear_screen_binding_requests_history_clear() ! {
	mut surf := make_test_surface()
	assert surf.perform_binding_action(input.ActionClearScreen{})!
	assert surf.io.messages.len == 1
	if surf.io.messages[0] is termiopkg.MessageClearScreen {
		assert surf.io.messages[0].history
	} else {
		assert false, 'expected a clear-screen message'
	}
}

struct RuntimeCallbackProbe {
mut:
	action_kind apprt.ActionKey
	clipboard   apprt.Clipboard
	closed      bool
	confirmed   bool
}

fn runtime_action_probe(data voidptr, action apprt.RuntimeAction) !bool {
	mut probe := unsafe { &RuntimeCallbackProbe(data) }
	probe.action_kind = action.action
	return true
}

fn runtime_action_failure(_ voidptr, _ apprt.RuntimeAction) !bool {
	return error('runtime action failed')
}

fn test_surface_best_effort_notifications_ignore_runtime_errors() {
	mut runtime := apprt.RuntimeApp{
		action_fn: runtime_action_failure
	}
	mut surf := Surface{
		rt_app: &runtime
	}
	mut failed := false
	surf.handle_message(apprt.SurfaceMessageRingBell{}) or { failed = true }
	assert !failed
	surf.handle_message(osc.ProgressReport{}) or { failed = true }
	assert !failed
}

fn test_surface_ring_bell_uses_monotonic_rate_limit() ! {
	mut runtime := apprt.RuntimeApp{}
	mut surf := Surface{
		rt_app: &runtime
	}
	surf.handle_message(apprt.SurfaceMessageRingBell{})!
	first := surf.last_bell_time or {
		assert false, 'bell did not store a timestamp'
		return
	}
	surf.handle_message(apprt.SurfaceMessageRingBell{})!
	assert surf.last_bell_time? >= first
	assert runtime.actions.len == 1
}

fn runtime_close_probe(data voidptr, confirm bool) {
	mut probe := unsafe { &RuntimeCallbackProbe(data) }
	probe.closed = true
	probe.confirmed = confirm
}

fn runtime_scale_probe(data voidptr) !apprt.ContentScale {
	_ = data
	return apprt.ContentScale{ x: 2, y: 3 }
}

fn runtime_env_probe(data voidptr) !map[string]string {
	_ = data
	return {
		'WITTY_TEST_ENV': 'runtime'
	}
}

fn runtime_supports_clipboard_probe(data voidptr, clipboard apprt.Clipboard) bool {
	mut probe := unsafe { &RuntimeCallbackProbe(data) }
	probe.clipboard = clipboard
	return clipboard == .primary
}

fn test_runtime_callbacks_override_headless_storage() ! {
	mut probe := RuntimeCallbackProbe{}
	mut app := apprt.RuntimeApp{
		user_data: &probe
		action_fn: runtime_action_probe
	}
	assert app.perform_action(apprt.Target(apprt.AppTarget{}), .ring_bell, apprt.ActionVoid{})!
	assert probe.action_kind == .ring_bell
	assert app.actions.len == 0

	mut surface := apprt.RuntimeSurface{
		user_data:             &probe
		close_fn:              runtime_close_probe
		content_scale_fn:      runtime_scale_probe
		supports_clipboard_fn: runtime_supports_clipboard_probe
		default_env_fn:        runtime_env_probe
	}
	surface.close(true)
	assert probe.closed
	assert probe.confirmed
	assert !surface.closed
	assert surface.get_content_scale()! == apprt.ContentScale{ x: 2, y: 3 }
	assert surface.supports_clipboard(.primary)
	assert probe.clipboard == .primary
	assert !surface.supports_clipboard(.selection)
	assert probe.clipboard == .selection
	assert surface.default_termio_env()!['WITTY_TEST_ENV'] == 'runtime'
}

fn test_runtime_surface_clones_configured_default_environment() ! {
	surface := apprt.RuntimeSurface{
		default_env: {
			'WITTY_TEST_ENV': 'configured'
		}
	}
	mut env := surface.default_termio_env()!
	env['WITTY_TEST_ENV'] = 'changed'
	assert surface.default_env['WITTY_TEST_ENV'] == 'configured'
}

fn test_open_url_preserves_content_kind_for_runtime() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surface := make_test_surface()
	surface.rt_app = &runtime
	test_path := os.join_path(os.temp_dir(), 'export.html')
	surface.open_url(apprt.OpenUrl{
		kind: .html
		url:  test_path
	})!

	assert runtime.actions.len == 1
	assert runtime.actions[0].action == .open_url
	assert action_value[apprt.OpenUrl](runtime.actions[0].data).kind == .html
	assert action_value[apprt.OpenUrl](runtime.actions[0].data).url == security.canonicalize_path(test_path)!
}

fn test_command_finished_preserves_duration_and_exit_code() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := make_test_surface()
	surf.rt_app = &runtime
	surf.command_timer = time.sys_mono_now() - 1_234_567
	surf.handle_message(apprt.SurfaceMessageStopCommand{ exit_code: u8(7) })!

	assert surf.command_timer == none
	assert runtime.actions.len == 1
	assert runtime.actions[0].action == .command_finished
	assert action_value[apprt.CommandFinished](runtime.actions[0].data).exit_code? == 7
	assert action_value[apprt.CommandFinished](runtime.actions[0].data).duration.duration >= 1_234_567
}

// The source reads an action's value as `value.<field>`; V needs the variant.
fn action_value[T](v apprt.ActionValue) T {
	if v is T {
		return v
	}
	panic('action value is not the expected variant')
}

fn command_finished_failure_probe(_ voidptr, action apprt.RuntimeAction) !bool {
	if action.action == .command_finished {
		return error('notification callback failed')
	}
	return true
}

fn test_command_finished_notification_failure_does_not_abort_message_dispatch() ! {
	mut runtime := apprt.RuntimeApp{ action_fn: command_finished_failure_probe }
	mut surf := make_test_surface()
	surf.rt_app = &runtime
	surf.handle_message(apprt.SurfaceMessageStartCommand{})!
	surf.handle_message(apprt.SurfaceMessageStopCommand{ exit_code: 7 })!
	assert surf.command_timer == none
	// Later mailbox work must remain processable after a best-effort notification.
	surf.handle_message(apprt.SurfaceMessageSearchTotal{ total: 9 })!
	assert surf.command_timer == none
}

fn test_surface_open_url_enforces_uri_allowlist() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := make_test_surface()
	surf.rt_app = &runtime

	for blocked in ['javascript:alert(1)', 'data:text/html,<script>', 'vbscript:msgbox(1)',
		'smb://server/share', 'file://remote-host/etc/passwd'] {
		if _ := surf.open_url(apprt.OpenUrl{ kind: .unknown, url: blocked }) {
			assert false, 'expected Surface.open_url to reject ${blocked}'
		}
	}
	assert runtime.actions.len == 0

	// Headless surface without an interactive confirmation handler rejects unconfirmed file://.
	if _ := surf.open_url(apprt.OpenUrl{ kind: .unknown, url: 'file:///etc/passwd' }) {
		assert false, 'expected unconfirmed file:// to be rejected when headless'
	}

	// Interactive runtime with action_fn receives local file:// so UI can prompt.
	mut interactive := apprt.RuntimeApp{
		user_data: &RuntimeCallbackProbe{}
		action_fn: runtime_action_probe
	}
	surf.rt_app = &interactive
	surf.open_url(apprt.OpenUrl{ kind: .unknown, url: 'file:///tmp/safe.txt' })!
}

fn test_derived_font_config_equal_skips_redundant_font_reloads() ! {
	cfg_a := Config.default_config()
	mut cfg_b := Config.default_config()
	cfg_b.cursor_opacity = 0.4

	da := DerivedConfig.from_config(&cfg_a)!
	db := DerivedConfig.from_config(&cfg_b)!
	assert derived_font_config_equal(&da.font, &db.font)

	mut cfg_c := Config.default_config()
	cfg_c.font_family = ['DejaVu Sans Mono']
	dc := DerivedConfig.from_config(&cfg_c)!
	assert !derived_font_config_equal(&da.font, &dc.font)
}

fn test_live_config_reload_updates_font_size_even_after_zoom() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut app := App.create()!
	defer {
		app.deinit()
	}
	mut surf := make_test_surface()
	surf.app = app
	surf.rt_app = &runtime
	mut rt_surface := apprt.RuntimeSurface{
		content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
	}
	surf.rt_surface = &rt_surface
	surf.font_size = DesiredSize{ points: 12.0, xdpi: 96, ydpi: 96 }
	surf.config.original_font_size = 12.0

	// Simulate Ctrl+= zoom: reload with the same config font-size keeps the zoomed size.
	surf.font_size_adjusted = true
	surf.font_size.points = 15.0
	mut same_cfg := Config.default_config()
	same_cfg.font_size = 12.0
	surf.update_config(&same_cfg)!
	assert surf.font_size_adjusted
	assert surf.font_size.points == 15.0

	// Editing font-size in config and reloading must override prior zoom and acquire a new grid.
	mut changed_cfg := Config.default_config()
	changed_cfg.font_size = 19.0
	surf.update_config(&changed_cfg)!
	assert !surf.font_size_adjusted
	assert surf.font_size.points == 19.0
	assert surf.font_grid != unsafe { nil }

	// Drain queued renderer mailbox messages (simulating RendererThread handling FontGridMessage).
	mut saw_font_grid := 0
	mut saw_resize := 0
	mut saw_change_cfg := 0
	for {
		msg := surf.renderer_thread.mailbox.pop() or { break }
		match msg {
			rendererpkg.FontGridMessage {
				saw_font_grid++
				if msg.set != unsafe { nil } && msg.old_key.font_size.points > 0 {
					mut set := unsafe { msg.set }
					set.deref(msg.old_key)
				}
			}
			rendererpkg.ResizeMessage {
				saw_resize++
			}
			rendererpkg.ChangeConfigMessage {
				saw_change_cfg++
			}
			else {}
		}
	}
	assert saw_font_grid == 2
	assert saw_resize == 2
	assert saw_change_cfg == 2
	app.font_grid_set.deref(surf.font_grid_key)
	surf.font_grid = unsafe { nil }
}

fn test_live_config_reload_rebuilds_font_grid_on_font_family_change() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut app := App.create()!
	defer {
		app.deinit()
	}
	mut surf := make_test_surface()
	surf.app = app
	surf.rt_app = &runtime
	mut rt_surface := apprt.RuntimeSurface{
		content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
	}
	surf.rt_surface = &rt_surface
	surf.font_size = DesiredSize{ points: 13.0, xdpi: 96, ydpi: 96 }
	surf.config.original_font_size = 13.0

	mut cfg_a := Config.default_config()
	cfg_a.font_size = 13.0
	surf.update_config(&cfg_a)!
	first_key := surf.font_grid_key

	mut cfg_b := Config.default_config()
	cfg_b.font_size = 13.0
	cfg_b.font_family = ['DejaVu Sans Mono']
	surf.update_config(&cfg_b)!
	assert surf.font_grid != unsafe { nil }
	assert surf.font_grid_key.hashcode() != first_key.hashcode()

	mut saw_font_grid := 0
	for {
		msg := surf.renderer_thread.mailbox.pop() or { break }
		if msg is rendererpkg.FontGridMessage {
			saw_font_grid++
			if msg.set != unsafe { nil } && msg.old_key.font_size.points > 0 {
				mut set := unsafe { msg.set }
				set.deref(msg.old_key)
			}
		}
	}
	assert saw_font_grid == 2
	app.font_grid_set.deref(surf.font_grid_key)
	surf.font_grid = unsafe { nil }
}

fn test_key_callback_avoids_stale_pre_echo_render_when_clean() ! {
	mut surf := make_test_surface()
	surf.config.selection_clear_on_typing = true
	surf.config.scroll_to_bottom_keystroke = true
	defer {
		surf.config.deinit()
		surf.renderer_state.terminal_.deinit()
		surf.renderer_state.mutex.destroy()
		surf.renderer_thread.wakeup.deinit()
		surf.renderer_thread.mailbox.destroy()
	}

	assert surf.renderer_state.terminal_.screens.active.viewport_is_bottom()
	assert surf.renderer_state.terminal_.screens.active.selection == none
	before := surf.queue_render_count

	// Clean terminal already at bottom with no selection must NOT draw a stale pre-echo frame.
	assert surf.key_callback(KeyEvent{
		action:              .press
		key:                 .key_a
		unshifted_codepoint: u32(`a`)
		utf8:                'a'
	})! == .consumed
	assert surf.io.messages.len == 1
	assert surf.queue_render_count == before

	// Active selection cleared on typing MUST still schedule a render immediately.
	pages := &surf.renderer_state.terminal_.screens.active.pages
	tl := pages.get_top_left(.screen)
	surf.set_selection(terminal.Selection.init(tl, tl, false))!
	assert surf.key_callback(KeyEvent{
		action:              .press
		key:                 .key_b
		unshifted_codepoint: u32(`b`)
		utf8:                'b'
	})! == .consumed
	assert surf.renderer_state.terminal_.screens.active.selection == none
	assert surf.queue_render_count == before + 1
}

fn test_surface_init_io_preinit_and_abort_cleanup() ! {
	mut app := App.create()!
	defer {
		app.destroy()
	}
	mut cfg := Config.default_config()
	cfg.window_width = 80
	cfg.window_height = 24
	cfg.command = configpkg.Command(configpkg.DirectCmd{
		direct: ['/bin/sh', '-c', 'exit 0']
	})
	mut rt_app := apprt.RuntimeApp{
		config:          cfg
		actions_handled: true
	}
	mut rt_surface := apprt.RuntimeSurface{
		content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
		size:          apprt.SurfaceSize{ width: 800, height: 600 }
	}
	mut surf := Surface{}
	surf.init_io_with_options(&cfg, mut app, &rt_app, &rt_surface, SurfaceInitOptions{})!
	assert surf.has_preinit()
	assert app.font_grid_set.count() == 1
	assert surf.io_os_thread != none
	assert surf.renderer_os_thread == none
	win_size := surf.preinit_window_size() or {
		assert false, 'expected preinit_window_size for configured grid'
		apprt.InitialSize{}
	}
	assert win_size.width > 0 && win_size.height > 0

	// Deinit without finish_renderer_init must stop io_os_thread and release grid cleanly.
	surf.deinit()
	assert !surf.has_preinit()
	assert app.font_grid_set.count() == 0
}

fn failing_surface_size(_ voidptr) !apprt.SurfaceSize {
	return error('forced surface size failure')
}

fn test_surface_init_io_mid_init_failure_releases_font_grid() ! {
	mut app := App.create()!
	defer {
		app.destroy()
	}
	cfg := Config.default_config()
	mut rt_app := apprt.RuntimeApp{
		config:          cfg
		actions_handled: true
	}
	mut rt_surface := apprt.RuntimeSurface{
		content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
		size_fn:       failing_surface_size
	}
	mut surf := Surface{}
	mut failed := false
	surf.init_io_with_options(&cfg, mut app, &rt_app, &rt_surface, SurfaceInitOptions{}) or {
		failed = true
	}
	assert failed
	assert !surf.has_preinit()
	assert isnil(surf.font_grid)
	assert isnil(surf.renderer_state.mutex)
	assert app.font_grid_set.count() == 0
}

fn test_surface_finish_renderer_init_syncs_scale_and_size() ! {
	$if (linux || windows) && !vinix ? {
		prev_renderer := os.getenv('WITTY_RENDERER')
		os.setenv('WITTY_RENDERER', 'software', true)
		defer {
			if prev_renderer.len == 0 {
				os.unsetenv('WITTY_RENDERER')
			} else {
				os.setenv('WITTY_RENDERER', prev_renderer, true)
			}
		}

		mut app := App.create()!
		defer {
			app.destroy()
		}
		mut cfg := Config.default_config()
		cfg.command = configpkg.Command(configpkg.DirectCmd{
			direct: ['/bin/sh', '-c', 'sleep 0.2']
		})
		mut rt_app := apprt.RuntimeApp{
			config:          cfg
			actions_handled: true
		}
		mut rt_surface := apprt.RuntimeSurface{
			content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
			size:          apprt.SurfaceSize{ width: 800, height: 600 }
		}
		mut surf := Surface{}
		surf.init_io_with_options(&cfg, mut app, &rt_app, &rt_surface, SurfaceInitOptions{})!
		assert surf.has_preinit()

		// Simulate compositor scaling and resizing the window before finish_renderer_init.
		rt_surface.content_scale = apprt.ContentScale{ x: 2.0, y: 2.0 }
		rt_surface.size = apprt.SurfaceSize{ width: 1280, height: 720 }
		surf.finish_renderer_init()!
		defer {
			surf.deinit()
		}
		assert !surf.has_preinit()
		assert !app.first
		assert surf.font_size.xdpi == 192
		assert surf.size.screen.width == 1280
		assert surf.size.screen.height == 720
		assert surf.renderer_os_thread != none
	}
}

fn secondary_startup_size_none(_ voidptr, _ apprt.InitialSize, _ apprt.SizeLimit) ?apprt.SurfaceSize {
	return none
}

fn test_surface_init_io_secondary_surface_preserves_host_size() ! {
	mut app := App.create()!
	defer {
		app.destroy()
	}
	app.first = false

	mut cfg := Config.default_config()
	cfg.window_width = 60
	cfg.window_height = 12
	cfg.command = configpkg.Command(configpkg.DirectCmd{
		direct: ['/bin/sh', '-c', 'exit 0']
	})
	mut rt_app := apprt.RuntimeApp{
		config:          cfg
		actions_handled: true
	}
	mut rt_surface := apprt.RuntimeSurface{
		content_scale:   apprt.ContentScale{ x: 1.0, y: 1.0 }
		size:            apprt.SurfaceSize{ width: 1024, height: 768 }
		startup_size_fn: secondary_startup_size_none
	}
	mut surf := Surface{}
	surf.init_io_with_options(&cfg, mut app, &rt_app, &rt_surface, SurfaceInitOptions{})!
	defer {
		surf.deinit()
	}
	assert surf.size.screen.width == 1024
	assert surf.size.screen.height == 768
}

fn mock_supports_selection_clipboard(_ voidptr, loc apprt.Clipboard) bool {
	return loc in [.standard, .selection]
}

fn test_mouse_release_copies_selection_to_clipboards() ! {
	mut surf := make_test_surface()
	surf.size = make_test_size()
	mut runtime := apprt.RuntimeSurface{
		content_scale:         apprt.ContentScale{ x: 1.0, y: 1.0 }
		cursor_pos:            apprt.CursorPos{ x: 5, y: 5 }
		supports_clipboard_fn: mock_supports_selection_clipboard
	}
	surf.rt_surface = &runtime
	surf.renderer_state.terminal_.print_string('hello world') or { panic(err) }

	// Case 1: copy_on_select = .true_ (supports .selection -> writes .selection on release).
	surf.config.copy_on_select = .true_
	start := surface_active_pin(&surf, 0, 0)
	end := surface_active_pin(&surf, 4, 0)
	surf.renderer_state.terminal_.screens.active.select(terminal.Selection.init(start, end, false))!
	assert runtime.clipboards[.selection].len == 0
	assert runtime.clipboards[.standard].len == 0

	assert surf.mouse_button_callback(.release, .left, input.Mods{})! || true
	assert runtime.clipboards[.selection].len == 2
	assert runtime.clipboards[.selection][0].data == 'hello'

	// Case 2: copy_on_select = .clipboard (writes both .standard and .selection on release).
	runtime.clipboards.clear()
	surf.config.copy_on_select = .clipboard
	end_world := surface_active_pin(&surf, 10, 0)
	surf.renderer_state.terminal_.screens.active.select(terminal.Selection.init(start, end_world, false))!
	_ = surf.mouse_button_callback(.release, .left, input.Mods{})!
	assert runtime.clipboards[.standard].len == 2
	assert runtime.clipboards[.standard][0].data == 'hello world'
	assert runtime.clipboards[.selection].len == 2
	assert runtime.clipboards[.selection][0].data == 'hello world'
}

fn test_input_avoids_stale_pre_echo_renders_across_100_keys_and_mods() ! {
	mut runtime_app := apprt.RuntimeApp{}
	mut runtime_surface := apprt.RuntimeSurface{
		cursor_pos: apprt.CursorPos{ x: 6, y: 6 }
	}
	mut surf := make_test_surface()
	surf.size = make_test_size()
	surf.rt_app = &runtime_app
	surf.rt_surface = &runtime_surface
	surf.config.selection_clear_on_typing = true
	surf.config.scroll_to_bottom_keystroke = true
	defer {
		surf.config.deinit()
		surf.renderer_state.terminal_.deinit()
		surf.renderer_state.mutex.destroy()
		surf.renderer_thread.wakeup.deinit()
		surf.renderer_thread.mailbox.destroy()
	}

	before := surf.queue_render_count
	lock_and_side_mods := input.Mods.init(false, false, false, false, true, true, input.SideInfo.init(.right,
		.left, .left, .left))
	shift_mods := input.Mods.init(true, false, false, false, false, false, input.SideInfo.init(.left,
		.left, .left, .left))
	ctrl_mods := input.Mods.init(false, true, false, false, false, false, input.SideInfo.init(.left,
		.left, .left, .left))

	// Idle preedit clears and zero-width preedits must be silent no-ops.
	surf.preedit_callback(none)!
	surf.preedit_callback('')!
	surf.preedit_callback(rune(0x0301).str())!
	assert surf.queue_render_count == before
	assert surf.renderer_state.terminal_.flags.int() & (u32(1) << 18) == 0

	// 100 realistic keystrokes mixing lowercase, Shift transitions, Ctrl, and
	// lock/side modifier bits must produce zero stale pre-echo renders.
	for i in 0 .. 25 {
		_ = i
		assert surf.key_callback(KeyEvent{
			action: .press
			key:    .shift_left
			mods:   shift_mods
		})! == .ignored
		assert surf.key_callback(KeyEvent{
			action:              .press
			key:                 .key_h
			mods:                shift_mods
			unshifted_codepoint: u32(`h`)
			utf8:                'H'
		})! == .consumed
		assert surf.key_callback(KeyEvent{
			action: .release
			key:    .shift_left
			mods:   input.Mods{}
		})! == .ignored
		assert surf.key_callback(KeyEvent{
			action:              .press
			key:                 .key_i
			mods:                lock_and_side_mods
			unshifted_codepoint: u32(`i`)
			utf8:                'i'
		})! == .consumed
		assert surf.key_callback(KeyEvent{
			action:              .press
			key:                 .key_c
			mods:                ctrl_mods
			unshifted_codepoint: u32(`c`)
		})! == .consumed
	}
	assert surf.io.messages.len == 75
	assert surf.queue_render_count == before
	assert surf.renderer_state.terminal_.flags.int() & (u32(1) << 17) == 0

	// Sub-cell precision scroll without a full line delta must not queue a render;
	// scroll_to_bottom when already at bottom is also a no-op.
	surf.scroll_callback(0.0, 0.1, input.ScrollMods.init(true, .none_))!
	surf.renderer_state.mutex.lock()
	surf.scroll_to_bottom()!
	surf.renderer_state.mutex.unlock()
	assert surf.queue_render_count == before

	// Active preedit transitions must still queue renders, then return to quiet.
	surf.preedit_callback('a')!
	assert surf.queue_render_count == before + 1
	surf.preedit_callback(none)!
	assert surf.queue_render_count == before + 2
	surf.preedit_callback(none)!
	assert surf.queue_render_count == before + 2

	// Modifier changes over an active link hover must still dirty_clear + render.
	surf.mouse.over_link = true
	surf.mods_changed(shift_mods)
	assert surf.renderer_state.terminal_.flags.int() & (u32(1) << 17) != 0
	assert surf.queue_render_count == before + 3
}

fn test_derived_config_defers_link_regex_compilation_until_first_lookup() ! {
	mut cfg := Config.default_config()
	assert cfg.link.links.len > 0

	mut derived := DerivedConfig.from_config(&cfg)!
	assert !derived.has_compiled_links()
	assert derived.links.len == 0
	assert derived.link_specs_len() == cfg.link.links.len
	derived.deinit()

	mut app := App.create()!
	defer {
		app.destroy()
	}
	cfg.command = configpkg.Command(configpkg.DirectCmd{
		direct: ['/bin/sh', '-c', 'exit 0']
	})
	mut rt_app := apprt.RuntimeApp{
		config:          cfg
		actions_handled: true
	}
	mut rt_surface := apprt.RuntimeSurface{
		content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
		size:          apprt.SurfaceSize{ width: 800, height: 600 }
	}
	mut surf := Surface{}
	surf.init_io_with_options(&cfg, mut app, &rt_app, &rt_surface, SurfaceInitOptions{})!
	defer {
		surf.deinit()
	}

	assert !surf.config.has_compiled_links()
	assert surf.config.links.len == 0
	assert surf.config.link_specs_len() == cfg.link.links.len

	// Modifier presses (including hover-link Ctrl/Super) must not eagerly trigger
	// Oniguruma regex compilation.
	surf.mods_changed(input.ctrl_or_super_mods(input.Mods{}))
	assert !surf.config.has_compiled_links()

	// Printing a URL and looking it up compiles links on demand and matches.
	surf.renderer_state.mutex.lock()
	mut stream := surf.renderer_state.terminal_.vt_stream()
	stream.next_slice('visit https://witty.sh now'.bytes())!
	matched := surf.link_at_pos(apprt.CursorPos{
		x: f32(surf.size.padding.left + 8 * surf.size.cell.width)
		y: f32(surf.size.padding.top)
	}) or {
		surf.renderer_state.mutex.unlock()
		assert false, 'expected lazy link regex compile to match URL'
		return
	}
	matched_url := surf.renderer_state.terminal_.screens.active.selection_string(terminal.SelectionString{
		sel:  matched.selection
		trim: false
	})!
	surf.renderer_state.mutex.unlock()
	assert matched_url == 'https://witty.sh'
	assert surf.config.has_compiled_links()
	assert surf.config.links.len == cfg.link.links.len

	// Reloading config resets compiled regexes cleanly until next lookup.
	mut reloaded := Config.default_config()
	reloaded.command = configpkg.Command(configpkg.DirectCmd{
		direct: ['/bin/sh', '-c', 'exit 0']
	})
	reloaded.link = configpkg.RepeatableLink{
		links: [
			input.Link{
				regex:     r'issue-[0-9]+'
				action:    .open
				highlight: input.LinkHighlightAlways{}
			},
		]
	}
	surf.update_config(&reloaded)!
	assert !surf.config.has_compiled_links()
	assert surf.config.links.len == 0
	assert surf.config.link_specs_len() == 1

	surf.renderer_state.mutex.lock()
	mut reloaded_stream := surf.renderer_state.terminal_.vt_stream()
	reloaded_stream.next_slice(' issue-42'.bytes())!
	reloaded_match := surf.link_at_pos(apprt.CursorPos{
		x: f32(surf.size.padding.left + 29 * surf.size.cell.width)
		y: f32(surf.size.padding.top)
	}) or {
		surf.renderer_state.mutex.unlock()
		assert false, 'expected reloaded lazy link regex compile to match issue-42'
		return
	}
	reloaded_url := surf.renderer_state.terminal_.screens.active.selection_string(terminal.SelectionString{
		sel:  reloaded_match.selection
		trim: false
	})!
	surf.renderer_state.mutex.unlock()
	assert reloaded_url == 'issue-42'
	assert surf.config.has_compiled_links()
}

fn test_key_hint_wakeup_ignored_completion_and_cancellation() ! {
	mut surf := make_test_surface()
	mut runtime := apprt.RuntimeApp{}
	surf.rt_app = &runtime
	surf.config.keybind.set.parse_and_put('f1>f2=ignore')!
	leader := input.KeyEvent{ action: .press, key: .f1 }
	assert surf.key_callback(leader)! == .consumed
	deadline := surf.key_hint_deadline_ns() or { return error('missing hint deadline') }
	assert surf.queue_render_count > 0
	assert !surf.tick_key_hints(deadline - 1)
	assert surf.tick_key_hints(deadline)
	assert surf.key_hint_snapshot() != none
	before := surf.queue_render_count
	assert surf.key_callback(input.KeyEvent{ action: .press, key: .f2 })! == .ignored
	assert surf.queue_render_count > before
	assert surf.renderer_state.key_hints == none
	assert surf.key_hint_snapshot() == none
	assert surf.key_callback(leader)! == .consumed
	pending := surf.key_hint_deadline_ns() or { return error('missing second deadline') }
	surf.clear_key_hints()
	assert !surf.tick_key_hints(pending)
	assert surf.key_hint_deadline_ns() == none
}

fn test_table_hint_focus_loss_and_disabled_delay() ! {
	mut surf := make_test_surface()
	mut runtime := apprt.RuntimeApp{}
	surf.rt_app = &runtime
	surf.focused = true
	mut keys := input.Set{}
	keys.parse_and_put('n=new_window')!
	surf.config.keybind.tables['menu'] = keys
	assert surf.activate_key_table('menu', false)!
	deadline := surf.key_hint_deadline_ns() or { return error('missing table deadline') }
	assert surf.tick_key_hints(deadline)
	snapshot := surf.key_hint_snapshot() or { return error('missing table hint') }
	assert snapshot.table_name == 'menu'
	surf.focus_callback(false)!
	assert surf.key_hint_snapshot() == none
	assert surf.renderer_state.key_hints == none
	assert surf.deactivate_all_key_tables()!
	surf.config.multi_key_hint_delay_ns = 0
	before := surf.queue_render_count
	assert surf.activate_key_table('menu', false)!
	assert surf.queue_render_count == before
	assert surf.key_hint_deadline_ns() == none
}

fn test_hint_deadlines_follow_leader_completion_table_changes_and_escape() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := make_test_surface()
	surf.rt_app = &runtime
	defer {
		surf.config.deinit()
		surf.renderer_state.terminal_.deinit()
		surf.renderer_state.mutex.destroy()
		surf.renderer_thread.wakeup.deinit()
		surf.renderer_thread.mailbox.destroy()
	}
	surf.config.keybind.set.parse_and_put('a>b=activate_key_table:nav')!
	mut nav := input.Set{}
	nav.parse_and_put('x=ignore')!
	surf.config.keybind.tables['nav'] = nav
	a := KeyEvent{action: .press, key: .key_a, utf8: 'a'}
	b := KeyEvent{action: .press, key: .key_b, utf8: 'b'}
	_ = surf.key_callback(a)!
	assert pop_renderer_message(mut surf) is rendererpkg.KeyHintsChanged
	first := surf.key_hint_deadline_ns() or { panic('missing leader deadline') }
	assert !surf.tick_key_hints(first - 1)
	assert surf.tick_key_hints(first)
	leader := surf.key_hint_snapshot() or { panic('missing leader') }
	assert leader.entries[0].label == 'activate_key_table:nav'
	_ = surf.key_callback(b)!
	assert surf.key_hint_snapshot() == none
	second := surf.key_hint_deadline_ns() or { panic('missing table deadline') }
	assert surf.tick_key_hints(second)
	table := surf.key_hint_snapshot() or { panic('missing table') }
	assert table.table_name == 'nav'
	assert table.entries[0].key == 'x'
	_ = surf.key_callback(KeyEvent{action: .press, key: .escape})!
	assert surf.key_hint_snapshot() == none
	assert surf.key_hint_deadline_ns() == none
	surf.refresh_key_table_hints()
	pending := surf.key_hint_deadline_ns() or { panic('missing renewed deadline') }
	surf.mouse_button_callback(.press, .ten, input.Mods{})!
	assert !surf.tick_key_hints(pending)
	assert surf.key_hint_deadline_ns() == none
	assert surf.deactivate_all_key_tables()!
	surf.config.multi_key_hint_delay_ns = 0
	before := surf.queue_render_count
	_ = surf.key_callback(a)!
	assert surf.key_hint_deadline_ns() == none
	assert surf.queue_render_count == before
}

fn test_one_shot_leaf_preserves_restored_outer_table_hint_deadline() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := make_test_surface()
	surf.rt_app = &runtime
	defer {
		surf.config.deinit()
		surf.renderer_state.terminal_.deinit()
		surf.renderer_state.mutex.destroy()
		surf.renderer_thread.wakeup.deinit()
		surf.renderer_thread.mailbox.destroy()
	}
	mut outer := input.Set{}
	outer.parse_and_put('x=text:outer')!
	mut inner := input.Set{}
	inner.parse_and_put('x=text:inner')!
	surf.config.keybind.tables['outer'] = outer
	surf.config.keybind.tables['inner'] = inner
	assert surf.activate_key_table('outer', false)!
	assert surf.activate_key_table('inner', true)!
	inner_deadline := surf.key_hint_deadline_ns() or { return error('missing inner deadline') }
	assert surf.tick_key_hints(inner_deadline)
	assert surf.key_callback(KeyEvent{ action: .press, key: .key_x, utf8: 'x' })! == .consumed
	assert surf.io.messages.len == 1
	assert surf.io.messages[0].write_slice().bytestr() == 'inner'
	assert surf.keyboard.table_stack.len == 1
	assert surf.keyboard.table_stack[0].name == 'outer'
	assert surf.key_hint_snapshot() == none
	deadline := surf.key_hint_deadline_ns() or { return error('lost restored outer deadline') }
	assert !surf.tick_key_hints(deadline - 1)
	assert surf.tick_key_hints(deadline)
	snapshot := surf.key_hint_snapshot() or { return error('missing restored hints') }
	assert snapshot.table_name == 'outer'
	assert snapshot.entries.len == 1
	assert snapshot.entries[0].key == 'x'
	assert snapshot.entries[0].label == 'text:outer'
}

fn test_one_shot_leader_keeps_its_source_table_after_pop() ! {
	mut runtime := apprt.RuntimeApp{ actions_handled: true }
	mut surf := make_test_surface()
	surf.rt_app = &runtime
	defer {
		surf.config.deinit()
		surf.renderer_state.terminal_.deinit()
		surf.renderer_state.mutex.destroy()
		surf.renderer_thread.wakeup.deinit()
		surf.renderer_thread.mailbox.destroy()
	}
	mut outer := input.Set{}
	outer.parse_and_put('x>y=text:outer')!
	mut inner := input.Set{}
	inner.parse_and_put('x>y=text:inner')!
	surf.config.keybind.tables['outer'] = outer
	surf.config.keybind.tables['inner'] = inner
	assert surf.activate_key_table('outer', false)!
	assert surf.activate_key_table('inner', true)!
	assert surf.key_callback(KeyEvent{ action: .press, key: .key_x, utf8: 'x' })! == .consumed
	assert surf.keyboard.table_stack.len == 1
	assert surf.keyboard.table_stack[0].name == 'outer'
	deadline := surf.key_hint_deadline_ns() or { return error('missing leader deadline') }
	assert surf.tick_key_hints(deadline)
	snapshot := surf.key_hint_snapshot() or { return error('missing leader hints') }
	assert snapshot.format_overlay_lines(10) == ['[inner] x>', 'y  text:inner']
	assert surf.key_callback(KeyEvent{ action: .press, key: .key_y, utf8: 'y' })! == .consumed
	assert surf.io.messages[0].write_slice().bytestr() == 'inner'
	assert surf.key_hint_snapshot() == none
}
