module renderer

import configpkg
import input
import collections
import sys_os
import sync
import terminal
import time
import eventloop

struct RedrawCapture {
mut:
	count int
}

fn capture_redraw(data voidptr) {
	mut capture := unsafe { &RedrawCapture(data) }
	capture.count++
}

fn test_renderer_mailbox_is_bounded_and_fifo() {
	mut mailbox := Mailbox.create()!
	defer {
		mailbox.destroy()
	}

	assert renderer_mailbox_capacity == 64
	for i in 0 .. renderer_mailbox_capacity {
		assert mailbox.push(RendererMessage(InspectorMessage{
			active: i % 2 == 0
		}), collections.blocking_queue_instant) == u32(i + 1)
	}
	assert mailbox.push(RendererMessage(InspectorMessage{
		active: true
	}), collections.blocking_queue_instant) == 0

	for i in 0 .. renderer_mailbox_capacity {
		msg := mailbox.pop() or {
			assert false, 'message ${i} should be present'
			return
		}
		match msg {
			InspectorMessage {
				assert msg.active == (i % 2 == 0)
			}
			else {
				assert false, 'unexpected renderer message type'
			}
		}
	}
	assert mailbox.pop() == none
}

// renderer_test_thread builds a thread with live xev handles and no OS
// thread, so tests can drive the loop directly.
fn renderer_test_thread(render &Renderer, config ThreadDerivedConfig, flags ThreadFlags) !RendererThread {
	return RendererThread{
		loop:     eventloop.Loop.init(eventloop.Options{})!
		wakeup:   eventloop.Async.init()!
		stop:     eventloop.Async.init()!
		render_h: eventloop.Timer.init()!
		draw_h:   eventloop.Timer.init()!
		draw_now: eventloop.Async.init()!
		hint_h: eventloop.Timer.init()!
		cursor_h: eventloop.Timer.init()!
		renderer: unsafe { render }
		mailbox:  Mailbox.create()!
		config:   config
		flags:    flags
	}
}

struct RendererTestAsyncCount {
mut:
	count int
}

fn renderer_test_count_async(ud voidptr, _ &eventloop.Loop, _ &eventloop.Completion, r ?eventloop.ErrorKind) eventloop.CallbackAction {
	if _ := r {
		panic('unreachable')
	}
	mut counter := unsafe { &RendererTestAsyncCount(ud) }
	counter.count++
	return .rearm
}

fn test_display_link_callback_notifies_draw_now() ! {
	mut render := Renderer{}
	mut render_thread := renderer_test_thread(&render, ThreadDerivedConfig{}, ThreadFlags{})!
	defer {
		render_thread.deinit()
	}
	mut counter := RendererTestAsyncCount{}
	render_thread.draw_now.wait(mut render_thread.loop, &render_thread.draw_now_c, &counter,
		renderer_test_count_async)
	render_thread.loop.run(.no_wait)!
	assert counter.count == 0

	// The display link only exists on macOS.
	$if macos {
		mut flags_out := u64(0)
		assert renderer_display_link_callback(unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, &flags_out, voidptr(&render_thread.draw_now)) == 0
		render_thread.loop.run(.no_wait)!
		assert counter.count == 1
	}
}

fn test_renderer_thread_stop_callback_ends_loop() ! {
	mut render := Renderer{}
	mut render_thread := renderer_test_thread(&render, ThreadDerivedConfig{}, ThreadFlags{})!
	defer {
		render_thread.deinit()
	}
	render_thread.stop.wait(mut render_thread.loop, &render_thread.stop_c, &render_thread,
		renderer_thread_stop_callback)
	render_thread.stop.notify()!
	render_thread.loop.run(.until_done)!
	assert render_thread.loop.stopped()
}

fn test_renderer_thread_cursor_blink_interval() {
	assert cursor_blink_interval_ms == 600
	assert draw_interval == 8
	if sys_os.running_on_valgrind() > 0 {
		assert cursor_blink_interval() == 3_000
	} else {
		assert cursor_blink_interval() == 600
	}
}

fn test_renderer_thread_flags_match_source_defaults() {
	flags := ThreadFlags{}
	assert !flags.cursor_blink_visible()
	assert !flags.has_inspector()
	assert flags.visible()
	assert flags.focused()
	assert sizeof(ThreadFlags) == 1
}

fn test_renderer_thread_derived_config_retains_shader_animation_type() {
	mut config := configpkg.Config.default_config()
	for animation in [configpkg.CustomShaderAnimation.false_, .true_, .always] {
		config.custom_shader_animation = animation
		derived := ThreadDerivedConfig.init(&config)
		assert derived.custom_shader_animation == animation
	}
}

fn test_renderer_thread_disabled_draw_keeps_armed_completion() ! {
	mut render := Renderer{ has_custom_shaders: true }
	mut render_thread := renderer_test_thread(&render, ThreadDerivedConfig{
		custom_shader_animation: .always
	}, ThreadFlags{})!
	defer {
		render_thread.deinit()
	}
	render_thread.sync_draw_timer()
	assert render_thread.draw_active
	assert render_thread.draw_c.state() == .active

	// Disabling the animation stops the timer only on its next iteration.
	render_thread.config.custom_shader_animation = .false_
	render_thread.sync_draw_timer()
	assert !render_thread.draw_active
	assert render_thread.draw_c.state() == .active

	render_thread.loop.run(.until_done)!
	assert render_thread.draw_c.state() == .dead
}

fn test_renderer_thread_active_draw_rearms_completion() ! {
	mut render := Renderer{}
	mut flags := ThreadFlags{}
	flags.set_focused(false)
	mut render_thread := renderer_test_thread(&render, ThreadDerivedConfig{
		custom_shader_animation: .always
	}, flags)!
	defer {
		render_thread.deinit()
	}
	render_thread.draw_from_app_thread = true
	render_thread.sync_draw_timer()
	assert render_thread.draw_c.state() == .dead

	render.has_custom_shaders = true
	render_thread.sync_draw_timer()
	// An already active draw timer is not started twice.
	render_thread.sync_draw_timer()
	assert render_thread.draw_c.state() == .active

	// The callback rearms while the animation stays active.
	render_thread.loop.run(.once)!
	assert render_thread.draw_c.state() == .active

	// A failed rebuild removes the animation source before the next tick.
	render.has_custom_shaders = false
	render_thread.loop.run(.until_done)!
	assert !render_thread.draw_active
	assert render_thread.draw_c.state() == .dead
}

fn test_shader_animation_follows_focus_and_visibility() ! {
	mut render := Renderer{ has_custom_shaders: true, focused: true }
	mut render_thread := renderer_test_thread(&render, ThreadDerivedConfig{
		custom_shader_animation: .true_
	}, ThreadFlags{})!
	defer {
		render_thread.deinit()
	}
	assert render.has_animations()
	assert render_thread.should_animate()

	render.set_focus(false)!
	render_thread.flags.set_focused(false)
	assert !render.has_animations()
	assert !render_thread.should_animate()

	render.config.custom_shader_animation = .always
	render_thread.config.custom_shader_animation = .always
	assert render.has_animations()
	assert render_thread.should_animate()

	render_thread.flags.set_visible(false)
	assert !render_thread.should_animate()
	render_thread.flags.set_visible(true)

	render.config.custom_shader_animation = .false_
	render_thread.config.custom_shader_animation = .false_
	assert !render.has_animations()
	assert !render_thread.should_animate()
}

fn test_renderer_thread_routes_app_thread_draws_through_redraw_callback() {
	mut capture := RedrawCapture{}
	mut render := Renderer{}
	mut render_thread := RendererThread{
		renderer: &render
		draw_from_app_thread: true
		app_redraw: Wakeup{
			user_data: voidptr(&capture)
			notify_fn: capture_redraw
		}
	}
	render_thread.draw_frame(false)
	assert capture.count == 1

	render_thread.flags.set_visible(false)
	render_thread.draw_frame(true)
	assert capture.count == 1
}

fn test_renderer_thread_wakeup_keeps_active_coalesced_timer_and_resets_kitty_timer() ! {
	mut render := Renderer{}
	mut render_thread := renderer_test_thread(&render, ThreadDerivedConfig{}, ThreadFlags{})!
	defer {
		render_thread.deinit()
	}

	// Arm a coalesced render timer (render_deadline == 0) while simulating
	// an expired coalescing window and a queued mailbox message.
	render_thread.render_deadline = 0
	render_thread.last_render_ns = 1
	render_thread.render_h.run(mut render_thread.loop, &render_thread.render_c, 10, &render_thread,
		renderer_thread_coalesced_render_callback)
	assert render_thread.render_c.state() == .active

	assert render_thread.mailbox.push(RendererMessage(InspectorMessage{
		active: true
	}), collections.blocking_queue_instant) == 1

	// Wakeup must drain the mailbox and return without running render_callback
	// or calling render_h.run on the already-active completion.
	action := renderer_thread_wakeup_callback(&render_thread, unsafe { nil }, unsafe { nil }, none)
	assert action == .rearm
	assert render_thread.flags.has_inspector()
	assert render_thread.mailbox.len() == 0
	assert render_thread.render_c.state() == .active

	// Calling schedule_kitty_animation while &render_c is still active with
	// render_deadline == 0 must reset the active completion rather than run it.
	deadline := time.sys_mono_now() / u64(time.millisecond) + 20
	render.kitty_animation_deadline = deadline
	render_thread.schedule_kitty_animation()
	assert render_thread.render_c.state() == .active
	assert render_thread.render_deadline == deadline

	// Clear kitty deadline before running the loop so the timer callback terminates.
	render.kitty_animation_deadline = none
	render_thread.loop.run(.until_done)!
	assert render_thread.render_c.state() == .dead
}

fn test_cursor_blink_timer_gating_prevents_idle_wakeups() ! {
	mut render := Renderer{}
	mut render_thread := renderer_test_thread(&render, ThreadDerivedConfig{}, ThreadFlags{})!
	defer {
		render_thread.deinit()
	}

	// Default ThreadFlags has focused=true, visible=true, cursor_visible=false,
	// cursor_blink_enabled=false so no timer should arm when idle/solid.
	assert !render_thread.should_blink_cursor()
	render_thread.sync_cursor_timer()
	assert render_thread.cursor_c.state() == .dead

	// Cursor visible but blinking disabled (solid cursor): timer stays dead.
	render_thread.flags.set_cursor_visible(true)
	render_thread.flags.set_cursor_blink_enabled(false)
	assert !render_thread.should_blink_cursor()
	render_thread.sync_cursor_timer()
	assert render_thread.cursor_c.state() == .dead

	// Blinking enabled but cursor hidden (e.g. DECTCEM off): timer stays dead.
	render_thread.flags.set_cursor_visible(false)
	render_thread.flags.set_cursor_blink_enabled(true)
	assert !render_thread.should_blink_cursor()
	render_thread.sync_cursor_timer()
	assert render_thread.cursor_c.state() == .dead

	// Focus lost: timer stays dead even with visible blinking cursor.
	render_thread.flags.set_cursor_visible(true)
	render_thread.flags.set_focused(false)
	assert !render_thread.should_blink_cursor()
	render_thread.sync_cursor_timer()
	assert render_thread.cursor_c.state() == .dead

	// Focus restored + visible + blinking + cursor visible: timer arms cleanly.
	render_thread.flags.set_focused(true)
	assert render_thread.should_blink_cursor()
	render_thread.sync_cursor_timer()
	assert render_thread.cursor_c.state() == .active

	// If blinking stops or focus is lost before timer fires, callback disarms without
	// toggling cursor_blink_visible or re-arming.
	render_thread.flags.set_cursor_blink_enabled(false)
	render_thread.sync_cursor_timer()
	render_thread.loop.run(.until_done)!
	assert render_thread.cursor_c.state() == .dead
	assert render_thread.flags.cursor_blink_visible()

	render_thread.flags.set_cursor_blink_visible(true)
	action := renderer_thread_cursor_timer_callback(&render_thread, unsafe { nil }, unsafe { nil },
		none)
	assert action == .disarm
	assert render_thread.flags.cursor_blink_visible()
	assert render_thread.cursor_c.state() == .dead
}

fn test_adaptive_burst_coalesce_interval_60_to_240_hz() ! {
	assert clamp_refresh_rate_hz(30) == 60
	assert clamp_refresh_rate_hz(60) == 60
	assert clamp_refresh_rate_hz(144) == 144
	assert clamp_refresh_rate_hz(360) == 240

	assert adaptive_burst_coalesce_interval_ns(60) == i64(time.second) / 60
	assert adaptive_burst_coalesce_interval_ns(120) == i64(time.second) / 120
	assert adaptive_burst_coalesce_interval_ns(144) == i64(time.second) / 144
	assert adaptive_burst_coalesce_interval_ns(240) == i64(time.second) / 240

	assert adaptive_draw_interval_ms(60) == 16
	assert adaptive_draw_interval_ms(120) == 8
	assert adaptive_draw_interval_ms(144) == 6
	assert adaptive_draw_interval_ms(240) == 4

	mut render := Renderer{}
	mut render_thread := renderer_test_thread(&render, ThreadDerivedConfig{
		refresh_rate_hz: 240
	}, ThreadFlags{})!
	defer {
		render_thread.deinit()
	}
	assert render_thread.burst_coalesce_interval_ns() == i64(time.second) / 240
	render_thread.set_refresh_rate(144)
	assert render_thread.burst_coalesce_interval_ns() == i64(time.second) / 144
}

fn test_renderer_thread_skips_update_when_hidden_and_rebuilds_on_visible() ! {
	mut term := terminal.Terminal.init(terminal.Options{ cols: 4, rows: 2 })!
	defer { term.deinit() }
	mut state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut render := Renderer{
		images: ImageRenderState.empty()
	}
	render.enable_software_fallback()
	mut render_thread := renderer_test_thread(&render, ThreadDerivedConfig{}, ThreadFlags{})!
	render_thread.state = &state
	defer { render_thread.deinit() }

	render_thread.flags.set_visible(false)
	action := renderer_thread_render_callback(&render_thread, unsafe { nil }, unsafe { nil }, none)
	assert action == .disarm
	assert render.terminal_state_frame_count == 0

	// Sending VisibleMessage(true) marks renderer visible and queues wakeup rebuild.
	render.set_surface_visible(false)
	assert !render.surface_visible
	assert render_thread.mailbox.push(RendererMessage(VisibleMessage{
		visible: true
	}), collections.blocking_queue_instant) == 1
	render_thread.drain_mailbox()!
	assert render_thread.flags.visible()
	assert render.surface_visible
	assert render.cells_rebuilt
}

fn test_hint_timer_fires_without_input_and_cancels_or_replaces_deadlines() ! {
	mut term := terminal.Terminal.init(terminal.Options{cols: 20, rows: 3})!
	defer { term.deinit() }
	term.modes.set(.cursor_visible, false)
	mut render := Renderer{
		images: ImageRenderState.empty()
		size: Size{
			screen: ScreenSize{width: 200, height: 48}
			cell: CellSize{width: 10, height: 16}
		}
	}
	mut state := RenderState{mutex: sync.new_mutex(), terminal_: &term}
	defer { state.mutex.destroy() }
	mut t := renderer_test_thread(&render, ThreadDerivedConfig{}, ThreadFlags{})!
	defer { t.deinit() }
	t.state = &state
	mut capture := RedrawCapture{}
	t.draw_from_app_thread = true
	t.app_redraw = Wakeup{user_data: voidptr(&capture), notify_fn: capture_redraw}
	mut bindings := input.Set{}
	bindings.parse_and_put('n=new_window')!
	trigger := input.Trigger.parse('ctrl+a')!
	t.sync_hint_timer()
	assert t.hint_c.state() == .dead
	state.hint_controller.delay_ns = 1_000_000_000
	assert state.hint_controller.begin_sequence(time.sys_mono_now(), trigger, &bindings)
	_ = t.mailbox.push(RendererMessage(KeyHintsChanged{}), collections.blocking_queue_instant)
	t.drain_mailbox()!
	assert t.hint_c.state() == .active
	state.hint_controller.cancel()
	t.sync_hint_timer()
	t.loop.run(.until_done)!
	assert t.hint_c.state() == .dead
	assert state.key_hints == none
	assert capture.count == 0

	assert state.hint_controller.begin_sequence(time.sys_mono_now(), trigger, &bindings)
	t.sync_hint_timer()
	state.hint_controller.delay_ns = 2_000_000
	assert state.hint_controller.begin_sequence(time.sys_mono_now(), trigger, &bindings)
	deadline := state.key_hint_deadline_ns() or { panic('no deadline') }
	t.sync_hint_timer()
	t.loop.run(.until_done)!
	assert i64(time.sys_mono_now()) >= deadline
	assert capture.count == 1
	assert render.images.overlay_placements.len == 1
	assert t.hint_c.state() == .dead
	assert state.key_hint_deadline_ns() == none
	snapshot := state.key_hints or { panic('timer failed to publish') }
	assert snapshot.prefix_label == 'ctrl+a>ctrl+a>'
	assert snapshot.entries[0].label == 'new_window'
}

fn test_idle_key_hint_deadline_wakes_renderer_once() ! {
	mut term := terminal.Terminal.init(terminal.Options{ cols: 20, rows: 4 })!
	defer { term.deinit() }
	mut state := RenderState{
		mutex: sync.new_mutex()
		terminal_: &term
	}
	defer { state.mutex.destroy() }
	mut render := Renderer{
		images: ImageRenderState.empty()
		size: Size{
			screen: ScreenSize{ width: 200, height: 64 }
			cell: CellSize{ width: 10, height: 16 }
		}
	}
	render.enable_software_fallback()
	mut worker := renderer_test_thread(&render, ThreadDerivedConfig{}, ThreadFlags{})!
	defer { worker.deinit() }
	worker.state = &state
	mut capture := RedrawCapture{}
	worker.draw_from_app_thread = true
	worker.app_redraw = Wakeup{
		user_data: voidptr(&capture)
		notify_fn: capture_redraw
	}
	worker.flags.set_focused(false)
	mut keys := input.Set{}
	keys.parse_and_put('n=new_window')!
	state.hint_controller.delay_ns = 50_000_000
	assert state.hint_controller.begin_sequence(time.sys_mono_now(), input.Trigger.parse('f1')!, &keys)
	_ = worker.mailbox.push(RendererMessage(KeyHintsChanged{}), collections.blocking_queue_instant)
	_ = renderer_thread_wakeup_callback(&worker, unsafe { nil }, unsafe { nil }, none)
	assert state.key_hints == none
	assert worker.hint_c.state() == .active
	worker.loop.run(.until_done)!
	assert worker.hint_c.state() == .dead
	assert state.key_hint_deadline_ns() == none
	snapshot := state.key_hints or { panic('missing hint snapshot') }
	assert snapshot.format_overlay_lines(10) == ['f1>', 'n  new_window']
	assert capture.count == 2
	assert state.key_hints != none
}

fn test_hint_cancel_ack_waits_for_queued_timer_callback() ! {
	mut render := Renderer{}
	mut state := RenderState{}
	mut t := renderer_test_thread(&render, ThreadDerivedConfig{}, ThreadFlags{})!
	defer { t.deinit() }
	t.state = &state
	mut keys := input.Set{}
	keys.parse_and_put('n=new_window')!
	assert state.hint_controller.begin_sequence(time.sys_mono_now(), input.Trigger.parse('f1')!, &keys)
	replacement := state.key_hint_deadline_ns() or { return error('missing replacement deadline') }

	// Model IOCP cancelling before submission. Both completions report dead,
	// but the old timer's cancellation result is still queued behind the ack.
	t.hint_deadline = replacement - 1
	_ = hint_cancel_callback(&t, &t.loop, &t.hint_cancel, none)
	assert t.hint_c.state() == .dead
	assert t.hint_deadline == replacement - 1
	_ = hint_timer_callback(&t, &t.loop, &t.hint_c, eventloop.ErrorKind.canceled)
	assert t.hint_c.state() == .active
	assert t.hint_deadline == replacement

	state.hint_controller.cancel()
	t.sync_hint_timer()
	t.loop.run(.until_done)!
	assert t.hint_deadline == 0
	assert t.hint_c.state() == .dead
}
