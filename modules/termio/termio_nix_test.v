module termio

// Exec termios timer tests: they read and change the termios state of the
// pty's slave descriptor, which only POSIX ptys have.
import apprt
import configpkg
import collections
import pty
import renderer
import sync
import term.termios
import eventloop

fn make_nix_termio_opts() TermioOpts {
	return TermioOpts{
		size:             renderer.Size{
			screen: renderer.ScreenSize{ width: 640, height: 384 }
			cell:   renderer.CellSize{ width: 8, height: 16 }
		}
		full_config:      &configpkg.Config{}
		backend:          Backend{ exec: Exec.init(ExecConfig{}) or { panic(err) } }
		mailbox:          Mailbox.init_spsc() or { panic(err) }
		renderer_state:   &renderer.State{
			mutex: sync.new_mutex()
		}
		renderer_wakeup:  eventloop.Async.init() or { panic(err) }
		renderer_mailbox: renderer.Mailbox.create() or { panic(err) }
	}
}

struct PasswordInputProbe {
mut:
	values   []bool
	timeouts []collections.BlockingQueueTimeoutKind
}

fn password_input_probe_push(_ voidptr, surface voidptr, msg apprt.SurfaceMessage, timeout collections.BlockingQueueTimeout) u32 {
	if msg.kind() == .password_input {
		mut probe := unsafe { &PasswordInputProbe(surface) }
		probe.values << (msg as apprt.SurfaceMessagePasswordInput).value
		probe.timeouts << timeout.kind()
	}
	return 1
}

// termio_test_exec_thread_data is the exec backend state threadEnter builds,
// reading termios state from the given pty.
fn termio_test_exec_thread_data(mut writer Thread, tio &Termio, p pty.Pty) !ThreadData {
	return ThreadData{
		loop:            &writer.loop
		renderer_state:  tio.renderer_state
		surface_mailbox: tio.surface_mailbox
		backend:         BackendThreadData{
			exec: ExecThreadData{
				read_thread_fd: p.master
				termios_timer:  eventloop.Timer.init()!
			}
		}
	}
}

fn test_exec_termios_timer_reports_password_input_transitions() ! {
	mut probe := PasswordInputProbe{}
	mut tio := Termio{}
	tio.init(TermioOpts{
		...make_nix_termio_opts()
		surface_mailbox: apprt.SurfaceMailbox{
			surface: &probe
			push_fn: password_input_probe_push
		}
	})!
	defer { tio.deinit() }
	mut writer := Thread.init()!
	defer { writer.deinit() }
	mut p := pty.Pty.open(pty.Winsize{ ws_row: 24, ws_col: 80 })!
	defer { p.deinit() }
	mut td := termio_test_exec_thread_data(mut writer, &tio, p)!
	td.backend.exec.termios_timer_running = false

	// Canonical input with echo disabled is the password-entry heuristic.
	mut attrs := termios.Termios{}
	assert termios.tcgetattr(p.slave, mut attrs) == 0
	attrs.disable_echo()
	assert termios.tcsetattr(p.slave, C.TCSANOW, mut attrs) == 0
	_ = exec_termios_timer(&td, unsafe { nil }, unsafe { nil }, none)
	assert probe.values == [true]

	// The surface owns the shared password-input flag after consuming the
	// notification. Moving back to normal canonical+echo mode reports false.
	tio.terminal.flags.set_password_input(true)
	attrs.c_lflag |= termios.flag(int(C.ECHO))
	assert termios.tcsetattr(p.slave, C.TCSANOW, mut attrs) == 0
	_ = exec_termios_timer(&td, unsafe { nil }, unsafe { nil }, none)
	assert probe.values == [true, false]
	assert probe.timeouts == [.forever, .forever]

	// A stopped timer is not rearmed.
	assert td.backend.exec.termios_timer_c.state() == .dead
}

fn test_exec_termios_timer_stops_unfocused_and_restarts_on_focus() ! {
	mut tio := Termio{}
	tio.init(make_nix_termio_opts())!
	defer { tio.deinit() }
	mut writer := Thread.init()!
	defer { writer.deinit() }
	mut p := pty.Pty.open(pty.Winsize{ ws_row: 24, ws_col: 80 })!
	defer { p.deinit() }
	mut td := termio_test_exec_thread_data(mut writer, &tio, p)!

	// Focusing with no armed timer checks the mode immediately and arms it.
	tio.backend.focus_gained(mut td, true)!
	assert td.backend.exec.termios_timer_running
	assert td.backend.exec.termios_timer_c.state() == .active

	// Losing focus only flags the armed timer to end on its next tick.
	tio.backend.focus_gained(mut td, false)!
	assert !td.backend.exec.termios_timer_running
	assert td.backend.exec.termios_timer_c.state() == .active
	writer.loop.run(.until_done)!
	assert td.backend.exec.termios_timer_c.state() == .dead

	// Regaining focus restarts it.
	tio.backend.focus_gained(mut td, true)!
	assert td.backend.exec.termios_timer_c.state() == .active
}

fn test_exec_termios_timer_backs_off_when_idle() {
	now := i64(10_000_000_000)
	mut exec := ExecThreadData{
		termios_last_activity_ns: now - 5_000_000_000
		termios_idle_ticks:       0
	}
	// First ticks stay responsive (200 ms).
	assert exec_termios_poll_interval_ms(&exec, now) == u64(termios_poll_ms)

	// Recent activity within the 2 s window stays at 200 ms even after idle ticks.
	exec.termios_idle_ticks = 5
	exec.termios_last_activity_ns = now - 500_000_000
	assert exec_termios_poll_interval_ms(&exec, now) == u64(termios_poll_ms)

	// Beyond the activity window, polling backs off to <= 1 wakeup/s (1000 ms).
	exec.termios_last_activity_ns = now - 3_000_000_000
	interval := exec_termios_poll_interval_ms(&exec, now)
	assert interval >= 1000
	assert interval == u64(termios_poll_idle_ms)
}

fn test_exec_termios_timer_quiesces_to_zero_wakeups_and_rearms_on_activity() ! {
	mut tio := Termio{}
	tio.init(make_nix_termio_opts())!
	defer { tio.deinit() }
	mut writer := Thread.init()!
	defer { writer.deinit() }
	mut p := pty.Pty.open(pty.Winsize{ ws_row: 24, ws_col: 80 })!
	defer { p.deinit() }
	mut td := termio_test_exec_thread_data(mut writer, &tio, p)!
	td.backend.exec.termios_quiesced_ptr = &tio.termios_quiesced
	td.backend.exec.termios_timer_running = true

	// Arm a 1 ms tick outside the activity window with idle ticks >= 3 and no
	// password input; the timer must stop re-arming (0 wakeups/s) and set quiesced = 1.
	td.backend.exec.termios_idle_ticks = 3
	td.backend.exec.termios_last_activity_ns = 1
	td.backend.exec.termios_timer.run(mut writer.loop, &td.backend.exec.termios_timer_c,
		1, &td, exec_termios_timer)
	writer.loop.run(.until_done)!
	assert td.backend.exec.termios_timer_c.state() == .dead
	assert C.witty_atomic_load_i32(&tio.termios_quiesced) == 1

	// Clearing termios_quiesced on new PTY activity re-arms the timer cleanly.
	C.witty_atomic_store_i32(&tio.termios_quiesced, 0)
	tio.backend.exec.rearm_termios_if_quiesced(mut td)
	assert td.backend.exec.termios_timer_c.state() == .active

	// Cancel timer before teardown so timerfd cleans up cleanly.
	td.backend.exec.termios_timer_running = false
	td.backend.exec.termios_timer.run(mut writer.loop, &td.backend.exec.termios_timer_c,
		1, &td, exec_termios_timer)
	writer.loop.run(.until_done)!
	assert td.backend.exec.termios_timer_c.state() == .dead
}
