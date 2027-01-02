@[has_globals]
module sw_wayland

$if linux && !vinix ? {
	import a11y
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
	#flag -I@VMODROOT/modules/apprt/sw_wayland
	#include "sw_wayland.h"
	#flag linux @VMODROOT/modules/apprt/sw_wayland/sw_wayland.c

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
		on_drop_text      voidptr
	}

	fn C.witty_wl_sync_shm_dirty(src &u32, dst &u32, width u32, height u32, full_sync bool, out_rects &C.WittyWlRect, max_rects i32) i32
	fn C.witty_wl_sync_shm_double_buffered(src &u32, dst &u32, front &u32, width u32, height u32, dst_full_sync bool, out_rects &C.WittyWlRect, max_rects i32) i32
	fn C.witty_wl_bgra_to_rgba(bgra &u32, rgba &u8, pixel_count u64)
	fn C.witty_wl_create_shm_fd(size_bytes u64) i32
	fn C.witty_wl_shm_mmap(fd i32, size_bytes u64) voidptr
	fn C.witty_wl_shm_munmap(ptr voidptr, size_bytes u64)
	fn C.witty_wl_close_fd(fd i32)

	fn C.witty_wl_display_init(err_buf &char, err_buf_len i32) voidptr
	fn C.witty_wl_display_deinit(disp voidptr)
	fn C.witty_wl_display_set_ipc_fd(disp voidptr, ipc_fd i32)
	fn C.witty_wl_display_wakeup(disp voidptr)
	fn C.witty_wl_display_poll_step(disp voidptr, timeout_ms i32) i32
	fn C.witty_wl_display_window_count(disp voidptr) u32
	fn C.witty_wl_display_int_scale(disp voidptr) i32
	fn C.witty_wl_display_refresh_mhz(disp voidptr) i32
	fn C.witty_wl_display_term_signal_install(disp voidptr) bool
	fn C.witty_wl_display_term_signal_uninstall()
	fn C.witty_wl_display_term_signal_take_pending() bool

	fn C.witty_wl_window_create(disp voidptr, app_id &char, title &char, width i32, height i32, fullscreen bool, decorated bool, opaque bool, cbs &C.WittyWlCallbacks, err_buf &char, err_buf_len i32) voidptr
	fn C.witty_wl_window_destroy(win voidptr)
	fn C.witty_wl_window_display(win voidptr) voidptr

	fn C.witty_wl_init(app_id &char, title &char, width i32, height i32, fullscreen bool, decorated bool, opaque bool, cbs &C.WittyWlCallbacks, err_buf &char, err_buf_len i32) voidptr
	fn C.witty_wl_deinit(win voidptr)
	fn C.witty_wl_set_title(win voidptr, title &char)
	fn C.witty_wl_set_fullscreen(win voidptr, fullscreen bool)
	fn C.witty_wl_set_maximized(win voidptr, maximized bool)
	fn C.witty_wl_set_opaque(win voidptr, opaque bool)
	fn C.witty_wl_set_opaque_and_commit(win voidptr, opaque bool)
	fn C.witty_wl_opaque_region_dims(opaque bool, width i32, height i32, out_w &i32, out_h &i32) bool
	fn C.witty_wl_sigusr2_install(win voidptr) bool
	fn C.witty_wl_display_sigusr2_install(disp voidptr) bool
	fn C.witty_wl_sigusr2_uninstall()
	fn C.witty_wl_sigusr2_take_pending() bool
	fn C.witty_wl_set_cursor_shape(win voidptr, shape u32)
	fn C.witty_wl_set_cursor_visible(win voidptr, visible bool)
	fn C.witty_wl_set_ime_rect(win voidptr, x i32, y i32, width i32, height i32)
	fn C.witty_wl_set_ime_enabled(win voidptr, enabled bool)
	fn C.witty_wl_present_bgra(win voidptr, bgra &u32, width u32, height u32, logical_width i32, logical_height i32, opaque bool) i32
	fn C.witty_wl_shm_acquire(win voidptr, width u32, height u32, opaque bool, out_pixels &&u32, out_needs_full_sync &bool) i32
	fn C.witty_wl_shm_commit(win voidptr, slot_idx i32, logical_width i32, logical_height i32, opaque bool, damage_rects &C.WittyWlRect, n_rects i32) i32
	fn C.witty_wl_clipboard_write(win voidptr, data &char, len i32) bool
	fn C.witty_wl_clipboard_read(win voidptr, buf &char, max_len i32) i32
	fn C.witty_wl_primary_selection_write(win voidptr, data &char, len i32) bool
	fn C.witty_wl_primary_selection_read(win voidptr, buf &char, max_len i32) i32
	fn C.witty_wl_format_uri_list_for_shell(uri_list &char, len i32, out &char, out_cap i32) i32
	fn C.witty_wl_set_blur(win voidptr, enabled bool)
	fn C.witty_wl_set_tearing(win voidptr, enabled bool)
	fn C.witty_wl_request_activation_token(win voidptr, app_id &char, out_token &char, max_len i32) bool
	fn C.witty_wl_activate_with_token(win voidptr, token &char)
	fn C.witty_wl_last_presentation_ns(win voidptr) u64
	fn C.witty_wl_has_primary_selection(win voidptr) bool
	fn C.witty_wl_has_background_blur(win voidptr) bool
	fn C.witty_wl_has_tearing_control(win voidptr) bool
	fn C.witty_wl_has_presentation(win voidptr) bool
	fn C.witty_wl_has_color_management(win voidptr) bool
	fn C.witty_wl_has_xdg_activation(win voidptr) bool
	fn C.witty_wl_wakeup(win voidptr)
	fn C.witty_wl_poll_step(win voidptr, timeout_ms i32) i32
	fn C.witty_wl_has_fractional_scale(win voidptr) bool
	fn C.witty_wl_has_text_input(win voidptr) bool
	fn C.witty_wl_display_has_layer_shell(disp voidptr) bool
	fn C.witty_wl_layer_create(disp voidptr, keyboard_mode u32, opaque bool, cbs &C.WittyWlCallbacks, err_buf &char, err_buf_len i32) voidptr
	fn C.witty_wl_layer_refocus(win voidptr) bool
	fn C.witty_wl_layer_set_geometry(win voidptr, anchor u32, width i32, height i32)
	fn C.witty_wl_frame_pending(win voidptr) bool

	@[heap]
	struct SwPane {
		id int
	mut:
		win          &SwWindow        = unsafe { nil }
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
	struct SwWindow {
		id int
	mut:
		app             &SwWaylandApp = unsafe { nil }
		wl_win          voidptr       = unsafe { nil }
		tabs            []SwTab
		active_tab      int
		initializing    &SwPane = unsafe { nil }
		logical_w       i32     = 800
		logical_h       i32     = 600
		saved_w         i32     = 800
		saved_h         i32     = 600
		scale           f64     = 1.0
		focused         bool    = true
		fullscreen      bool
		maximized       bool
		closed          bool
		quick           bool
		layer_sized     bool
		hide_pending    bool
		needs_render    bool = true
		force_present   bool = true
		present_pending bool
		pointer_x       f64
		pointer_y       f64
		mouse_buttons   u32
		title           string = 'Witty'
		app_id          string
		opaque          bool = true
	}

	@[heap]
	struct SwWaylandApp {
	mut:
		core               &core.App
		runtime            &apprt.RuntimeApp
		disp               voidptr = unsafe { nil }
		windows            []&SwWindow
		next_id            int
		next_win_id        int
		refresh_hz         u16 = 60
		quit_ordered       bool
		last_drawn_win_id  int
		screenshot         string
		screenshot_delay   f64
		capture_started    bool
		capture_deadline   i64
		capture_complete   bool
		failure            ?IError
		server_mode        bool
		quick_only         bool
		ipc_fd             int = -1
		ipc_socket_path    string
		ipc_socket_managed bool
		a11y_engine        a11y.AccessibilityEngine
		a11y_bridge        a11y.AtspiBridge
		a11y_last_poll_ns  i64
		a11y_revision      u64
		clipboard_confirm  SwClipboardConfirm
		clipboard_limiter  SwClipboardLimiter
	}

	fn (w &SwWindow) active_pane() ?&SwPane {
		if w.tabs.len == 0 || w.active_tab < 0 || w.active_tab >= w.tabs.len {
			return none
		}
		tab := &w.tabs[w.active_tab]
		node := tab.tree.nodes[tab.active.idx()]
		if node is datastruct.Leaf[SwPane] {
			return node.view
		}
		return none
	}

	fn (app &SwWaylandApp) find_pane_for_target(target apprt.Target) ?(&SwWindow, &SwPane) {
		if target is apprt.SurfaceTarget {
			for w in app.windows {
				if !isnil(w.initializing) && voidptr(w.initializing.surface) == target.surface {
					return w, w.initializing
				}
				for tab in w.tabs {
					mut iterator := tab.tree.iterator()
					for {
						entry := iterator.next() or { break }
						if voidptr(entry.view.surface) == target.surface {
							return w, entry.view
						}
					}
				}
			}
			return none
		}
		if app.windows.len > 0 {
			mut fallback := app.windows[app.windows.len - 1]
			for w in app.windows {
				if w.focused {
					fallback = w
					break
				}
			}
			if pane := fallback.active_pane() {
				return fallback, pane
			}
		}
		return none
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

	fn (w &SwWindow) pixel_size() (u32, u32) {
		s := sw_sanitize_scale(w.scale)
		pw := u32(math.max(1, math.round(f64(w.logical_w) * s)))
		ph := u32(math.max(1, math.round(f64(w.logical_h) * s)))
		return pw, ph
	}

	// translate_xkb_keysym maps an XKB keysym to Witty's layout-independent Key.
	pub fn translate_xkb_keysym(keysym u32) input.Key {
		match keysym {
			0x0020 { return .space }
			0x0027 { return .quote }
			0x002b { return .equal }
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

	// A nonzero secondary size is centered on the opposite axis. Anchoring
	// only the requested edge avoids stretching it over the entire output.
	fn sw_layer_geometry(pos configpkg.QuickTerminalPosition, size configpkg.QuickTerminalSize, output_w i32, output_h i32) (u32, i32, i32) {
		anchor := match pos {
			.top { u32(1) }
			.bottom { u32(2) }
			.left { u32(4) }
			.right { u32(8) }
			.center { u32(0) }
		}
		sw := u32(math.max(1, output_w))
		sh := u32(math.max(1, output_h))
		dims := size.calculate(pos, configpkg.QuickTerminalDimensions{ width: sw, height: sh })
		return anchor, i32(math.min(sw, math.max(u32(1), dims.width))),
			i32(math.min(sh, math.max(u32(1), dims.height)))
	}

	fn sw_on_configure(ud voidptr, width i32, height i32, activated bool, fullscreen bool, maximized bool) {
		if ud == unsafe { nil } {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		old_w, old_h := w.logical_w, w.logical_h
		if w.quick && !w.layer_sized {
			cfg := &w.app.runtime.config
			anchor, dw, dh := sw_layer_geometry(cfg.quick_terminal_position, cfg.quick_terminal_size,
				width, height)
			C.witty_wl_layer_set_geometry(w.wl_win, anchor, dw, dh)
			w.logical_w = dw
			w.logical_h = dh
			w.layer_sized = true
		} else {
			if width > 0 {
				w.logical_w = width
			}
			if height > 0 {
				w.logical_h = height
			}
		}
		if !w.quick && !fullscreen && !maximized && width > 0 && height > 0 {
			w.saved_w = width
			w.saved_h = height
		}
		w.fullscreen = fullscreen
		w.maximized = maximized
		if w.focused != activated {
			if w.quick && !activated && w.app.runtime.config.quick_terminal_autohide {
				w.hide_pending = true
			}
			w.focused = activated
			if !isnil(w.app) {
				mut any_focused := false
				for win in w.app.windows {
					if win.focused {
						any_focused = true
						break
					}
				}
				w.app.core.focus_event(any_focused)
			}
			if pane := w.active_pane() {
				mut p := unsafe { pane }
				p.surface.focus_callback(activated) or { log.warn(err.msg()) }
			}
		}
		w.sync_active_pane_size()
		w.needs_render = true
		if old_w != w.logical_w || old_h != w.logical_h {
			w.force_present = true
		}
	}

	fn sw_on_close(ud voidptr) {
		if ud == unsafe { nil } {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		if w.quick {
			// An output can disappear while the child process is running.
			w.hide_pending = true
		} else {
			w.closed = true
		}
	}

	fn sw_on_scale(ud voidptr, scale f64) {
		if ud == unsafe { nil } {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		clamped := sw_sanitize_scale(scale)
		if math.abs(w.scale - clamped) > 0.001 {
			w.scale = clamped
			w.sync_all_panes_scale()
			w.sync_active_pane_size()
			w.needs_render = true
			w.force_present = true
		}
	}

	fn sw_on_output_refresh(ud voidptr, refresh_mhz i32) {
		if ud == unsafe { nil } || refresh_mhz <= 0 {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		if isnil(w.app) {
			return
		}
		mut app := w.app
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
			for mut win in app.windows {
				for mut tab in win.tabs {
					mut iterator := tab.tree.iterator()
					for {
						entry := iterator.next() or { break }
						entry.view.surface.renderer_thread.set_refresh_rate(clamped)
					}
				}
			}
		}
	}

	struct SwClipboardConfirm {
	mut:
		active    bool
		is_write  bool
		clipboard apprt.Clipboard
		request   apprt.ClipboardRequest
		pane_id   int
		payload   string
		preview   string
	}

	fn sw_is_untrusted_session() bool {
		return os.getenv('SSH_CONNECTION').len > 0 || os.getenv('SSH_CLIENT').len > 0
			|| os.getenv('SSH_TTY').len > 0
	}

	fn sw_execute_clipboard_write(mut w SwWindow, clipboard apprt.Clipboard, validated string) ! {
		if w.wl_win != unsafe { nil } {
			if clipboard == .standard
				&& C.witty_wl_clipboard_write(w.wl_win, &char(validated.str), i32(validated.len)) {
				return
			}
			if clipboard == .selection && C.witty_wl_has_primary_selection(w.wl_win)
				&& C.witty_wl_primary_selection_write(w.wl_win, &char(validated.str), i32(validated.len)) {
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

	fn sw_handle_clipboard_confirm_key(mut w SwWindow, keysym u32, text string) bool {
		mut app := w.app
		if isnil(app) || !app.clipboard_confirm.active {
			return false
		}
		// Enter (0xff0d) or y/Y approves; Esc (0xff1b) or n/N cancels.
		if keysym == 0xff0d || text == 'y' || text == 'Y' {
			pending := app.clipboard_confirm
			app.clipboard_confirm = SwClipboardConfirm{}
			if pending.is_write {
				sw_execute_clipboard_write(mut w, pending.clipboard, pending.payload) or {
					log.warn(err.msg())
				}
			} else if pane := w.active_pane() {
				if pane.id == pending.pane_id {
					mut p := unsafe { pane }
					p.surface.complete_clipboard_request(pending.request, pending.payload, true) or {
						log.warn(err.msg())
					}
				}
			}
			w.needs_render = true
			return true
		}
		if keysym == 0xff1b || text == 'n' || text == 'N' {
			app.clipboard_confirm = SwClipboardConfirm{}
			w.needs_render = true
			return true
		}
		return true
	}

	fn sw_on_key(ud voidptr, keysym u32, keycode u32, state u32, mods u16, consumed_mods u16, unshifted_cp u32, utf8 &char, utf8_len i32, is_repeat bool) {
		if ud == unsafe { nil } {
			return
		}
		_ = keycode
		mut w := unsafe { &SwWindow(ud) }
		text := if state == 1 && utf8 != unsafe { nil } && utf8_len > 0 {
			unsafe { tos(utf8, utf8_len).clone() }
		} else {
			''
		}
		if state == 1 && sw_handle_clipboard_confirm_key(mut w, keysym, text) {
			return
		}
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
		if !isnil(w.app) && w.app.core.key_event(mut w.app.runtime, ev) {
			w.needs_render = true
			return
		}
		if pane := w.active_pane() {
			mut p := unsafe { pane }
			p.surface.key_callback(ev) or { log.warn(err.msg()) }
			w.needs_render = true
		}
	}

	fn sw_on_pointer_motion(ud voidptr, x f64, y f64) {
		if ud == unsafe { nil } {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		w.pointer_x = x
		w.pointer_y = y
		if pane := w.active_pane() {
			mut p := unsafe { pane }
			s := f32(sw_sanitize_scale(w.scale))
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
		mut w := unsafe { &SwWindow(ud) }
		btn := translate_evdev_button(button)
		if btn == .unknown {
			return
		}
		if pressed {
			w.mouse_buttons |= u32(1) << int(btn)
		} else {
			w.mouse_buttons &= ~(u32(1) << int(btn))
		}
		if pane := w.active_pane() {
			mut p := unsafe { pane }
			st := if pressed { input.MouseButtonState.press } else { .release }
			p.surface.mouse_button_callback(st, btn, input.Mods{}) or { log.warn(err.msg()) }
			w.needs_render = true
		}
	}

	fn sw_on_pointer_axis(ud voidptr, dx f64, dy f64, precision bool) {
		if ud == unsafe { nil } {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		if pane := w.active_pane() {
			mut p := unsafe { pane }
			smods := input.ScrollMods.init(precision, .none_)
			p.surface.scroll_callback(dx, dy, smods) or { log.warn(err.msg()) }
			w.needs_render = true
		}
	}

	fn sw_on_pointer_leave(ud voidptr) {
		if ud == unsafe { nil } {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		w.mouse_buttons = 0
	}

	fn sw_on_ime_preedit(ud voidptr, text &char, len i32) {
		if ud == unsafe { nil } {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		if pane := w.active_pane() {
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
				w.sync_ime_rect()
			}
			w.needs_render = true
		}
	}

	fn sw_on_ime_commit(ud voidptr, text &char, len i32) {
		if ud == unsafe { nil } || text == unsafe { nil } || len <= 0 {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		commit := unsafe { tos(text, len).clone() }
		if pane := w.active_pane() {
			mut p := unsafe { pane }
			if p.has_preedit {
				p.has_preedit = false
				p.surface.preedit_callback(none) or { log.warn(err.msg()) }
			}
			p.surface.key_callback(input.KeyEvent{
				action: .press
				utf8:   commit
			}) or { log.warn(err.msg()) }
			w.needs_render = true
		}
	}

	fn sw_on_frame_done(ud voidptr) {
		if ud == unsafe { nil } {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		if w.present_pending {
			w.needs_render = true
		}
	}

	fn sw_on_drop_text(ud voidptr, text &char, len i32) {
		if ud == unsafe { nil } || text == unsafe { nil } || len <= 0 {
			return
		}
		mut w := unsafe { &SwWindow(ud) }
		dropped := unsafe { tos(text, len).clone() }
		cleaned := security.validate_clipboard_payload(dropped, security.ClipboardValidationOptions{
			allow_escape:         false
			reject_control_chars: true
			reject_nul:           true
		}) or { return }
		if pane := w.active_pane() {
			mut p := unsafe { pane }
			p.surface.key_callback(input.KeyEvent{
				action: .press
				utf8:   cleaned
			}) or { log.warn(err.msg()) }
			w.needs_render = true
		}
	}

	fn sw_wakeup_fn(ud voidptr) {
		if ud == unsafe { nil } {
			return
		}
		app := unsafe { &SwWaylandApp(ud) }
		if app.disp != unsafe { nil } {
			C.witty_wl_display_wakeup(app.disp)
		}
	}

	fn (mut w SwWindow) sync_ime_rect() {
		if w.wl_win == unsafe { nil } {
			return
		}
		pane := w.active_pane() or { return }
		pos := pane.surface.ime_point()
		s := sw_sanitize_scale(w.scale)
		C.witty_wl_set_ime_rect(w.wl_win, i32(math.round(pos.x / s)), i32(math.round(pos.y / s)),
			i32(math.max(2.0, math.round(pos.width / s))),
			i32(math.max(1.0, math.round(pos.height / s))))
	}

	fn (mut w SwWindow) sync_all_panes_scale() {
		s := sw_sanitize_scale(w.scale)
		cs := apprt.ContentScale{ x: f32(s), y: f32(s) }
		for mut tab in w.tabs {
			mut iterator := tab.tree.iterator()
			for {
				entry := iterator.next() or { break }
				if isnil(entry.view) {
					continue
				}
				mut p := unsafe { entry.view }
				if p.host.content_scale.x != cs.x || p.host.content_scale.y != cs.y {
					p.host.content_scale = cs
					p.surface.content_scale_callback(cs) or { log.warn(err.msg()) }
				}
			}
		}
	}

	fn (mut w SwWindow) sync_active_pane_size() {
		pane := w.active_pane() or { return }
		mut p := unsafe { pane }
		s := sw_sanitize_scale(w.scale)
		if p.host.content_scale.x != f32(s) {
			p.host.content_scale = apprt.ContentScale{ x: f32(s), y: f32(s) }
			p.surface.content_scale_callback(p.host.content_scale) or { log.warn(err.msg()) }
		}
		pw, ph := w.pixel_size()
		sz := apprt.SurfaceSize{ width: pw, height: ph }
		if p.host.size != sz {
			p.host.size = sz
			p.surface.size_callback(sz) or { log.warn(err.msg()) }
		}
	}

	fn sw_startup_size(data voidptr, size apprt.InitialSize, minimum apprt.SizeLimit) ?apprt.SurfaceSize {
		mut w := unsafe { &SwWindow(data) }
		s := sw_sanitize_scale(w.scale)
		req_w := u32(math.min(65535, math.max(math.round(f64(size.width) * s), minimum.min_width)))
		req_h := u32(math.min(65535, math.max(math.round(f64(size.height) * s), minimum.min_height)))
		w.logical_w = i32(math.max(1, math.round(f64(req_w) / s)))
		w.logical_h = i32(math.max(1, math.round(f64(req_h) / s)))
		return apprt.SurfaceSize{ width: req_w, height: req_h }
	}

	fn sw_close_surface(data voidptr, confirm bool) {
		_ = confirm
		if data == unsafe { nil } {
			return
		}
		mut w := unsafe { &SwWindow(data) }
		w.closed = true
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
		mut w := unsafe { &SwWindow(data) }
		mut app := w.app
		pane := w.active_pane() or { return false }
		mut p := unsafe { pane }
		is_osc52 := request.tag() != .paste
		if is_osc52 && !isnil(app) {
			app.clipboard_limiter.mu.lock()
			allowed := app.clipboard_limiter.osc52_read.allow_now()
			app.clipboard_limiter.mu.unlock()
			if !allowed {
				return error('clipboard read rate limit exceeded')
			}
		}

		mut text := ''
		if w.wl_win != unsafe { nil } {
			if clipboard == .standard {
				mut buf := []u8{len: 1048576}
				n := C.witty_wl_clipboard_read(w.wl_win, &char(buf.data), i32(buf.len))
				if n > 0 {
					text = buf[..int(n)].bytestr()
				}
			} else if clipboard == .selection && C.witty_wl_has_primary_selection(w.wl_win) {
				mut buf := []u8{len: 1048576}
				n := C.witty_wl_primary_selection_read(w.wl_win, &char(buf.data), i32(buf.len))
				if n > 0 {
					text = buf[..int(n)].bytestr()
				}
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
		if is_osc52 && !isnil(w.app)
			&& security.effective_osc52_read_permission(.allow, sw_is_untrusted_session()) == .ask {
			w.app.clipboard_confirm = SwClipboardConfirm{
				active:    true
				is_write:  false
				clipboard: clipboard
				request:   request
				pane_id:   p.id
				payload:   text
				preview:   security.sanitize_clipboard_for_display(text, 512)
			}
			w.needs_render = true
			return true
		}
		p.surface.complete_clipboard_request(request, text, false) or {
			if err.msg() !in ['UnauthorizedPaste', 'UnsafePaste', 'BracketedPaste'] {
				return err
			}
			if !isnil(w.app) {
				w.app.clipboard_confirm = SwClipboardConfirm{
					active:    true
					is_write:  false
					clipboard: clipboard
					request:   request
					pane_id:   p.id
					payload:   text
					preview:   security.sanitize_clipboard_for_display(text, 512)
				}
				w.needs_render = true
			}
		}
		return true
	}

	fn sw_clipboard_write(data voidptr, clipboard apprt.Clipboard, contents []apprt.ClipboardContent, confirm bool) ! {
		if data == unsafe { nil } {
			return
		}
		mut w := unsafe { &SwWindow(data) }
		mut app := w.app
		for content in contents {
			if !content.mime.starts_with('text/plain') {
				continue
			}
			if !isnil(app) {
				app.clipboard_limiter.mu.lock()
				allowed := app.clipboard_limiter.osc52_write.allow_now()
				app.clipboard_limiter.mu.unlock()
				if !allowed {
					return error('clipboard write rate limit exceeded')
				}
			}
			validated := security.validate_clipboard_payload(content.data, security.ClipboardValidationOptions{
				allow_escape:         false
				reject_control_chars: true
				reject_nul:           true
			})!
			if confirm && !isnil(app) {
				app.clipboard_confirm = SwClipboardConfirm{
					active:    true
					is_write:  true
					clipboard: clipboard
					payload:   validated
					preview:   security.sanitize_clipboard_for_display(validated, 512)
				}
				w.needs_render = true
				return
			}
			sw_execute_clipboard_write(mut w, clipboard, validated)!
			return
		}
	}

	fn sw_dispatch_action(data voidptr, action apprt.RuntimeAction) !bool {
		if data == unsafe { nil } {
			return false
		}
		mut app := unsafe { &SwWaylandApp(data) }
		match action.action {
			.toggle_quick_terminal {
				return app.toggle_quick_terminal()!
			}
			.quit, .close_all_windows {
				app.quit_ordered = true
				return true
			}
			.new_window {
				mut opts := app.runtime.config.clone()
				_ = app.open_window(&opts, '', '', app.runtime.config.fullscreen && app.windows.len == 0)!
				return true
			}
			else {}
		}

		mut w, mut pane := app.find_pane_for_target(action.target) or { return false }
		match action.action {
			.close_window {
				w.closed = true
				return true
			}
			.new_tab {
				mut cfg := app.runtime.config.clone()
				app.create_tab_in_window(mut w, &cfg)!
				w.needs_render = true
				w.force_present = true
				return true
			}
			.close_tab {
				app.close_active_tab(mut w)
				w.needs_render = true
				w.force_present = true
				return true
			}
			.goto_tab {
				if action.data is apprt.GotoTab && w.tabs.len > 0 {
					next_tab := match action.data {
						.previous { (w.active_tab + w.tabs.len - 1) % w.tabs.len }
						.next { (w.active_tab + 1) % w.tabs.len }
						.last { w.tabs.len - 1 }
						else { int(action.data) }
					}
					if next_tab >= 0 && next_tab < w.tabs.len && next_tab != w.active_tab {
						w.select_tab(next_tab)
					}
					return true
				}
			}
			.toggle_fullscreen {
				w.fullscreen = !w.fullscreen
				if w.wl_win != unsafe { nil } {
					C.witty_wl_set_fullscreen(w.wl_win, w.fullscreen)
				}
				return true
			}
			.toggle_maximize {
				w.maximized = !w.maximized
				if w.wl_win != unsafe { nil } {
					C.witty_wl_set_maximized(w.wl_win, w.maximized)
				}
				return true
			}
			.config_change {
				opaque := effective_window_opaque(&app.runtime.config)
				blur := effective_window_blur(&app.runtime.config)
				for mut win in app.windows {
					win.opaque = opaque
					if win.wl_win != unsafe { nil } {
						C.witty_wl_set_opaque_and_commit(win.wl_win, opaque)
						C.witty_wl_set_blur(win.wl_win, blur)
					}
					win.force_present = true
					win.needs_render = true
				}
				return true
			}
			.render {
				w.needs_render = true
				return true
			}
			.set_title {
				if action.data is apprt.SetTitle {
					pane.title = action.data.title.clone()
					pane.host.title = pane.title
					if active := w.active_pane() {
						if active.id == pane.id && w.wl_win != unsafe { nil } {
							C.witty_wl_set_title(w.wl_win, &char(pane.title.str))
						}
					}
					return true
				}
			}
			.mouse_shape {
				if action.data is terminal.MouseShape {
					pane.cursor_shape = map_cursor_shape(action.data)
					if active := w.active_pane() {
						if active.id == pane.id && w.wl_win != unsafe { nil } {
							C.witty_wl_set_cursor_shape(w.wl_win, pane.cursor_shape)
						}
					}
					return true
				}
			}
			.mouse_visibility {
				if action.data is apprt.MouseVisibility && w.wl_win != unsafe { nil } {
					C.witty_wl_set_cursor_visible(w.wl_win, action.data == .visible)
					return true
				}
			}
			.show_child_exited {
				// Return false so core/surface.v preserves abnormal-exit messages
				// and respects wait_after_command before calling close_surface.
				return false
			}
			else {}
		}
		return false
	}

	fn (mut w SwWindow) select_tab(index int) {
		if index < 0 || index >= w.tabs.len || index == w.active_tab {
			return
		}
		if prev := w.active_pane() {
			mut pp := unsafe { prev }
			pp.surface.focus_callback(false) or { log.warn(err.msg()) }
			pp.surface.occlusion_callback(false) or { log.warn(err.msg()) }
		}
		w.active_tab = index
		if cur := w.active_pane() {
			mut cp := unsafe { cur }
			cp.surface.occlusion_callback(true) or { log.warn(err.msg()) }
			cp.surface.focus_callback(w.focused) or { log.warn(err.msg()) }
			if w.wl_win != unsafe { nil } {
				C.witty_wl_set_title(w.wl_win, &char(cp.title.str))
				C.witty_wl_set_cursor_shape(w.wl_win, cp.cursor_shape)
			}
			w.sync_active_pane_size()
		}
		w.force_present = true
		w.needs_render = true
	}

	fn (mut app SwWaylandApp) close_active_tab(mut w SwWindow) {
		if w.tabs.len == 0 {
			w.closed = true
			return
		}
		mut tab := w.tabs[w.active_tab]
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
		w.tabs.delete(w.active_tab)
		if w.tabs.len == 0 {
			w.closed = true
			return
		}
		if w.active_tab >= w.tabs.len {
			w.active_tab = w.tabs.len - 1
		}
		if cur := w.active_pane() {
			mut cp := unsafe { cur }
			cp.surface.occlusion_callback(true) or { log.warn(err.msg()) }
			cp.surface.focus_callback(w.focused) or { log.warn(err.msg()) }
		}
		w.sync_active_pane_size()
	}

	fn (mut app SwWaylandApp) create_tab_in_window(mut w SwWindow, cfg_in &configpkg.Config) ! {
		app.next_id++
		pw, ph := w.pixel_size()
		s := f32(sw_sanitize_scale(w.scale))
		mut pane := &SwPane{
			id:      app.next_id
			win:     w
			surface: &core.Surface{}
			host:    &apprt.RuntimeSurface{
				content_scale:         apprt.ContentScale{ x: s, y: s }
				size:                  apprt.SurfaceSize{ width: pw, height: ph }
				renderer_shares_gg:    false
				user_data:             w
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
		w.initializing = pane
		defer {
			w.initializing = unsafe { nil }
		}
		mut cfg := cfg_in.clone()
		pane.surface.init_with_options(&cfg, mut app.core, app.runtime, pane.host, core.SurfaceInitOptions{})!
		pane.surface.renderer.enable_software_fallback()
		pane.surface.renderer_thread.set_refresh_rate(app.refresh_hz)
		app.core.add_surface(pane.surface_ref)

		if prev := w.active_pane() {
			mut pp := unsafe { prev }
			pp.surface.focus_callback(false) or { log.warn(err.msg()) }
			pp.surface.occlusion_callback(false) or { log.warn(err.msg()) }
		}
		w.tabs << SwTab{
			id:   pane.id
			tree: datastruct.SplitTree.new[SwPane](pane)
		}
		w.active_tab = w.tabs.len - 1
	}

	fn (w &SwWindow) callbacks() C.WittyWlCallbacks {
		return C.WittyWlCallbacks{
			user_data:         w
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
			on_drop_text:      voidptr(sw_on_drop_text)
		}
	}

	fn (mut w SwWindow) hide_quick_terminal() {
		C.witty_wl_window_destroy(w.wl_win)
		w.wl_win = unsafe { nil }
		w.focused = false
		w.hide_pending = false
		w.layer_sized = false
		w.present_pending = false
		if pane := w.active_pane() {
			mut p := unsafe { pane }
			p.surface.focus_callback(false) or { log.warn(err.msg()) }
			p.surface.occlusion_callback(false) or { log.warn(err.msg()) }
		}
		w.app.core.focus_event(w.app.windows.any(it.focused))
	}

	fn (mut app SwWaylandApp) toggle_quick_terminal() !bool {
		if !app.quick_only {
			return apprt.launch_quick_terminal(&app.runtime.config)
		}
		if !C.witty_wl_display_has_layer_shell(app.disp) {
			return false
		}
		mut w := &SwWindow{
			app:     app
			id:      app.next_win_id + 1
			quick:   true
			focused: false
		}
		for win in app.windows {
			if win.quick && !win.closed {
				w = unsafe { win }
				break
			}
		}
		if w.wl_win != unsafe { nil } {
			if !w.hide_pending && C.witty_wl_layer_refocus(w.wl_win) {
				return true
			}
			// Defer destruction until after input dispatch returns.
			w.hide_pending = true
			return true
		}
		cfg := &app.runtime.config
		kbd := match cfg.quick_terminal_keyboard_interactivity {
			.none_ { u32(0) }
			.exclusive { u32(1) }
			.on_demand { u32(2) }
		}
		w.opaque = effective_window_opaque(cfg)
		w.scale = f64(C.witty_wl_display_int_scale(app.disp))
		cbs := w.callbacks()
		mut err_buf := [256]char{}
		w.wl_win = C.witty_wl_layer_create(app.disp, kbd, w.opaque, &cbs, &err_buf[0], 256)
		if w.wl_win == unsafe { nil } {
			return error(unsafe { cstring_to_vstring(&err_buf[0]) })
		}
		if effective_window_blur(cfg) {
			C.witty_wl_set_blur(w.wl_win, true)
		}
		if w.tabs.len == 0 {
			app.next_win_id++
			app.create_tab_in_window(mut w, cfg) or {
				C.witty_wl_window_destroy(w.wl_win)
				return err
			}
			app.windows << w
		} else if pane := w.active_pane() {
			mut p := unsafe { pane }
			p.surface.occlusion_callback(true) or { log.warn(err.msg()) }
		}
		w.force_present = true
		w.needs_render = true
		return true
	}

	fn (mut app SwWaylandApp) open_window(cfg_in &configpkg.Config, app_id_override string, title_override string, fullscreen bool) !&SwWindow {
		mut init_w := i32(800)
		mut init_h := i32(600)
		mut start_maximized := cfg_in.maximize
		if app.screenshot == '' && !fullscreen {
			if cfg_in.window_width > 0 && cfg_in.window_height > 0 {
				if sz := app.core.initial_window_size(cfg_in) {
					init_w = i32(math.max(1, sz.width))
					init_h = i32(math.max(1, sz.height))
				}
			} else if apprt.should_restore_window_state(cfg_in.window_save_state, false) {
				saved := apprt.load_window_state()
				// Wayland compositors own global coordinates; restore size/maximize only.
				geom := apprt.resolve_startup_geometry(cfg_in, saved, u32(init_w), u32(init_h),
					false, false)
				if geom.from_saved {
					init_w = i32(geom.width)
					init_h = i32(geom.height)
				}
				start_maximized = geom.maximized
			}
		}
		app_id := if app_id_override.len > 0 { app_id_override } else { effective_window_app_id(cfg_in) }
		title := if title_override.len > 0 { title_override } else { effective_window_title(cfg_in) }
		opaque := effective_window_opaque(cfg_in)
		decorated := cfg_in.window_decoration != .none_

		app.next_win_id++
		mut w := &SwWindow{
			id:        app.next_win_id
			app:       app
			logical_w: init_w
			logical_h: init_h
			saved_w:   init_w
			saved_h:   init_h
			scale:     f64(C.witty_wl_display_int_scale(app.disp))
			title:     title
			app_id:    app_id
			opaque:    opaque
		}

		cbs := w.callbacks()

		mut err_buf := [256]char{}
		w.wl_win = C.witty_wl_window_create(app.disp, &char(app_id.str), &char(title.str),
			init_w, init_h, fullscreen, decorated, opaque, &cbs, &err_buf[0], 256)
		if w.wl_win != unsafe { nil } && effective_window_blur(&app.runtime.config) {
			C.witty_wl_set_blur(w.wl_win, true)
		}
		if w.wl_win != unsafe { nil } && start_maximized && app.screenshot == '' && !fullscreen {
			w.maximized = true
			C.witty_wl_set_maximized(w.wl_win, true)
		}
		if w.wl_win == unsafe { nil } {
			msg := unsafe { cstring_to_vstring(&err_buf[0]) }
			return error(msg)
		}

		app.create_tab_in_window(mut w, cfg_in) or {
			C.witty_wl_window_destroy(w.wl_win)
			w.wl_win = unsafe { nil }
			return err
		}
		app.windows << w
		app.draw_and_present_window(mut w) or {
			log.warn('initial draw failed for window ${w.id}: ${err}')
		}
		return w
	}

	fn (mut app SwWaylandApp) destroy_window(idx int) {
		if idx < 0 || idx >= app.windows.len {
			return
		}
		mut w := app.windows[idx]
		if !w.quick && app.screenshot == '' && !isnil(app.runtime)
			&& apprt.should_save_window_state(app.runtime.config.window_save_state, false)
			&& w.saved_w > 0 && w.saved_h > 0 {
			apprt.save_window_state(apprt.SavedWindowState{
				width:        u32(w.saved_w)
				height:       u32(w.saved_h)
				has_size:     true
				has_position: false
				maximized:    w.maximized
			}) or { log.warn('failed to save Wayland window state: ${err}') }
		}
		for mut tab in w.tabs {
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
		w.tabs.clear()
		if w.wl_win != unsafe { nil } {
			C.witty_wl_window_destroy(w.wl_win)
			w.wl_win = unsafe { nil }
		}
		if app.last_drawn_win_id == w.id {
			app.last_drawn_win_id = 0
		}
		app.windows.delete(idx)
	}

	fn (mut app SwWaylandApp) reap_closed_windows() {
		for i := app.windows.len - 1; i >= 0; i-- {
			if app.windows[i].closed {
				app.destroy_window(i)
			} else if app.windows[i].hide_pending {
				app.windows[i].hide_quick_terminal()
			}
		}
	}

	fn (mut app SwWaylandApp) start_ipc_listener(class_name string) ! {
		if activated_fd := apprt.systemd_listen_fd() {
			app.ipc_fd = activated_fd
			app.ipc_socket_path = ''
			app.ipc_socket_managed = false
			C.witty_wl_display_set_ipc_fd(app.disp, app.ipc_fd)
			return
		}
		valid_class := apprt.validate_ipc_class(class_name)!
		sock_path := apprt.ipc_socket_path(valid_class)!
		fd := apprt.listen_secure_ipc_socket(sock_path)!
		app.ipc_fd = fd
		app.ipc_socket_path = sock_path
		app.ipc_socket_managed = true
		C.witty_wl_display_set_ipc_fd(app.disp, app.ipc_fd)
	}

	fn (mut app SwWaylandApp) stop_ipc_listener() {
		if app.disp != unsafe { nil } {
			C.witty_wl_display_set_ipc_fd(app.disp, -1)
		}
		if app.ipc_fd >= 0 {
			os.fd_close(app.ipc_fd)
			app.ipc_fd = -1
		}
		if app.ipc_socket_managed && app.ipc_socket_path.len > 0 {
			os.rm(app.ipc_socket_path) or {}
			app.ipc_socket_path = ''
			app.ipc_socket_managed = false
		}
	}

	fn (mut app SwWaylandApp) open_window_from_ipc(ipc_args ?[]string) ! {
		mut cfg := app.runtime.config.clone()
		mut app_id_override := ''
		mut title_override := ''
		if raw := ipc_args {
			parsed := apprt.parse_client_launch_args(raw)!
			if cls := parsed.class {
				valid_cls := apprt.validate_ipc_class(cls)!
				cfg.class = valid_cls
				app_id_override = valid_cls
			}
			if wd := parsed.working_directory {
				if wd.len > 0 {
					canon := security.canonicalize_path(wd)!
					if !os.is_dir(canon) {
						return error('IPC working directory does not exist: ${canon}')
					}
					cfg.working_directory = canon
				}
			}
			if t := parsed.title {
				sanitized := security.sanitize_uri_for_display(t)
				if sanitized.len > 0 {
					cfg.title = sanitized
					title_override = sanitized
				}
			}
			if cmd_args := parsed.command_args {
				if cmd_args.len > 0 {
					cfg.command = configpkg.Command(configpkg.DirectCmd{
						direct: cmd_args
					})
				}
			}
		}
		_ = app.open_window(&cfg, app_id_override, title_override, false)!
	}

	fn (mut app SwWaylandApp) accept_pending_ipc() {
		if app.ipc_fd < 0 {
			return
		}
		client_fd := apprt.accept_secure_ipc_client(app.ipc_fd) or {
			log.warn('rejected IPC client: ${err}')
			return
		}
		action := apprt.recv_ipc_action(client_fd) or {
			os.fd_close(client_fd)
			log.warn('rejected invalid IPC frame: ${err}')
			return
		}
		os.fd_close(client_fd)
		apprt.validate_ipc_action(action) or {
			log.warn('rejected invalid IPC action: ${err}')
			return
		}
		if action.tag == .toggle_quick_terminal {
			app.toggle_quick_terminal() or { log.warn('Quick Terminal: ${err}') }
			return
		}
		// A dedicated dropdown must never spawn a normal window from IPC.
		if app.quick_only { return }
		app.open_window_from_ipc(action.new_window.arguments) or {
			log.warn('failed to open server window from IPC: ${err}')
		}
	}

	fn (mut app SwWaylandApp) sync_a11y_pane(pane &SwPane, now_ns i64) {
		if app.a11y_last_poll_ns == 0 || (now_ns - app.a11y_last_poll_ns) >= 2_000_000_000 {
			app.a11y_last_poll_ns = now_ns
			active := app.a11y_bridge.poll_enabled() && app.a11y_bridge.is_active()
			app.a11y_engine.set_active(active)
		}
		if !app.a11y_engine.is_active() {
			return
		}
		app.a11y_revision++
		rev := app.a11y_revision
		ev := app.a11y_engine.update(now_ns, fn [pane, rev] () a11y.TextSnapshot {
			if pane == unsafe { nil } || pane.surface == unsafe { nil }
				|| pane.surface.renderer_state.terminal_ == unsafe { nil } {
				return a11y.TextSnapshot.from_lines([], a11y.TextPosition{}, none, none, rev)
			}
			screen := pane.surface.renderer_state.terminal_.screens.active
			text := screen.dump_string_alloc(.viewport) or { '' }
			lines := if text.len == 0 { []string{} } else { text.split('\n') }
			return a11y.TextSnapshot.from_lines(lines, a11y.TextPosition{
				row: int(screen.cursor.y)
				col: int(screen.cursor.x)
			}, none, none, rev)
		}) or { return }
		app.a11y_bridge.publish_update(&ev)
	}

	fn (mut app SwWaylandApp) destroy_all() {
		app.a11y_engine.set_active(false)
		app.a11y_bridge.deinit()
		app.stop_ipc_listener()
		for app.windows.len > 0 {
			app.destroy_window(app.windows.len - 1)
		}
		if app.disp != unsafe { nil } {
			C.witty_wl_display_deinit(app.disp)
			app.disp = unsafe { nil }
		}
	}

	fn (mut app SwWaylandApp) draw_and_present_window(mut w SwWindow) ! {
		pane := w.active_pane() or { return }
		mut p := unsafe { pane }
		pw, ph := w.pixel_size()
		if pw == 0 || ph == 0 || w.wl_win == unsafe { nil } {
			return
		}
		// Pace non-forced redraws to wl_surface.frame callbacks so we avoid
		// allocating a second wl_shm slot for redundant back-to-back startup frames.
		if app.screenshot == '' && !w.force_present && C.witty_wl_frame_pending(w.wl_win) {
			w.present_pending = true
			return
		}
		// Render directly into the active wl_shm slot to eliminate the duplicate
		// screen-sized CPU scratch canvas (saves ~3.5-8 MiB RSS/PSS per process).
		mut slot_pixels := &u32(unsafe { nil })
		mut needs_full_sync := true
		slot_idx := C.witty_wl_shm_acquire(w.wl_win, pw, ph, w.opaque, &slot_pixels,
			&needs_full_sync)
		if slot_idx == -2 {
			w.present_pending = true
			return
		}
		if slot_idx < 0 || slot_pixels == unsafe { nil } {
			return
		}
		w.sync_active_pane_size()
		force_draw := w.force_present || w.present_pending || needs_full_sync
			|| app.last_drawn_win_id != w.id
		drawn := p.surface.renderer.draw_software_frame(slot_pixels, pw, ph, force_draw)
		if drawn {
			app.last_drawn_win_id = w.id
			app.sync_a11y_pane(p, i64(time.sys_mono_now()))
		}
		if !drawn && !w.present_pending && !w.force_present {
			return
		}
		if app.screenshot != '' && drawn && !app.capture_started {
			app.capture_started = true
			delay_ns := i64(math.max(0.0, app.screenshot_delay) * f64(time.second))
			app.capture_deadline = i64(time.sys_mono_now()) + delay_ns
		}
		if app.screenshot != '' && app.capture_started {
			now_ns := i64(time.sys_mono_now())
			if now_ns >= app.capture_deadline {
				mut rgba := []u8{len: int(pw) * int(ph) * 4}
				C.witty_wl_bgra_to_rgba(slot_pixels, rgba.data, u64(pw) * u64(ph))
				stbi.stbi_write_png(app.screenshot, int(pw), int(ph), 4, rgba.data,
					int(pw) * 4)!
				app.capture_complete = true
				app.quit_ordered = true
			}
		}
		if C.witty_wl_shm_commit(w.wl_win, slot_idx, w.logical_w, w.logical_h, w.opaque,
			unsafe { nil }, 0) == 0 {
			w.present_pending = false
			w.force_present = false
		}
	}

	fn run_wayland_software(mut terminal_app core.App, path string, delay f64, server_mode bool, class_override string, quick_only bool) ! {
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

		mut app := &SwWaylandApp{
			core:             terminal_app
			runtime:          &apprt.RuntimeApp{
				config:    config
				action_fn: sw_dispatch_action
				wakeup_fn: sw_wakeup_fn
			}
			screenshot:       path
			screenshot_delay: delay
			server_mode:      server_mode
			quick_only:       quick_only
		}
		app.runtime.user_data = app
		app.a11y_engine = a11y.AccessibilityEngine.init(a11y.default_emit_interval_ns)
		app.a11y_bridge = a11y.AtspiBridge.init()
		app.a11y_engine.set_active(app.a11y_bridge.is_active())

		mut err_buf := [256]char{}
		app.disp = C.witty_wl_display_init(&err_buf[0], 256)
		if app.disp == unsafe { nil } {
			msg := unsafe { cstring_to_vstring(&err_buf[0]) }
			return error(msg)
		}
		defer {
			C.witty_wl_sigusr2_uninstall()
			C.witty_wl_display_term_signal_uninstall()
			app.destroy_all()
		}
		_ = C.witty_wl_display_term_signal_install(app.disp)
		_ = C.witty_wl_display_sigusr2_install(app.disp)

		app.refresh_hz = u16(math.min(240, math.max(60, (C.witty_wl_display_refresh_mhz(app.disp) + 500) / 1000)))
		app.core.focus_event(true)

		if server_mode {
			cls := effective_window_app_id(&config)
			app.start_ipc_listener(cls)!
			if quick_only && !app.toggle_quick_terminal()! {
				return error('quick terminal requires layer-shell v4')
			}
		} else {
			fullscreen := path == '' && config.fullscreen
			_ = app.open_window(&config, '', '', fullscreen)!
		}

		for !app.quit_ordered {
			if C.witty_wl_display_term_signal_take_pending() {
				app.quit_ordered = true
				break
			}
			if C.witty_wl_sigusr2_take_pending() {
				if reloaded := configpkg.Config.load_argv(raw_args) {
					mut next_cfg := reloaded
					if class_override.len > 0 {
						next_cfg.class = class_override
					}
					if path != '' {
						next_cfg.wait_after_command = true
						next_cfg.window_show_tab_bar = .never
					}
					app.core.update_config(mut app.runtime, &next_cfg) or {
						log.warn('config apply on SIGUSR2 failed: ${err}')
					}
					opaque := effective_window_opaque(&app.runtime.config)
					for mut w in app.windows {
						w.opaque = opaque
						if w.wl_win != unsafe { nil } {
							C.witty_wl_set_opaque_and_commit(w.wl_win, opaque)
						}
						w.force_present = true
						w.needs_render = true
					}
				} else {
					log.warn('config reload on SIGUSR2 failed: ${err}')
				}
			}
			app.reap_closed_windows()
			if (!app.server_mode || app.quick_only) && app.windows.len == 0 {
				break
			}

			mut any_dirty := false
			for mut w in app.windows {
				if w.needs_render || w.present_pending {
					any_dirty = true
					break
				}
			}
			if any_dirty {
				app.core.tick(mut app.runtime) or { log.error('terminal update failed: ${err}') }
				app.reap_closed_windows()
				if (!app.server_mode || app.quick_only) && app.windows.len == 0 {
					break
				}
				for mut w in app.windows {
					if w.needs_render || w.present_pending {
						w.needs_render = false
						app.draw_and_present_window(mut w)!
					}
				}
			}
			if app.quit_ordered {
				break
			}

			mut timeout_ms := i32(-1)
			if app.screenshot != '' && app.capture_started && !app.capture_complete {
				rem_ns := app.capture_deadline - i64(time.sys_mono_now())
				timeout_ms = if rem_ns <= 0 { i32(0) } else { i32(math.max(1, rem_ns / 1_000_000)) }
			}
			rc := C.witty_wl_display_poll_step(app.disp, timeout_ms)
			if rc < 0 {
				break
			}
			if (rc & C.WITTY_WL_POLL_IPC) != 0 {
				app.accept_pending_ipc()
			}
			if (rc & C.WITTY_WL_POLL_WAKE) != 0 {
				for mut w in app.windows {
					w.needs_render = true
				}
			}
			if app.screenshot != '' && app.capture_started && !app.capture_complete
				&& i64(time.sys_mono_now()) >= app.capture_deadline {
				if app.windows.len > 0 {
					app.windows[0].force_present = true
					app.windows[0].needs_render = true
				}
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
