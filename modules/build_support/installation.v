module build_support

import os

pub fn (d Driver) install_benchmarks() ! {
	selected := Driver{cfg: Config{...d.cfg, mode: .release_fast}}
	deps := selected.build_native_dependencies(false)!
	for name, folder in {'witty-gen': 'tools/gen', 'witty-bench': 'tools/bench'} {
		output := d.cache_path('artifacts', name + if d.cfg.target.os == 'windows' { '.exe' } else { '' })
		mut command := selected.v_arguments(.exe, deps)!
		command << selected.gcc_pgo_v_flags(name)
		command << ['-o', output, os.join_path(d.cfg.root, folder)]
		checked_process(d.cfg.root, command)!
		if selected.cfg.strip {
			checked_process(d.cfg.root, [selected.cfg.target_tool('STRIP', 'strip'), output])!
		}
		d.install_file(output, 'bin/' + os.base(output))!
	}
}

// build.zig's default installation graph. Optional generators and test
// artifacts are independent of whether the runtime produces an app or library.
pub fn (d Driver) install() ! {
	if d.overlaps_vt_with_app() {
		// libwitty-vt compiles while the host generators, the native libraries, which
		// include its own, and the app build; it links after them.
		d.build_vt_overlapped(true, fn [d] () ! {
			// The generators reproduce pinned files, so the native libraries and the app
			// start with those; the generators, and then the resources and locales, which
			// need none of the compiled code, run alongside.
			generators := spawn d.generate_and_install_resources()
			mut batch := unsafe { &NativeBatch(native_batch) }
			batch.pinned_generated = true
			mut deps := d.build_native_dependencies(false) or {
				batch.pinned_generated = false
				return err
			}
			batch.pinned_generated = false
			mut executable := d.build_executable(deps)!
			generators.wait()!
			if !d.generated_files_are_pinned() {
				// Generators that produce other files: build against theirs, as a build
				// that waits for them does.
				deps.defines << ['generated_unicode_tables', 'generated_help_strings']
				executable = d.build_executable(deps)!
			}
			d.install_file(executable, 'bin/' + os.base(executable))!
			d.install_linux_client()!
			d.install_windows_console_shim()!
		})!
		d.install_docs()!
		if d.cfg.emit_webdata { d.install_webdata()! }
		return
	}
	d.build_vt()!
	if d.cfg.emit_bench { d.install_benchmarks()! }
	if d.cfg.emit_helpgen { d.install_help_generator()! }
	if d.cfg.emit_unicode_table_gen { d.install_unicode_generators()! }
	if d.cfg.emit_test_exe { d.run_tests(false, false, true)! }
	if d.cfg.app_runtime != 'none' {
		if d.cfg.emit_exe && !(d.cfg.target.os == 'macos' && d.cfg.emit_macos_app) {
			deps := d.build_native_dependencies(false)!
			executable := d.build_executable(deps)!
			d.install_file(executable, 'bin/' + os.base(executable))!
			d.install_linux_client()!
			d.install_windows_console_shim()!
			dylib_intl := os.join_path(d.native_dir(), 'libintl.dylib')
			if d.cfg.target.darwin() && os.is_file(dylib_intl) {
				d.install_file(dylib_intl, 'lib/libintl.dylib')!
			}
			d.install_resources()!
			d.install_locales()!
		}
	} else if !d.cfg.target.darwin() {
		deps := d.build_native_dependencies(false)!
		shared_library := d.build_library(deps, false)!
		d.install_file(shared_library, 'lib/libwitty.so')!
		static_ := d.build_library(deps, true)!
		d.install_file(static_, 'lib/libwitty.a')!
		d.install_file(os.join_path(d.cfg.root, 'include', 'witty.h'), 'include/witty.h')!
	}
	d.install_docs()!
	if d.cfg.emit_webdata { d.install_webdata()! }
	if d.cfg.target.darwin() {
		if d.cfg.emit_xcframework {
			d.build_xcframework(false)!
			d.install_resources()!
			d.install_locales()!
		}
		if d.cfg.emit_macos_app {
			app := d.build_macos_app(false)!
			// cp -R retains source framework and terminfo symlinks.
			os.mkdir_all(d.cfg.prefix)!
			checked_process(d.cfg.root, ['cp', '-R', app, d.cfg.prefix])!
		}
	}
}

// install_linux_client compiles and installs the libc-only wittyclient launcher.
fn (d Driver) install_linux_client() ! {
	if d.cfg.target.os != 'linux' {
		return
	}
	src := os.join_path(d.cfg.root, 'cmd', 'wittyclient', 'wittyclient.c')
	if !os.is_file(src) {
		return
	}
	output := d.cache_path('artifacts', 'wittyclient')
	os.mkdir_all(os.dir(output))!
	cc := d.cfg.target_tool('CC', 'cc')
	mut cmd := [cc, '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
		'-fno-asynchronous-unwind-tables', '-Wl,-z,relro,-z,now']
	if compiler_family(cc) == 'clang' && d.cfg.target.arch != host_target().arch {
		abi := if d.cfg.target.abi == '' { 'gnu' } else { d.cfg.target.abi }
		cmd << ['-target', '${d.cfg.target.arch}-unknown-linux-${abi}']
	}
	cmd << ['-o', output, src]
	checked_process(d.cfg.root, cmd)!
	if d.cfg.strip {
		checked_process(d.cfg.root, [d.cfg.target_tool('STRIP', 'strip'), output])!
	}
	d.install_file(output, 'bin/wittyclient')!
	$if !windows {
		os.chmod(os.join_path(d.cfg.prefix, 'bin', 'wittyclient'), 0o755) or {}
	}
}

// install_windows_console_shim compiles and installs bin/witty.com so CLI
// invocations wait synchronously in cmd.exe/PowerShell while GUI launches
// detach witty.exe immediately.
fn (d Driver) install_windows_console_shim() ! {
	if d.cfg.target.os != 'windows' {
		return
	}
	src := os.join_path(d.cfg.root, 'cmd', 'witty_com', 'witty_com.c')
	if !os.is_file(src) {
		return
	}
	output := d.cache_path('artifacts', 'witty.com')
	os.mkdir_all(os.dir(output))!
	cc := d.cfg.target_tool('CC', 'clang')
	mut cmd := [cc]
	cmd << d.cfg.sdk_arguments()!
	cmd << ['-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
		'-Wl,--subsystem,console', '-static', '-o', output, src, '-lshell32']
	checked_process(d.cfg.root, cmd)!
	if d.cfg.strip {
		checked_process(d.cfg.root, [d.cfg.target_tool('STRIP', 'strip'), output])!
	}
	d.install_file(output, 'bin/witty.com')!
}

// overlaps_vt_with_app reports whether a Linux install of the app compiles libwitty-vt
// alongside the app: the plain install with no other artifacts.
fn (d Driver) overlaps_vt_with_app() bool {
	return d.cfg.target.os == 'linux' && d.cfg.app_runtime != 'none' && d.cfg.emit_exe
		&& !d.cfg.emit_bench && !d.cfg.emit_helpgen && !d.cfg.emit_unicode_table_gen
		&& !d.cfg.emit_test_exe
}

// generate_and_install_resources runs the host generators, then installs the resources
// and locales. Nothing waits for them while they run: their compiles yield the CPUs.
fn (d Driver) generate_and_install_resources() ! {
	lower_thread_priority(10)
	d.prebuild_host_generators()!
	d.generate_unicode_tables()!
	d.generate_help_strings()!
	d.install_resources()!
	d.install_locales()!
}
