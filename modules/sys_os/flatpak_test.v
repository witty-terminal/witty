module sys_os

import eventloop

// Ghostty's os/flatpak.zig has no tests. These cover the host command state
// machine and waitXev's delivery through the xev loop, which need no portal.

struct FlatpakWaitProbe {
mut:
	called bool
	err    string
	status u8
}

fn test_flatpak_state_is_the_source_tagged_union() {
	assert sizeof(FlatpakStateTag) == 1
	assert u8(FlatpakStateTag.init) == 0
	assert u8(FlatpakStateTag.err) == 1
	assert u8(FlatpakStateTag.started) == 2
	assert u8(FlatpakStateTag.exited) == 3

	init_state := FlatpakState(FlatpakStateInit{})
	assert init_state is FlatpakStateInit
	assert init_state.tag() == .init
	started_state := FlatpakState(FlatpakStateStarted{
		pid: 42
	})
	assert started_state is FlatpakStateStarted
	assert started_state.tag() == .started
	exited_state := FlatpakState(FlatpakStateExited{
		pid: 42
		status: 3
	})
	assert exited_state is FlatpakStateExited
	assert exited_state.tag() == .exited
}

fn flatpak_test_wait_cb(ud voidptr, _ &eventloop.Loop, _ &FlatpakCompletion, r ?IError, status u8) {
	mut probe := unsafe { &FlatpakWaitProbe(ud) }
	probe.called = true
	if err := r {
		probe.err = err.msg()
	}
	probe.status = status
}

fn test_flatpak_host_command_wait_requires_start() {
	mut command := FlatpakHostCommand{
		argv: ['/bin/true']
	}
	command.wait() or {
		assert err.msg() == 'FlatpakMustBeStarted'
		return
	}
	assert false, 'wait succeeded before spawn'
}

fn test_flatpak_host_command_wait_xev_reports_through_loop() ! {
	mut command := FlatpakHostCommand{
		argv: ['/bin/true']
	}
	mut loop := eventloop.Loop.init(eventloop.Options{})!
	defer {
		loop.deinit()
	}
	mut probe := FlatpakWaitProbe{}
	c := &FlatpakCompletion{}
	command.wait_xev(mut loop, c, &probe, flatpak_test_wait_cb)

	// The result is delivered by a zero-delay timer on the loop.
	assert !probe.called
	loop.run(.until_done)!
	assert probe.called
	assert probe.err == 'FlatpakMustBeStarted'
}

fn test_flatpak_host_command_wait_xev_delivers_exit_status() ! {
	mut command := FlatpakHostCommand{
		argv: ['/bin/true']
	}
	command.update_state(FlatpakStateExited{
		pid:    42
		status: 3
	})
	mut loop := eventloop.Loop.init(eventloop.Options{})!
	defer {
		loop.deinit()
	}
	mut probe := FlatpakWaitProbe{}
	c := &FlatpakCompletion{}
	command.wait_xev(mut loop, c, &probe, flatpak_test_wait_cb)
	loop.run(.until_done)!
	assert probe.called
	assert probe.err == ''
	assert probe.status == 3
}
