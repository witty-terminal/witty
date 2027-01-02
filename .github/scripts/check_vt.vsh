#!/usr/bin/env -S v run

import flag
import time

@[noreturn]
fn fail(msg string) {
	eprintln('check_vt.vsh: ${msg}')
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

fn copy_tree(src string, dst string) ! {
	if is_link(src) {
		target := readlink(src)!
		if exists(dst) || is_link(dst) {
			rm(dst)!
		}
		symlink(target, dst)!
		return
	}
	if is_dir(src) {
		mkdir_all(dst)!
		entries := ls(src)!
		for entry in entries {
			copy_tree(join_path(src, entry), join_path(dst, entry))!
		}
		return
	}
	mkdir_all(dir(dst))!
	cp(src, dst)!
}

fn run_checked(argv []string, env_overrides map[string]string, stdin_null bool) !string {
	if argv.len == 0 {
		return error('empty command')
	}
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
	if stdin_null {
		$if !windows {
			p.set_stdin_path('/dev/null')
		}
	}
	p.set_redirect_stdio()
	p.run()
	err_reader := spawn p.stderr_slurp()
	out_text := p.stdout_slurp()
	err_text := err_reader.wait()
	p.wait()
	code := p.code
	p.close()
	if code != 0 {
		mut detail := out_text
		if err_text.len > 0 {
			if detail.len > 0 && !detail.ends_with('\n') {
				detail += '\n'
			}
			detail += err_text
		}
		return error('${argv.join(' ')} failed with exit code ${code}:\n${detail.trim_space()}')
	}
	return out_text
}

fn main() {
	mut fp := flag.new_flag_parser(args)
	fp.application('check_vt.vsh')
	fp.description('Verify relocated libwitty-vt SDK headers, pkg-config metadata, linking, and examples.')
	fp.usage_example('<prefix>')
	fp.skip_executable()
	fp.limit_free_args_to_exactly(1) or {
		eprintln(fp.usage())
		fail(err.msg())
	}
	positional := fp.finalize() or {
		eprintln(fp.usage())
		fail(err.msg())
	}
	prefix := positional[0]

	sdk := join_path(temp_dir(), 'witty-vt-sdk-${getpid()}-${time.now().unix_nano()}')
	mkdir_all(join_path(sdk, 'share')) or { fail('failed to create temp sdk dir: ${err}') }
	defer {
		rmdir_all(sdk) or {}
	}

	copy_tree(join_path(prefix, 'include'), join_path(sdk, 'include')) or {
		fail('failed to copy include: ${err}')
	}
	copy_tree(join_path(prefix, 'lib'), join_path(sdk, 'lib')) or {
		fail('failed to copy lib: ${err}')
	}
	copy_tree(join_path(prefix, 'share', 'pkgconfig'), join_path(sdk, 'share', 'pkgconfig')) or {
		fail('failed to copy pkgconfig: ${err}')
	}

	pkg_config_path := join_path(sdk, 'share', 'pkgconfig')
	setenv('PKG_CONFIG_PATH', pkg_config_path, true)

	pc_file := join_path(pkg_config_path, 'libwitty-vt.pc')
	pc_text := read_file(pc_file) or { fail('failed to read ${pc_file}: ${err}') }
	expected_prefix_line := 'prefix=\x24{pcfiledir}/../..'
	mut found_prefix_line := false
	for raw_line in pc_text.split_into_lines() {
		if raw_line.trim_right('\r') == expected_prefix_line {
			println(expected_prefix_line)
			found_prefix_line = true
			break
		}
	}
	if !found_prefix_line {
		fail('${pc_file} is missing exact line: ${expected_prefix_line}')
	}

	$if windows {
		// LLVM MinGW on ARM64, GCC on x64. Both link directly to the DLL.
		cc := getenv_opt('V_BOOTSTRAP_CC') or { '' }
		compiler := if cc != '' { cc } else { 'gcc' }
		paste_exe := join_path(sdk, 'lib', 'paste.exe')
		run_checked([
			compiler,
			'-I${join_path(sdk, 'include')}',
			'modules/build_support/reference_probes/vt_examples/c-vt-paste.c',
			join_path(sdk, 'lib', 'libwitty-vt.dll'),
			'-o',
			paste_exe,
		], map[string]string{}, false) or { fail(err.msg()) }
		out := run_checked([paste_exe], map[string]string{}, false) or { fail(err.msg()) }
		if out.len > 0 {
			print(out)
		}
		return
	}

	pc_prefix_raw := run_checked(['pkg-config', '--variable=prefix', 'libwitty-vt'], map[string]string{},
		false) or { fail(err.msg()) }
	pc_prefix := real_path(pc_prefix_raw.trim_space())
	sdk_real := real_path(sdk)
	if pc_prefix != sdk_real {
		fail('relocated pkg-config prefix mismatch: got ${pc_prefix}, expected ${sdk_real}')
	}

	flags_raw := run_checked(['pkg-config', '--cflags', '--libs', 'libwitty-vt'], map[string]string{},
		false) or { fail(err.msg()) }
	pkg_args := flags_raw.fields()

	mut sources := glob('modules/build_support/reference_probes/vt_examples/*.c') or {
		fail('failed to glob vt_examples: ${err}')
	}
	sources.sort()
	if sources.len == 0 {
		fail('no VT example C sources found under modules/build_support/reference_probes/vt_examples/')
	}

	example_bin := join_path(sdk, 'example')
	lib_dir := join_path(sdk, 'lib')
	for source in sources {
		mut cc_argv := ['cc', source]
		cc_argv << pkg_args
		cc_argv << ['-Wl,-rpath,${lib_dir}', '-o', example_bin]
		run_checked(cc_argv, map[string]string{}, false) or { fail(err.msg()) }
		out := run_checked([example_bin], {
			'LD_BIND_NOW': '1'
		}, true) or { fail(err.msg()) }
		if out.len > 0 {
			print(out)
		}
	}

	dlopen_src := join_path(sdk, 'dlopen_probe.c')
	dlopen_bin := join_path(sdk, 'dlopen_probe')
	dlopen_lib := $if macos {
		join_path(lib_dir, 'libwitty-vt.dylib')
	} $else {
		join_path(lib_dir, 'libwitty-vt.so')
	}
	probe_code := '#include <assert.h>\n#include <dlfcn.h>\n#include <string.h>\n#include <witty/witty.h>\n' +
		'int main(int argc, char **argv) {\n' +
		'  void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);\n' +
		'  assert(h != NULL);\n' +
		'  uint32_t (*abi_fn)(void) = (uint32_t (*)(void))dlsym(h, "witty_vt_abi_version");\n' +
		'  assert(abi_fn && abi_fn() == WITTY_VT_ABI_VERSION);\n' +
		'  WittyResult (*sgr_new_fn)(const WittyAllocator *, WittySgrParser *) = dlsym(h, "ghostty_sgr_new");\n' +
		'  void (*sgr_free_fn)(WittySgrParser) = dlsym(h, "ghostty_sgr_free");\n' +
		'  WittyResult (*sgr_set_fn)(WittySgrParser, const uint16_t *, const char *, size_t) = dlsym(h, "ghostty_sgr_set_params");\n' +
		'  bool (*sgr_next_fn)(WittySgrParser, WittySgrAttribute *) = dlsym(h, "ghostty_sgr_next");\n' +
		'  WittySgrParser p = NULL;\n' +
		'  assert(sgr_new_fn(NULL, &p) == WITTY_SUCCESS);\n' +
		'  uint16_t c31 = 31;\n' +
		'  assert(sgr_set_fn(p, &c31, NULL, 1) == WITTY_SUCCESS);\n' +
		'  WittySgrAttribute attr;\n' +
		'  assert(sgr_next_fn(p, &attr));\n' +
		'  assert(attr.tag == 25 && attr.value.fg_8 == 1);\n' +
		'  sgr_free_fn(p);\n' +
		'  WittyResult (*t_new)(const WittyAllocator *, const WittyTerminalOptions *, WittyTerminal *) = dlsym(h, "witty_vt_terminal_new");\n' +
		'  void (*t_free)(WittyTerminal) = dlsym(h, "witty_vt_terminal_free");\n' +
		'  WittyResult (*t_feed)(WittyTerminal, const uint8_t *, size_t) = dlsym(h, "witty_vt_terminal_feed");\n' +
		'  WittyResult (*t_dirty)(WittyTerminal, bool *, size_t) = dlsym(h, "witty_vt_terminal_dirty_rows");\n' +
		'  WittyResult (*t_drain)(WittyTerminal, uint8_t *, size_t, size_t *) = dlsym(h, "witty_vt_terminal_drain_replies");\n' +
		'  WittyTerminal t = NULL;\n' +
		'  WittyTerminalOptions opts = { .cols = 20, .rows = 4 };\n' +
		'  assert(t_new(NULL, &opts, &t) == WITTY_SUCCESS);\n' +
		'  const char *seq = "hi\\x1b[6n";\n' +
		'  assert(t_feed(t, (const uint8_t *)seq, strlen(seq)) == WITTY_SUCCESS);\n' +
		'  bool flags[4] = {0};\n' +
		'  assert(t_dirty(t, flags, 4) == WITTY_SUCCESS && flags[0]);\n' +
		'  uint8_t rep[32]; size_t rlen = 0;\n' +
		'  assert(t_drain(t, rep, sizeof(rep), &rlen) == WITTY_SUCCESS && rlen == 6);\n' +
		'  t_free(t);\n' +
		'  dlclose(h);\n' +
		'  return 0;\n' +
		'}\n'
	write_file(dlopen_src, probe_code) or { fail('failed to write dlopen probe: ${err}') }
	run_checked(['cc', '-I${join_path(sdk, 'include')}', dlopen_src, '-ldl', '-o', dlopen_bin],
		map[string]string{}, false) or { fail(err.msg()) }
	run_checked([dlopen_bin, dlopen_lib], map[string]string{}, true) or { fail(err.msg()) }
}
