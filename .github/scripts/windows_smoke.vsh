#!/usr/bin/env -S v run

// Exercise the Windows desktop and libwitty-vt builds outside the checkout on an x64 CI runner.
import compress.szip
import dl
import flag
import time

$if windows {
	struct WinProcessInformation {
	mut:
		h_process     voidptr
		h_thread      voidptr
		dw_process_id u32
		dw_thread_id  u32
	}

	struct WinStartupInfo {
	mut:
		cb                 u32
		lp_reserved        &u16 = unsafe { nil }
		lp_desktop         &u16 = unsafe { nil }
		lp_title           &u16 = unsafe { nil }
		dw_x               u32
		dw_y               u32
		dw_x_size          u32
		dw_y_size          u32
		dw_x_count_chars   u32
		dw_y_count_chars   u32
		dw_fill_attributes u32
		dw_flags           u32
		w_show_window      u16
		cb_reserved2       u16
		lp_reserved2       &u8 = unsafe { nil }
		h_std_input        voidptr
		h_std_output       voidptr
		h_std_error        voidptr
	}
}

@[noreturn]
fn fail(msg string) {
	eprintln('windows_smoke.vsh: ${msg}')
	exit(1)
}

fn resolve_exe(name string) !string {
	if is_abs_path(name) || name.contains('/') || name.contains(path_separator) {
		if is_file(name) {
			return real_path(name)
		}
		$if windows {
			if is_file(name + '.exe') {
				return real_path(name + '.exe')
			}
		}
		return error('executable not found: ${name}')
	}
	return find_abs_path_of_executable(name) or { error('executable not found in PATH: ${name}') }
}

fn run_with_timeout(argv []string, cwd string, env_map map[string]string, timeout time.Duration) !(int, string, string) {
	exe := resolve_exe(argv[0])!
	mut p := new_process(exe)
	p.set_args(argv[1..])
	if cwd != '' {
		p.set_work_folder(cwd)
	}
	if env_map.len > 0 {
		p.set_environment(env_map)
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
			taskkill_tree(p.pid, false)
			p.signal_kill()
			break
		}
		time.sleep(50 * time.millisecond)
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

fn taskkill_tree(pid int, require_ok bool) {
	if pid <= 0 {
		return
	}
	code, out_text, err_text := run_with_timeout(['taskkill', '/PID', '${pid}', '/T', '/F'], '',
		map[string]string{}, 15 * time.second) or {
		if require_ok {
			fail('taskkill failed: ${err}')
		}
		return
	}
	if require_ok && code != 0 {
		fail('taskkill exited with ${code}: ${(out_text + err_text).trim_space()}')
	}
}

fn find_env_case_insensitive(env_map map[string]string, target string) string {
	lower_target := target.to_lower_ascii()
	for k, v in env_map {
		if k.to_lower_ascii() == lower_target {
			return v
		}
	}
	return ''
}

fn delete_env_case_insensitive(mut env_map map[string]string, target string) {
	lower_target := target.to_lower_ascii()
	mut keys := []string{}
	for k, _ in env_map {
		if k.to_lower_ascii() == lower_target {
			keys << k
		}
	}
	for k in keys {
		env_map.delete(k)
	}
}

fn check_detached_startup(exe string, cwd string, env_map map[string]string) ! {
	$if windows {
		mut env_block := []u16{}
		for k, v in env_map {
			entry := '${k}=${v}'
			wide := entry.to_wide()
			mut i := 0
			for {
				ch := unsafe { wide[i] }
				if ch == 0 {
					break
				}
				env_block << ch
				i++
			}
			env_block << u16(0)
		}
		env_block << u16(0)

		mut si := WinStartupInfo{
			cb: u32(sizeof(WinStartupInfo))
		}
		mut pi := WinProcessInformation{}
		cmd_line := '"${exe}"'
		// DETACHED_PROCESS (0x00000008) | CREATE_UNICODE_ENVIRONMENT (0x00000400)
		creation_flags := u32(0x00000008 | 0x00000400)
		ok := C.CreateProcessW(exe.to_wide(), cmd_line.to_wide(), unsafe { nil }, unsafe { nil },
			false, creation_flags, env_block.data, cwd.to_wide(), &si, &pi)
		if !ok {
			return error('CreateProcessW failed for detached ${exe}')
		}
		defer {
			C.CloseHandle(pi.h_thread)
			C.CloseHandle(pi.h_process)
		}
		// WAIT_TIMEOUT == 0x00000102
		wait_rc := C.WaitForSingleObject(pi.h_process, 5000)
		if wait_rc == 0x00000102 {
			// The child shell can keep the extracted bin directory open.
			taskkill_tree(int(pi.dw_process_id), true)
			C.WaitForSingleObject(pi.h_process, 5000)
			return
		}
		mut status := C.DWORD(0)
		C.GetExitCodeProcess(pi.h_process, &status)
		return error('Default terminal closed during startup (${status})')
	} $else {
		_ = exe
		_ = cwd
		_ = env_map
		return error('windows_smoke.vsh must be run on Windows')
	}
}

type VtAbiFn = fn () u32

type VtVerFn = fn () &char

type VtPasteFn = fn (&u8, uint) bool

fn verify_vt_package(vt_root string) ! {
	header := join_path(vt_root, 'include', 'witty', 'vt.h')
	pc_file := join_path(vt_root, 'share', 'pkgconfig', 'libwitty-vt.pc')
	vt_dll := join_path(vt_root, 'lib', 'libwitty-vt.dll')
	for required in [header, pc_file, vt_dll] {
		if !is_file(required) {
			return error('Missing packaged libwitty-vt artifact: ${required}')
		}
	}
	$if windows {
		lib := dl.open_opt(vt_dll, dl.rtld_now) or {
			return error('failed to load ${vt_dll}: ${err}')
		}
		defer {
			dl.close(lib)
		}
		abi_sym := dl.sym_opt(lib, 'witty_vt_abi_version')!
		ver_sym := dl.sym_opt(lib, 'witty_vt_version_string')!
		paste_sym := dl.sym_opt(lib, 'witty_paste_is_safe')!
		abi_fn := unsafe { VtAbiFn(abi_sym) }
		ver_fn := unsafe { VtVerFn(ver_sym) }
		paste_fn := unsafe { VtPasteFn(paste_sym) }
		abi := abi_fn()
		if abi != 0x00010000 {
			return error('Unexpected witty_vt_abi_version(): 0x${abi:x}')
		}
		ver_ptr := ver_fn()
		ver_str := unsafe { cstring_to_vstring(ver_ptr) }
		if ver_str == '' {
			return error('witty_vt_version_string() returned empty string')
		}
		ok_bytes := 'echo ok'.bytes()
		bad_bytes := 'echo\nbad'.bytes()
		if !paste_fn(ok_bytes.data, uint(ok_bytes.len))
			|| paste_fn(bad_bytes.data, uint(bad_bytes.len)) {
			return error('witty_paste_is_safe() failed sanity check')
		}
	}
}

fn main() {
	mut fp := flag.new_flag_parser(args)
	fp.application('windows_smoke.vsh')
	fp.description('Exercise the Windows desktop build outside the checkout on an x64 CI runner.')
	fp.skip_executable()
	fp.limit_free_args(0, 0) or {
		eprintln(fp.usage())
		fail(err.msg())
	}
	fp.finalize() or {
		eprintln(fp.usage())
		fail(err.msg())
	}

	runner_temp := getenv_opt('RUNNER_TEMP') or { '' }
	if runner_temp == '' {
		fail('RUNNER_TEMP is not set')
	}

	root := join_path(runner_temp, 'witty-smoke-${getpid()}-${time.now().unix_nano()}')
	mkdir_all(root) or { fail('failed to create temp dir ${root}: ${err}') }
	defer {
		rmdir_all(root) or {}
	}

	install := join_path(runner_temp, 'witty')
	if (getenv_opt('RELEASE_TAG') or { '' }) != '' {
		archive := join_path(runner_temp, 'witty-windows-x86_64.zip')
		szip.extract_zip_to_dir(archive, root) or {
			fail('failed to extract ${archive}: ${err}')
		}
		vt_extract := join_path(root, 'vt-pkg')
		mkdir_all(vt_extract) or { fail('failed to create ${vt_extract}: ${err}') }
		vt_archive := join_path(runner_temp, 'witty-vt-windows-x86_64.zip')
		szip.extract_zip_to_dir(vt_archive, vt_extract) or {
			fail('failed to extract ${vt_archive}: ${err}')
		}
		vt_root := if is_dir(join_path(vt_extract, 'witty-vt')) {
			join_path(vt_extract, 'witty-vt')
		} else {
			vt_extract
		}
		verify_vt_package(vt_root) or { fail(err.msg()) }
	} else {
		cp_all(install, join_path(root, 'witty'), true) or {
			fail('failed to copy ${install}: ${err}')
		}
	}
	verify_vt_package(join_path(root, 'witty')) or { fail(err.msg()) }

	exe_dir := join_path(root, 'witty', 'bin')
	exe := join_path(exe_dir, 'witty.exe')
	// The hosted runner lacks hardware OpenGL. Keep Mesa out of the release.
	for dll in ['opengl32.dll', 'libgallium_wgl.dll'] {
		src_dll := join_path(runner_temp, 'witty-mesa', 'x64', dll)
		cp(src_dll, join_path(exe_dir, dll)) or { fail('failed to copy ${src_dll}: ${err}') }
	}

	mut env := environ()
	env['GALLIUM_DRIVER'] = 'llvmpipe'
	delete_env_case_insensitive(mut env, 'SHELL')
	comspec := find_env_case_insensitive(env, 'COMSPEC')
	if comspec == '' {
		fail('COMSPEC environment variable is not set')
	}

	ver_code, ver_out, ver_err := run_with_timeout([exe, '--version'], root, env,
		30 * time.second) or { fail(err.msg()) }
	if ver_code != 0 || !ver_out.contains('app runtime') {
		fail('witty.exe --version failed outside checkout (${ver_code}): ${ver_out}\n${ver_err}')
	}
	if ver_err.contains('failed to query file handle limit')
		|| ver_err.contains('no default shell found') {
		fail('witty.exe --version emitted spurious startup warning: ${ver_err}')
	}

	shim := join_path(exe_dir, 'witty.com')
	if !exists(shim) {
		fail('witty.com console shim missing from ${exe_dir}')
	}
	shim_ver_code, shim_ver_out, shim_ver_err := run_with_timeout([shim, '--version'], root, env,
		30 * time.second) or { fail(err.msg()) }
	if shim_ver_code != 0 || !shim_ver_out.contains('app runtime') {
		fail('witty.com --version failed (${shim_ver_code}): ${shim_ver_out}\n${shim_ver_err}')
	}
	cfg_code, cfg_out, cfg_err := run_with_timeout([shim, '+show-config', '--default'], root,
		env, 30 * time.second) or { fail(err.msg()) }
	if cfg_code != 0 || !cfg_out.contains('font-size') {
		fail('witty.com +show-config --default failed (${cfg_code}): ${cfg_out}\n${cfg_err}')
	}
	if cfg_err.contains('failed to query file handle limit')
		|| cfg_err.contains('no default shell found') {
		fail('witty.com +show-config emitted spurious startup warning: ${cfg_err}')
	}

	work := join_path(root, 'shell directory')
	mkdir_all(work) or { fail('failed to create ${work}: ${err}') }
	write_file(join_path(work, 'probe.cmd'), '@echo ready>started.txt\n') or {
		fail('failed to write probe.cmd: ${err}')
	}

	image := join_path(root, 'terminal.png')
	code, _, err_text := run_with_timeout([
		exe,
		'--screenshot=${image}',
		'--working-directory=${work}',
		'-e',
		comspec,
		'/d',
		'/k',
		'probe.cmd',
	], root, env, 45 * time.second) or { fail(err.msg()) }
	if code != 0 {
		println(err_text)
		fail('witty.exe screenshot smoke failed with exit code ${code}')
	}

	started_path := join_path(work, 'started.txt')
	started_text := (read_file(started_path) or { '' }).trim_space()
	if started_text != 'ready' {
		fail('Shell did not start in the requested working directory')
	}

	png_bytes := read_bytes(image) or { fail('failed to read ${image}: ${err}') }
	png_magic := [u8(0x89), `P`, `N`, `G`, 0x0d, 0x0a, 0x1a, 0x0a]
	if png_bytes.len < png_magic.len || png_bytes[..png_magic.len] != png_magic {
		fail('Witty did not render a terminal screenshot')
	}

	// Typed input reaches the shell through the same ConPTY write path as
	// keystrokes. The \r is a config string escape that presses Enter.
	typed := join_path(work, 'typed.txt')
	log_path := join_path(root, 'input.log')
	mut app := new_process(exe)
	app.set_args([
		'--working-directory=${work}',
		r'--input=raw:echo typed>typed.txt\r',
		'-e',
		comspec,
		'/d',
		'/q',
	])
	app.set_work_folder(root)
	app.set_environment(env)
	app.set_redirect_stdio_merged()
	app.run()
	log_reader := spawn app.stdout_slurp()
	for _ in 0 .. 60 {
		if is_file(typed) && (read_file(typed) or { '' }).trim_space() == 'typed' {
			break
		}
		if !app.is_alive() {
			break
		}
		time.sleep(500 * time.millisecond)
	}
	taskkill_tree(app.pid, false)
	app.wait()
	log_text := log_reader.wait()
	app.close()
	write_file(log_path, log_text) or {}
	if !is_file(typed) || (read_file(typed) or { '' }).trim_space() != 'typed' {
		println(log_text)
		fail('Typed input did not reach the shell')
	}

	// Explorer starts the GUI without arguments or an attached console.
	check_detached_startup(exe, exe_dir, env) or { fail(err.msg()) }
}
