#!/usr/bin/env -S v run

// Witty root build task runner (pure V, no dependency on modules/docgen).
// Usage: ./make.vsh [--tasks] [--prefix PATH] [target]

import flag

const tasks_list = [
	'install',
	'debug',
	'release',
	'test',
	'test-lib-vt',
	'check',
	'check-vt-invariance',
	'bench',
	'pgo',
	'pgo-gcc',
	'pgo-bench',
	'fastc',
	'vinix',
	'check-vinix',
	'patch-v',
	'clean',
	'doctor',
	'fmt',
	'fmt-check',
	'vet',
	'help',
]

fn repo_root() string {
	d := dir(real_path(@FILE))
	if is_dir(join_path(d, 'modules')) && is_dir(join_path(d, 'cmd')) {
		return d
	}
	return getwd()
}

fn resolve_v() !string {
	for key in ['V', 'VEXE'] {
		val := getenv_opt(key) or { '' }
		if val == '' {
			continue
		}
		if is_file(val) {
			return real_path(val)
		}
		if found := find_abs_path_of_executable(val) {
			return found
		}
	}
	return find_abs_path_of_executable('v') or { error('V compiler not found in PATH') }
}

fn env_or(key string, fallback string) string {
	val := getenv_opt(key) or { '' }
	return if val != '' { val } else { fallback }
}

fn norm_path(p string) string {
	$if windows {
		return p.replace('\\', '/')
	}
	return p
}

fn run_argv(cwd string, argv []string, env_overrides map[string]string) int {
	exe := find_abs_path_of_executable(argv[0]) or { argv[0] }
	mut p := new_process(exe)
	if argv.len > 1 {
		p.set_args(argv[1..])
	}
	p.set_work_folder(cwd)
	if env_overrides.len > 0 {
		mut env := environ()
		for k, v in env_overrides {
			env[k] = v
		}
		p.set_environment(env)
	}
	p.run()
	p.wait()
	code := p.code
	p.close()
	return code
}

fn run_capture(cwd string, argv []string) (int, string) {
	exe := find_abs_path_of_executable(argv[0]) or { argv[0] }
	mut p := new_process(exe)
	if argv.len > 1 {
		p.set_args(argv[1..])
	}
	p.set_work_folder(cwd)
	p.set_redirect_stdio()
	p.run()
	out := p.stdout_slurp()
	err_out := p.stderr_slurp()
	p.wait()
	code := p.code
	p.close()
	return code, out + err_out
}

fn run_or_exit(cwd string, argv []string, env_overrides map[string]string) {
	code := run_argv(cwd, argv, env_overrides)
	if code != 0 {
		exit(code)
	}
}

fn build_tool_path(root string) string {
	name := $if windows { 'witty-build.exe' } $else { 'witty-build' }
	return join_path(root, '.witty-build', 'host', name)
}

fn newest_input_mtime(root string, v_bin string) i64 {
	mut newest := i64(0)
	for path in [join_path(root, 'make.vsh'), join_path(root, 'Makefile'), v_bin] {
		if is_file(path) {
			st := stat(path) or { continue }
			if st.mtime > newest {
				newest = st.mtime
			}
		}
	}
	for dir_rel, ext in {
		'build_assets/native':   '.json'
		'tools/build':           '.v'
		'modules/build_support': '.v'
		'modules/buildcfg':      '.v'
	} {
		dir_path := join_path(root, dir_rel)
		if !is_dir(dir_path) {
			continue
		}
		entries := ls(dir_path) or { continue }
		for entry in entries {
			if !entry.ends_with(ext) {
				continue
			}
			full := join_path(dir_path, entry)
			st := stat(full) or { continue }
			if st.mtime > newest {
				newest = st.mtime
			}
		}
	}
	return newest
}

fn ensure_build_tool(root string, v_bin string) string {
	tool := build_tool_path(root)
	mut need_build := !is_file(tool)
	if !need_build {
		if st := stat(tool) {
			if newest_input_mtime(root, v_bin) > st.mtime {
				need_build = true
			}
		} else {
			need_build = true
		}
	}
	if !need_build {
		return tool
	}
	mkdir_all(dir(tool)) or {
		eprintln('make.vsh: failed to create ${dir(tool)}: ${err}')
		exit(1)
	}
	mod_root := norm_path(root)
	vflags := env_or('VFLAGS', '-cc clang')
	argv := [
		v_bin,
		'-b',
		'c',
		'-path',
		'${mod_root}/modules|@vlib|@vmodules',
		'-o',
		tool,
		join_path(root, 'tools', 'build'),
	]
	run_or_exit(root, argv, {
		'VFLAGS': vflags
	})
	return tool
}

fn print_help(prefix string, vinix_target string) {
	println('Witty make.vsh targets:')
	println('  install              Build and install Witty into PREFIX (default: ${prefix})')
	println('  debug                Build and install a Debug build')
	println('  release              Build and install a stripped ReleaseFast C-backend build')
	println('  test                 Run the test suite (optional: TEST_FILTER=name)')
	println('  test-lib-vt          Run the VT library test suite')
	println('  check                Run V type checking against cmd/witty')
	println('  check-vt-invariance  Verify VT parser invariance across SIMD and -d no_simd')
	println('  bench                Build benchmark tools (pass BENCH_ARGS=... to run)')
	println('  pgo                  Two-pass LTO + PGO release build (WITTY_PGO_CC=clang|gcc)')
	println('  pgo-gcc              Two-pass GCC -O3 + -flto=auto + PGO release build')
	println('  pgo-bench            Two-pass LTO + PGO build of benchmark tools')
	println('  fastc                Fast incremental native macOS debug build')
	println('  vinix                Build and install for Vinix (${vinix_target})')
	println('  check-vinix          Verify Vinix build configuration')
	println('  patch-v              Compatibility target (no V patches required)')
	println('  clean                Remove .witty-build, v-out, and generated tool C files')
	println('  doctor               Check V, C/C++ toolchain, pkg-config, OpenGL/Metal, and VERSION sync')
	println('  fmt                  Format make.vsh and cmd/ V sources')
	println('  fmt-check            Verify formatting of make.vsh and cmd/ V sources')
	println('  vet                  Vet make.vsh and cmd/ V sources')
	println('  help                 Print this help message (or pass --tasks)')
}

fn run_doctor(root string, v_bin string, v_err string) int {
	mut status := 0
	println('== Witty Toolchain Doctor ==')
	if v_err == '' {
		rc, out := run_capture(root, [v_bin, 'version'])
		if rc == 0 {
			println('[ok] V compiler: ${out.trim_space()} (${v_bin})')
		} else {
			println('[FAIL] V compiler not usable: ${v_bin}')
			status = 1
		}
	} else {
		println('[FAIL] V compiler not found: ${v_err}')
		status = 1
	}

	mut cc_found := false
	for tool in ['clang', 'clang++', 'gcc', 'g++'] {
		if path := find_abs_path_of_executable(tool) {
			_, out := run_capture(root, [path, '--version'])
			first := out.split_into_lines()[0] or { 'present' }
			println('[ok] ${tool}: ${first.trim_space()}')
			cc_found = true
		} else {
			println('[info] ${tool}: not found')
		}
	}
	if !cc_found {
		println('[FAIL] No C/C++ compiler (clang/gcc) found')
		status = 1
	}

	if pkg_cfg := find_abs_path_of_executable('pkg-config') {
		_, ver := run_capture(root, [pkg_cfg, '--version'])
		println('[ok] pkg-config: ${ver.trim_space()}')
		for pkg in ['freetype2', 'harfbuzz', 'fontconfig', 'libpng', 'zlib', 'oniguruma'] {
			rc, _ := run_capture(root, [pkg_cfg, '--exists', pkg])
			if rc == 0 {
				_, pver := run_capture(root, [pkg_cfg, '--modversion', pkg])
				pv := if pver.trim_space() != '' { pver.trim_space() } else { 'present' }
				println('[ok] pkg-config ${pkg}: ${pv}')
			} else {
				println('[info] pkg-config ${pkg}: missing (bundled fallback)')
			}
		}
	} else {
		println('[WARN] pkg-config not found')
	}

	$if macos {
		rc_m, out_m := run_capture(root, ['xcrun', '-f', 'metal'])
		if rc_m == 0 && out_m.trim_space() != '' {
			println('[ok] Metal toolchain: ${out_m.trim_space()}')
		} else {
			println('[FAIL] Metal toolchain (xcrun -f metal) unavailable')
			status = 1
		}
		rc_s, out_s := run_capture(root, ['xcrun', '--sdk', 'macosx', '--show-sdk-path'])
		if rc_s == 0 && out_s.trim_space() != '' {
			println('[ok] macOS SDK: ${out_s.trim_space()}')
		} else {
			println('[FAIL] macOS SDK unavailable')
			status = 1
		}
	} $else $if linux {
		mut gl_ok := false
		if pkg_cfg := find_abs_path_of_executable('pkg-config') {
			rc_gl, _ := run_capture(root, [pkg_cfg, '--exists', 'gl'])
			if rc_gl == 0 {
				_, gver := run_capture(root, [pkg_cfg, '--modversion', 'gl'])
				gv := if gver.trim_space() != '' { gver.trim_space() } else { 'present' }
				println('[ok] OpenGL pkg-config (gl): ${gv}')
				gl_ok = true
			}
			rc_egl, _ := run_capture(root, [pkg_cfg, '--exists', 'egl'])
			if rc_egl == 0 {
				_, ever := run_capture(root, [pkg_cfg, '--modversion', 'egl'])
				ev := if ever.trim_space() != '' { ever.trim_space() } else { 'present' }
				println('[ok] EGL pkg-config (egl): ${ev}')
			}
		}
		if !gl_ok && (is_file('/usr/include/GL/gl.h') || is_file('/usr/include/GL/glcorearb.h')) {
			println('[ok] OpenGL headers found in /usr/include/GL')
			gl_ok = true
		}
		if !gl_ok {
			println('[WARN] OpenGL development package (gl) not detected')
		}
	}

	version_path := join_path(root, 'VERSION')
	vmod_path := join_path(root, 'v.mod')
	if !is_file(version_path) {
		println('[FAIL] VERSION file missing at repo root')
		status = 1
	} else if !is_file(vmod_path) {
		println('[FAIL] v.mod missing at repo root')
		status = 1
	} else {
		ver_file := (read_file(version_path) or { '' }).trim_space()
		mut vmod_ver := ''
		vmod_text := read_file(vmod_path) or { '' }
		for line in vmod_text.split_into_lines() {
			trimmed := line.trim_space()
			if trimmed.starts_with('version:') {
				rhs := trimmed.all_after('version:').trim_space()
				if rhs.len >= 2 && ((rhs[0] == `'` && rhs.ends_with("'"))
					|| (rhs[0] == `"` && rhs.ends_with('"'))) {
					vmod_ver = rhs[1..rhs.len - 1]
					break
				}
			}
		}
		if ver_file == '' || ver_file != vmod_ver {
			println('[FAIL] Version mismatch: VERSION=${ver_file} vs v.mod=${vmod_ver}')
			status = 1
		} else {
			println('[ok] Version sync: VERSION=${ver_file} == v.mod=${vmod_ver}')
		}
	}

	if v_err == '' {
		mod_root := norm_path(root)
		marker := join_path(root, '.witty-build', 'ui-modules', 'ui', '.witty-ui')
		ui_path := if is_file(marker) { '|${mod_root}/.witty-build/ui-modules' } else { '' }
		check_rc, check_out := run_capture(root, [
			v_bin,
			'-b',
			'c',
			'-path',
			'${mod_root}/modules${ui_path}|@vlib|@vmodules',
			'-d',
			'managed_native',
			'-d',
			'app_runtime_ui',
			'-d',
			'ui_custom_rendering',
			'-check',
			'cmd/witty',
		])
		if check_rc == 0 {
			println('[ok] Upstream V -check cmd/witty: passed')
		} else {
			mut err_count := 0
			for line in check_out.split_into_lines() {
				if line.contains('error:') {
					err_count++
				}
			}
			println('[WARN] Upstream V -check cmd/witty: failed (${err_count} error lines; see make.vsh check)')
		}
	}
	return status
}

fn cmd_source_paths(root string) []string {
	return [
		join_path(root, 'make.vsh'),
		join_path(root, 'cmd', 'witty'),
		join_path(root, 'cmd', 'libwitty_vt'),
		join_path(root, 'cmd', 'witty_wasm'),
	]
}

fn run_clean(root string) {
	for rel in ['.witty-build', 'v-out'] {
		p := join_path(root, rel)
		if is_dir(p) {
			rmdir_all(p) or {
				eprintln('make.vsh: failed to remove ${p}: ${err}')
				exit(1)
			}
		}
	}
	tools_dir := join_path(root, 'tools')
	if is_dir(tools_dir) {
		entries := ls(tools_dir) or { []string{} }
		for entry in entries {
			sub := join_path(tools_dir, entry)
			if !is_dir(sub) {
				continue
			}
			files := ls(sub) or { continue }
			for f in files {
				if f.ends_with('.c') {
					rm(join_path(sub, f)) or {}
				}
			}
		}
	}
}

fn main() {
	mut fp := flag.new_flag_parser(args)
	fp.application('make.vsh')
	fp.description('Witty repository build and verification task runner.')
	fp.usage_example('[--tasks] [--prefix PATH] [target]')
	fp.skip_executable()
	show_tasks := fp.bool('tasks', 0, false, 'List available targets.')
	prefix_flag := fp.string('prefix', 0, '', 'Install prefix (overrides PREFIX env).')
	remaining := fp.finalize() or {
		eprintln('make.vsh: ${err}')
		exit(1)
	}

	if show_tasks {
		for t in tasks_list {
			println(t)
		}
		return
	}

	root := repo_root()
	prefix := if prefix_flag != '' { prefix_flag } else { env_or('PREFIX', 'v-out') }
	vflags := env_or('VFLAGS', '-cc clang')
	pgo_cc := env_or('WITTY_PGO_CC', 'clang')
	vinix_target := env_or('VINIX_TARGET', 'aarch64-vinix')
	vinix_prefix := env_or('VINIX_PREFIX', 'v-out/${vinix_target}')
	target := if remaining.len > 0 { remaining[0] } else { 'install' }

	if target == 'help' {
		print_help(prefix, vinix_target)
		return
	}
	if target == 'clean' {
		run_clean(root)
		return
	}
	if target == 'patch-v' {
		run_or_exit(root, ['bash', '.github/scripts/patch-v.sh'], map[string]string{})
		return
	}

	mut v_err := ''
	v_bin := resolve_v() or {
		v_err = err.msg()
		''
	}

	if target == 'doctor' {
		exit(run_doctor(root, v_bin, v_err))
	}

	if v_err != '' {
		eprintln('make.vsh: ${v_err}')
		exit(1)
	}

	mod_root := norm_path(root)

	match target {
		'install' {
			tool := ensure_build_tool(root, v_bin)
			run_or_exit(root, [tool, 'install', '--prefix', prefix], {
				'VEXE':   v_bin
				'VFLAGS': vflags
			})
		}
		'debug' {
			tool := ensure_build_tool(root, v_bin)
			run_or_exit(root, [tool, 'install', '-Doptimize=Debug', '--prefix', prefix], {
				'VEXE':   v_bin
				'VFLAGS': vflags
			})
		}
		'release' {
			tool := ensure_build_tool(root, v_bin)
			run_or_exit(root, [
				tool,
				'install',
				'-Doptimize=ReleaseFast',
				'-Dstrip=true',
				'--prefix',
				prefix,
			], {
				'WITTY_BACKEND': 'c'
				'VEXE':          v_bin
				'VFLAGS':        vflags
			})
		}
		'test' {
			tool := ensure_build_tool(root, v_bin)
			mut argv := [tool, 'test']
			tf := getenv_opt('TEST_FILTER') or { '' }
			if tf != '' {
				argv << '-Dtest-filter=${tf}'
			}
			run_or_exit(root, argv, {
				'VEXE':   v_bin
				'VFLAGS': vflags
			})
		}
		'test-lib-vt' {
			tool := ensure_build_tool(root, v_bin)
			run_or_exit(root, [tool, 'test-lib-vt'], {
				'VEXE':   v_bin
				'VFLAGS': vflags
			})
		}
		'check-vt-invariance' {
			tool := ensure_build_tool(root, v_bin)
			snap := join_path(temp_dir(), 'witty_vt_snap_${getpid()}.txt')
			defer {
				rm(snap) or {}
			}
			run_or_exit(root, [tool, 'test'], {
				'WITTY_VT_SNAPSHOT_FILE': 'write:${snap}'
				'WITTY_TEST_ONLY':        'terminal/stream_chunk_invariance_test.v'
				'VEXE':                   v_bin
				'VFLAGS':                 vflags
			})
			run_or_exit(root, [tool, 'test'], {
				'WITTY_VT_SNAPSHOT_FILE': 'verify:${snap}'
				'WITTY_TEST_ONLY':        'terminal/stream_chunk_invariance_test.v'
				'VEXE':                   v_bin
				'VFLAGS':                 '${vflags} -d no_simd'
			})
		}
		'check' {
			run_or_exit(root, [v_bin, 'run', '.github/scripts/install_ui.vsh'], map[string]string{})
			run_or_exit(root, [
				v_bin,
				'-b',
				'c',
				'-path',
				'${mod_root}/modules|${mod_root}/.witty-build/ui-modules|@vlib|@vmodules',
				'-d',
				'managed_native',
				'-d',
				'app_runtime_ui',
				'-d',
				'ui_custom_rendering',
				'-check',
				'cmd/witty',
			], {
				'VFLAGS': vflags
			})
		}
		'bench' {
			tool := ensure_build_tool(root, v_bin)
			run_or_exit(root, [
				tool,
				'install',
				'-Doptimize=ReleaseFast',
				'-Demit-bench',
				'-Demit-exe=false',
				'--prefix',
				prefix,
			], {
				'WITTY_BACKEND': 'c'
				'VEXE':          v_bin
				'VFLAGS':        vflags
			})
			bench_args := getenv_opt('BENCH_ARGS') or { '' }
			if bench_args != '' {
				mut argv := [join_path(prefix, 'bin', 'witty-bench')]
				argv << bench_args.fields()
				run_or_exit(root, argv, map[string]string{})
			} else {
				println('Built ${prefix}/bin/witty-bench and ${prefix}/bin/witty-gen. Pass BENCH_ARGS=... to execute.')
			}
		}
		'pgo' {
			tool := ensure_build_tool(root, v_bin)
			run_or_exit(root, [
				tool,
				'pgo',
				'-Doptimize=ReleaseFast',
				'-Dcc=${pgo_cc}',
				'--prefix',
				prefix,
			], {
				'WITTY_BACKEND': 'c'
				'WITTY_PGO_CC':  pgo_cc
				'VEXE':          v_bin
				'VFLAGS':        vflags
			})
		}
		'pgo-gcc' {
			tool := ensure_build_tool(root, v_bin)
			run_or_exit(root, [
				tool,
				'pgo',
				'-Doptimize=ReleaseFast',
				'-Dcc=gcc',
				'-Dlto=full',
				'--prefix',
				prefix,
			], {
				'WITTY_BACKEND': 'c'
				'WITTY_PGO_CC':  'gcc'
				'VEXE':          v_bin
				'VFLAGS':        vflags
			})
		}
		'pgo-bench' {
			tool := ensure_build_tool(root, v_bin)
			run_or_exit(root, [
				tool,
				'pgo',
				'-Doptimize=ReleaseFast',
				'-Dcc=${pgo_cc}',
				'-Demit-bench',
				'-Demit-exe=false',
				'--prefix',
				prefix,
			], {
				'WITTY_BACKEND': 'c'
				'WITTY_PGO_CC':  pgo_cc
				'VEXE':          v_bin
				'VFLAGS':        vflags
			})
			bench_args := getenv_opt('BENCH_ARGS') or { '' }
			if bench_args != '' {
				mut argv := [join_path(prefix, 'bin', 'witty-bench')]
				argv << bench_args.fields()
				run_or_exit(root, argv, map[string]string{})
			} else {
				println('Built PGO (${pgo_cc}) ${prefix}/bin/witty-bench and ${prefix}/bin/witty-gen. Pass BENCH_ARGS=... to execute.')
			}
		}
		'fastc' {
			tool := ensure_build_tool(root, v_bin)
			fastc := getenv_opt('FASTC') or { '' }
			run_or_exit(root, [tool, 'fastc'], {
				'VEXE':   v_bin
				'FASTC':  fastc
				'VFLAGS': vflags
			})
		}
		'vinix' {
			run_or_exit(root, [
				v_bin,
				'-b',
				'c',
				'-path',
				'${mod_root}/modules|@vlib|@vmodules',
				'run',
				'tools/build',
				'install',
				'-Dtarget=${vinix_target}',
				'--prefix',
				vinix_prefix,
			], {
				'VFLAGS': vflags
			})
		}
		'check-vinix' {
			run_or_exit(root, [
				v_bin,
				'-b',
				'c',
				'-path',
				'${mod_root}/modules|@vlib|@vmodules',
				'run',
				'tools/build',
				'check-vinix',
				'-Dtarget=${vinix_target}',
			], {
				'VFLAGS': vflags
			})
		}
		'fmt' {
			for p in cmd_source_paths(root) {
				run_or_exit(root, [v_bin, 'fmt', '-w', p], map[string]string{})
			}
		}
		'fmt-check' {
			for p in cmd_source_paths(root) {
				run_or_exit(root, [v_bin, 'fmt', '-verify', p], map[string]string{})
			}
		}
		'vet' {
			for p in cmd_source_paths(root) {
				run_or_exit(root, [v_bin, 'vet', p], map[string]string{})
			}
		}
		else {
			eprintln('make.vsh: unknown target: ${target}')
			print_help(prefix, vinix_target)
			exit(1)
		}
	}
}
