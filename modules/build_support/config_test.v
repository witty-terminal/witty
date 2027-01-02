module build_support

import os

fn test_config_source_defaults_and_cross_target_decisions() ! {
	root := @VMODROOT
	base_version := read_version_file(root)!
	assert check_version_sync(root)! == base_version
	linux := init_config(root, ['-Dtarget=x86_64-linux-gnu'])!
	assert linux.version.starts_with(base_version)
	assert linux.app_runtime == 'ui'
	assert linux.font_backend == 'fontconfig_freetype'
	assert linux.renderer == 'opengl'
	assert linux.i18n && linux.simd && !linux.sentry
	assert linux.emit_exe && linux.emit_themes && linux.emit_terminfo && linux.emit_termcap
	assert !linux.strip && !linux.pie && !linux.emit_xcframework
	mac := init_config(root, ['-Dtarget=aarch64-macos', '-Dversion-string=${base_version}',
		'-Doptimize=ReleaseSafe'])!
	assert mac.target.minimum == '13.0'
	assert mac.app_runtime == 'ui' && mac.renderer == 'metal' && mac.font_backend == 'coretext'
	assert mac.emit_macos_app == host_target().darwin() && !mac.emit_xcframework
	assert !mac.sentry && mac.i18n && !mac.strip && !mac.emit_terminfo && !mac.emit_termcap
	mac_sentry := init_config(root, ['-Dtarget=aarch64-macos', '-Dsentry=true'])!
	assert mac_sentry.sentry
	for os_target in ['x86_64-linux-gnu', 'aarch64-macos', 'x86_64-windows-gnu'] {
		sw := init_config(root, ['-Dtarget=${os_target}', '-Drenderer=software'])!
		assert sw.app_runtime == 'ui' && sw.renderer == 'software'
	}
	assert !mac.system_libraries['freetype'] && !mac.system_libraries['glslang']
	windows := init_config(root, ['-Dtarget=x86_64-windows-gnu', '-Dversion-string=${base_version}'])!
	assert windows.app_runtime == 'ui' && windows.renderer == 'opengl' && windows.emit_exe
	assert !windows.emit_macos_app && !windows.emit_xcframework
	vinix := init_config(root, ['-Dtarget=aarch64-vinix', '-Dversion-string=${base_version}'])!
	assert vinix.target.abi == 'musl'
	assert vinix.app_runtime == 'ui' && vinix.renderer == 'software' && vinix.emit_exe
	assert vinix.mode == .release_small
	assert 'aarch64-unknown-linux-musl' in vinix.native_arguments()
	embedded := init_config(root, ['-Dtarget=aarch64-macos', '-Dapp-runtime=none',
		'-Dversion-string=${base_version}'])!
	assert !embedded.emit_macos_app
	wasm := init_config(root, ['-Dtarget=wasm32-freestanding', '-Dversion-string=${base_version}'])!
	assert !wasm.simd && !wasm.i18n && !wasm.sentry
	assert wasm.mode == .release_small
	assert '-prod' in wasm.options(.wasm_module)!
	assert wasm.renderer == 'webgl' && wasm.font_backend == 'web_canvas'
	assert wasm.wasm_target == 'browser' && wasm.wasm_shared
	ios := init_config(root, ['-Dtarget=aarch64-ios-simulator', '-Dversion-string=${base_version}'])!
	assert ios.target.minimum == '17.0' && ios.font_backend == 'coretext' && ios.renderer == 'metal'
}

fn test_config_source_artifacts_overrides_and_retargeting() ! {
	root := @VMODROOT
	cfg := init_config(root, ['--system', '-Dtarget=x86_64-linux-gnu', '-Dversion-string=2.1.0-beta.1',
		'-Doptimize=ReleaseSmall', '-Demit-bench', '-Demit-docs=false', '-fsys=glslang', 'run',
		'--', '+version'])!
	assert cfg.strip && cfg.pie && !cfg.emit_docs && cfg.emit_bench
	assert cfg.system_libraries['glslang'] && cfg.system_libraries['freetype']
	assert cfg.steps == ['run'] && cfg.run_args == ['+version']
	retargeted := cfg.retarget(Target{ arch: 'aarch64', os: 'ios', minimum: '17.0', abi: 'simulator', cpu: 'apple_a17' })
	assert retargeted.target.os == 'ios' && cfg.target.os == 'linux'
	assert retargeted.renderer == cfg.renderer && retargeted.version == cfg.version
	entry := retargeted.change_entrypoint(.webgen_config)
	assert entry.entrypoint == .webgen_config && retargeted.entrypoint == .ghostty
	options := entry.options(.lib)!
	assert 'release_small' in options && 'ghostty_lib' in options
	assert 'release_channel=tip' in options && 'app_version_string=2.1.0-beta.1' in options
}

fn test_config_rejects_invalid_build_options() {
	for args in [['-Dversion-string=broken'], ['-Dunknown=true'], ['-Dsimd=maybe'],
		['-Dfont-backend=missing'], ['-Dxcframework-target=missing'],
		['-Dtarget=x86_64-windows-gnu', '-Drenderer=metal'],
		['-Dtarget=aarch64-macos', '-Drenderer=opengl'],
		['-Dtarget=aarch64-macos', '-Dapp-runtime=none', '-Demit-macos-app'],
		['-Dtarget=aarch64-vinix', '-Drenderer=opengl'], ['-Dtarget=aarch64-vinix', '-Dflatpak'],
		['-Dtarget=wasm32-freestanding', '-Drenderer=software'],
		['-Dtarget=aarch64-macos', '-Dwayland=true'], ['-Dtarget=x86_64-linux-gnu', '-Dwayland=maybe'],
		['-Dtarget=x86_64-linux-gnu', '-Dlto=maybe'], ['-Dtarget=x86_64-linux-gnu', '-Dpgo=invalid'],
		['-Dtarget=x86_64-linux-gnu', '-Dpgo=use', '-Dpgo-profile='],
		['-Dtarget=wasm32-freestanding', '-Dlto=thin'], ['-Dtarget=aarch64-vinix', '-Dpgo=generate'],
		['-Dtarget=x86_64-vinix-gnu']] {
		if _ := init_config(@VMODROOT, args) {
			assert false
		} else {
			assert err.msg().len > 0
		}
	}
}

fn test_wayland_option_and_x11_fallback_detection() ! {
	root := @VMODROOT
	wl_on := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Dwayland=true'])!
	assert wl_on.wayland
	if sokol_wayland_x11_fallback_supported(wl_on.compiler) {
		assert 'sokol_wayland' in wl_on.options(.exe)!
		assert 'sw_wayland_fallback' !in wl_on.options(.exe)!
	} else {
		assert 'sw_wayland_fallback' in wl_on.options(.exe)!
		assert 'sokol_wayland' !in wl_on.options(.exe)!
	}
	assert 'sw_wayland' !in wl_on.options(.exe)!
	assert 'sokol_wayland' !in wl_on.options(.lib)!
	assert 'sw_wayland_fallback' !in wl_on.options(.lib)!

	wl_off := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Dwayland=false'])!
	assert !wl_off.wayland
	assert 'sokol_wayland' !in wl_off.options(.exe)!
	assert 'sw_wayland' !in wl_off.options(.exe)!

	wl_sw := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Drenderer=software', '-Dwayland=true'])!
	assert wl_sw.wayland
	assert 'sokol_wayland' !in wl_sw.options(.exe)!
	assert 'sw_wayland' in wl_sw.options(.exe)!
	assert 'sw_wayland' !in wl_sw.options(.lib)!

	wl_sw_off := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Drenderer=software',
		'-Dwayland=false'])!
	assert !wl_sw_off.wayland
	assert 'sokol_wayland' !in wl_sw_off.options(.exe)!
	assert 'sw_wayland' !in wl_sw_off.options(.exe)!

	wl_sw_auto := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Drenderer=software'])!
	assert wl_sw_auto.wayland
	assert 'sokol_wayland' !in wl_sw_auto.options(.exe)!
	assert 'sw_wayland' in wl_sw_auto.options(.exe)!

	tmp := os.join_path(os.temp_dir(), 'witty-wayland-probe-${os.getpid()}')
	sapp_dir := os.join_path(tmp, 'vlib', 'sokol', 'sapp')
	os.mkdir_all(sapp_dir)!
	defer { os.rmdir_all(tmp) or {} }
	fake_v := os.join_path(tmp, 'v')
	os.write_file(fake_v, '#!/bin/sh\nexit 0\n')!
	wl_file := os.join_path(sapp_dir, 'sapp_wayland_linux.v')
	os.write_file(wl_file, 'module sapp\npub fn wl_run(desc &Desc) {}\n')!
	assert !sokol_wayland_x11_fallback_supported(fake_v)
	os.write_file(wl_file, 'module sapp\npub fn wl_run(desc &Desc) { x11_run() }\n')!
	assert sokol_wayland_x11_fallback_supported(fake_v)
}

fn test_release_c_backend_pic_and_gc_sections() ! {
	root := @VMODROOT
	cfg := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Doptimize=ReleaseFast', '-Dstrip=true'])!
	driver := Driver{ cfg: cfg }
	args := driver.v_backend_arguments(.exe, NativeDeps{}, 'c')!
	assert '-ffunction-sections' in args
	assert '-fdata-sections' in args
	assert '-fno-asynchronous-unwind-tables' in args
	assert args.any(it.contains('-Wl,--gc-sections'))
	assert args.any(it.contains('-Wl,-z,relro,-z,now'))
}

fn test_fastc_noalloc_backend_selection() ! {
	old_backend := os.getenv_opt('WITTY_BACKEND')
	old_fastc := os.getenv_opt('FASTC')
	defer {
		if value := old_backend {
			os.setenv('WITTY_BACKEND', value, true)
		} else {
			os.unsetenv('WITTY_BACKEND')
		}
		if value := old_fastc {
			os.setenv('FASTC', value, true)
		} else {
			os.unsetenv('FASTC')
		}
	}
	os.unsetenv('WITTY_BACKEND')
	os.unsetenv('FASTC')

	tmp := os.join_path(os.temp_dir(), 'witty-fastc-noalloc-${os.getpid()}')
	fastc_dir := os.join_path(tmp, 'vlib', 'v', 'gen', 'fastc')
	os.mkdir_all(fastc_dir)!
	defer { os.rmdir_all(tmp) or {} }
	fake_v := os.join_path(tmp, 'v')
	os.write_file(fake_v, '#!/bin/sh\nexit 0\n')!
	fn_file := os.join_path(fastc_dir, 'fn.v')

	host := host_target()
	cfg := Config{
		root:        @VMODROOT
		compiler:    fake_v
		target:      host
		mode:        .debug
		app_runtime: 'ui'
	}
	driver := Driver{ cfg: cfg }

	// Older FastC parser rejection falls back to C backend.
	os.write_file(fn_file, "module fastc\nfn foo() { return g.unsupported('fastc parser does not support @[noalloc]') }\n")!
	assert !fastc_supports_noalloc(fake_v)
	assert driver.app_backend() == 'c'

	// Unpatched upstream V rejection string falls back to C backend.
	os.write_file(fn_file, "module fastc\nfn foo() { return g.unsupported('@[noalloc] contracts; use the C backend') }\n")!
	assert !fastc_supports_noalloc(fake_v)
	assert driver.app_backend() == 'c'

	// Patched V accepting function @[noalloc] contracts selects FastC on Linux/macOS debug.
	os.write_file(fn_file, "module fastc\nfn foo() { return g.unsupported('@[noalloc] contracts on non-function declarations; use the C backend') }\n")!
	assert fastc_supports_noalloc(fake_v)
	if host.os in ['linux', 'macos'] {
		assert driver.app_backend() == 'fastc'
	}
}

fn test_wasm_vt_link_flags() ! {
	flags := wasm_vt_link_flags(@VMODROOT, ['cmd/libwitty_vt/lib_vt.v', 'cmd/libwitty_vt/lib_vt_c.v', 'cmd/libwitty_vt/lib_allocator_wasm32.v'])!
	assert '-sSTANDALONE_WASM=1' in flags
	assert '-sGLOBAL_BASE=65536' in flags
	assert '-sSTACK_SIZE=2097152' in flags
	assert '-sALLOW_MEMORY_GROWTH=1' in flags
	assert '-sMODULARIZE=1' in flags
	assert '-sEXPORT_NAME=GhosttyVT' in flags
	assert '--no-entry' in flags
}

fn test_partition_test_files_isolates_scale_tests() {
	files := [
		'ascii/ascii_test.v',
		'terminal/page_list_scale_test.v',
		'terminal/page_list_test.v',
	]
	normal, serial := partition_test_files(files)
	assert normal == ['ascii/ascii_test.v', 'terminal/page_list_test.v']
	assert serial == ['terminal/page_list_scale_test.v']
	assert normal.len + serial.len == files.len
}

fn test_lto_and_pgo_options_and_flags() ! {
	root := @VMODROOT
	base := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Doptimize=ReleaseFast'])!
	assert base.lto == .none && base.pgo == .none && base.pgo_profile == ''
	assert '-O2' in base.native_arguments()

	thin := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Doptimize=ReleaseFast', '-Dlto=thin'])!
	assert thin.lto == .thin
	assert '-O3' in thin.native_arguments()
	assert (Driver{ cfg: thin }).app_backend() == 'c'

	full := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Dlto=full'])!
	assert full.lto == .full
	assert (Driver{ cfg: full }).app_backend() == 'c'

	gen := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Dpgo=generate'])!
	assert gen.pgo == .generate
	assert gen.pgo_profile == os.join_path(os.abs_path(root), '.witty-build', 'pgo', 'clang',
		'raw')
	assert (Driver{ cfg: gen }).app_backend() == 'c'

	clang_use := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Dpgo=use'])!
	assert clang_use.pgo_profile == os.join_path(os.abs_path(root), '.witty-build', 'pgo', 'clang',
		'witty.profdata')

	gcc_gen := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Doptimize=ReleaseFast', '-Dcc=gcc',
		'-Dpgo=generate'])!
	assert gcc_gen.cc == 'gcc'
	assert gcc_gen.pgo == .generate
	assert gcc_gen.pgo_profile == os.join_path(os.abs_path(root), '.witty-build', 'pgo', 'gcc',
		'gcda')
	assert '-O3' in gcc_gen.native_arguments()
	assert '-target' !in gcc_gen.native_arguments()
	assert gcc_gen.target_tool('CC', 'clang') == 'gcc'
	assert gcc_gen.target_tool('CXX', 'clang++') == 'g++'

	gcc_use := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Doptimize=ReleaseFast', '-Dcc=gcc',
		'-Dlto=full', '-Dpgo=use'])!
	assert gcc_use.pgo_profile == gcc_gen.pgo_profile
	assert '-O3' in gcc_use.native_arguments()

	gcc_small := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Doptimize=ReleaseSmall', '-Dcc=gcc',
		'-Dpgo=use'])!
	assert '-Os' in gcc_small.native_arguments()
	gcc_safe := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Doptimize=ReleaseSafe', '-Dcc=gcc'])!
	assert '-O2' in gcc_safe.native_arguments()

	custom_prof := os.join_path(os.abs_path(os.temp_dir()), 'witty-test-custom.profdata')
	use_cfg := init_config(root, ['-Dtarget=x86_64-linux-gnu', '-Doptimize=ReleaseFast', '-Dlto=thin',
		'-Dpgo=use', '-Dpgo-profile=${custom_prof}'])!
	assert use_cfg.lto == .thin && use_cfg.pgo == .use && use_cfg.pgo_profile == os.abs_path(custom_prof)
	assert '-O3' in use_cfg.native_arguments()

	c_thin, l_thin := lto_compile_and_link_flags(.thin, 'clang', 'linux')!
	assert c_thin == ['-flto=thin'] && l_thin == ['-flto=thin']
	c_full, l_full := lto_compile_and_link_flags(.full, 'clang', 'macos')!
	assert c_full == ['-flto'] && l_full == ['-flto']
	c_gcc, l_gcc := lto_compile_and_link_flags(.full, 'gcc', 'linux')!
	assert c_gcc == ['-flto=auto'] && l_gcc == ['-flto=auto']

	if _, _ := lto_compile_and_link_flags(.thin, 'gcc', 'linux') {
		assert false
	} else {
		assert err.msg().contains('Clang')
	}
	if _, _ := lto_compile_and_link_flags(.full, 'tcc', 'linux') {
		assert false
	} else {
		assert err.msg().contains('unsupported')
	}

	p_gen_c, p_gen_l := pgo_compile_and_link_flags(.generate, '/tmp/pgo-raw', 'clang', 'linux')!
	assert p_gen_c == ['-fprofile-generate=/tmp/pgo-raw']
	assert p_gen_l == ['-fprofile-generate=/tmp/pgo-raw']
	p_use_c, p_use_l := pgo_compile_and_link_flags(.use, custom_prof, 'clang', 'linux')!
	assert p_use_c == ['-fprofile-use=' + custom_prof, '-Wno-profile-instr-unprofiled',
		'-Wno-profile-instr-out-of-date']
	assert p_use_l == ['-fprofile-use=' + custom_prof]

	p_gcc_gen_c, p_gcc_gen_l := pgo_compile_and_link_flags(.generate, '/tmp/pgo-gcc', 'gcc',
		'linux')!
	assert p_gcc_gen_c == ['-fprofile-generate=/tmp/pgo-gcc']
	assert p_gcc_gen_l == ['-fprofile-generate=/tmp/pgo-gcc']
	p_gcc_use_c, p_gcc_use_l := pgo_compile_and_link_flags(.use, '/tmp/pgo-gcc', 'gcc',
		'linux')!
	assert p_gcc_use_c == ['-fprofile-use=/tmp/pgo-gcc', '-fprofile-correction', '-Wno-missing-profile',
		'-Wno-coverage-mismatch']
	assert p_gcc_use_l == ['-fprofile-use=/tmp/pgo-gcc', '-fprofile-correction']

	assert gcc_pgo_dump_flags(.use, '/tmp/pgo-gcc', 'gcc', 'witty-bench') == [
		'-dumpdir',
		'/tmp/pgo-gcc/',
		'-dumpbase',
		'witty-bench',
	]
	assert gcc_pgo_dump_flags(.use, '/tmp/pgo-gcc', 'clang', 'witty-bench').len == 0

	assert matching_cxx_compiler('gcc') == 'g++'
	assert matching_cxx_compiler('/usr/bin/x86_64-linux-gnu-gcc-14') == '/usr/bin/x86_64-linux-gnu-g++-14'
	assert matching_cxx_compiler('clang') == 'clang++'
	assert matching_cxx_compiler(r'C:\msys64\mingw64\bin\gcc.exe') == r'C:\msys64\mingw64\bin\g++.exe'
	assert matching_cxx_compiler(r'C:\LLVM\bin\clang') == r'C:\LLVM\bin\clang++'

	assert pgo_default_lto('gcc', .none) == .full
	assert pgo_default_lto('clang', .none) == .thin
	assert pgo_default_lto('gcc', .full) == .full

	clang_raw, clang_prof := pgo_paths_for_compiler('/tmp/pgo-root', 'clang', '')
	gcc_raw, gcc_prof := pgo_paths_for_compiler('/tmp/pgo-root', 'gcc', '')
	assert clang_raw != gcc_raw
	assert clang_prof != gcc_prof
	assert gcc_raw == gcc_prof

	if _, _ := pgo_compile_and_link_flags(.generate, '/tmp/pgo-raw', 'tcc', 'linux') {
		assert false
	} else {
		assert err.msg().contains('Clang or GCC')
	}
}

fn test_write_pgo_training_corpus() ! {
	tmp := os.join_path(os.temp_dir(), 'witty-pgo-corpus-${os.getpid()}')
	defer { os.rmdir_all(tmp) or {} }
	files := write_pgo_training_corpus(tmp)!
	assert files.len == 4
	for file in files {
		assert os.is_file(file)
		assert os.file_size(file) > 100_000
	}
}

fn test_bundled_gc_options() ! {
	root := @VMODROOT
	linux_gnu := Driver{ cfg: init_config(root, ['-Dtarget=x86_64-linux-gnu'])! }
	assert linux_gnu.bundled_gc_options('c') == ['-d', 'use_bundled_libgc']
	assert linux_gnu.bundled_gc_options('fastc') == []

	linux_arm64 := Driver{ cfg: init_config(root, ['-Dtarget=aarch64-linux-gnu'])! }
	assert linux_arm64.bundled_gc_options('c') == ['-d', 'use_bundled_libgc']
	assert linux_arm64.bundled_gc_options('fastc') == ['-d', 'use_bundled_libgc']

	linux_musl := Driver{ cfg: init_config(root, ['-Dtarget=x86_64-linux-musl'])! }
	assert linux_musl.bundled_gc_options('c') == []
	assert linux_musl.bundled_gc_options('fastc') == []

	macos := Driver{ cfg: init_config(root, ['-Dtarget=aarch64-macos'])! }
	assert macos.bundled_gc_options('c') == macos_bundled_gc_options

	windows := Driver{ cfg: init_config(root, ['-Dtarget=x86_64-windows-gnu'])! }
	assert windows.bundled_gc_options('c') == []
}
