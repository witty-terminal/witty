module native_libintl

import os

pub const gettext_version = '0.24'
pub const gettext_source_hash = 'N-V-__8AADcZkgn4cMhTUpIz6mShCKyqqB-NBtf_S2bHaTC-'
pub const dylib_name = 'libintl.dylib'
pub const shared_lib_name = 'libintl.so'

// This is the exact pkg/libintl/build.zig source list. Under LGPL v2.1
// Section 6(b), Darwin builds link libintl dynamically (libintl.dylib or
// system gettext) rather than statically linking libintl.a into MIT binaries.
pub const sources = [
	'bindtextdom.c', 'dcgettext.c', 'dcigettext.c', 'dcngettext.c', 'dgettext.c',
	'dngettext.c', 'explodename.c', 'finddomain.c', 'gettext.c', 'hash-string.c',
	'intl-compat.c', 'l10nflist.c', 'langprefs.c', 'loadmsgcat.c', 'localealias.c',
	'log.c', 'ngettext.c', 'plural-exp.c', 'plural.c', 'setlocale.c', 'textdomain.c',
	'version.c', 'compat.c', 'gnulib-lib/getlocalename_l-unsafe.c',
	'gnulib-lib/localename.c', 'gnulib-lib/localename-environ.c',
	'gnulib-lib/localename-unsafe.c', 'gnulib-lib/setlocale-lock.c',
	'gnulib-lib/setlocale_null.c', 'gnulib-lib/setlocale_null-unlocked.c',
]!

pub fn dylib_path(repo_root string) string {
	return os.join_path(repo_root, '.witty-build', 'native', dylib_name)
}

pub fn shared_library_path(repo_root string, native_dir string, os_tag string) string {
	directory := if native_dir.len > 0 {
		native_dir
	} else {
		os.join_path(repo_root, '.witty-build', 'native')
	}
	name := if os_tag in ['macos', 'ios', 'darwin'] { dylib_name } else { shared_lib_name }
	return os.join_path(directory, name)
}

// flags are the compiler flags of the sources, which are relative to source_root.
pub fn flags(repo_root string) []string {
	root := os.join_path(repo_root, 'thirdparty', 'libintl')
	return [
		'-fPIC',
		'-DHAVE_CONFIG_H',
		'-DLOCALEDIR=""',
		'-I' + root,
		'-I' + os.join_path(root, 'src'),
		'-I' + os.join_path(root, 'src', 'gnulib-lib'),
	]
}

pub fn source_root(repo_root string) string {
	return os.join_path(repo_root, 'thirdparty', 'libintl', 'src')
}

// link_flags returns dynamic linker flags for libintl so MIT binaries never
// link an LGPL static archive.
pub fn link_flags(library_dir string, os_tag string) []string {
	mut result := ['-L' + library_dir, '-lintl', '-Wl,-rpath,' + library_dir]
	if os_tag in ['macos', 'ios', 'darwin'] {
		result << '-Wl,-rpath,@executable_path/../Frameworks'
	}
	return result
}

// system_gettext_prefix locates an installed system gettext prefix providing
// dynamic libintl when available on Darwin.
pub fn system_gettext_prefix() string {
	mut candidates := []string{}
	if env_prefix := os.getenv_opt('GETTEXT_PREFIX') {
		if env_prefix.len > 0 {
			candidates << env_prefix
		}
	}
	candidates << ['/opt/homebrew/opt/gettext', '/usr/local/opt/gettext', '/opt/local']
	for prefix in candidates {
		if os.is_file(os.join_path(prefix, 'lib', dylib_name)) {
			return prefix
		}
	}
	return ''
}

fn is_darwin_target(compiler_args []string) bool {
	if os.user_os() == 'macos' {
		return true
	}
	for arg in compiler_args {
		lower := arg.to_lower()
		if lower.contains('apple') || lower.contains('darwin') || lower.contains('macos')
			|| lower.contains('ios') || lower == '-isysroot' {
			return true
		}
	}
	return false
}

// build compiles thirdparty/libintl into a dynamic library (libintl.dylib on
// Darwin) instead of static libintl.a to comply with LGPL v2.1 Section 6(b).
pub fn build(repo_root string, compiler string, compiler_args []string, native_dir string) !string {
	directory := if native_dir.len > 0 {
		native_dir
	} else {
		os.join_path(repo_root, '.witty-build', 'native')
	}
	output := os.join_path(directory, 'intl-objects')
	os.mkdir_all(output)!
	mut objects := []string{cap: sources.len}
	for source in sources {
		object := os.join_path(output, source.replace('/', '_') + '.o')
		mut args := compiler_args.clone()
		args << flags(repo_root)
		args << ['-c', os.join_path(source_root(repo_root), source), '-o', object]
		run(compiler, args)!
		objects << object
	}
	// Remove any stale static archive so linkers cannot accidentally pick it up.
	stale_archive := os.join_path(directory, 'libintl.a')
	if os.exists(stale_archive) {
		os.rm(stale_archive)!
	}
	darwin := is_darwin_target(compiler_args)
	library := shared_library_path(repo_root, directory, if darwin { 'macos' } else { 'linux' })
	if os.exists(library) {
		os.rm(library)!
	}
	mut link_args := compiler_args.clone()
	if darwin {
		link_args << ['-dynamiclib', '-install_name', '@rpath/' + dylib_name,
			'-Wl,-framework,CoreFoundation']
	} else {
		link_args << ['-shared', '-Wl,-soname,' + shared_lib_name]
	}
	link_args << ['-o', library]
	link_args << objects
	run(compiler, link_args)!
	return library
}

fn run(executable string, args []string) ! {
	mut process := os.new_process(executable)
	process.set_args(args)
	process.set_redirect_stdio()
	process.run()
	output := process.stdout_slurp()
	errors := process.stderr_slurp()
	process.wait()
	code := process.code
	process.close()
	if code != 0 {
		return error('${executable} failed (${code}): ${output}${errors}')
	}
}
