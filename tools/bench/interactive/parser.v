module main

import crypto.sha256
import os
import terminal

#include <time.h>

fn C.clock() i64

const repetitions = 64

// Time only VT decoding and screen mutation. Check the screen text and
// cursor after each warm-up frame and once after all timed iterations.
fn capture_state(mut t terminal.Terminal) !string {
	cursor := &t.screens.active.cursor
	return '${cursor.x},${cursor.y},${cursor.pending_wrap} ' + sha256.hexhash(t.plain_string()!)
}

fn measure(folder string, name string) ! {
	mut t := terminal.Terminal.init(terminal.Options{ cols: 214, rows: 55 })!
	defer { t.deinit() }
	mut stream := t.vt_stream()
	defer { stream.deinit() }
	mut frames := [][]u8{}
	for i in 0 .. 16 {
		frames << os.read_bytes(os.join_path(folder, name, '${i:02d}'))!
	}
	stream.next_slice(os.read_bytes(os.join_path(folder, name, 'start'))!)!
	mut states := []string{}
	for frame in frames {
		stream.next_slice(frame)!
		states << capture_state(mut t)!
	}
	start := C.clock()
	for _ in 0 .. repetitions {
		for frame in frames {
			stream.next_slice(frame)!
		}
	}
	elapsed := C.clock() - start
	states << capture_state(mut t)!
	us := 1e6 * f64(elapsed) / f64(C.CLOCKS_PER_SEC) / f64(repetitions * frames.len)
	println('${name} ${us:.3f} ${sha256.hexhash(states.join('\n'))}')
}

fn main() {
	if os.args.len < 2 {
		eprintln('usage: parser TRACES [APP ...]')
		exit(1)
	}
	names := if os.args.len > 2 {
		os.args[2..]
	} else {
		['r2', 'nvim', 'vim', 'less', 'htop', 'btop']
	}
	for name in names {
		measure(os.args[1], name)!
	}
}
