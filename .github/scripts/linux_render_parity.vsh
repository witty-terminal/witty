#!/usr/bin/env -S v run

import crypto.sha256
import encoding.hex
import flag
import time

@[noreturn]
fn fail(msg string, code int) {
	eprintln(msg)
	exit(code)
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

fn run_foreground(argv []string) !int {
	if argv.len == 0 {
		return error('empty command')
	}
	exe := resolve_exe(argv[0])!
	mut p := new_process(exe)
	p.set_args(argv[1..])
	p.run()
	p.wait()
	code := p.code
	p.close()
	return code
}

fn run_checked(argv []string) ! {
	code := run_foreground(argv)!
	if code != 0 {
		return error('${argv[0]} exited with code ${code}')
	}
}

fn run_capture(argv []string) !string {
	if argv.len == 0 {
		return error('empty command')
	}
	exe := resolve_exe(argv[0])!
	mut p := new_process(exe)
	p.set_args(argv[1..])
	p.set_redirect_stdio()
	p.run()
	err_reader := spawn p.stderr_slurp()
	out_text := p.stdout_slurp()
	err_text := err_reader.wait()
	p.wait()
	code := p.code
	p.close()
	if code != 0 {
		return error('${argv[0]} failed (${code}): ${(out_text + err_text).trim_space()}')
	}
	return out_text
}

fn main() {
	if args.len == 2 && args[1] in ['-h', '--help'] {
		mut fp := flag.new_flag_parser(args)
		fp.application('linux_render_parity.vsh')
		fp.description('Fetch and verify the pinned Ubuntu 26.04 Ghostty reference and run Linux render parity.')
		fp.usage_example('WITTY_BINARY OUTPUT_DIRECTORY [PROBE_OPTIONS...]')
		fp.skip_executable()
		println(fp.usage())
		return
	}

	if args.len < 3 {
		fail('Usage: ${args[0]} WITTY_BINARY OUTPUT_DIRECTORY [PROBE_OPTIONS...]', 2)
	}
	witty := args[1]
	output := args[2]
	probe_options := args[3..].clone()

	arch := (run_capture(['dpkg', '--print-architecture']) or { fail(err.msg(), 1) }).trim_space()
	mut asset := ''
	mut digest := ''
	match arch {
		'amd64' {
			asset = 'ghostty_1.4.0-0.ppa2_amd64_26.04.deb'
			digest = '2d70bf419494362dffb6463d8ff3ab76c3fd1b0e247ea9b0b0aeda5c2fa4c681'
		}
		'arm64' {
			asset = 'ghostty_1.4.0-0.ppa2_arm64_26.04.deb'
			digest = '17c15d4ab6b0d46a84d333609038d1aca59d60a6196027e165f8f66764979922'
		}
		else {
			fail('The Ubuntu 26.04 Ghostty reference is available for amd64 and arm64.', 2)
		}
	}

	reference_dir := join_path(temp_dir(), 'witty-render-parity-${getpid()}-${time.now().unix_nano()}')
	mkdir_all(reference_dir) or { fail('failed to create temp dir: ${err}', 1) }
	defer {
		rmdir_all(reference_dir) or {}
	}

	deb_path := join_path(reference_dir, asset)
	url := 'https://github.com/mkasberg/ghostty-ubuntu/releases/download/1.4.0-0-ppa2/${asset}'
	run_checked([
		'curl',
		'--fail',
		'--silent',
		'--show-error',
		'--location',
		'--retry',
		'3',
		'--output',
		deb_path,
		url,
	]) or { fail(err.msg(), 1) }

	deb_bytes := read_bytes(deb_path) or { fail('failed to read ${deb_path}: ${err}', 1) }
	actual_digest := hex.encode(sha256.sum(deb_bytes))
	if actual_digest != digest {
		fail('SHA-256 mismatch for ${deb_path}: expected ${digest}, got ${actual_digest}', 1)
	}
	println('${deb_path}: OK')

	mut reference := ''
	if (getenv_opt('INSTALL_GHOSTTY_REFERENCE') or { '0' }) == '1' {
		run_checked(['sudo', 'apt-get', 'install', '-y', '--no-install-recommends', deb_path]) or {
			fail(err.msg(), 1)
		}
		reference = find_abs_path_of_executable('ghostty') or {
			fail('ghostty executable not found after install', 1)
		}
	} else {
		extract_root := join_path(reference_dir, 'root')
		run_checked(['dpkg-deb', '--extract', deb_path, extract_root]) or { fail(err.msg(), 1) }
		reference = join_path(extract_root, 'usr', 'bin', 'ghostty')
	}

	root := dir(dir(dir(real_path(@FILE))))
	mut probe_argv := [
		'xvfb-run',
		'-a',
		'-s',
		'-screen 0 2400x1600x24 -noreset',
		'dbus-run-session',
		'--',
		'python3',
		join_path(root, 'modules', 'build_support', 'reference_probes', 'render_parity', 'run.py'),
		witty,
		reference,
		'--output',
		output,
	]
	probe_argv << probe_options
	code := run_foreground(probe_argv) or { fail(err.msg(), 1) }
	exit(code)
}
