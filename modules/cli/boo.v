module cli

import compress.deflate
import term.ui as termui

const boo_compressed = $if generated_framedata ? {
	$embed_file('@VMODROOT/.witty-build/generated/framedata.compressed')
} $else {
	$embed_file('framedata.compressed')
}
const boo_frame_width = 100
const boo_frame_height = 41
const boo_frame_rate = u32(1000 / 30)

pub struct BooOptions {}

pub fn (opts BooOptions) deinit() {
	_ = opts
}

pub fn (opts BooOptions) help() ! {
	_ = opts
	action_options_help()!
}

enum BooParseState as u8 {
	normal
	span
	in_tag
	in_closing_tag
}

// All frames borrow their bytes from the one decompressed allocation.
fn decompress_boo_frames() ![]string {
	data := deflate.decompress(boo_compressed.to_bytes())!
	text := unsafe { tos(data.data, data.len) }
	mut frames := []string{cap: 235}
	mut start := 0
	for i, byte in data {
		if byte == 1 {
			frames << unsafe { tos(text.str + start, i - start) }
			start = i + 1
		}
	}
	frames << unsafe { tos(text.str + start, text.len - start) }
	return frames
}

struct Boo {
	frames        []string
	framerate     u32 = boo_frame_rate
	ghostty_style TuiStyle
	outline_style TuiStyle = TuiStyle{
		fg_index: u8(4)
	}
mut:
	frame  u8
	buffer []TuiCell = []TuiCell{len: boo_frame_width * boo_frame_height}
}

fn boo_should_quit(key TuiKey) bool {
	return key.is_char(`c`, true, false, false) || key.is_char(`q`, false, false, false)
		|| key.is_kind(.escape)
}

fn (mut boo Boo) update_frame() {
	frame := boo.frames[boo.frame]
	mut cell_idx := 0
	for line in frame.split('\n') {
		mut state := BooParseState.normal
		mut style := boo.ghostty_style
		mut i := 0
		for i < line.len {
			start := i
			byte := line[i]
			i += if byte < 0x80 {
				1
			} else if byte < 0xe0 {
				2
			} else if byte < 0xf0 {
				3
			} else {
				4
			}
			grapheme := unsafe { tos(line.str + start, i - start) }
			match state {
				.normal {
					if grapheme == '<' {
						state = .in_tag
						style = boo.outline_style
						continue
					}
				}
				.span {
					if grapheme == '<' {
						state = .in_tag
						style = boo.ghostty_style
						continue
					}
				}
				.in_tag {
					if grapheme == '/' {
						state = .in_closing_tag
					} else if grapheme == '>' {
						state = .span
					}
					continue
				}
				.in_closing_tag {
					if grapheme == '>' {
						state = .normal
					}
					continue
				}
			}

			boo.buffer[cell_idx] = TuiCell{
				text:  grapheme
				width: 1
				style: style
			}
			cell_idx++
		}
	}
	assert cell_idx == boo.buffer.len
	boo.frame++
	if int(boo.frame) == boo.frames.len {
		boo.frame = 0
	}
}

fn (boo &Boo) render_to_screen(mut screen TuiScreen) {
	screen.clear()
	w := int(screen.width)
	h := int(screen.height)
	if w < boo_frame_width || h < boo_frame_height {
		msg := 'Screen must be at least 100w x 41h'
		row := max_int((h - 1) / 2, 0)
		col := max_int((w - msg.len) / 2, 0)
		screen.print_segments_wrapped(0, col, row, w, h, [TuiSegment{
			text: msg
		}])
		return
	}
	ox := (w - boo_frame_width) / 2
	oy := (h - boo_frame_height) / 2
	for r in 0 .. boo_frame_height {
		base := r * boo_frame_width
		for c in 0 .. boo_frame_width {
			screen.write_cell(u16(ox + c), u16(oy + r), boo.buffer[base + c])
		}
	}
}

struct BooApp {
mut:
	boo    Boo
	screen TuiScreen
	ctx    &termui.Context = unsafe { nil }
}

fn boo_frame_cb(userdata voidptr) {
	mut app := unsafe { &BooApp(userdata) }
	ws := TuiWinsize{
		cols: u16(if app.ctx.window_width > 0 { app.ctx.window_width } else { 80 })
		rows: u16(if app.ctx.window_height > 0 { app.ctx.window_height } else { 24 })
	}
	app.screen.resize(ws)
	app.boo.update_frame()
	app.boo.render_to_screen(mut app.screen)
	app.screen.render(mut app.ctx)
}

fn boo_event_cb(ev &termui.Event, userdata voidptr) {
	mut app := unsafe { &BooApp(userdata) }
	if ev.typ == .key_down {
		key := TuiKey.from_term_event(ev)
		if boo_should_quit(key) {
			app.ctx.show_cursor()
			app.ctx.reset()
			app.ctx.flush()
			exit(0)
		}
	} else if ev.typ == .resized {
		app.screen.resize(TuiWinsize{
			cols: u16(if ev.width > 0 { ev.width } else { 80 })
			rows: u16(if ev.height > 0 { ev.height } else { 24 })
		})
	}
}

pub fn run_boo(args []string) !int {
	$if windows || macos || linux || freebsd {
	} $else {
		return 1
	}
	opts := parse_action_options[BooOptions](args)!
	defer {
		opts.deinit()
	}
	frames := decompress_boo_frames()!
	ws := tui_terminal_size()
	mut app := &BooApp{
		boo:    Boo{
			frames: frames
		}
		screen: TuiScreen.new(ws)
	}
	mut ctx := termui.init(
		user_data:            app
		frame_fn:             boo_frame_cb
		event_fn:             boo_event_cb
		frame_rate:           30
		hide_cursor:          true
		use_alternate_buffer: true
		capture_events:       true
	)
	app.ctx = ctx
	ctx.run()!
	return 0
}
