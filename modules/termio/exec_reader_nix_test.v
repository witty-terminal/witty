module termio

import configpkg
import sys_os
import pty
import renderer
import sync
import terminal
import time
import eventloop

struct BatchWakeupProbe {
mut:
	count int
}

fn batch_wakeup_probe(ud voidptr, _ &eventloop.Loop, _ &eventloop.Completion, r ?eventloop.ErrorKind) eventloop.CallbackAction {
	if _ := r {
		panic('unreachable')
	}
	mut probe := unsafe { &BatchWakeupProbe(ud) }
	probe.count++
	return .rearm
}

fn make_batch_nix_termio_opts(wakeup eventloop.Async) TermioOpts {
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
		renderer_wakeup:  wakeup
		renderer_mailbox: renderer.Mailbox.create() or { panic(err) }
	}
}

fn read_cell_fg_rgb(t &terminal.Terminal, x u16, y u32) ?terminal.RGB {
	pin := t.screens.active.pages.pin(terminal.Point.new(.active, terminal.Coordinate{
		x: x
		y: y
	})) or { return none }
	cell := pin.row_and_cell().cell
	style := pin.style(cell)
	if style.fg_color is terminal.StyleColorRgb {
		return style.fg_color.rgb
	}
	return none
}

fn test_process_output_batch_coalesces_wakeup_and_handles_empty() ! {
	mut probe := BatchWakeupProbe{}
	mut loop := eventloop.Loop.init(eventloop.Options{})!
	defer {
		loop.deinit()
	}
	mut wakeup := eventloop.Async.init()!
	defer {
		wakeup.deinit()
	}
	c := &eventloop.Completion{}
	wakeup.wait(mut loop, c, &probe, batch_wakeup_probe)

	mut tio := Termio{}
	tio.init(make_batch_nix_termio_opts(wakeup))!
	defer {
		tio.deinit()
	}

	// Empty batch must be a no-op with zero renderer wakeups.
	tio.process_output_batch([]u8{})
	loop.run(.no_wait)!
	assert probe.count == 0

	// A >64 KiB batch must wake the renderer exactly once.
	mut payload := []u8{cap: 82 * 1024}
	line := 'batch-row-0123456789abcdef0123456789abcdef0123456789abcdef0123456\r\n'
	for payload.len < 80 * 1024 {
		payload << line.bytes()
	}
	payload << '\x1b[2J\x1b[1;1H\x1b[38;2;42;142;242mOK-é中🚀'.bytes()

	tio.process_output_batch(payload)
	loop.run(.no_wait)!
	assert probe.count == 1
	assert tio.terminal.plain_string()! == 'OK-é中🚀'
	rgb := read_cell_fg_rgb(&tio.terminal, 0, 0) or {
		assert false, 'expected 24-bit RGB foreground style'
		return
	}
	assert rgb == terminal.RGB{
		r: 42
		g: 142
		b: 242
	}
}

fn test_process_output_batch_preserves_split_utf8_and_csi_across_batches() ! {
	wakeup := eventloop.Async.init()!
	mut tio := Termio{}
	tio.init(make_batch_nix_termio_opts(wakeup))!
	defer {
		tio.deinit()
	}

	// Pad past 64 KiB, then split 2-byte, 3-byte, and 4-byte UTF-8 and a CSI
	// sequence across multiple process_output_batch boundaries.
	mut pad := []u8{cap: 66 * 1024}
	for pad.len < 65 * 1024 {
		pad << '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\r\n'.bytes()
	}
	pad << '\x1b[2J\x1b[1;1H'.bytes()
	// Start 2-byte 'é' (0xc3, 0xa9) at the end of batch 1.
	pad << u8(0xc3)

	tio.process_output_batch(pad)

	// Finish 'é', start 3-byte '中' (0xe4, 0xb8, 0xad), and start CSI SGR.
	tio.process_output_batch([u8(0xa9), 0xe4, 0xb8])
	tio.process_output_batch([u8(0xad), 0xf0, 0x9f])
	tio.process_output_batch([u8(0x9a), 0x80, 0x1b, `[`, `3`, `8`, `;`])
	tio.process_output_batch('2;12;34;56mX\x1b[2'.bytes())
	tio.process_output_batch(';5HY'.bytes())

	assert tio.terminal.plain_string()! == 'é中🚀X\n    Y'
	rgb := read_cell_fg_rgb(&tio.terminal, 5, 0) or {
		assert false, 'expected RGB style on X'
		return
	}
	assert rgb == terminal.RGB{
		r: 12
		g: 34
		b: 56
	}
}

fn pipe_write_all(fd int, data []u8) {
	mut sent := 0
	for sent < data.len {
		written := C.write(fd, unsafe { &u8(data.data) + sent }, uint(data.len - sent))
		if written > 0 {
			sent += int(written)
			continue
		}
		if written < 0 && C.errno == C.EINTR {
			continue
		}
		break
	}
}

fn build_multi_batch_stream_chunks() ([]u8, []string) {
	mut expected := []string{}
	mut raw := []u8{cap: 320 * 1024}
	// Exceed pty_batch_max_bytes (262,144 bytes) across numbered lines containing
	// multi-byte UTF-8 and SGR escapes so thread_main_posix drains multiple batches.
	for i in 0 .. 4600 {
		plain := 'L${i:04d}-é中🚀-0123456789abcdef0123456789abcdef0123456789abcdef'
		expected << plain
		raw << '\x1b[38;2;10;20;30m${plain}\x1b[0m\r\n'.bytes()
	}
	sentinel := 'END_OF_BATCH_STREAM'
	expected << sentinel
	raw << sentinel.bytes()
	return raw, expected
}

fn test_thread_main_posix_multi_batch_pipe_integrity() ! {
	$if !windows ? {
		wakeup := eventloop.Async.init()!
		mut tio := Termio{}
		tio.init(make_batch_nix_termio_opts(wakeup))!
		defer {
			tio.deinit()
		}

		mut data_pipe := [2]i32{}
		mut quit_pipe := [2]i32{}
		assert C.pipe(&data_pipe[0]) == 0
		assert C.pipe(&quit_pipe[0]) == 0

		raw, expected := build_multi_batch_stream_chunks()
		assert raw.len > pty_batch_max_bytes

		reader := spawn thread_main_posix(data_pipe[0], quit_pipe[0], &tio)
		writer := spawn fn (wfd int, payload []u8) {
			// Split writes at prime offsets so 64 KiB read boundaries, UTF-8
			// sequences, and CSI escapes all span write/read boundaries.
			mut offset := 0
			step := 1777
			for offset < payload.len {
				end := if offset + step < payload.len { offset + step } else { payload.len }
				pipe_write_all(wfd, payload[offset..end])
				offset = end
			}
			C.close(wfd)
		}(data_pipe[1], raw)

		writer.wait()

		// Wait until the final sentinel appears in the terminal, then always shut
		// down the reader thread cleanly before asserting or deiniting Termio.
		mut saw_sentinel := false
		deadline := time.now().add(30 * time.second)
		for time.now() < deadline {
			tio.renderer_state.mutex.lock()
			screen_text := tio.terminal.plain_string() or { '' }
			tio.renderer_state.mutex.unlock()
			if screen_text.contains('END_OF_BATCH_STREAM') {
				saw_sentinel = true
				break
			}
			time.sleep(25 * time.millisecond)
		}

		quit_byte := u8(1)
		_ = sys_os.pipe_write_nosigpipe(quit_pipe[1], &quit_byte, 1)
		reader.wait()
		C.close(data_pipe[0])
		C.close(quit_pipe[1])
		assert saw_sentinel

		tio.renderer_state.mutex.lock()
		full_dump := tio.terminal.screens.active.dump_string_alloc(.screen)!
		tio.renderer_state.mutex.unlock()
		lines := full_dump.split_into_lines()
		assert lines.len == expected.len
		for idx, want in expected {
			assert lines[idx] == want
		}
	}
}

fn test_process_output_batch_releases_mutex_between_slices_under_contention() ! {
	$if !windows ? {
		mut probe := BatchWakeupProbe{}
		mut loop := eventloop.Loop.init(eventloop.Options{})!
		defer { loop.deinit() }
		mut wakeup := eventloop.Async.init()!
		defer { wakeup.deinit() }
		c := &eventloop.Completion{}
		wakeup.wait(mut loop, c, &probe, batch_wakeup_probe)

		mut tio := Termio{}
		tio.init(make_batch_nix_termio_opts(wakeup))!
		defer { tio.deinit() }

		// Build a 1 MiB SGR+ASCII payload spanning multiple 32 KiB lock slices
		// and verify vt_set_attribute + slice handoff preserve exact grid state
		// while a concurrent RenderState reader acquires the mutex repeatedly.
		mut payload := []u8{cap: 1024 * 1024}
		line := '\x1b[38;2;12;34;56mchunk-row-0123456789abcdef0123456789abcdef\x1b[0m\r\n'
		for payload.len < 960 * 1024 {
			payload << line.bytes()
		}
		payload << '\x1b[2J\x1b[1;1H\x1b[38;2;99;144;210mSLICE_OK'.bytes()

		mut stop_reader := false
		stop_ptr := &stop_reader
		mut updates := 0
		updates_ptr := &updates

		render_thr := spawn fn (tio_ptr &Termio, stop_p &bool, upd_p &int) {
			mut rs := terminal.RenderState{}
			defer { rs.deinit() }
			mut tio_mut := unsafe { tio_ptr }
			for !unsafe { *stop_p } {
				tio_mut.renderer_state.mutex.lock()
				rs.update(mut tio_mut.terminal)
				tio_mut.renderer_state.mutex.unlock()
				unsafe { (*upd_p)++ }
				time.sleep(200 * time.microsecond)
			}
		}(&tio, stop_ptr, updates_ptr)

		tio.process_output_batch(payload)
		unsafe { *stop_ptr = true }
		render_thr.wait()

		loop.run(.no_wait)!
		assert probe.count == 1
		assert updates >= 1
		assert tio.terminal.plain_string()! == 'SLICE_OK'
		rgb := read_cell_fg_rgb(&tio.terminal, 0, 0) or {
			assert false, 'expected RGB foreground from vt_set_attribute'
			return
		}
		assert rgb == terminal.RGB{
			r: 99
			g: 144
			b: 210
		}
	}
}

fn test_thread_main_posix_ring_handles_interactive_burst_and_eof() ! {
	$if !windows ? {
		mut probe := BatchWakeupProbe{}
		mut loop := eventloop.Loop.init(eventloop.Options{})!
		defer { loop.deinit() }
		mut wakeup := eventloop.Async.init()!
		defer { wakeup.deinit() }
		c := &eventloop.Completion{}
		wakeup.wait(mut loop, c, &probe, batch_wakeup_probe)

		mut tio := Termio{}
		tio.init(make_batch_nix_termio_opts(wakeup))!
		defer { tio.deinit() }

		mut data_pipe := [2]i32{}
		mut quit_pipe := [2]i32{}
		assert C.pipe(&data_pipe[0]) == 0
		assert C.pipe(&quit_pipe[0]) == 0

		reader := spawn thread_main_posix(data_pipe[0], quit_pipe[0], &tio)

		// Send a single small interactive burst and verify the consumer drains
		// and wakes the renderer immediately without waiting for more data.
		msg := 'echo-ready'
		pipe_write_all(data_pipe[1], msg.bytes())

		mut saw_ready := false
		deadline := time.now().add(5 * time.second)
		for time.now() < deadline {
			loop.run(.no_wait)!
			tio.renderer_state.mutex.lock()
			txt := tio.terminal.plain_string() or { '' }
			tio.renderer_state.mutex.unlock()
			if txt == msg && probe.count >= 1 {
				saw_ready = true
				break
			}
			time.sleep(2 * time.millisecond)
		}
		assert saw_ready

		// Now close data_pipe[1] so thread_main_posix sees EOF+POLLHUP and exits
		// first, then signal quit_pipe[1] to verify SIGPIPE-safe shutdown.
		C.close(data_pipe[1])
		time.sleep(20 * time.millisecond)
		quit_byte := u8(1)
		_ = sys_os.pipe_write_nosigpipe(quit_pipe[1], &quit_byte, 1)
		reader.wait()
		C.close(data_pipe[0])
		C.close(quit_pipe[1])
	}
}

fn test_thread_main_posix_pty_throughput_coalescing_and_latency() ! {
	$if !windows ? {
		mut probe := BatchWakeupProbe{}
		mut loop := eventloop.Loop.init(eventloop.Options{})!
		defer {
			loop.deinit()
		}
		mut wakeup := eventloop.Async.init()!
		defer {
			wakeup.deinit()
		}
		c := &eventloop.Completion{}
		wakeup.wait(mut loop, c, &probe, batch_wakeup_probe)

		mut tio := Termio{}
		tio.init(make_batch_nix_termio_opts(wakeup))!
		defer {
			tio.deinit()
		}

		mut p := pty.Pty.open(pty.Winsize{
			ws_row: 40
			ws_col: 120
		})!
		defer {
			p.deinit()
			p.close_slave()
		}
		p.set_raw()!

		mut quit_pipe := sys_os.pipe()!
		reader := spawn thread_main_posix(p.master, quit_pipe[0], &tio)

		// First measure interactive idle-ring burst latency across the live PTY.
		burst := 'INTERACTIVE_OK'
		burst_start := time.sys_mono_now()
		pipe_write_all(p.slave, burst.bytes())
		mut saw_burst := false
		burst_deadline := time.now().add(5 * time.second)
		for time.now() < burst_deadline {
			loop.run(.no_wait)!
			tio.renderer_state.mutex.lock()
			txt := tio.terminal.plain_string() or { '' }
			tio.renderer_state.mutex.unlock()
			if txt == burst && probe.count >= 1 {
				saw_burst = true
				break
			}
			time.sleep(500 * time.microsecond)
		}
		burst_ms := f64(time.sys_mono_now() - burst_start) / 1e6
		assert saw_burst, 'expected interactive PTY burst to drain promptly'
		assert burst_ms < 250.0, 'interactive burst latency too high: ${burst_ms:.2f} ms'

		// Stream a >640 KiB mixed VT flood (dense ASCII, SGR 24-bit color,
		// multi-byte UTF-8 graphemes, and alt-screen cursor updates) spanning
		// multiple 64 KiB reads and >512 KiB coalesced drain batches while a
		// concurrent RenderState reader contends on renderer_state.mutex.
		mut payload := []u8{cap: 640 * 1024 + 256}
		dense := '000001 abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ\r\n'
		sgr := '\x1b[38;2;120;200;40;48;5;23mCOLORED_SEGMENT_0123456789\x1b[0m\r\n'
		uni := '日本語 café e\u0301 👨‍👩‍👧‍👦 한글 🚀✨ naïve\r\n'
		for payload.len < 600 * 1024 {
			payload << dense.bytes()
			payload << sgr.bytes()
		}
		for payload.len < 604 * 1024 {
			payload << uni.bytes()
		}
		payload << '\x1b[?1049h\x1b[2J\x1b[H'.bytes()
		alt := '\x1b[5;10H\x1b[32mALT_FRAME_0123456789abcdef\x1b[K\x1b[0m'
		for payload.len < 640 * 1024 {
			payload << alt.bytes()
		}
		payload << '\x1b[?1049l\x1b[2J\x1b[1;1H\x1b[38;2;17;123;231mPTY_FLOOD_DONE\x1b[20h'.bytes()

		mut stop_render := false
		stop_ptr := &stop_render
		mut render_updates := 0
		updates_ptr := &render_updates
		render_thr := spawn fn (tio_ptr &Termio, stop_p &bool, upd_p &int) {
			mut rs := terminal.RenderState{}
			defer {
				rs.deinit()
			}
			mut tio_mut := unsafe { tio_ptr }
			for !unsafe { *stop_p } {
				tio_mut.renderer_state.mutex.lock()
				rs.update(mut tio_mut.terminal)
				tio_mut.renderer_state.mutex.unlock()
				unsafe { (*upd_p)++ }
				time.sleep(4 * time.millisecond)
			}
		}(&tio, stop_ptr, updates_ptr)

		wakeups_before := probe.count
		flood_start := time.sys_mono_now()
		writer := spawn fn (sfd int, data []u8) {
			pipe_write_all(sfd, data)
		}(p.slave, payload)
		writer.wait()

		mut saw_done := false
		flood_deadline := time.now().add(30 * time.second)
		for time.now() < flood_deadline {
			loop.run(.no_wait)!
			tio.renderer_state.mutex.lock()
			done := tio.terminal.modes.get(.linefeed)
			tio.renderer_state.mutex.unlock()
			if done {
				saw_done = true
				break
			}
			time.sleep(500 * time.microsecond)
		}
		flood_elapsed_ns := time.sys_mono_now() - flood_start
		unsafe { *stop_ptr = true }
		render_thr.wait()
		loop.run(.no_wait)!

		assert saw_done, 'expected 2 MiB PTY flood sentinel to complete'
		assert render_updates >= 1
		assert tio.terminal.plain_string()! == 'PTY_FLOOD_DONE'
		rgb := read_cell_fg_rgb(&tio.terminal, 0, 0) or {
			assert false, 'expected RGB foreground after 2 MiB PTY flood'
			return
		}
		assert rgb == terminal.RGB{
			r: 17
			g: 123
			b: 231
		}
		// Coalescing should avoid a 1:1 wakeup per 64 KiB chunk across >640 KiB (10 chunks).
		flood_wakeups := probe.count - wakeups_before
		assert flood_wakeups >= 1
		assert flood_wakeups <= 10, 'expected coalesced wakeups during >640 KiB flood, got ${flood_wakeups}'
		_ = flood_elapsed_ns

		quit_byte := u8(1)
		_ = sys_os.pipe_write_nosigpipe(quit_pipe[1], &quit_byte, 1)
		reader.wait()
		C.close(quit_pipe[1])
	}
}

fn test_thread_main_posix_idle_wake_pipe_delivers_csi_6n_promptly() ! {
	$if !windows ? {
		mut probe := BatchWakeupProbe{}
		mut loop := eventloop.Loop.init(eventloop.Options{})!
		defer {
			loop.deinit()
		}
		mut wakeup := eventloop.Async.init()!
		defer {
			wakeup.deinit()
		}
		c := &eventloop.Completion{}
		wakeup.wait(mut loop, c, &probe, batch_wakeup_probe)

		mut tio := Termio{}
		tio.init(make_batch_nix_termio_opts(wakeup))!
		defer {
			tio.deinit()
		}

		mut p := pty.Pty.open(pty.Winsize{
			ws_row: 24
			ws_col: 80
		})!
		defer {
			p.deinit()
			p.close_slave()
		}
		p.set_raw()!

		mut quit_pipe := sys_os.pipe()!
		reader := spawn thread_main_posix(p.master, quit_pipe[0], &tio)

		// Alternating small write + CSI 6n cursor position query roundtrips
		// verify the idle-parser wake pipe delivers immediately without 1 ms stalls.
		start := time.sys_mono_now()
		for i in 0 .. 10 {
			seq := '\x1b[2;${i + 1}H\x1b[6n'
			pipe_write_all(p.slave, seq.bytes())

			mut got_reply := false
			deadline := time.now().add(2 * time.second)
			for time.now() < deadline {
				if msg := tio.mailbox.spsc.queue.pop() {
					if msg.kind() == .write_small {
						assert (msg as WriteSmall).slice().bytestr() == '\x1b[2;${i + 1}R'
						got_reply = true
						break
					}
				}
				time.sleep(100 * time.microsecond)
			}
			assert got_reply, 'expected prompt CSI 6n reply at iter ${i}'
		}
		elapsed_ms := f64(time.sys_mono_now() - start) / 1e6
		assert elapsed_ms < 500.0, '10 CSI 6n roundtrips took too long: ${elapsed_ms:.2f} ms'

		quit_byte := u8(1)
		_ = sys_os.pipe_write_nosigpipe(quit_pipe[1], &quit_byte, 1)
		reader.wait()
		C.close(quit_pipe[1])
	}
}

// Darwin delivers a large write in 1 KiB reads, and the reader holds the
// renderer wake-up while such a write is still arriving. A write that ends
// exactly on a full read has no short read to end the hold, so the reader
// must send the wake-up itself once the PTY goes quiet.
fn test_thread_main_posix_wakes_renderer_after_a_pty_write_ending_on_a_full_read() ! {
	$if macos {
		mut probe := BatchWakeupProbe{}
		mut loop := eventloop.Loop.init(eventloop.Options{})!
		defer { loop.deinit() }
		mut wakeup := eventloop.Async.init()!
		defer { wakeup.deinit() }
		c := &eventloop.Completion{}
		wakeup.wait(mut loop, c, &probe, batch_wakeup_probe)

		mut tio := Termio{}
		tio.init(make_batch_nix_termio_opts(wakeup))!
		defer { tio.deinit() }

		mut p := pty.Pty.open(pty.Winsize{
			ws_row: 40
			ws_col: 120
		})!
		defer {
			p.deinit()
			p.close_slave()
		}
		p.set_raw()!
		mut quit_pipe := sys_os.pipe()!
		reader := spawn thread_main_posix(p.master, quit_pipe[0], &tio)

		// Linefeed mode marks the end of the write.
		mut exact := []u8{cap: 2 * pty_full_read_bytes}
		for exact.len < 2 * pty_full_read_bytes - 5 {
			exact << u8(`y`)
		}
		exact << '\x1b[20h'.bytes()
		assert exact.len == 2 * pty_full_read_bytes
		pipe_write_all(p.slave, exact)

		// Only a wake-up that arrives once everything is parsed counts: an
		// earlier one would leave the end of the write off the screen.
		mut shown := false
		mut seen := 0
		deadline := time.now().add(10 * time.second)
		for time.now() < deadline {
			loop.run(.no_wait)!
			if probe.count != seen {
				seen = probe.count
				tio.renderer_state.mutex.lock()
				shown = tio.terminal.modes.get(.linefeed)
				tio.renderer_state.mutex.unlock()
				if shown {
					break
				}
			}
			time.sleep(500 * time.microsecond)
		}
		assert shown, 'a write ending on a full read never woke the renderer'

		quit_byte := u8(1)
		_ = sys_os.pipe_write_nosigpipe(quit_pipe[1], &quit_byte, 1)
		reader.wait()
		C.close(quit_pipe[1])
	}
}
