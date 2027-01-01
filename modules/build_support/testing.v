module build_support

import os
import runtime
import time

fn collect_test_files(root string, directory string, mut result []string) ! {
	for name in os.ls(directory)! {
		path := os.join_path(directory, name)
		if os.is_dir(path) {
			if name.starts_with('.') || name in ['v-out', 'thirdparty', 'build_assets', 'reference_probes'] { continue
			 }
			collect_test_files(root, path, mut result)!
		} else if name.ends_with('_test.v') {
			// Forward slashes on every host, for filters and known failures.
			result << path[root.len + 1..].replace('\\', '/')
		}
	}
}

pub fn (d Driver) test_files(vt_only bool) ![]string {
	mut files := []string{}
	collect_test_files(d.cfg.root, d.cfg.root, mut files)!
	if vt_only {
		// GhosttyZig.vt and vt_c expose the terminal and input dependency tree.
		files = files.filter(fn (file string) bool {
			parts := file.split('/')
			top := if parts.len > 1 && parts[0] == 'modules' { parts[1] } else { parts[0] }
			return top in ['terminal', 'terminal_c', 'input', 'unicode',
				'osc', 'tmux', 'bitmap_allocator', 'page_allocator', 'lib_allocator', 'lib_abi',
				'segmented_list', 'fastmem', 'simd', 'base64', 'buildcfg']
		})
	}
	files = files.filter(!(it.contains('_darwin_test.v') && !d.cfg.target.darwin())
		&& !(it.contains('_linux_test.v') && d.cfg.target.os != 'linux')
		&& !(it.contains('_windows_test.v') && d.cfg.target.os != 'windows')
		&& !(it.contains('_nix_test.v') && d.cfg.target.os == 'windows'))
	files.sort()
	// WITTY_TEST_ONLY=zigimg/,cli/list_themes_test.v selects files by path prefix.
	only := os.getenv('WITTY_TEST_ONLY').split(',').map(it.trim_space()).filter(it.len > 0)
	if only.len > 0 {
		files = files.filter(fn [only] (file string) bool {
			return only.any(file.starts_with(it)
				|| (file.starts_with('modules/') && file[8..].starts_with(it)))
		})
	}
	if d.cfg.test_filters.len > 0 {
		mut matching := []string{}
		for file in files {
			source := os.read_file(os.join_path(d.cfg.root, file))!
			for line in source.split_into_lines() {
				if !line.starts_with('fn test_') { continue
				 }
				name := line.all_before('(').all_after('fn ')
				if d.cfg.test_filters.any(name.contains(it)) {
					matching << file
					break
				}
			}
		}
		files = matching.clone()
	}
	return files
}

fn valgrind_arguments(executable string) []string {
	return ['valgrind', '--leak-check=full', '--num-callers=50',
		'--gen-suppressions=all',
		executable]
}

pub fn partition_test_files(files []string) ([]string, []string) {
	mut normal := []string{}
	mut serial_scale := []string{}
	for file in files {
		if file.ends_with('_scale_test.v') {
			serial_scale << file
		} else {
			normal << file
		}
	}
	return normal, serial_scale
}

// build.zig's test artifact uses baseline CPU, Debug, frame pointers and
// unwind tables independently of the production optimization/strip settings.
// V has one executable per _test.v compilation unit; each is compiled first,
// then executed (or installed), preserving failure and filter propagation.
pub fn (d Driver) run_tests(vt_only bool, valgrind bool, install_only bool) ! {
	tests := Driver{
		cfg: Config{
			...d.cfg
			mode:   .debug
			strip:  false
			pie:    false
			target: Target{
				...d.cfg.target
				cpu: ''
			}
		}
	}
	mut deps := tests.build_native_dependencies(vt_only)!
	if vt_only {
		// V retains generic regex destructors in test compilation units even
		// when terminal features are disabled. This supplies their native ABI;
		// the actual VT library's lazy export build has no Oniguruma dependency.
		deps.archives << tests.build_oniguruma(NativeCompileOptions{
			compiler:  os.getenv_opt('CC') or { 'clang' }
			arguments: tests.cfg.sdk_arguments()!
		})!
	}
	files := tests.test_files(vt_only)!
	// The native updater tests construct the pinned framework's real objects.
	// Other test selections do not need to download or load Sparkle.
	if files.contains('modules/witty_macos/updater_darwin_test.v') {
		os.setenv('WITTY_SPARKLE_TEST_FRAMEWORK', tests.build_sparkle()!, true)
	}
	normal, serial_scale := partition_test_files(files)
	known := d.known_test_failures()!
	// Every file is compiled and run; failures are reported together at the end.
	mut failed := []string{}
	mut xfailed := []string{}
	mut xpassed := []string{}
	mut completed := 0
	if normal.len > 0 {
		jobs := test_jobs(normal.len)
		work := chan string{cap: normal.len}
		for file in normal {
			work <- file
		}
		work.close()
		outcomes := chan TestOutcome{cap: normal.len}
		mut workers := []thread{}
		for _ in 0 .. jobs {
			workers << spawn d.test_worker(tests, deps, vt_only, valgrind, install_only, work, outcomes)
		}
		for _ in 0 .. normal.len {
			outcome := <-outcomes
			completed++
			record_test_outcome(outcome, completed, files.len, known, mut failed, mut xfailed, mut xpassed)
		}
		workers.wait()
	}
	for file in serial_scale {
		outcome := d.execute_single_test(tests, deps, file, vt_only, valgrind, install_only)
		completed++
		record_test_outcome(outcome, completed, files.len, known, mut failed, mut xfailed, mut xpassed)
	}
	if xfailed.len > 0 {
		xfailed.sort()
		println('${xfailed.len} known failures (build_support/known_test_failures.txt):\n  ${xfailed.join('\n  ')}')
	}
	if xpassed.len > 0 {
		xpassed.sort()
		println('known failures that now pass; remove them from build_support/known_test_failures.txt:\n  ${xpassed.join('\n  ')}')
	}
	if failed.len > 0 {
		failed.sort()
		return error('${failed.len} of ${files.len} test files failed:\n  ${failed.join('\n  ')}')
	}
	println('all ${files.len - xfailed.len} test files passed')
}

// known_test_failures reads build_support/known_test_failures.txt: one test
// path per line, optionally followed by platforms (linux,macos,windows) the
// failure is limited to, then a `#` reason.
fn (d Driver) known_test_failures() !map[string]bool {
	mut known := map[string]bool{}
	path := os.join_path(d.cfg.root, 'build_support', 'known_test_failures.txt')
	if !os.exists(path) { return known }
	for raw in os.read_lines(path)! {
		line := raw.all_before('#').trim_space()
		if line.len == 0 { continue }
		fields := line.fields()
		if fields.len > 1 && d.cfg.target.os !in fields[1].split(',') { continue }
		known[fields[0]] = true
	}
	return known
}

struct TestOutcome {
	file    string
	error   string
	skipped bool
	seconds f64
}

// WITTY_TEST_JOBS (or VJOBS) bounds concurrent test compilations; each one
// is a full V and C compile, so the default is the CPU count.
fn test_jobs(files int) int {
	mut jobs := (os.getenv_opt('WITTY_TEST_JOBS') or { os.getenv('VJOBS') }).int()
	if jobs <= 0 {
		jobs = runtime.nr_cpus()
	}
	return if jobs > files { if files > 0 { files } else { 1 } } else { jobs }
}

fn record_test_outcome(outcome TestOutcome, index int, total int, known map[string]bool, mut failed []string, mut xfailed []string, mut xpassed []string) {
	expected := outcome.file in known
	status := if outcome.skipped {
		'skip'
	} else if outcome.error == '' {
		if expected { 'xpass' } else { 'ok' }
	} else {
		if expected { 'xfail' } else { 'FAIL' }
	}
	println('[${index}/${total}] ${status} ${outcome.file} (${outcome.seconds:.1f}s)')
	if outcome.error != '' {
		println(outcome.error)
		if expected {
			xfailed << outcome.file
		} else {
			failed << outcome.file
		}
	} else if expected && !outcome.skipped {
		xpassed << outcome.file
	}
}

fn (d Driver) execute_single_test(tests Driver, deps NativeDeps, file string, vt_only bool, valgrind bool, install_only bool) TestOutcome {
	started := time.now()
	mut message := ''
	mut skipped := false
	d.run_test_file(tests, deps, file, vt_only, valgrind, install_only) or {
		message = err.msg()
		// Every test_ function in the file is gated to another platform.
		skipped = message.contains('should have *at least* one `test_` function')
	}
	return TestOutcome{
		file:    file
		error:   if skipped { '' } else { message }
		skipped: skipped
		seconds: time.since(started).seconds()
	}
}

fn (d Driver) test_worker(tests Driver, deps NativeDeps, vt_only bool, valgrind bool, install_only bool, work chan string, outcomes chan TestOutcome) {
	for {
		file := <-work or { break }
		outcomes <- d.execute_single_test(tests, deps, file, vt_only, valgrind, install_only)
	}
}

fn (d Driver) run_test_file(tests Driver, deps NativeDeps, file string, vt_only bool, valgrind bool, install_only bool) ! {
	mut args := tests.v_arguments(.exe, deps)!
	args << tests.gcc_pgo_v_flags('witty-tests')
	if tests.cfg.target.os == 'macos' {
		// Test executables link Breakpad too; see macos_bundled_gc_options.
		args << macos_bundled_gc_options
	} else if tests.cfg.target.os == 'windows' {
		// Same runtime linkage as the app (build_executable): native archives
		// use winpthread's TLS functions. libgcc_eh's emulated TLS, linked after
		// winpthread, needs its key functions too; a test that references none
		// of them itself (harfbuzz_test) would otherwise leave them unresolved.
		args << ['-ldflags', '-static', '-ldflags',
			'-Wl,-u,pthread_key_create,-u,pthread_getspecific,-u,pthread_setspecific,-u,pthread_once',
			'-ldflags', '-lwinpthread']
	}
	if vt_only { args << ['-d', 'no_oniguruma', '-d', 'no_i18n', '-d', 'no_sentry'] }
	if d.cfg.test_filters.len > 0 {
		args << ['-run-only', d.cfg.test_filters.map('*' + it + '*').join(',')]
	}
	executable := d.cache_path('tests', file.replace('/', '_').all_before_last('.v'))
	os.mkdir_all(os.dir(executable))!
	args << ['-skip-running', '-o', executable, os.join_path(d.cfg.root, file)]
	checked_process(d.cfg.root, args)!
	if d.cfg.emit_test_exe {
		d.install_file(executable, 'bin/witty-tests/' + os.base(executable))!
	}
	if install_only { return }
	command := if valgrind { valgrind_arguments(executable) } else { [executable] }
	run_test_process(d.cfg.root, command, test_timeout_seconds())!
	// Debug test executables are large (hundreds of files); keep only failures.
	if !d.cfg.emit_test_exe {
		$if windows {
			os.rm(executable + '.exe') or {}
		} $else {
			os.rm(executable) or {}
		}
		os.rmdir_all(executable + '.dSYM') or {}
	}
}

pub fn (d Driver) run_executable(valgrind bool) ! {
	if d.cfg.app_runtime == 'none' {
		// build.zig does not attach a runnable artifact for these configurations.
		return
	}
	selected := if valgrind {
		Driver{
			cfg: Config{
				...d.cfg
				target: Target{
					...d.cfg.target
					cpu: ''
				}
			}
		}
	} else {
		d
	}
	deps := selected.build_native_dependencies(false)!
	executable := selected.build_executable(deps)!
	mut args := if valgrind { valgrind_arguments(executable) } else { [executable] }
	args << d.cfg.run_args
	if valgrind {
		run_foreground(d.cfg.root, args, map[string]string{})!
	} else {
		// The ordinary run artifact uses the installed resources directory.
		resources_dir := os.join_path(d.cfg.prefix, 'share', 'witty')
		run_foreground(d.cfg.root, args, {
			'WITTY_RESOURCES_DIR':   resources_dir
			'GHOSTTY_RESOURCES_DIR': resources_dir
		})!
	}
}

// WITTY_TEST_TIMEOUT (seconds, default 1800) bounds each test executable, so a
// hung test fails with its output instead of stalling the whole run.
fn test_timeout_seconds() int {
	value := os.getenv('WITTY_TEST_TIMEOUT').int()
	return if value > 0 { value } else { 1800 }
}

fn run_test_process(root string, args []string, timeout_seconds int) ! {
	exe := resolve_executable(args[0])!
	trace_command(args)
	mut process := os.new_process(exe)
	process.set_args(args[1..])
	process.set_work_folder(root)
	process.set_redirect_stdio()
	process.run()
	errors := spawn process.stderr_slurp()
	output := spawn process.stdout_slurp()
	deadline := time.now().add_seconds(timeout_seconds)
	mut timed_out := false
	for process.is_alive() {
		if time.now() > deadline {
			timed_out = true
			process.signal_kill()
			break
		}
		time.sleep(100 * time.millisecond)
	}
	process.wait()
	code := process.code
	text := output.wait() + errors.wait()
	process.close()
	if timed_out {
		return error('${args[0]} timed out after ${timeout_seconds}s: ${text}')
	}
	if code != 0 {
		return error('${args[0]} failed (${code}): ${text}')
	}
}
