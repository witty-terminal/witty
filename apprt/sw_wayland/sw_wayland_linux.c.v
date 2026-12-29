@[has_globals]
module sw_wayland

$if linux && !vinix ? {
	import apprt
	import configpkg
	import core
	import datastruct
	import input
	import internal_os
	import log
	import math
	import os
	import security
	import stbi
	import sync
	import terminal
	import time

	#flag linux -lwayland-client -ldl
	#flag -I@VMODROOT/apprt/sw_wayland
	#include "sw_wayland.h"
	#flag linux @VMODROOT/apprt/sw_wayland/sw_wayland.c

	struct C.WittyWlRect {
		x      i32
		y      i32
		width  i32
		height i32
	}

	struct C.WittyWlCallbacks {
		user_data         voidptr
		on_configure      voidptr
		on_close          voidptr
		on_scale          voidptr
		on_output_refresh voidptr
		on_key            voidptr
		on_pointer_motion voidptr
		on_pointer_button voidptr
		on_pointer_axis   voidptr
		on_pointer_leave  voidptr
		on_ime_preedit    voidptr
		on_ime_commit     voidptr
		on_frame_done     voidptr
	}

	fn C.witty_wl_sync_shm_dirty(src &u32, dst &u32, width u32, height u32, full_sync bool, out_rects &C.WittyWlRect, max_rects i32) i32
	fn C.witty_wl_sync_shm_double_buffered(src &u32, dst &u32, front &u32, width u32, height u32, dst_full_sync bool, out_rects &C.WittyWlRect, max_rects i32) i32
	fn C.witty_wl_bgra_to_rgba(bgra &u32, rgba &u8, pixel_count u64)
	fn C.witty_wl_create_shm_fd(size_bytes u64) i32
	fn C.witty_wl_shm_mmap(fd i32, size_bytes u64) voidptr
	fn C.witty_wl_shm_munmap(ptr voidptr, size_bytes u64)
	fn C.witty_wl_close_fd(fd i32)
	fn C.witty_wl_init(app_id &char, title &char, width i32, height i32, fullscreen bool, decorated bool, opaque bool, cbs &C.WittyWlCallbacks, err_buf &char, err_buf_len i32) voidptr
	fn C.witty_wl_deinit(win voidptr)
	fn C.witty_wl_set_title(win voidptr, title &char)
	fn C.witty_wl_set_fullscreen(win voidptr, fullscreen bool)
	fn C.witty_wl_set_maximized(win voidptr, maximized bool)
	fn C.witty_wl_set_opaque(win voidptr, opaque bool)
	fn C.witty_wl_set_cursor_shape(win voidptr, shape u32)
	fn C.witty_wl_set_cursor_visible(win voidptr, visible bool)
	fn C.witty_wl_set_ime_rect(win voidptr, x i32, y i32, width i32, height i32)
	fn C.witty_wl_set_ime_enabled(win voidptr, enabled bool)
	fn C.witty_wl_present_bgra(win voidptr, bgra &u32, width u32, height u32, logical_width i32, logical_height i32, opaque bool) i32
	fn C.witty_wl_clipboard_write(win voidptr, data &char, len i32) bool
	fn C.witty_wl_clipboard_read(win voidptr, buf &char, max_len i32) i32
	fn C.witty_wl_wakeup(win voidptr)
	fn C.witty_wl_poll_step(win voidptr, timeout_ms i32) i32
	fn C.witty_wl_has_fractional_scale(win voidptr) bool
	fn C.witty_wl_has_text_input(win voidptr) bool
	fn C.witty_wl_frame_pending(win voidptr) bool

	@[heap]
	struct SwPane {
		id int
	mut:
		surface      &core.Surface
		host         &apprt.RuntimeSurface
		surface_ref  &core.SurfaceRef = unsafe { nil }
		title        string           = 'Witty'
		has_preedit  bool
		cursor_shape u32 = u32(C.WITTY_WL_CURSOR_TEXT)
	}

	struct SwTab {
		id int
	mut:
		tree   datastruct.SplitTree[SwPane]
		active datastruct.Handle
	}

	fn (mut pane SwPane) ref() &SwPane {
		return pane
	}

	fn (mut pane SwPane) unref() {}

	fn (pane &SwPane) eql(other &SwPane) bool {
		return pane.id == other.id
	}

	struct SwClipboardLimiter {
	mut:
		mu          sync.Mutex
		osc52_read  security.RateLimiter = security.RateLimiter.new(security.clipboard_default_rate_limit_events,
			security.clipboard_default_rate_limit_window_ms)
		osc52_write security.RateLimiter = security.RateLimiter.new(security.clipboard_default_rate_limit_events,
			security.clipboard_default_rate_limit_window_ms)
	}

	@[heap]
	struct SwWaylandApp {
	mut:
		core              &core.App
		runtime           &apprt.RuntimeApp
		win               voidptr = unsafe { nil }
		tabs              []SwTab
		active_tab        int
		next_id           int
		initializing      &SwPane = unsafe { nil }
		logical_w         i32     = 800
		logical_h         i32     = 600
		scale             f64     = 1.0
		refresh_hz        u16     = 60
		focused           bool    = true
		fullscreen        bool
		maximized         bool
		quit_ordered      bool
		needs_render      bool = true
		force_present     bool = true
		present_pending   bool
		canvas            []u32
		canvas_w          u32
		canvas_h          u32
		pointer_x         f64
		pointer_y         f64
		mouse_buttons     u32
		screenshot        string
		screenshot_delay  f64
		capture_started   bool
		capture_deadline  i64
		capture_complete  bool
		failure           ?IError
		server_mode       bool
		clipboard_limiter SwClipboardLimiter
	}

	fn (app &SwWaylandApp) active_pane() ?&SwPane {
		if app.tabs.len == 0 || app.active_tab < 0 || app.active_tab >= app.tabs.len {
			return none
		}
		tab := &app.tabs[app.active_tab]
		node := tab.tree.nodes[tab.active.idx()]
		if node is datastruct.Leaf[SwPane] {
			return node.view
		}
		return none
	}

	fn (app &SwWaylandApp) pane_for_target(target apprt.Target) ?&SwPane {
		if target is apprt.SurfaceTarget {
			if !isnil(app.initializing) && voidptr(app.initializing.surface) == target.surface {
				return app.initializing
			}
			for tab in app.tabs {
				mut iterator := tab.tree.iterator()
				for {
					entry := iterator.next() or { break }
					if voidptr(entry.view.surface) == target.surface {
						return entry.view
					}
				}
			}
			return none
		}
		return app.active_pane()
	}

	fn sw_sanitize_scale(scale f64) f64 {
		if scale != scale || scale <= 0 {
			return 1.0
		}
		if scale < 0.5 {
			return 0.5
		}
		if scale > 8.0 {
			return 8.0
		}
		return scale
	}

	fn (app &SwWaylandApp) pixel_size() (u32, u32) {
		s := sw_sanitize_scale(app.scale)
		w := u32(math.max(1, math.round(f64(app.logical_w) * s)))
		h := u32(math.max(1, math.round(f64(app.logical_h) * s)))
		return w, h
	}

	// translate_xkb_keysym maps an XKB keysym to Witty's layout-independent Key.
	pub fn translate_xkb_keysym(keysym u32) input.Key {
		match keysym {
			0x0020 { return .space }
			0x0027 { return .quote }
			0x002c { return .comma }
			0x002d { return .minus }
			0x002e { return .period }
			0x002f { return .slash }
			0x0030 { return .digit_0 }
			0x0031 { return .digit_1 }
			0x0032 { return .digit_2 }
			0x0033 { return .digit_3 }
			0x0034 { return .digit_4 }
			0x0035 { return .digit_5 }
			0x0036 { return .digit_6 }
			0x0037 { return .digit_7 }
			0x0038 { return .digit_8 }
			0x0039 { return .digit_9 }
			0x003b { return .semicolon }
			0x003d { return .equal }
			0x005b { return .bracket_left }
			0x005c { return .backslash }
			0x005d { return .bracket_right }
			0x0060 { return .backquote }
			0x0061, 0x0041 { return .key_a }
			0x0062, 0x0042 { return .key_b }
			0x0063, 0x0043 { return .key_c }
			0x0064, 0x0044 { return .key_d }
			0x0065, 0x0045 { return .key_e }
			0x0066, 0x0046 { return .key_f }
			0x0067, 0x0047 { return .key_g }
			0x0068, 0x0048 { return .key_h }
			0x0069, 0x0049 { return .key_i }
			0x006a, 0x004a { return .key_j }
			0x006b, 0x004b { return .key_k }
			0x006c, 0x004c { return .key_l }
			0x006d, 0x004d { return .key_m }
			0x006e, 0x004e { return .key_n }
			0x006f, 0x004f { return .key_o }
			0x0070, 0x0050 { return .key_p }
			0x0071, 0x0051 { return .key_q }
			0x0072, 0x0052 { return .key_r }
			0x0073, 0x0053 { return .key_s }
			0x0074, 0x0054 { return .key_t }
			0x0075, 0x0055 { return .key_u }
			0x0076, 0x0056 { return .key_v }
			0x0077, 0x0057 { return .key_w }
			0x0078, 0x0058 { return .key_x }
			0x0079, 0x0059 { return .key_y }
			0x007a, 0x005a { return .key_z }
			0xff08 { return .backspace }
			0xff09, 0xfe20 { return .tab }
			0xff0d { return .enter }
			0xff13 { return .pause }
			0xff14 { return .scroll_lock }
			0xff1b { return .escape }
			0xff50 { return .home }
			0xff51 { return .arrow_left }
			0xff52 { return .arrow_up }
			0xff53 { return .arrow_right }
			0xff54 { return .arrow_down }
			0xff55 { return .page_up }
			0xff56 { return .page_down }
			0xff57 { return .end }
			0xff61 { return .print_screen }
			0xff63 { return .insert }
			0xff67 { return .context_menu }
			0xff7f { return .num_lock }
			0xff8d { return .numpad_enter }
			0xffaa { return .numpad_multiply }
			0xffab { return .numpad_add }
			0xffad { return .numpad_subtract }
			0xffae { return .numpad_decimal }
			0xffaf { return .numpad_divide }
			0xffb0 { return .numpad_0 }
			0xffb1 { return .numpad_1 }
			0xffb2 { return .numpad_2 }
			0xffb3 { return .numpad_3 }
			0xffb4 { return .numpad_4 }
			0xffb5 { return .numpad_5 }
			0xffb6 { return .numpad_6 }
			0xffb7 { return .numpad_7 }
			0xffb8 { return .numpad_8 }
			0xffb9 { return .numpad_9 }
			0xffbd { return .numpad_equal }
			0xffbe { return .f1 }
			0xffbf { return .f2 }
			0xffc0 { return .f3 }
			0xffc1 { return .f4 }
			0xffc2 { return .f5 }
			0xffc3 { return .f6 }
			0xffc4 { return .f7 }
			0xffc5 { return .f8 }
			0xffc6 { return .f9 }
			0xffc7 { return .f10 }
			0xffc8 { return .f11 }
			0xffc9 { return .f12 }
			0xffca { return .f13 }
			0xffcb { return .f14 }
			0xffcc { return .f15 }
			0xffcd { return .f16 }
			0xffce { return .f17 }
			0xffcf { return .f18 }
			0xffd0 { return .f19 }
			0xffd1 { return .f20 }
			0xffd2 { return .f21 }
			0xffd3 { return .f22 }
			0xffd4 { return .f23 }
			0xffd5 { return .f24 }
			0xffd6 { return .f25 }
			0xffe1 { return .shift_left }
			0xffe2 { return .shift_right }
			0xffe3 { return .control_left }
			0xffe4 { return .control_right }
			0xffe5 { return .caps_lock }
			0xffe9 { return .alt_left }
			0xffea { return .alt_right }
			0xffeb { return .meta_left }
			0xffec { return .meta_right }
			0xffff { return .delete }
			else { return .unidentified }
		}
	}

	// translate_evdev_button maps Linux input-event-codes mouse buttons to MouseButton.
	pub fn translate_evdev_button(button u32) input.MouseButton {
		return match button {
			0x110 { .left }
			0x111 { .right }
			0x112 { .middle }
			0x113 { .four }
			0x114 { .five }
			0x115 { .six }
			0x116 { .seven }
			0x117 { .eight }
			else { .unknown }
		}
	}

	// map_cursor_shape maps terminal.MouseShape to wp_cursor_shape_device_v1_shape.
	pub fn map_cursor_shape(shape terminal.MouseShape) u32 {
		return match shape {
			.text { u32(C.WITTY_WL_CURSOR_TEXT) }
			.vertical_text { u32(C.WITTY_WL_CURSOR_VERTICAL_TEXT) }
			.pointer { u32(C.WITTY_WL_CURSOR_POINTER) }
			.crosshair { u32(C.WITTY_WL_CURSOR_CROSSHAIR) }
			.cell { u32(C.WITTY_WL_CURSOR_CELL) }
			.ew_resize { u32(C.WITTY_WL_CURSOR_EW_RESIZE) }
			.col_resize { u32(C.WITTY_WL_CURSOR_COL_RESIZE) }
			.e_resize { u32(C.WITTY_WL_CURSOR_E_RESIZE) }
			.w_resize { u32(C.WITTY_WL_CURSOR_W_RESIZE) }
			.ns_resize { u32(C.WITTY_WL_CURSOR_NS_RESIZE) }
			.row_resize { u32(C.WITTY_WL_CURSOR_ROW_RESIZE) }
			.n_resize { u32(C.WITTY_WL_CURSOR_N_RESIZE) }
			.s_resize { u32(C.WITTY_WL_CURSOR_S_RESIZE) }
			.ne_resize { u32(C.WITTY_WL_CURSOR_NE_RESIZE) }
			.sw_resize { u32(C.WITTY_WL_CURSOR_SW_RESIZE) }
			.nesw_resize { u32(C.WITTY_WL_CURSOR_NESW_RESIZE) }
			.nw_resize { u32(C.WITTY_WL_CURSOR_NW_RESIZE) }
			.se_resize { u32(C.WITTY_WL_CURSOR_SE_RESIZE) }
			.nwse_resize { u32(C.WITTY_WL_CURSOR_NWSE_RESIZE) }
			.no_drop { u32(C.WITTY_WL_CURSOR_NO_DROP) }
			.not_allowed { u32(C.WITTY_WL_CURSOR_NOT_ALLOWED) }
			.grab { u32(C.WITTY_WL_CURSOR_GRAB) }
			.grabbing { u32(C.WITTY_WL_CURSOR_GRABBING) }
			.progress { u32(C.WITTY_WL_CURSOR_PROGRESS) }
			.wait { u32(C.WITTY_WL_CURSOR_WAIT) }
			.help { u32(C.WITTY_WL_CURSOR_HELP) }
			.context_menu { u32(C.WITTY_WL_CURSOR_CONTEXT_MENU) }
			.alias { u32(C.WITTY_WL_CURSOR_ALIAS) }
			.copy { u32(C.WITTY_WL_CURSOR_COPY) }
			.move { u32(C.WITTY_WL_CURSOR_MOVE) }
			.zoom_in { u32(C.WITTY_WL_CURSOR_ZOOM_IN) }
			.zoom_out { u32(C.WITTY_WL_CURSOR_ZOOM_OUT) }
			else { u32(C.WITTY_WL_CURSOR_DEFAULT) }
		}
	}

	fn sw_on_configure(ud voidptr, width i32, height i32, activated bool, fullscreen bool, maximized bool) {
		if ud == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		if width > 0 {
			app.logical_w = width
		}
		if height > 0 {
			app.logical_h = height
		}
		app.fullscreen = fullscreen
		app.maximized = maximized
		if app.focused != activated {
			app.focused = activated
			app.core.focus_event(activated)
			if pane := app.active_pane() {
				mut p := unsafe { pane }
				p.surface.focus_callback(activated) or { log.warn(err.msg()) }
			}
		}
		app.sync_active_pane_size()
		app.needs_render = true
		app.force_present = true
	}

	fn sw_on_close(ud voidptr) {
		if ud == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		app.quit_ordered = true
	}

	fn sw_on_scale(ud voidptr, scale f64) {
		if ud == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		clamped := sw_sanitize_scale(scale)
		if math.abs(app.scale - clamped) > 0.001 {
			app.scale = clamped
			app.sync_active_pane_size()
			app.needs_render = true
			app.force_present = true
		}
	}

	fn sw_on_output_refresh(ud voidptr, refresh_mhz i32) {
		if ud == unsafe { nil } || refresh_mhz <= 0 {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		hz := u16((refresh_mhz + 500) / 1000)
		clamped := if hz < 60 {
			u16(60)
		} else if hz > 240 {
			u16(240)
		} else {
			hz
		}
		if app.refresh_hz != clamped {
			app.refresh_hz = clamped
			for mut tab in app.tabs {
				mut iterator := tab.tree.iterator()
				for {
					entry := iterator.next() or { break }
					entry.view.surface.renderer_thread.set_refresh_rate(clamped)
				}
			}
		}
	}

	fn sw_on_key(ud voidptr, keysym u32, keycode u32, state u32, mods u16, consumed_mods u16, unshifted_cp u32, utf8 &char, utf8_len i32, is_repeat bool) {
		if ud == unsafe { nil } {
			return
		}
		_ = keycode
		mut app := unsafe { &SwWaylandApp(ud) }
		text := if state == 1 && utf8 != unsafe { nil } && utf8_len > 0 {
			unsafe { tos(utf8, utf8_len).clone() }
		} else {
			''
		}
		// Control characters produced by Ctrl+key are synthesized by CoreSurface key encoding;
		// avoid duplicating literal ASCII C0 control strings unless plain text.
		clean_text := if text.len == 1 && text[0] < 32 { '' } else { text }
		ev := input.KeyEvent{
			action:              if state == 0 {
				input.KeyAction.release
			} else if is_repeat {
				input.KeyAction.repeat
			} else {
				input.KeyAction.press
			}
			key:                 translate_xkb_keysym(keysym)
			mods:                input.Mods.from_int(mods)
			consumed_mods:       input.Mods.from_int(consumed_mods)
			utf8:                clean_text
			unshifted_codepoint: unshifted_cp
		}
		if app.core.key_event(mut app.runtime, ev) {
			app.needs_render = true
			return
		}
		if pane := app.active_pane() {
			mut p := unsafe { pane }
			p.surface.key_callback(ev) or { log.warn(err.msg()) }
			app.needs_render = true
		}
	}

	fn sw_on_pointer_motion(ud voidptr, x f64, y f64) {
		if ud == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		app.pointer_x = x
		app.pointer_y = y
		if pane := app.active_pane() {
			mut p := unsafe { pane }
			s := f32(sw_sanitize_scale(app.scale))
			pos := apprt.CursorPos{
				x: f32(x) * s
				y: f32(y) * s
			}
			p.host.cursor_pos = pos
			p.surface.cursor_pos_callback(pos, none) or { log.warn(err.msg()) }
		}
	}

	fn sw_on_pointer_button(ud voidptr, button u32, pressed bool) {
		if ud == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		btn := translate_evdev_button(button)
		if btn == .unknown {
			return
		}
		if pressed {
			app.mouse_buttons |= u32(1) << int(btn)
		} else {
			app.mouse_buttons &= ~(u32(1) << int(btn))
		}
		if pane := app.active_pane() {
			mut p := unsafe { pane }
			st := if pressed { input.MouseButtonState.press } else { .release }
			p.surface.mouse_button_callback(st, btn, input.Mods{}) or { log.warn(err.msg()) }
			app.needs_render = true
		}
	}

	fn sw_on_pointer_axis(ud voidptr, dx f64, dy f64, precision bool) {
		if ud == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		if pane := app.active_pane() {
			mut p := unsafe { pane }
			smods := input.ScrollMods.init(precision, .none_)
			p.surface.scroll_callback(dx, dy, smods) or { log.warn(err.msg()) }
			app.needs_render = true
		}
	}

	fn sw_on_pointer_leave(ud voidptr) {
		if ud == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		app.mouse_buttons = 0
	}

	fn sw_on_ime_preedit(ud voidptr, text &char, len i32) {
		if ud == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		if pane := app.active_pane() {
			mut p := unsafe { pane }
			preedit := if text != unsafe { nil } && len > 0 {
				?string(unsafe { tos(text, len).clone() })
			} else {
				?string(none)
			}
			if preedit == none && !p.has_preedit {
				return
			}
			p.has_preedit = preedit != none
			p.surface.preedit_callback(preedit) or { log.warn(err.msg()) }
			if p.has_preedit {
				app.sync_ime_rect()
			}
			app.needs_render = true
		}
	}

	fn sw_on_ime_commit(ud voidptr, text &char, len i32) {
		if ud == unsafe { nil } || text == unsafe { nil } || len <= 0 {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		commit := unsafe { tos(text, len).clone() }
		if pane := app.active_pane() {
			mut p := unsafe { pane }
			if p.has_preedit {
				p.has_preedit = false
				p.surface.preedit_callback(none) or { log.warn(err.msg()) }
			}
			p.surface.key_callback(input.KeyEvent{
				action: .press
				utf8:   commit
			}) or { log.warn(err.msg()) }
			app.needs_render = true
		}
	}

	fn sw_on_frame_done(ud voidptr) {
		if ud == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(ud) }
		if app.present_pending {
			app.needs_render = true
		}
	}

	fn sw_wakeup_fn(ud voidptr) {
		if ud == unsafe { nil } {
			return
		}
		app := unsafe { &SwWaylandApp(ud) }
		if app.win != unsafe { nil } {
			C.witty_wl_wakeup(app.win)
		}
	}

	fn (mut app SwWaylandApp) sync_ime_rect() {
		if app.win == unsafe { nil } {
			return
		}
		pane := app.active_pane() or { return }
		pos := pane.surface.ime_point()
		s := sw_sanitize_scale(app.scale)
		C.witty_wl_set_ime_rect(app.win, i32(math.round(pos.x / s)), i32(math.round(pos.y / s)),
			i32(math.max(2.0, math.round(pos.width / s))),
			i32(math.max(1.0, math.round(pos.height / s))))
	}

	fn (mut app SwWaylandApp) sync_active_pane_size() {
		pane := app.active_pane() or { return }
		mut p := unsafe { pane }
		s := sw_sanitize_scale(app.scale)
		if p.host.content_scale.x != f32(s) {
			p.host.content_scale = apprt.ContentScale{ x: f32(s), y: f32(s) }
			p.surface.content_scale_callback(p.host.content_scale) or { log.warn(err.msg()) }
		}
		w, h := app.pixel_size()
		sz := apprt.SurfaceSize{ width: w, height: h }
		if p.host.size != sz {
			p.host.size = sz
			p.surface.size_callback(sz) or { log.warn(err.msg()) }
		}
	}

	fn sw_startup_size(data voidptr, size apprt.InitialSize, minimum apprt.SizeLimit) ?apprt.SurfaceSize {
		mut app := unsafe { &SwWaylandApp(data) }
		s := sw_sanitize_scale(app.scale)
		req_w := u32(math.min(65535, math.max(math.round(f64(size.width) * s), minimum.min_width)))
		req_h := u32(math.min(65535, math.max(math.round(f64(size.height) * s), minimum.min_height)))
		app.logical_w = i32(math.max(1, math.round(f64(req_w) / s)))
		app.logical_h = i32(math.max(1, math.round(f64(req_h) / s)))
		return apprt.SurfaceSize{ width: req_w, height: req_h }
	}

	fn sw_close_surface(data voidptr, confirm bool) {
		_ = confirm
		if data == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(data) }
		app.quit_ordered = true
	}

	fn sw_supports_clipboard(_ voidptr, clipboard apprt.Clipboard) bool {
		return clipboard in [.standard, .selection]
	}

	fn sw_has_executable(name string) bool {
		return (os.find_abs_path_of_executable(name) or { '' }).len > 0
	}

	fn sw_clipboard_read(data voidptr, clipboard apprt.Clipboard, request apprt.ClipboardRequest) !bool {
		if data == unsafe { nil } {
			return false
		}
		mut app := unsafe { &SwWaylandApp(data) }
		pane := app.active_pane() or { return false }
		mut p := unsafe { pane }
		is_osc52 := request.tag() != .paste
		if is_osc52 {
			app.clipboard_limiter.mu.lock()
			allowed := app.clipboard_limiter.osc52_read.allow_now()
			app.clipboard_limiter.mu.unlock()
			if !allowed {
				return error('clipboard read rate limit exceeded')
			}
		}

		mut text := ''
		if clipboard == .standard && app.win != unsafe { nil } {
			mut buf := []u8{len: 1048576}
			n := C.witty_wl_clipboard_read(app.win, &char(buf.data), i32(buf.len))
			if n > 0 {
				text = buf[..int(n)].bytestr()
			}
		}
		if text == '' && sw_has_executable('wl-paste') {
			mut args := ['--no-newline']
			if clipboard == .selection {
				args << '--primary'
			}
			exe := os.find_abs_path_of_executable('wl-paste') or { '' }
			if exe.len > 0 {
				mut proc := os.new_process(exe)
				proc.set_args(args)
				proc.set_redirect_stdio()
				proc.run()
				text = proc.stdout_slurp()
				proc.wait()
				proc.close()
			}
		}
		text = security.validate_clipboard_payload(text, security.ClipboardValidationOptions{
			allow_escape:         !is_osc52
			reject_control_chars: is_osc52
			reject_nul:           true
		})!
		p.surface.complete_clipboard_request(request, text, false)!
		return true
	}

	fn sw_clipboard_write(data voidptr, clipboard apprt.Clipboard, contents []apprt.ClipboardContent, _ bool) ! {
		if data == unsafe { nil } {
			return
		}
		mut app := unsafe { &SwWaylandApp(data) }
		for content in contents {
			if !content.mime.starts_with('text/plain') {
				continue
			}
			app.clipboard_limiter.mu.lock()
			allowed := app.clipboard_limiter.osc52_write.allow_now()
			app.clipboard_limiter.mu.unlock()
			if !allowed {
				return error('clipboard write rate limit exceeded')
			}
			validated := security.validate_clipboard_payload(content.data, security.ClipboardValidationOptions{
				allow_escape:         false
				reject_control_chars: true
				reject_nul:           true
			})!
			if clipboard == .standard && app.win != unsafe { nil } {
				if C.witty_wl_clipboard_write(app.win, &char(validated.str), i32(validated.len)) {
					return
				}
			}
			if sw_has_executable('wl-copy') {
				exe := os.find_abs_path_of_executable('wl-copy') or { '' }
				if exe.len > 0 {
					mut proc := os.new_process(exe)
					if clipboard == .selection {
						proc.set_args(['--primary'])
					}
					proc.set_redirect_stdio()
					proc.run()
					proc.stdin_write(validated)
					proc.wait()
					ok := proc.code == 0
					proc.close()
					if ok {
						return
					}
				}
			}
			return error('could not update Wayland clipboard')
		}
	}

	fn sw_dispatch_action(data voidptr, action apprt.RuntimeAction) !bool {
		if data == unsafe { nil } {
			return false
		}
		mut app := unsafe { &SwWaylandApp(data) }
		match action.action {
			.quit, .close_window, .close_all_windows {
				app.quit_ordered = true
				return true
			}
			.new_tab {
				app.create_tab()!
				app.needs_render = true
				app.force_present = true
				return true
			}
			.close_tab {
				app.close_active_tab()
				app.needs_render = true
				app.force_present = true
				return true
			}
			.goto_tab {
				if action.data is apprt.GotoTab && app.tabs.len > 0 {
					next_tab := match action.data {
						.previous { (app.active_tab + app.tabs.len - 1) % app.tabs.len }
						.next { (app.active_tab + 1) % app.tabs.len }
						.last { app.tabs.len - 1 }
						else { int(action.data) }
					}
					if next_tab >= 0 && next_tab < app.tabs.len && next_tab != app.active_tab {
						app.select_tab(next_tab)
					}
					return true
				}
			}
			.toggle_fullscreen {
				app.fullscreen = !app.fullscreen
				if app.win != unsafe { nil } {
					C.witty_wl_set_fullscreen(app.win, app.fullscreen)
				}
				return true
			}
			.toggle_maximize {
				app.maximized = !app.maximized
				if app.win != unsafe { nil } {
					C.witty_wl_set_maximized(app.win, app.maximized)
				}
				return true
			}
			.config_change {
				if app.win != unsafe { nil } {
					C.witty_wl_set_opaque(app.win, effective_window_opaque(&app.runtime.config))
				}
				app.force_present = true
				app.needs_render = true
				return true
			}
			.render {
				app.needs_render = true
				return true
			}
			else {}
		}

		mut pane := app.pane_for_target(action.target) or { return false }
		match action.action {
			.set_title {
				if action.data is apprt.SetTitle {
					pane.title = action.data.title.clone()
					pane.host.title = pane.title
					if active := app.active_pane() {
						if active.id == pane.id && app.win != unsafe { nil } {
							C.witty_wl_set_title(app.win, &char(pane.title.str))
						}
					}
					return true
				}
			}
			.mouse_shape {
				if action.data is terminal.MouseShape {
					pane.cursor_shape = map_cursor_shape(action.data)
					if active := app.active_pane() {
						if active.id == pane.id && app.win != unsafe { nil } {
							C.witty_wl_set_cursor_shape(app.win, pane.cursor_shape)
						}
					}
					return true
				}
			}
			.mouse_visibility {
				if action.data is apprt.MouseVisibility && app.win != unsafe { nil } {
					C.witty_wl_set_cursor_visible(app.win, action.data == .visible)
					return true
				}
			}
			.show_child_exited {
				app.quit_ordered = true
				return true
			}
			else {}
		}
		return false
	}

	fn (mut app SwWaylandApp) select_tab(index int) {
		if index < 0 || index >= app.tabs.len || index == app.active_tab {
			return
		}
		if prev := app.active_pane() {
			mut pp := unsafe { prev }
			pp.surface.focus_callback(false) or { log.warn(err.msg()) }
			pp.surface.occlusion_callback(false) or { log.warn(err.msg()) }
		}
		app.active_tab = index
		if cur := app.active_pane() {
			mut cp := unsafe { cur }
			cp.surface.occlusion_callback(true) or { log.warn(err.msg()) }
			cp.surface.focus_callback(app.focused) or { log.warn(err.msg()) }
			if app.win != unsafe { nil } {
				C.witty_wl_set_title(app.win, &char(cp.title.str))
				C.witty_wl_set_cursor_shape(app.win, cp.cursor_shape)
			}
			app.sync_active_pane_size()
		}
		app.force_present = true
		app.needs_render = true
	}

	fn (mut app SwWaylandApp) close_active_tab() {
		if app.tabs.len == 0 {
			app.quit_ordered = true
			return
		}
		mut tab := app.tabs[app.active_tab]
		mut iterator := tab.tree.iterator()
		for {
			entry := iterator.next() or { break }
			mut p := unsafe { entry.view }
			if !isnil(p.surface_ref) {
				app.core.delete_surface(p.surface_ref)
			}
			if !isnil(p.surface) && p.surface.renderer_os_thread != none {
				p.surface.deinit()
			}
		}
		tab.tree.free()
		app.tabs.delete(app.active_tab)
		if app.tabs.len == 0 {
			app.quit_ordered = true
			return
		}
		if app.active_tab >= app.tabs.len {
			app.active_tab = app.tabs.len - 1
		}
		if cur := app.active_pane() {
			mut cp := unsafe { cur }
			cp.surface.occlusion_callback(true) or { log.warn(err.msg()) }
			cp.surface.focus_callback(app.focused) or { log.warn(err.msg()) }
		}
		app.sync_active_pane_size()
	}

	fn (mut app SwWaylandApp) create_tab() ! {
		app.next_id++
		w, h := app.pixel_size()
		s := f32(sw_sanitize_scale(app.scale))
		mut pane := &SwPane{
			id:      app.next_id
			surface: &core.Surface{}
			host:    &apprt.RuntimeSurface{
				content_scale:         apprt.ContentScale{ x: s, y: s }
				size:                  apprt.SurfaceSize{ width: w, height: h }
				renderer_shares_gg:    false
				user_data:             app
				close_fn:              sw_close_surface
				startup_size_fn:       sw_startup_size
				set_clipboard_fn:      sw_clipboard_write
				clipboard_request_fn:  sw_clipboard_read
				supports_clipboard_fn: sw_supports_clipboard
			}
		}
		pane.surface_ref = &core.SurfaceRef{
			id:           pane.id
			core_surface: pane.surface
			rt_app:       app.runtime
		}
		app.initializing = pane
		defer {
			app.initializing = unsafe { nil }
		}
		mut cfg := app.runtime.config.clone()
		pane.surface.init_with_options(&cfg, mut app.core, app.runtime, pane.host, core.SurfaceInitOptions{})!
		pane.surface.renderer.enable_software_fallback()
		pane.surface.renderer_thread.set_refresh_rate(app.refresh_hz)
		app.core.add_surface(pane.surface_ref)

		if prev := app.active_pane() {
			mut pp := unsafe { prev }
			pp.surface.focus_callback(false) or { log.warn(err.msg()) }
			pp.surface.occlusion_callback(false) or { log.warn(err.msg()) }
		}
		app.tabs << SwTab{
			id:   pane.id
			tree: datastruct.SplitTree.new[SwPane](pane)
		}
		app.active_tab = app.tabs.len - 1
	}

	fn (mut app SwWaylandApp) destroy_all() {
		for mut tab in app.tabs {
			mut iterator := tab.tree.iterator()
			for {
				entry := iterator.next() or { break }
				mut p := unsafe { entry.view }
				if !isnil(p.surface_ref) {
					app.core.delete_surface(p.surface_ref)
				}
				if !isnil(p.surface) && p.surface.renderer_os_thread != none {
					p.surface.deinit()
				}
			}
			tab.tree.free()
		}
		app.tabs.clear()
		if app.win != unsafe { nil } {
			C.witty_wl_deinit(app.win)
			app.win = unsafe { nil }
		}
	}

	fn (mut app SwWaylandApp) draw_and_present() ! {
		pane := app.active_pane() or { return }
		mut p := unsafe { pane }
		w, h := app.pixel_size()
		if w == 0 || h == 0 {
			return
		}
		resized := app.canvas_w != w || app.canvas_h != h
		if resized {
			count := int(w) * int(h)
			if app.canvas.len != count {
				app.canvas = []u32{len: count}
			}
			app.canvas_w = w
			app.canvas_h = h
			app.force_present = true
		}
		app.sync_active_pane_size()
		drawn := p.surface.renderer.draw_software_frame(app.canvas.data, w, h, resized || app.force_present)
		if !drawn && !app.present_pending && !app.force_present {
			return
		}
		opaque := effective_window_opaque(&app.runtime.config)
		if app.win != unsafe { nil } {
			rc := C.witty_wl_present_bgra(app.win, app.canvas.data, w, h, app.logical_w,
				app.logical_h, opaque)
			if rc == 1 {
				app.present_pending = true
			} else {
				app.present_pending = false
				app.force_present = false
			}
		} else {
			app.present_pending = false
			app.force_present = false
		}
		if app.screenshot != '' && drawn && !app.capture_started {
			app.capture_started = true
			delay_ns := i64(math.max(0.0, app.screenshot_delay) * f64(time.second))
			app.capture_deadline = i64(time.sys_mono_now()) + delay_ns
		}
		if app.screenshot != '' && app.capture_started {
			now_ns := i64(time.sys_mono_now())
			if now_ns >= app.capture_deadline {
				mut rgba := []u8{len: int(w) * int(h) * 4}
				C.witty_wl_bgra_to_rgba(app.canvas.data, rgba.data, u64(w) * u64(h))
				stbi.stbi_write_png(app.screenshot, int(w), int(h), 4, rgba.data,
					int(w) * 4)!
				app.capture_complete = true
				app.quit_ordered = true
			}
		}
	}

	fn run_wayland_software(mut terminal_app core.App, path string, delay f64, server_mode bool, class_override string) ! {
		if os.getenv('WAYLAND_DISPLAY').trim_space().len == 0 {
			return error('WAYLAND_DISPLAY is not set')
		}
		// Force software fallback in Renderer.init before any surface/renderer spawns.
		os.setenv('WITTY_RENDERER', 'software', true)
		internal_os.init_global_domain() or { log.warn('i18n initialization failed: ${err}') }

		raw_args := internal_os.process_args()
		mut config := configpkg.Config.load_argv(raw_args) or {
			mut def := configpkg.Config.default()
			def.add_diagnostic_fmt(err.msg())
			def
		}
		if class_override.len > 0 {
			config.class = class_override
		}
		if path != '' {
			config.wait_after_command = true
			config.window_show_tab_bar = .never
		}

		mut init_w := i32(800)
		mut init_h := i32(600)
		if path == '' && !config.fullscreen && config.window_width > 0 && config.window_height > 0 {
			if sz := terminal_app.initial_window_size(&config) {
				init_w = i32(math.max(1, sz.width))
				init_h = i32(math.max(1, sz.height))
			}
		}

		mut app := &SwWaylandApp{
			core:             terminal_app
			runtime:          &apprt.RuntimeApp{
				config:    config
				action_fn: sw_dispatch_action
				wakeup_fn: sw_wakeup_fn
			}
			logical_w:        init_w
			logical_h:        init_h
			screenshot:       path
			screenshot_delay: delay
			server_mode:      server_mode
		}
		app.runtime.user_data = app

		cbs := C.WittyWlCallbacks{
			user_data:         app
			on_configure:      voidptr(sw_on_configure)
			on_close:          voidptr(sw_on_close)
			on_scale:          voidptr(sw_on_scale)
			on_output_refresh: voidptr(sw_on_output_refresh)
			on_key:            voidptr(sw_on_key)
			on_pointer_motion: voidptr(sw_on_pointer_motion)
			on_pointer_button: voidptr(sw_on_pointer_button)
			on_pointer_axis:   voidptr(sw_on_pointer_axis)
			on_pointer_leave:  voidptr(sw_on_pointer_leave)
			on_ime_preedit:    voidptr(sw_on_ime_preedit)
			on_ime_commit:     voidptr(sw_on_ime_commit)
			on_frame_done:     voidptr(sw_on_frame_done)
		}

		app_id := effective_window_app_id(&config)
		title := effective_window_title(&config)
		opaque := effective_window_opaque(&config)
		decorated := config.window_decoration != .none_
		fullscreen := path == '' && config.fullscreen

		mut err_buf := [256]char{}
		app.win = C.witty_wl_init(&char(app_id.str), &char(title.str), init_w, init_h,
			fullscreen, decorated, opaque, &cbs, &err_buf[0], 256)
		if app.win == unsafe { nil } {
			msg := unsafe { cstring_to_vstring(&err_buf[0]) }
			return error(msg)
		}
		defer {
			app.destroy_all()
		}

		app.core.focus_event(app.focused)
		app.create_tab()!
		app.draw_and_present()!

		for !app.quit_ordered {
			if app.needs_render || app.present_pending {
				app.needs_render = false
				app.core.tick(mut app.runtime) or { log.error('terminal update failed: ${err}') }
				app.draw_and_present()!
			}
			if app.quit_ordered {
				break
			}
			mut timeout_ms := i32(-1)
			if app.screenshot != '' && app.capture_started && !app.capture_complete {
				rem_ns := app.capture_deadline - i64(time.sys_mono_now())
				timeout_ms = if rem_ns <= 0 { i32(0) } else { i32(math.max(1, rem_ns / 1_000_000)) }
			}
			rc := C.witty_wl_poll_step(app.win, timeout_ms)
			if rc < 0 {
				break
			}
			if rc > 0 {
				app.needs_render = true
			}
			if app.screenshot != '' && app.capture_started && !app.capture_complete
				&& i64(time.sys_mono_now()) >= app.capture_deadline {
				app.force_present = true
				app.needs_render = true
			}
		}

		if err := app.failure {
			return err
		}
		if path != '' && !app.capture_complete {
			return error('terminal closed before screenshot')
		}
	}
}
