#!/usr/bin/env -S v run

import flag
import stbi
import time

const columns = 60
const rows = 12
const padding = 2
const grid_command = r'stty size > "$1" || exit; printf "\033[2J\033[H\033[?25l\033[48;2;255;0;0m\033[K\033[0m"; exec /bin/sleep 20'
const unlinkable_shader = 'layout(location = 2) in vec4 input_color;\nvoid mainImage(out vec4 color, in vec2 uv) {\n    color = input_color;\n}\n'

struct RgbImage {
	width  int
	height int
	pixels []u8
}

struct WindowSession {
mut:
	process  &os.Process
	reader   thread string
	log_path string
	window   string
}

fn (mut s WindowSession) close() {
	if s.process.is_alive() {
		s.process.signal_term()
		sw := time.new_stopwatch()
		for s.process.is_alive() && sw.elapsed() < 5 * time.second {
			time.sleep(50 * time.millisecond)
		}
		if s.process.is_alive() {
			s.process.signal_kill()
		}
	}
	s.process.wait()
	output := s.reader.wait()
	write_file(s.log_path, output) or {}
	s.process.close()
}

fn resolve_exe(name string) !string {
	if is_abs_path(name) || name.contains('/') || name.contains(path_separator) {
		if is_file(name) {
			return real_path(name)
		}
		return error('executable not found: ${name}')
	}
	return find_abs_path_of_executable(name) or { error('executable not found in PATH: ${name}') }
}

fn run_merged_timeout(argv []string, env_overrides map[string]string, timeout time.Duration) !(int, string) {
	exe := resolve_exe(argv[0])!
	mut p := new_process(exe)
	p.set_args(argv[1..])
	if env_overrides.len > 0 {
		mut merged := environ()
		for k, v in env_overrides {
			merged[k] = v
		}
		p.set_environment(merged)
	}
	p.set_redirect_stdio_merged()
	p.run()
	out_reader := spawn p.stdout_slurp()
	sw := time.new_stopwatch()
	mut timed_out := false
	for p.is_alive() {
		if sw.elapsed() >= timeout {
			timed_out = true
			p.signal_term()
			time.sleep(200 * time.millisecond)
			if p.is_alive() {
				p.signal_kill()
			}
			break
		}
		time.sleep(25 * time.millisecond)
	}
	p.wait()
	out_text := out_reader.wait()
	code := p.code
	p.close()
	if timed_out {
		return error('${argv[0]} timed out after ${timeout.seconds():.0f}s')
	}
	return code, out_text
}

fn run_split_timeout(argv []string, env_overrides map[string]string, timeout time.Duration) !(int, string, string) {
	exe := resolve_exe(argv[0])!
	mut p := new_process(exe)
	p.set_args(argv[1..])
	if env_overrides.len > 0 {
		mut merged := environ()
		for k, v in env_overrides {
			merged[k] = v
		}
		p.set_environment(merged)
	}
	p.set_redirect_stdio()
	p.run()
	out_reader := spawn p.stdout_slurp()
	err_reader := spawn p.stderr_slurp()
	sw := time.new_stopwatch()
	mut timed_out := false
	for p.is_alive() {
		if sw.elapsed() >= timeout {
			timed_out = true
			p.signal_term()
			time.sleep(200 * time.millisecond)
			if p.is_alive() {
				p.signal_kill()
			}
			break
		}
		time.sleep(25 * time.millisecond)
	}
	p.wait()
	out_text := out_reader.wait()
	err_text := err_reader.wait()
	code := p.code
	p.close()
	if timed_out {
		return error('${argv[0]} timed out after ${timeout.seconds():.0f}s')
	}
	return code, out_text, err_text
}

fn run_checked_timeout(argv []string, timeout time.Duration) !string {
	code, out_text, err_text := run_split_timeout(argv, map[string]string{}, timeout)!
	if code != 0 {
		return error('${argv.join(' ')} failed (${code}): ${(out_text + err_text).trim_space()}')
	}
	return out_text
}

fn configure_xvfb_capture() {
	unsetenv('WAYLAND_DISPLAY')
	setenv('XDG_SESSION_TYPE', 'x11', true)
	setenv('GSETTINGS_BACKEND', 'memory', true)
	setenv('LIBGL_ALWAYS_SOFTWARE', '1', true)
	setenv('LC_ALL', 'C.UTF-8', true)
}

fn output_directory(requested string) !string {
	if requested != '' {
		output := abs_path(requested)
		mkdir_all(output)!
		return output
	}
	root := dir(dir(dir(dir(dir(real_path(@FILE))))))
	base_dir := join_path(root, '.witty-build', 'render-parity')
	mkdir_all(base_dir)!
	output := join_path(base_dir, 'run-${getpid()}-${time.now().unix_nano()}')
	mkdir_all(output)!
	return output
}

fn capture_witty(binary string, extra_args []string, env_overrides map[string]string, prefix string, settle int) ! {
	png := '${prefix}.png'
	log_path := '${prefix}.log'
	mut argv := [binary, '--screenshot=${png}']
	argv << extra_args
	mut env := {
		'SCREENSHOT_SETTLE_SECONDS': '${settle}'
	}
	for k, v in env_overrides {
		env[k] = v
	}
	code, output := run_merged_timeout(argv, env, (15 + settle) * time.second)!
	write_file(log_path, output)!
	if code != 0 || !is_file(png) {
		return error('Witty capture failed with status ${code}. See ${log_path}')
	}
}

fn capture_grid(binary string, name string, cols int, row_count int, options []string) !(int, int) {
	return capture_grid_with_env(binary, name, cols, row_count, options, map[string]string{})
}

fn capture_grid_with_env(binary string, name string, cols int, row_count int, options []string, env_overrides map[string]string) !(int, int) {
	pty_size := '${name}.pty-size'
	mut capture_args := [
		'--config-default-files=false',
		'--window-padding-x=${padding}',
		'--window-padding-y=${padding}',
		'--window-padding-balance=false',
		'--window-width=${cols}',
		'--window-height=${row_count}',
		'--shell-integration=none',
	]
	capture_args << options
	capture_args << ['-e', '/bin/sh', '-c', grid_command, 'grid-probe', pty_size]
	capture_witty(binary, capture_args, env_overrides, name, 1)!

	size_fields := (read_file(pty_size) or { '' }).fields()
	if size_fields != ['${row_count}', '${cols}'] {
		return error('Expected a ${cols}x${row_count} initial PTY. See ${pty_size}')
	}

	png_path := '${name}.png'
	img := stbi.load(png_path, desired_channels: 3)!
	defer {
		img.free()
	}
	if img.height <= padding || img.width <= 2 * padding {
		return error('${png_path} is smaller than expected padding')
	}
	for x in padding .. img.width - padding {
		idx := (padding * img.width + x) * 3
		r := unsafe { img.data[idx] }
		g := unsafe { img.data[idx + 1] }
		b := unsafe { img.data[idx + 2] }
		if r != 255 || g != 0 || b != 0 {
			return error('${png_path} is missing the red background across the first terminal row')
		}
	}
	return img.width, img.height
}

fn build_window_reader(helper string) ! {
	source := join_path(dir(real_path(@FILE)), 'window_ppm.c')
	run_checked_timeout(['cc', '-Wall', '-Wextra', '-Werror', source, '-o', helper, '-lX11'], 30 * time.second)!
}

fn open_window(command []string, log_path string, env_overrides map[string]string) !WindowSession {
	exe := resolve_exe(command[0])!
	mut p := new_process(exe)
	p.set_args(command[1..])
	if env_overrides.len > 0 {
		mut merged := environ()
		for k, v in env_overrides {
			merged[k] = v
		}
		p.set_environment(merged)
	}
	p.set_redirect_stdio_merged()
	p.run()
	reader := spawn p.stdout_slurp()
	mut session := WindowSession{
		process:  p
		reader:   reader
		log_path: log_path
	}
	application := file_name(command[0])
	sw := time.new_stopwatch()
	for sw.elapsed() < 15 * time.second {
		if !session.process.is_alive() {
			session.close()
			return error('${application} exited with status ${session.process.code}. See ${log_path}')
		}
		_, win_out, _ := run_split_timeout([
			'xdotool',
			'search',
			'--onlyvisible',
			'--pid',
			'${session.process.pid}',
		], map[string]string{}, 3 * time.second) or { 1, '', '' }
		windows := win_out.fields()
		if windows.len > 0 {
			session.window = windows[windows.len - 1]
			return session
		}
		time.sleep(50 * time.millisecond)
	}
	session.close()
	return error('${application} did not open a visible window. See ${log_path}')
}

fn parse_ppm_p6(raw []u8) !RgbImage {
	mut pos := 0
	mut tokens := []string{cap: 4}
	for tokens.len < 4 {
		for pos < raw.len && raw[pos] in [` `, `\t`, `\r`, `\n`] {
			pos++
		}
		if pos < raw.len && raw[pos] == `#` {
			for pos < raw.len && raw[pos] != `\n` {
				pos++
			}
			continue
		}
		if pos >= raw.len {
			return error('truncated PPM header')
		}
		start := pos
		for pos < raw.len && raw[pos] !in [` `, `\t`, `\r`, `\n`] {
			pos++
		}
		tokens << raw[start..pos].bytestr()
	}
	if tokens[0] != 'P6' || tokens[3] != '255' {
		return error('unsupported PPM header: ${tokens.join(' ')}')
	}
	width := tokens[1].int()
	height := tokens[2].int()
	if width <= 0 || height <= 0 {
		return error('invalid PPM dimensions: ${width}x${height}')
	}
	if pos >= raw.len {
		return error('missing PPM pixel data')
	}
	// Single whitespace separator after maxval.
	pos++
	expected_len := width * height * 3
	if raw.len - pos < expected_len {
		return error('truncated PPM pixel data: got ${raw.len - pos}, expected ${expected_len}')
	}
	return RgbImage{
		width:  width
		height: height
		pixels: raw[pos..pos + expected_len]
	}
}

fn read_window(helper string, window string) !RgbImage {
	raw_ppm := run_checked_timeout([helper, window], 5 * time.second)!
	return parse_ppm_p6(raw_ppm.bytes())
}

fn save_rgb_png(img RgbImage, path string) ! {
	stbi.stbi_write_png(path, img.width, img.height, 3, img.pixels.data, img.width * 3)!
}

fn wait_for_shader_color(mut session WindowSession, helper string, expected_r u8, expected_g u8, expected_b u8, screenshot string) ! {
	sw := time.new_stopwatch()
	for sw.elapsed() < 10 * time.second && session.process.is_alive() {
		img := read_window(helper, session.window)!
		cx := img.width / 2
		cy := img.height / 2
		idx := (cy * img.width + cx) * 3
		if img.pixels[idx] == expected_r && img.pixels[idx + 1] == expected_g
			&& img.pixels[idx + 2] == expected_b {
			save_rgb_png(img, screenshot)!
			return
		}
		time.sleep(100 * time.millisecond)
	}
	if session.process.is_alive() {
		if img := read_window(helper, session.window) {
			save_rgb_png(img, screenshot) or {}
		}
	}
	return error('Witty did not render shader color (${expected_r}, ${expected_g}, ${expected_b}). See ${dir(screenshot)}')
}

fn check_shader_reload(binary string, output string) ! {
	work := join_path(output, 'shader-reload')
	mkdir_all(work)!
	helper := join_path(work, 'window_ppm')
	build_window_reader(helper)!
	config := join_path(work, 'config')
	red := join_path(work, 'red.glsl')
	green := join_path(work, 'green.glsl')
	write_file(red, 'void mainImage(out vec4 color, in vec2 uv) { color = vec4(1, 0, 0, 1); }\n')!
	write_file(green, 'void mainImage(out vec4 color, in vec2 uv) { color = vec4(0, 1, 0, 1); }\n')!
	write_file(config, 'custom-shader = ${red}\n')!

	command := [
		binary,
		'--config-default-files=false',
		'--window-decoration=none',
		'--window-save-state=never',
		'--shell-integration=none',
		'--config-file=${config}',
		'--keybind=ctrl+alt+9=reload_config',
		'-e',
		'/bin/sleep',
		'30',
	]
	mut session := open_window(command, join_path(work, 'witty.log'), map[string]string{})!
	defer {
		session.close()
	}
	wait_for_shader_color(mut session, helper, 255, 0, 0, join_path(work, 'before.png'))!
	write_file(config, 'custom-shader = ${green}\n')!
	run_checked_timeout(['xdotool', 'windowfocus', '--sync', session.window, 'key', 'ctrl+alt+9'],
		5 * time.second)!
	wait_for_shader_color(mut session, helper, 0, 255, 0, join_path(work, 'after.png'))!
}

fn wait_for_pty_event(events string, work string, expected_line string, count int) ! {
	sw := time.new_stopwatch()
	for sw.elapsed() < 10 * time.second {
		if exists(events) {
			lines := (read_file(events) or { '' }).split_into_lines()
			mut seen := 0
			for line in lines {
				if line == expected_line {
					seen++
				}
			}
			if seen >= count {
				return
			}
		}
		time.sleep(50 * time.millisecond)
	}
	return error('Expected ${count} PTY event(s) `${expected_line}`. See ${work}')
}

fn check_ui_input(binary string, output string) ! {
	work := join_path(output, 'terminal-input')
	mkdir_all(work)!
	events := join_path(work, 'pty.log')
	shell := join_path(work, 'test-shell')
	write_file(shell, '#!/bin/sh\nprintf \'shell\\n\' >> "\x24WITTY_SMOKE_LOG"\nwhile IFS= read -r line; do printf \'input:%s\\n\' "\x24line" >> "\x24WITTY_SMOKE_LOG"; done\n')!
	chmod(shell, 0o755)!

	command := [
		binary,
		'--config-default-files=false',
		'--shell-integration=none',
		'--command=direct:${shell}',
		'--window-show-tab-bar=auto',
		'--keybind=ctrl+alt+7=start_search',
		'--keybind=ctrl+alt+8=new_tab',
		'--keybind=ctrl+alt+9=new_split:right',
	]
	mut session := open_window(command, join_path(work, 'witty.log'), {
		'WITTY_SMOKE_LOG': events
	})!
	defer {
		session.close()
	}

	wait_for_pty_event(events, work, 'shell', 1)!
	run_checked_timeout(['xdotool', 'windowfocus', '--sync', session.window], 5 * time.second)!

	// Send the shortcut and text in one burst, before the next layout
	// can mount the search field. No search text may reach the shell.
	run_checked_timeout(['xdotool', 'key', '--delay', '0', 'ctrl+alt+7', 'type', '--delay', '0',
		'find only'], 5 * time.second)!
	run_checked_timeout(['xdotool', 'key', 'Escape'], 5 * time.second)!

	cases := [
		['first', ''],
		['split', 'ctrl+alt+9'],
		['tab', 'ctrl+alt+8'],
	]
	for item in cases {
		contents := item[0]
		shortcut := item[1]
		if shortcut != '' {
			run_checked_timeout(['xdotool', 'key', shortcut], 5 * time.second)!
			expected_shells := if contents == 'split' { 2 } else { 3 }
			wait_for_pty_event(events, work, 'shell', expected_shells)!
		}
		run_checked_timeout(['xdotool', 'type', contents], 5 * time.second)!
		run_checked_timeout(['xdotool', 'key', 'Return'], 5 * time.second)!
		wait_for_pty_event(events, work, 'input:${contents}', 1)!
	}
}

fn run_checks(witty_path string, output_opt string) !string {
	configure_xvfb_capture()
	output := output_directory(output_opt)!
	binary := real_path(witty_path)

	grid_name := join_path(output, 'grid-60x12')
	width, height := capture_grid(binary, grid_name, columns, rows, []string{})!
	grid_log := read_file('${grid_name}.log') or { '' }
	if grid_log.contains('OpenGL 3.3+ unavailable')
		|| grid_log.contains('falling back to CPU software renderer')
		|| grid_log.contains('GLInitFailed') {
		return error('Default Xvfb GL startup unexpectedly fell back to software/failed GL init. See ${grid_name}.log')
	}

	sw_prefix := join_path(output, 'software-60x12')
	sw_w, sw_h := capture_grid_with_env(binary, sw_prefix, columns, rows, []string{}, {
		'WITTY_RENDERER': 'software'
	})!
	if sw_w != width || sw_h != height {
		return error('Software fallback changed the capture size to (${sw_w}, ${sw_h}). See ${output}')
	}
	sw_rgba := stbi.load('${sw_prefix}.png', desired_channels: 4)!
	defer {
		sw_rgba.free()
	}
	for y in [0, padding, sw_rgba.height / 2, sw_rgba.height - 1] {
		for x in [0, padding, sw_rgba.width / 2, sw_rgba.width - 1] {
			a := unsafe { sw_rgba.data[(y * sw_rgba.width + x) * 4 + 3] }
			if a != 255 {
				return error('${sw_prefix}.png has non-opaque alpha ${a} at (${x}, ${y})')
			}
		}
	}

	wider, taller := capture_grid(binary, join_path(output, 'grid-61x13'), columns + 1, rows + 1,
		[]string{})!
	expected_width := columns * (wider - width) + 2 * padding
	expected_height := rows * (taller - height) + 2 * padding
	if width != expected_width || height != expected_height {
		return error('Expected a ${expected_width}x${expected_height} viewport for ${columns}x${rows} cells, captured ${width}x${height}. See ${output}')
	}

	tabs_w, tabs_h := capture_grid(binary, join_path(output, 'grid-60x12-tabs'), columns, rows,
		['--window-decoration=client', '--window-show-tab-bar=always'])!
	if tabs_w != width || tabs_h != height {
		return error('The configured tabs changed the capture size to (${tabs_w}, ${tabs_h}). See ${output}')
	}

	shader := join_path(output, 'missing-vertex-output.glsl')
	write_file(shader, unlinkable_shader)!
	fallback := join_path(output, 'shader-fallback')
	// The fragment shader compiles, but its input has no matching vertex output.
	fb_w, fb_h := capture_grid(binary, fallback, columns, rows, ['--custom-shader=${shader}'])!
	if fb_w != width || fb_h != height {
		return error('Post-processing fallback changed the capture size. See ${output}')
	}
	fallback_log := '${fallback}.log'
	if !(read_file(fallback_log) or { '' }).contains('error initializing postprocess shaders') {
		return error('Expected OpenGL to reject the post-processing pipeline. See ${fallback_log}')
	}

	check_shader_reload(binary, output)!
	check_ui_input(binary, output)!
	return output
}

fn main() {
	mut fp := flag.new_flag_parser(args)
	fp.application('smoke_linux.vsh')
	fp.description('Check Linux screenshot content and viewport sizing in Xvfb.')
	fp.usage_example('WITTY_BINARY [--output DIR]')
	fp.skip_executable()
	output_opt := fp.string('output', 0, '', 'Directory to write smoke screenshots and logs')
	fp.limit_free_args_to_exactly(1) or {
		eprintln(fp.usage())
		eprintln('Linux screenshot check failed: ${err}')
		exit(1)
	}
	positional := fp.finalize() or {
		eprintln(fp.usage())
		eprintln('Linux screenshot check failed: ${err}')
		exit(1)
	}

	output := run_checks(positional[0], output_opt) or {
		eprintln('Linux screenshot check failed: ${err}')
		exit(1)
	}
	println('Verified initial PTY and screenshot sizing, full-width erase, shader fallback and reload, and input through UI tabs and splits. See ${output}')
}
