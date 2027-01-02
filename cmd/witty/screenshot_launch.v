module main

import os
import strconv

struct ScreenshotLaunch {
	path          string
	delay         f64 = 2
	exit_on_eof   bool
	renderer_mode string
	settle_ms     int = -1
}

fn parse_screenshot_launch(args []string) !(ScreenshotLaunch, []string) {
	mut path := ''
	mut exit_on_eof := false
	mut renderer_mode := ''
	mut settle_ms := -1
	mut remaining := []string{cap: args.len}
	for i := 0; i < args.len; i++ {
		arg := args[i]
		if arg == '-e' || arg == '--' {
			remaining << args[i..]
			break
		}
		if arg == '--exit-on-eof' {
			exit_on_eof = true
			continue
		}
		if arg == '--settle-ms' || arg.starts_with('--settle-ms=') {
			val := if arg == '--settle-ms' {
				i++
				if i == args.len {
					return error('--settle-ms requires a millisecond value')
				}
				args[i]
			} else {
				arg['--settle-ms='.len..]
			}
			parsed_ms := strconv.atoi(val) or {
				return error('invalid --settle-ms value: ${val}')
			}
			if parsed_ms < 0 {
				return error('invalid --settle-ms value: ${val}')
			}
			settle_ms = parsed_ms
			continue
		}
		if arg == '--renderer' || arg.starts_with('--renderer=') {
			val := if arg == '--renderer' {
				i++
				if i == args.len {
					return error('--renderer requires software, opengl, or auto')
				}
				args[i]
			} else {
				arg['--renderer='.len..]
			}
			if val !in ['software', 'opengl', 'auto'] {
				return error('invalid --renderer mode: ${val} (expected software, opengl, or auto)')
			}
			renderer_mode = val
			if val == 'software' {
				os.setenv('WITTY_RENDERER', 'software', true)
			} else if val == 'opengl' {
				os.setenv('WITTY_RENDERER', 'opengl', true)
			}
			continue
		}
		if arg != '--screenshot' && !arg.starts_with('--screenshot=') {
			remaining << arg
			continue
		}
		if path != '' {
			return error('--screenshot may be specified once')
		}
		if arg == '--screenshot' {
			i++
			if i == args.len || args[i].starts_with('-') {
				return error('--screenshot requires a PNG output path')
			}
			path = args[i]
		} else {
			path = arg['--screenshot='.len..]
		}
		if path == '' {
			return error('--screenshot requires a PNG output path')
		}
	}
	if path == '' {
		return ScreenshotLaunch{
			exit_on_eof:   exit_on_eof
			renderer_mode: renderer_mode
			settle_ms:     settle_ms
		}, remaining
	}
	mut delay := f64(2)
	if settle_ms >= 0 {
		delay = f64(settle_ms) / 1000.0
	} else if value := os.getenv_opt('SCREENSHOT_SETTLE_SECONDS') {
		delay = strconv.atof64(value) or {
			return error('invalid SCREENSHOT_SETTLE_SECONDS: ${value}')
		}
	} else if exit_on_eof {
		delay = 0.02
	}
	// dispatch_after takes a signed 64-bit nanosecond offset.
	if !(delay >= 0 && delay < f64(max_i64) / 1e9) {
		return error('invalid screenshot settle delay: ${delay}')
	}
	abs_out := if path == '-' { '-' } else { os.abs_path(path) }
	return ScreenshotLaunch{
		path:          abs_out
		delay:         delay
		exit_on_eof:   exit_on_eof
		renderer_mode: renderer_mode
		settle_ms:     settle_ms
	}, remaining
}
