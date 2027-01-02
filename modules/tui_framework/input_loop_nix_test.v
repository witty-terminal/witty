module tui_framework

import time
import term.termios

#include <unistd.h>
#include <signal.h>

$if macos {
	#include <util.h>
} $else {
	#include <pty.h>
	#flag -lutil
}

fn C.openpty(master &i32, slave &i32, name voidptr, termp voidptr, winp voidptr) int

fn C.raise(signal_number int) int

fn reply_device_status_for_test(fd int) {
	mut output := []u8{}
	mut buf := [1024]u8{}
	for !output.bytestr().contains('\x1b[5n') {
		count := C.read(fd, &buf[0], uint(buf.len))
		assert count > 0
		output << buf[..int(count)]
	}
	response := '\x1b[0n'.bytes()
	assert C.write(fd, response.data, uint(response.len)) == response.len
}

fn make_pty_noncanonical_for_test(fd int) {
	mut attributes := termios.Termios{}
	assert termios.tcgetattr(fd, mut attributes) == 0
	attributes.c_lflag &= termios.invert(termios.flag(int(C.ICANON) | int(C.ECHO)))
	attributes.c_cc[int(C.VMIN)] = 1
	attributes.c_cc[int(C.VTIME)] = 0
	assert termios.tcsetattr(fd, C.TCSANOW, mut attributes) == 0
}

fn reply_da1_for_test(fd int) {
	time.sleep(30 * time.millisecond)
	response := '\x1b[?1;2c\n'.bytes()
	assert C.write(fd, response.data, uint(response.len)) == response.len
}

struct PtyCustomEvent {
	value u8
}

type PtyLoopEvent = Key | PtyCustomEvent

fn test_generic_loop_reads_only_subscribed_events_and_intercepts_reports() {
	mut master := i32(0)
	mut slave := i32(0)
	mut size := C.winsize{
		ws_row: 24
		ws_col: 80
	}
	assert C.openpty(&master, &slave, unsafe { nil }, unsafe { nil }, &size) == 0
	defer {
		C.close(master)
		C.close(slave)
	}
	mut tty := Tty{
		fd:      slave
		pending: []u8{cap: 128}
	}
	mut vx := Vaxis.new(VaxisOptions{})
	defer { _ = vx.deinit() }
	mut loop := Loop.new[PtyLoopEvent](mut tty, mut vx)
	loop_winsize_callback[PtyLoopEvent](voidptr(loop))
	assert loop.try_event() == none
	loop.start()!
	loop.start()! // Starting an active reader is a source no-op.
	loop.post_event(PtyLoopEvent(PtyCustomEvent{ value: 7 }))
	vx.query_terminal_send()
	// The initial and reported winsizes, focus event and DA1 must not be queued.
	input := '\x1b[I\x1b[48;30;90t\x1b[?1;2cx\n'.bytes()
	assert C.write(master, input.data, uint(input.len)) == input.len
	custom := loop.next_event()
	assert custom is PtyCustomEvent
	if custom is PtyCustomEvent {
		assert custom.value == 7
	}
	key := loop.next_event()
	assert key is Key
	if key is Key {
		assert key.codepoint == `x`
		assert (key.text or { panic('missing key text') }) == 'x'
	}
	assert vx.queries_done.load()
	assert vx.state.in_band_resize
	_ = loop.next_event() // canonical PTY newline
	make_pty_noncanonical_for_test(slave)
	waker := spawn reply_device_status_for_test(master)
	loop.stop()
	waker.wait()
	assert loop.try_event() == none
	loop.deinit()
}

fn test_input_loop_reads_and_queues_terminal_events() {
	mut master := i32(0)
	mut slave := i32(0)
	mut size := C.winsize{
		ws_row: 24
		ws_col: 80
	}
	assert C.openpty(&master, &slave, unsafe { nil }, unsafe { nil }, &size) == 0
	defer {
		C.close(master)
		C.close(slave)
	}
	mut tty := Tty{
		fd:      slave
		pending: []u8{cap: 32}
	}
	mut vx := Vaxis.new(VaxisOptions{})
	defer {
		_ = vx.deinit()
	}
	C.witty_vaxis_install_winch()
	defer { C.witty_vaxis_reset_winch() }
	mut loop := Loop.new[InputEvent](mut tty, mut vx)
	loop.init()!
	loop.start()!
	loop.start()! // Starting an active reader is a source no-op.
	initial := loop.next_event()
	assert initial is Winsize
	if initial is Winsize {
		assert initial.rows == 24
		assert initial.cols == 80
	}
	assert !vx.state.in_band_resize
	assert C.raise(C.SIGWINCH) == 0
	resized := loop.next_event()
	assert resized is Winsize
	assert !vx.state.in_band_resize
	mut input := [u8(`x`), u8(`y`), u8(`\n`)]!
	assert C.write(master, &input[0], 3) == 3
	first := loop.next_event()
	second := loop.next_event()
	assert first is Key
	assert second is Key
	if first is Key {
		assert first.codepoint == `x`
	}
	if second is Key {
		assert second.codepoint == `y`
	}
	_ = loop.next_event() // the canonical PTY's newline
	resize_report := '\x1b[48;30;90t\n'.bytes()
	assert C.write(master, resize_report.data, uint(resize_report.len)) == resize_report.len
	in_band := loop.next_event()
	assert in_band is Winsize
	if in_band is Winsize {
		assert in_band.rows == 30
		assert in_band.cols == 90
	}
	assert vx.state.in_band_resize
	_ = loop.next_event() // the report's newline
	responder := spawn reply_da1_for_test(master)
	query_start := time.ticks()
	vx.query_terminal(mut tty, 2_000_000_000)!
	assert time.ticks() - query_start < 1000
	responder.wait()
	assert vx.queries_done.load() // Reader intercepts DA1 before queue drainage.
	assert loop.next_event() is Key // The canonical PTY's newline, not DA1.
	timeout_start := time.ticks()
	vx.query_terminal(mut tty, 20_000_000)!
	assert time.ticks() - timeout_start >= 10
	assert vx.queries_done.load()
	make_pty_noncanonical_for_test(slave)
	waker := spawn reply_device_status_for_test(master)
	loop.stop()
	waker.wait()
	assert loop.try_event() == none
	loop.deinit()
}
