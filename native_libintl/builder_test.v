module native_libintl

import os

fn test_dylib_path_avoids_static_archive() {
	path := dylib_path('/tmp/witty-root')
	assert path.ends_with(os.join_path('.witty-build', 'native', 'libintl.dylib'))
	assert !path.ends_with('.a')
}

fn test_shared_library_path_per_platform() {
	assert shared_library_path('/tmp/witty-root', '', 'macos') == os.join_path('/tmp/witty-root',
		'.witty-build', 'native', 'libintl.dylib')
	assert shared_library_path('/tmp/witty-root', '/tmp/custom', 'ios') == os.join_path('/tmp/custom',
		'libintl.dylib')
	assert shared_library_path('/tmp/witty-root', '/tmp/custom', 'linux') == os.join_path('/tmp/custom',
		'libintl.so')
}

fn test_flags_enable_pic_for_shared_library() {
	f := flags('/tmp/witty-root')
	assert '-fPIC' in f
	assert '-DHAVE_CONFIG_H' in f
	assert '-I' + os.join_path('/tmp/witty-root', 'thirdparty', 'libintl') in f
}

fn test_link_flags_use_dynamic_linkage_and_rpath() {
	darwin_flags := link_flags('/tmp/native', 'macos')
	assert '-L/tmp/native' in darwin_flags
	assert '-lintl' in darwin_flags
	assert '-Wl,-rpath,/tmp/native' in darwin_flags
	assert '-Wl,-rpath,@executable_path/../Frameworks' in darwin_flags
	for flag in darwin_flags {
		assert !flag.ends_with('.a')
	}

	linux_flags := link_flags('/tmp/native', 'linux')
	assert '-L/tmp/native' in linux_flags
	assert '-lintl' in linux_flags
	assert '-Wl,-rpath,/tmp/native' in linux_flags
	assert '-Wl,-rpath,@executable_path/../Frameworks' !in linux_flags
}

fn test_system_gettext_prefix_respects_env_override() {
	old := os.getenv_opt('GETTEXT_PREFIX')
	tmp := os.join_path(os.temp_dir(), 'witty_gettext_test_${os.getpid()}')
	lib_dir := os.join_path(tmp, 'lib')
	os.mkdir_all(lib_dir) or { panic(err) }
	dylib := os.join_path(lib_dir, dylib_name)
	os.write_file(dylib, '') or { panic(err) }
	defer {
		if val := old {
			os.setenv('GETTEXT_PREFIX', val, true)
		} else {
			os.unsetenv('GETTEXT_PREFIX')
		}
		os.rmdir_all(tmp) or {}
	}
	os.setenv('GETTEXT_PREFIX', tmp, true)
	assert system_gettext_prefix() == tmp
}
