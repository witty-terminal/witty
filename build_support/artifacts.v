module build_support

import buildcfg
import os

// Breakpad owns the Mach exception handler, which the collector only needs in
// incremental mode. Build V's bundled collector with that handler disabled.
const macos_bundled_gc_options = ['-d', 'use_bundled_libgc', '-cflags', '-DNO_MPROTECT_VDB=1']

fn (d Driver) artifact_path(name string) string {
	if d.cfg.target.os == 'vinix' {
		return d.cache_path('artifacts-vinix-${d.cfg.target.arch}', name)
	}
	return d.cache_path('artifacts', name)
}

fn compiler_argument(value string) string {
	// V accepts a string of C flags; its C compiler command still needs shell
	// quoting even though the outer build invocation uses structured argv.
	$if windows {
		// Windows C compiles read flags with Windows quoting rules, where single
		// quotes are literal characters; double-quote only when needed.
		if !value.contains_any(' \t"') { return value }
		return '"' + value.replace('"', '\\"') + '"'
	}
	return "'" + value.replace("'", "'\\''") + "'"
}

pub fn fastc_supports_noalloc(compiler string) bool {
	if compiler == '' { return false }
	resolved := resolve_executable(compiler) or { return false }
	fn_file := os.join_path(os.dir(resolved), 'vlib', 'v', 'gen', 'fastc', 'fn.v')
	if !os.is_file(fn_file) { return false }
	text := os.read_file(fn_file) or { return false }
	if text.contains('fastc parser does not support @[noalloc]')
		|| text.contains("g.unsupported('@[noalloc] contracts; use the C backend')") {
		return false
	}
	return true
}

pub fn (d Driver) fastc_supports_noalloc() bool {
	fastc_env := os.getenv('FASTC')
	compiler := if fastc_env != '' { fastc_env } else { d.cfg.compiler }
	return fastc_supports_noalloc(compiler)
}

// app_backend is the V backend of the desktop executable. Select FastC only for
// native macOS debug executables and native Linux debug and release executables when
// FastC supports @[noalloc] declarations. Other targets and artifacts, such as tests
// and libraries, use the C backend. WITTY_BACKEND=c selects the C backend too.
pub fn (d Driver) app_backend() string {
	if d.cfg.steps == ['fastc'] { return 'fastc' }
	if d.cfg.lto != .none || d.cfg.pgo != .none { return 'c' }
	backend_env := os.getenv('WITTY_BACKEND')
	if backend_env == 'c' { return 'c' }
	host := host_target()
	if d.cfg.app_runtime != 'ui' || d.cfg.target.os != host.os || d.cfg.target.arch != host.arch
		|| d.cfg.target.abi == 'musl' || d.cfg.mode in [.release_safe, .release_small] {
		return 'c'
	}
	if !(d.cfg.target.os == 'linux' || (d.cfg.target.os == 'macos' && d.cfg.mode == .debug)) {
		return 'c'
	}
	if backend_env != 'fastc' && !d.fastc_supports_noalloc() {
		return 'c'
	}
	return 'fastc'
}

// tinycc reports whether FastC compiles the executable with its bundled TinyCC. Optimized
// FastC builds use Clang, as do arm64 Linux builds: TinyCC cannot link the libgcc objects
// that libstdc++ needs there.
fn (d Driver) tinycc(backend string) bool {
	return backend == 'fastc' && d.cfg.mode == .debug
		&& !(d.cfg.target.os == 'linux' && d.cfg.target.arch == 'aarch64')
}

// background_v_compile compiles libwitty-vt alongside the app, whose native libraries
// and compile come first: the app is the longer chain of a clean build.
fn (d Driver) background_v_compile(args []string, object string) !bool {
	lower_thread_priority(5)
	return d.cached_v_compile(args, object, map[string]string{})
}

pub fn (d Driver) v_arguments(artifact Artifact, deps NativeDeps) ![]string {
	return d.v_backend_arguments(artifact, deps, 'c')
}

fn (d Driver) gcc_pgo_v_flags(unit_name string) []string {
	if d.cfg.target.wasm() {
		return []string{}
	}
	cc := d.cfg.target_tool('CC', 'clang')
	mut args := []string{}
	for flag in gcc_pgo_dump_flags(d.cfg.pgo, d.cfg.pgo_profile, cc, unit_name) {
		args << ['-cflags', compiler_argument(flag)]
	}
	return args
}

fn (d Driver) v_backend_arguments(artifact Artifact, deps NativeDeps, backend string) ![]string {
	module_path := d.compiler_module_path()!
	mut args := [d.cfg.compiler, '-path', module_path]
	args << ['-b', backend]
	if backend == 'fastc' {
		if os.getenv('FASTC') != '' { args[0] = resolve_executable(os.getenv('FASTC'))! }
		if d.cfg.steps == ['fastc'] { args << ['-show-timings', '-stats'] }
	}
	if !d.tinycc(backend) {
		cc := if d.cfg.target.wasm() { os.getenv_opt('EMCC') or { 'emcc' } } else { d.cfg.target_tool('CC', 'clang') }
		args << ['-cc', cc]
		// Clang and GCC reject pointer aliases V emits for some C bindings.
		// Keep the warning visible, without passing GCC flags to TinyCC or MSVC.
		driver := os.file_name(cc).to_lower().all_before('.')
		if driver !in ['cl', 'clang-cl', 'msvc', 'tcc', 'tinycc'] {
			args << ['-cflags', '-Wno-error=incompatible-pointer-types']
		}
	} else {
		// Twelve smaller TinyCC units instead of six: FastC keeps the objects of unchanged
		// units, so an edit recompiles one small unit.
		args << '-parallel-cc'
	}
	args << ['-d', 'managed_native']
	if !d.cfg.target.wasm() && (artifact != .exe || d.cfg.app_runtime != 'ui' || d.cfg.target.os == 'vinix') {
		// Vinix hosts UI directly and supplies its own application loop.
		args << ['-d', 'no_sokol_app']
	}
	if d.cfg.app_runtime == 'ui' && d.cfg.target.os in ['macos', 'windows'] {
		args << ['-d', 'ui_custom_rendering']
	}
	if artifact == .exe && d.cfg.app_runtime == 'ui' && d.cfg.renderer != 'software' {
		// UI uses the GPU atlas. Terminal captures read the pane texture directly.
		args << ['-d', 'gg_gpu_only_text_atlas']
		if d.cfg.target.os == 'macos' {
			args << ['-d', 'gg_text_buff_size=512', '-cflags', '-DV_SOKOL_MTL_INLINE_UNIFORMS']
		}
	}
	if d.cfg.target.darwin() {
		// Witty's Objective-C bridges manage ownership explicitly. Sokol's
		// Metal backend supports manual reference counting in the same unit.
		args << ['-cflags', '-fno-objc-arc']
	}
	if d.cfg.target.os == 'windows' {
		// V declares the CRT entry points and uses atomic_uintptr_t in channels.
		args << ['-cflags', '-D__USE_MINGW_ANSI_STDIO=0', '-cflags', '-include stdatomic.h']
	}
	args << d.cfg.options(artifact)!
	for define in deps.defines {
		args << ['-d', define]
	}
	if !d.cfg.target.wasm() {
		args << ['-os', if d.cfg.target.os == 'vinix' { 'linux' } else { d.cfg.target.os }]
	}
	if d.cfg.target.os == 'vinix' {
		args << ['-d', 'vinix', '-d', 'use_bundled_libgc']
		if artifact == .exe && d.cfg.app_runtime == 'ui' {
			args << ['-d', 'ui_headless', '-ldflags', '-static']
		}
	}
	if d.cfg.target.arch in ['aarch64', 'x86_64', 'x86'] {
		args << ['-arch', match d.cfg.target.arch {
			'aarch64' { 'arm64' }
			'x86_64' { 'amd64' }
			else { 'i386' }
		}]
	}
	if !d.cfg.target.wasm() && !d.tinycc(backend) {
		cc := d.cfg.target_tool('CC', 'clang')
		for argument in d.cfg.sdk_arguments()! {
			args << ['-cflags', compiler_argument(argument)]
		}
		if d.cfg.pgo == .generate {
			os.mkdir_all(d.cfg.pgo_profile)!
		}
		lto_cflags, _ := lto_compile_and_link_flags(d.cfg.lto, cc, d.cfg.target.os)!
		pgo_cflags, _ := pgo_compile_and_link_flags(d.cfg.pgo, d.cfg.pgo_profile, cc, d.cfg.target.os)!
		for argument in lto_cflags {
			args << ['-cflags', compiler_argument(argument)]
		}
		for argument in pgo_cflags {
			args << ['-cflags', compiler_argument(argument)]
		}
	}
	if d.cfg.target.os == 'ios' {
		// V's builtin adds the bundled libgc include and defines only for
		// macOS/Linux; iOS slices compile against the same gc.c that
		// runtime_archive links, with its flags.
		gc_include := os.join_path(os.dir(os.real_path(d.cfg.compiler)), 'thirdparty', 'libgc', 'include')
		args << ['-cflags', compiler_argument('-I' + gc_include), '-cflags', '-DGC_BUILTIN_ATOMIC=1',
			'-cflags', '-DALL_INTERIOR_POINTERS=1']
	}
	if d.cfg.target.abi == 'gnu' { args << '-glibc' }
	if d.cfg.target.abi == 'musl' { args << '-musl' }
	for argument in deps.compiler_flags {
		args << ['-cflags', compiler_argument(argument)]
	}
	if d.tinycc(backend) && d.cfg.target.os == 'linux' {
		// Distributions keep the unversioned libstdc++.so in GCC's private directory, which
		// TinyCC does not search; the C++ compiler reports it.
		cxx := d.cfg.target_tool('CXX', 'clang++')
		library := (run_process(d.cfg.root, [cxx, '-print-file-name=libstdc++.so']) or {
			os.Result{}
		}).output.trim_space()
		if os.is_abs_path(library) && os.exists(library) {
			args << ['-ldflags', '-L' + compiler_argument(os.dir(library))]
		}
	}
	if artifact == .exe && d.tinycc(backend) && d.links_native_shared_library() {
		// TinyCC spent about 20 s of every Linux build linking the static archives, which
		// hold glslang, SPIRV-Cross and HarfBuzz with debug information. They change
		// rarely, so they are linked into one shared library once.
		library, dynamic_flags := d.native_shared_library(deps)!
		args << ['-ldflags', compiler_argument(library), '-ldflags',
			compiler_argument('-Wl,-rpath=' + os.dir(library))]
		for flag in dynamic_flags {
			args << ['-ldflags', compiler_argument(flag)]
		}
		return args
	}
	if artifact == .exe && !d.tinycc(backend) && !d.cfg.target.wasm() {
		if d.cfg.mode in [.release_fast, .release_small] {
			if d.cfg.target.darwin() {
				args << ['-ldflags', '-Wl,-dead_strip']
			} else if d.cfg.target.os != 'windows' {
				args << ['-cflags', '-ffunction-sections', '-cflags', '-fdata-sections',
					'-ldflags', '-Wl,--gc-sections']
				if d.cfg.target.os == 'linux' {
					args << ['-ldflags', '-Wl,-z,relro,-z,now']
				}
				if d.cfg.strip {
					args << ['-cflags', '-fno-asynchronous-unwind-tables']
				}
			}
		}
		cc := d.cfg.target_tool('CC', 'clang')
		_, lto_ldflags := lto_compile_and_link_flags(d.cfg.lto, cc, d.cfg.target.os)!
		_, pgo_ldflags := pgo_compile_and_link_flags(d.cfg.pgo, d.cfg.pgo_profile, cc, d.cfg.target.os)!
		for flag in lto_ldflags {
			args << ['-ldflags', compiler_argument(flag)]
		}
		for flag in pgo_ldflags {
			args << ['-ldflags', compiler_argument(flag)]
		}
	}
	for archive in deps.archives {
		if d.tinycc(backend) && d.cfg.target.os == 'linux' {
			// TinyCC links Linux executables itself and has no -Xlinker option.
			args << ['-ldflags', compiler_argument(archive)]
			continue
		}
		// V's C builder leaves -x c active for linker flags whose quoted path
		// it cannot classify. Pass archive files directly to the linker so
		// neither the C frontend nor shell reparses them as source inputs.
		args << ['-ldflags', '-Xlinker ' + compiler_argument(archive)]
	}
	for flag in deps.link_flags {
		args << ['-ldflags', compiler_argument(flag)]
	}
	return args
}

// links_native_shared_library reports whether a TinyCC build links the native archives
// through a shared library: Linux Debug builds of the app with FastC.
fn (d Driver) links_native_shared_library() bool {
	return d.cfg.target.os == 'linux' && d.cfg.target.abi != 'musl' && d.cfg.app_runtime == 'ui'
		&& d.tinycc(d.app_backend())
}

// native_shared_library links every native archive into one shared library, unless the
// previous link had the same command and archives. System libraries that are only
// installed as static archives, such as Ubuntu's glslang, go into it too. It returns the
// library and the link flags that the executable still needs.
fn (d Driver) native_shared_library(deps NativeDeps) !(string, []string) {
	output := os.join_path(d.native_dir(), 'libwitty-native.so')
	mut static_libraries := []string{}
	mut dynamic_flags := []string{}
	for flag in deps.link_flags {
		if flag.starts_with('-l') && flag.len > 2 {
			name := flag[2..]
			if d.system_library_path(name + '.so') == '' {
				static_path := d.system_library_path(name + '.a')
				if static_path != '' {
					static_libraries << static_path
					continue
				}
			}
		}
		dynamic_flags << flag
	}
	mut command := [d.cfg.target_tool('CXX', 'clang++')]
	command << d.cfg.sdk_arguments()!
	command << ['-shared', '-o', output]
	// The static system libraries contribute the objects that the functions V calls need,
	// as in an executable link; whole archives would also clash where two of them carry the
	// same object, as Ubuntu's glslang and SPVRemapper do.
	for entry_point in deps.entry_points {
		command << '-Wl,--undefined=' + entry_point
	}
	command << '-Wl,--whole-archive'
	command << deps.archives
	command << '-Wl,--no-whole-archive'
	command << static_libraries
	command << dynamic_flags
	mut archives := deps.archives.clone()
	archives << static_libraries
	if !is_current(output, command.join('\n')) {
		forget_record(output)
		checked_process(d.cfg.root, command)!
		save_record(output, command.join('\n'), archives)!
	}
	return output, dynamic_flags
}

// system_library_path finds `lib<name>` where the C++ compiler's linker would: `name` ends
// with `.a` or `.so`, or is bare, which finds either.
fn (d Driver) system_library_path(name string) string {
	if !name.ends_with('.a') && !name.ends_with('.so') {
		shared := d.system_library_path(name + '.so')
		return if shared != '' { shared } else { d.system_library_path(name + '.a') }
	}
	file := 'lib' + name
	result := run_process(d.cfg.root, [d.cfg.target_tool('CXX', 'clang++'), '-print-file-name=' + file]) or {
		return ''
	}
	path := result.output.trim_space()
	if path == file || !os.is_abs_path(path) || !os.is_file(path) {
		return ''
	}
	return path
}

// compile_vt_object compiles and links libwitty-vt. It runs while the app builds, so it
// only starts processes and writes its own records.
fn (d Driver) compile_vt_object(args []string, object string, output string, deps NativeDeps) !bool {
	d.cached_v_compile(args, object, map[string]string{})!
	return d.link_library(object, output, deps, true)!
}

fn (d Driver) stage_sources(name string, filenames []string) !string {
	path := d.cache_path('staging', name)
	os.mkdir_all(path)!
	mut imports := []string{}
	mut bodies := []string{}
	for filename in filenames {
		if filename.ends_with('_darwin.v') && !d.cfg.target.darwin() { continue
		 }
		text := os.read_file(os.join_path(d.cfg.root, filename))!
		mut body := []string{}
		// Windows checkouts may use CRLF; `module main\r` must still be dropped.
		for line in text.replace('\r\n', '\n').split('\n') {
			if line == 'module main' { continue
			 }
			if line.starts_with('import ') {
				if line !in imports { imports << line }
			} else {
				body << line
			}
		}
		bodies << body.join('\n')
	}
	// Directory builds qualify the module by its containing directories. A
	// single no_main compilation unit preserves V's exported-function runtime
	// initializer and lazy reachability; function bodies are copied unchanged.
	output := os.join_path(path, name + '.v')
	write_if_changed(output, 'module no_main\n\n' + imports.join('\n') + '\n\n' + bodies.join('\n\n'))!
	return output
}

pub fn (d Driver) build_vt() !string {
	return d.build_vt_overlapped(false)
}

// build_vt_overlapped builds libwitty-vt. With `background`, its V compile and link run in
// a thread while `while_compiling` (the app build) runs, after the native libraries and
// sources are prepared on this thread.
fn (d Driver) build_vt_overlapped(background bool, while_compiling ...fn () !) !string {
	mut batch := unsafe { &NativeBatch(native_batch) }
	// In the background, libwitty-vt compiles while `while_compiling` builds the native
	// libraries: its compile only names them, and its link follows that work.
	batch.discard = background
	// The generators reproduce the pinned Unicode tables and action help. In the
	// background, libwitty-vt starts with the pinned files instead of after its
	// generators; the generated files are compared with them below.
	batch.pinned_generated = background
	deps := d.build_native_dependencies(true) or {
		batch.discard = false
		batch.pinned_generated = false
		return err
	}
	batch.discard = false
	batch.pinned_generated = false
	mut files := ['lib_vt.v', 'lib_vt_c.v']
	if d.cfg.target.wasm() { files << 'lib_allocator_wasm32.v' }
	source := d.stage_sources('vt', files)!
	mut args :=
		d.v_arguments(if d.cfg.target.wasm() { Artifact.wasm_module } else { Artifact.lib }, deps)!
	args << d.gcc_pgo_v_flags('libwitty-vt')
	args << ['-d', 'no_oniguruma', '-d', 'no_i18n', '-d', 'no_sentry']
	if !d.cfg.target.wasm() { args = args.filter(it != '-shared') }
	extension := if d.cfg.target.wasm() {
		'.wasm'
	} else if d.cfg.target.os == 'windows' {
		'.dll'
	} else if d.cfg.target.darwin() {
		'.0.1.0.dylib'
	} else {
		'.so.0.1.0'
	}
	output := d.artifact_path((if d.cfg.target.wasm() { 'witty-vt' } else { 'libwitty-vt' }) + extension)
	os.mkdir_all(os.dir(output))!
	mut linked := true
	if !d.cfg.target.wasm() {
		object := output + '.o'
		args << ['-is_o', '-cflags', '-fPIC', '-o', object, source]
		if background {
			worker := spawn d.background_v_compile(args, object)
			mut work_error := ''
			for work in while_compiling {
				work() or {
					work_error = err.msg()
					break
				}
			}
			worker.wait()!
			if work_error != '' { return error(work_error) }
			if !d.generated_files_are_pinned() {
				// Generators that produce other files: compile against theirs, as a build
				// that waits for them does.
				mut generated := args.clone()
				generated.insert(1, ['-d', 'generated_unicode_tables', '-d', 'generated_help_strings'])
				d.cached_v_compile(generated, object, map[string]string{})!
			}
			linked = d.link_library(object, output, deps, true)!
		} else {
			linked = d.compile_vt_object(args, object, output, deps)!
		}
	} else {
		loader := output.all_before_last('.wasm') + '.js'
		args << wasm_vt_link_flags(d.cfg.root, files)!
		args << ['-o', loader, source]
		checked_process(d.cfg.root, args)!
	}
	if !d.cfg.target.wasm() {
		d.install_file(output, 'lib/' + os.base(output))!
		if d.cfg.target.os != 'windows' {
			names := if d.cfg.target.darwin() {
				['libwitty-vt.dylib', 'libwitty-vt.0.dylib']
			} else {
				['libwitty-vt.so', 'libwitty-vt.so.0']
			}
			for name in names {
				path := os.join_path(d.cfg.prefix, 'lib', name)
				if os.exists(path) || os.is_link(path) { os.rm(path)! }
				os.symlink(os.base(output), path)!
			}
		}
		d.install_tree(os.join_path(d.cfg.root, 'include', 'witty'), 'include/witty', [])!
		pc_version := read_version_file(d.cfg.root) or { d.cfg.version }
		pc :=
			'prefix=\x24{pcfiledir}/../..\nincludedir=\x24{prefix}/include\nlibdir=\x24{prefix}/lib\n\n' +
			'Name: libwitty-vt\nURL: https://github.com/witty-terminal/witty\nDescription: Witty VT library\n' +
			'Version: ${pc_version}\nCflags: -I\x24{includedir}\nLibs: -L\x24{libdir} -lwitty-vt\n'
		d.install_text('share/pkgconfig/libwitty-vt.pc', pc)!
		if d.cfg.target.darwin() && (linked || !os.exists(output + '.dSYM')) {
			checked_process(d.cfg.root, ['dsymutil', output, '-o', output + '.dSYM'])!
		}
	} else {
		d.install_file(output, 'bin/witty-vt.wasm')!
		d.install_file(output.all_before_last('.wasm') + '.js', 'bin/witty-vt.js')!
	}
	return output
}

pub fn (d Driver) build_library(deps NativeDeps, static_ bool) !string {
	source := d.stage_sources('lib', ['main_c.v', 'embedded_c.v', 'embedded_c_darwin.v', 'config_c.v',
		'build_config.v'])!
	mut args := d.v_arguments(.lib, deps)!
	args << d.gcc_pgo_v_flags('libwitty')
	args = args.filter(it != '-shared')
	object := d.artifact_path('libwitty.o')
	os.mkdir_all(os.dir(object))!
	args << ['-is_o', '-cflags', '-fPIC', '-o', object, source]
	d.cached_v_compile(args, object, map[string]string{})!
	if !static_ {
		extension := if d.cfg.target.os == 'windows' {
			'.dll'
		} else if d.cfg.target.darwin() {
			'.dylib'
		} else {
			'.so'
		}
		output := d.artifact_path('libwitty' + extension)
		linked := d.link_library(object, output, deps, false)!
		if d.cfg.target.darwin() && (linked || !os.exists(output + '.dSYM')) {
			checked_process(d.cfg.root, ['dsymutil', output, '-o', output + '.dSYM'])!
		}
		return output
	}
	archive := d.artifact_path('libwitty.a')
	if os.exists(archive) { os.rm(archive)! }
	if d.cfg.target.darwin() {
		mut command := ['libtool', '-static', '-o', archive]
		command << deps.archives
		command << d.runtime_archive()!
		command << object
		checked_process(d.cfg.root, command)!
	} else {
		archiver := if d.cfg.lto != .none { d.lto_archiver() } else { d.cfg.target_tool('AR', 'ar') }
		checked_process(d.cfg.root, [archiver, 'rcs', archive, object])!
	}
	return archive
}

pub fn (d Driver) build_executable(deps NativeDeps) !string {
	if d.cfg.app_runtime != 'ui' { return error('the Witty executable requires the UI runtime') }
	if d.cfg.target.os == 'linux' && d.cfg.target.arch == host_target().arch
		&& os.exists('/etc/NIXOS') && os.getenv_opt('IN_NIX_SHELL') == none {
		return error('Detected building on and for NixOS outside of the Nix shell environment. Run nix develop -c v run tools/build.')
	}
	if d.cfg.target.os == 'vinix' {
		d.prepare_vinix_ui() or {
			os.rmdir_all(d.vinix_module_dir()) or {}
			return err
		}
	} else {
		checked_process(d.cfg.root, [d.cfg.compiler, 'run', '.github/scripts/install_ui.vsh'])!
	}
	defer {
		if d.cfg.target.os == 'vinix' { os.rmdir_all(d.vinix_module_dir()) or {} }
	}
	backend := d.app_backend()
	mut args := d.v_backend_arguments(.exe, deps, backend)!
	if !d.tinycc(backend) {
		args << d.gcc_pgo_v_flags('witty')
	}
	if d.cfg.target.os == 'macos' {
		args << macos_bundled_gc_options
		args << ['-ldflags', '-Wl,-dead_strip_dylibs']
		if d.cfg.mode in [.debug, .release_safe] && !d.tinycc(backend) {
			args << ['-d', 'mapped_embedded_fonts']
			// V reads font files into the heap in non-production builds.
			// Link them into read-only executable pages instead.
			for section, filename in {
				'__font_mono':     'JetBrainsMono-Variable.ttf'
				'__font_italic':   'JetBrainsMono-VariableItalic.ttf'
				'__font_symbols':  'SymbolsNerdFont-Regular.ttf'
				'__font_emoji':    'NotoColorEmoji.ttf'
				'__font_emoji_tx': 'NotoEmoji-Regular.ttf'
			} {
				path := os.join_path(d.cfg.root, 'font', 'res', filename)
				args << ['-ldflags', '-Xlinker -sectcreate -Xlinker __TEXT -Xlinker ${section} -Xlinker ' +
					compiler_argument(path)]
			}
		}
	} else if d.cfg.target.darwin() {
		args << ['-cflags', compiler_argument('-Wl,' + d.runtime_archive()!), '-ldflags',
			'-Wl,-dead_strip_dylibs']
	}
	if d.cfg.target.os == 'windows' {
		resource := d.artifact_path('witty-resource.o')
		os.mkdir_all(os.dir(resource))!
		checked_process(d.cfg.root, [os.getenv_opt('WINDRES') or { 'windres' },
			'-I', os.join_path(d.cfg.root, 'build_assets', 'dist', 'windows'),
			'-i', os.join_path(d.cfg.root, 'build_assets', 'dist', 'windows', 'witty.rc'),
			'-o', resource])!
		args << ['-ldflags', '-Xlinker ' + compiler_argument(resource), '-ldflags',
			'-Wl,--subsystem,windows', '-ldflags', '-static', '-ldflags', '-lwinpthread']
		if d.cfg.mode == .release_fast || d.cfg.lto != .none {
			// V's -prod compiles with -flto. MinGW's GNU ld cannot read LLVM
			// bitcode; LLVM's lld (LLVM MinGW's default linker) can.
			args << ['-ldflags', '-fuse-ld=lld']
		}
	}
	if d.cfg.steps == ['fastc'] {
		// TinyCC embeds the fonts and links through the native owner.
		output := d.artifact_path('witty-fastc')
		os.mkdir_all(os.dir(output))!
		args << ['-o', output, d.cfg.root]
		run_foreground(d.cfg.root, args, {'VFLAGS': '', 'VEXE': args[0]})!
		return output
	}
	output := d.artifact_path(buildcfg.cli_command + if d.cfg.target.os == 'windows' { '.exe' } else { '' })
	os.mkdir_all(os.dir(output))!
	args << ['-o', output, d.cfg.root]
	// VFLAGS often selects a C compiler for the C backend; FastC builds choose their own.
	mut environment := if backend == 'fastc' { {'VFLAGS': '', 'VEXE': args[0]} } else { map[string]string{} }
	if d.cfg.target.os == 'linux' && !d.tinycc(backend) {
		// V emits environment CFLAGS before every module's `#flag -l...`, so
		// `--as-needed` drops unused X11/GL/EGL/GLib DT_NEEDED entries in pure
		// sw_wayland builds while preserving every referenced library in OpenGL builds.
		existing := os.getenv('CFLAGS')
		if !existing.contains('--as-needed') {
			environment['CFLAGS'] = if existing.len > 0 { '${existing} -Wl,--as-needed' } else { '-Wl,--as-needed' }
		}
	}
	checked_process_env(d.cfg.root, args, environment, false) or {
		if d.cfg.target.os == 'linux'
			&& err.msg().split_into_lines().any(it.contains('unknown type name') && it.contains('_fn_ptr_')) {
			return error('V omitted callback typedefs from generated C. Update V (${d.cfg.compiler}) to the latest upstream revision and rebuild Witty.\n${err}')
		}
		return err
	}
	if value := d.cfg.patch_rpath {
		if value.len > 0 {
			checked_process(d.cfg.root, ['patchelf', '--set-rpath', value, output])!
		}
	}
	if d.cfg.target.os == 'linux' && d.cfg.renderer == 'software' && d.cfg.wayland {
		d.prune_unused_sw_wayland_needed(output)
	}
	if d.cfg.target.os == 'vinix' { d.verify_vinix_executable(output)! }
	if d.cfg.strip { checked_process(d.cfg.root, [d.cfg.target_tool('STRIP', 'strip'), output])! }
	return output
}

// GNU ld and gold evaluate --as-needed before --gc-sections, so dead functions
// pulled in by sokol/gg.canvas headers leave unused X11/EGL/GL DT_NEEDED entries
// in pure sw_wayland binaries. Prune them only after nm confirms zero dynamic
// references remain.
fn (d Driver) prune_unused_sw_wayland_needed(output string) {
	patchelf := resolve_executable('patchelf') or { return }
	nm := resolve_executable('nm') or { return }
	readelf := resolve_executable('readelf') or { return }
	needed_res := run_process(d.cfg.root, [readelf, '-d', output]) or { return }
	if needed_res.exit_code != 0 {
		return
	}
	dyn_res := run_process(d.cfg.root, [nm, '-D', '-u', output]) or { return }
	if dyn_res.exit_code != 0 {
		return
	}
	mut has_x := false
	mut has_gl := false
	mut has_egl := false
	mut has_wl_egl := false
	for line in dyn_res.output.split_into_lines() {
		parts := line.fields()
		if parts.len < 2 {
			continue
		}
		sym := parts[parts.len - 1]
		if sym.len >= 2 && sym[0] == `X` && sym[1] >= `A` && sym[1] <= `Z` {
			has_x = true
		} else if sym.starts_with('glX') || (sym.len >= 3 && sym[0] == `g` && sym[1] == `l`
			&& sym[2] >= `A` && sym[2] <= `Z`) {
			has_gl = true
		} else if sym.len >= 4 && sym.starts_with('egl') && sym[3] >= `A` && sym[3] <= `Z` {
			has_egl = true
		} else if sym.starts_with('wl_egl_') {
			has_wl_egl = true
		}
	}
	mut remove_args := []string{}
	for candidate in ['libX11.so.6', 'libXi.so.6', 'libXcursor.so.1', 'libXrandr.so.2',
		'libEGL.so.1', 'libGL.so.1', 'libwayland-egl.so.1'] {
		if !needed_res.output.contains('[${candidate}]') {
			continue
		}
		used := match candidate {
			'libX11.so.6', 'libXi.so.6', 'libXcursor.so.1', 'libXrandr.so.2' { has_x }
			'libGL.so.1' { has_gl }
			'libEGL.so.1' { has_egl }
			'libwayland-egl.so.1' { has_wl_egl }
			else { true }
		}
		if !used {
			remove_args << ['--remove-needed', candidate]
		}
	}
	if remove_args.len == 0 {
		return
	}
	mut cmd := [patchelf]
	cmd << remove_args
	cmd << output
	_ = run_process(d.cfg.root, cmd) or { return }
}

// link_library links a shared library unless the previous link ran the same command and
// none of its inputs changed since. It reports whether it linked.
fn (d Driver) link_library(object string, output string, deps NativeDeps, vt bool) !bool {
	cc_tool := d.cfg.target_tool('CC', 'clang')
	mut command := [cc_tool]
	command << d.cfg.sdk_arguments()!
	_, lto_ldflags := lto_compile_and_link_flags(d.cfg.lto, cc_tool, d.cfg.target.os)!
	_, pgo_ldflags := pgo_compile_and_link_flags(d.cfg.pgo, d.cfg.pgo_profile, cc_tool, d.cfg.target.os)!
	command << lto_ldflags
	command << pgo_ldflags
	command << [if d.cfg.target.darwin() { '-dynamiclib' } else { '-shared' }, '-o', output, object]
	mut vt_symbols := []string{}
	mut inputs := [object]
	if vt {
		vt_symbols = vt_exported_symbols(d.cfg.root, ['lib_vt.v', 'lib_vt_c.v'])!
	}
	if d.cfg.target.darwin() {
		command << ['-install_name', '@rpath/' +
			if vt { 'libwitty-vt.0.dylib' } else { os.base(output) }]
		if vt {
			command << ['-current_version', '0.1.0', '-compatibility_version', '0.1.0']
			exp_path := os.join_path(d.cache_path('staging', 'vt'), 'libwitty-vt.exp')
			os.mkdir_all(os.dir(exp_path))!
			mut exp_lines := []string{cap: vt_symbols.len}
			for sym in vt_symbols {
				exp_lines << '_' + sym
			}
			write_if_changed(exp_path, exp_lines.join('\n') + '\n')!
			command << ['-Wl,-exported_symbols_list,' + exp_path, '-Wl,-undefined,error']
			inputs << exp_path
		}
	} else if vt && d.cfg.target.os != 'windows' {
		map_path := os.join_path(d.cache_path('staging', 'vt'), 'libwitty-vt.map')
		os.mkdir_all(os.dir(map_path))!
		mut map_lines := ['WITTY_VT_1.0 {', '\tglobal:']
		for sym in vt_symbols {
			map_lines << '\t\t' + sym + ';'
		}
		map_lines << ['\tlocal:', '\t\t*;', '};', '']
		write_if_changed(map_path, map_lines.join('\n'))!
		command << [
			'-Wl,-soname,libwitty-vt.so.0',
			'-Wl,--version-script=' + map_path,
			'-Wl,--exclude-libs,ALL',
			'-Wl,--no-undefined',
		]
		inputs << map_path
		if d.cfg.mode in [.release_fast, .release_small] {
			command << '-Wl,--gc-sections'
		}
	} else if d.cfg.target.os == 'windows' {
		command << '-Wl,--export-all-symbols'
	}
	if d.cfg.strip {
		// Keep the shared library's public symbols available to callers.
		command << if d.cfg.target.darwin() { '-Wl,-x' } else { '-Wl,--strip-all' }
	}
	command << deps.archives
	command << deps.link_flags
	runtime := d.runtime_archive()!
	inputs << runtime
	command << runtime
	if vt && d.cfg.target.os == 'linux' {
		// The manual shared link bypasses V's sync module C dependencies.
		// Use an archive so backends that already emit TLS helpers don't duplicate them.
		sync_dir := os.join_path(os.dir(os.real_path(d.cfg.compiler)), 'vlib', 'sync')
		mut sync_args := d.cfg.sdk_arguments()!
		sync_lto_cflags, _ := lto_compile_and_link_flags(d.cfg.lto, cc_tool, d.cfg.target.os)!
		sync_pgo_cflags, _ := pgo_compile_and_link_flags(d.cfg.pgo, d.cfg.pgo_profile, cc_tool, d.cfg.target.os)!
		sync_args << sync_lto_cflags
		sync_args << sync_pgo_cflags
		helper := d.compile_native('v-sync', sync_dir, ['thread_helper.c'], NativeCompileOptions{
			compiler:  cc_tool
			arguments: sync_args
		}, ['-fPIC'])!
		command << [helper, '-Wl,-z,defs', '-Wl,-z,relro,-z,now']
		inputs << helper
	}
	if !d.cfg.target.darwin() && d.cfg.target.os != 'windows' {
		command << ['-lpthread', '-ldl', '-lm']
	}
	if is_current(output, command.join('\n')) {
		if vt {
			d.verify_vt_exported_symbols(output, vt_symbols)!
		}
		return false
	}
	forget_record(output)
	checked_process(d.cfg.root, command)!
	if vt {
		d.verify_vt_exported_symbols(output, vt_symbols)!
	}
	inputs << deps.archives
	save_record(output, command.join('\n'), inputs)!
	return true
}

fn (d Driver) verify_vt_exported_symbols(output string, expected []string) ! {
	host := host_target()
	if d.cfg.target.os != host.os || d.cfg.target.arch != host.arch {
		return
	}
	if d.cfg.target.os != 'linux' {
		return
	}
	nm := resolve_executable(d.cfg.target_tool('NM', 'nm')) or { return }
	res := run_process(d.cfg.root, [nm, '-D', '--defined-only', output]) or { return }
	if res.exit_code != 0 {
		return
	}
	mut expected_set := map[string]bool{}
	for sym in expected {
		expected_set[sym] = true
	}
	mut found_set := map[string]bool{}
	mut unexpected := []string{}
	for raw_line in res.output.split_into_lines() {
		fields := raw_line.fields()
		if fields.len < 2 {
			continue
		}
		sym_type := fields[fields.len - 2]
		sym_name := fields[fields.len - 1].all_before('@')
		if sym_type == 'A' && sym_name == 'WITTY_VT_1.0' {
			continue
		}
		if sym_name !in expected_set {
			unexpected << '${sym_type} ${sym_name}'
		} else {
			found_set[sym_name] = true
		}
	}
	if unexpected.len > 0 {
		return error('libwitty-vt exported non-ABI symbols: ${unexpected.join(', ')}')
	}
	mut missing := []string{}
	for sym in expected {
		if sym !in found_set {
			missing << sym
		}
	}
	if missing.len > 0 {
		return error('libwitty-vt is missing expected ABI exports: ${missing.join(', ')}')
	}
}

// Compiler runtime adaptation: use the selected V compiler's unchanged GC
// source with the artifact's target. A prebuilt host archive cannot be used
// in retargeted static libraries or XCFramework slices.
fn (d Driver) runtime_archive() !string {
	root := os.join_path(os.dir(os.real_path(d.cfg.compiler)), 'thirdparty', 'libgc')
	mut flags := ['-I' + os.join_path(root, 'include'), '-DGC_THREADS=1', '-DTHREAD_LOCAL_ALLOC=1',
		'-DGC_BUILTIN_ATOMIC=1', '-DALL_INTERIOR_POINTERS=1', '-DNO_EXECUTE_PERMISSION=1', '-fPIC']
	// MPROTECT_VDB only serves incremental collection, which V never enables,
	// and on Darwin it defines catch_exception_raise, which Breakpad also does.
	if d.cfg.target.darwin() { flags << '-DNO_MPROTECT_VDB=1' }
	if d.cfg.target.os == 'windows' { flags << ['-DGC_NOT_DLL=1', '-DGC_WIN32_THREADS=1'] }
	if d.cfg.target.os == 'freebsd' { flags << ['-DBUS_PAGE_FAULT=T_PAGEFLT', '-DUSE_MMAP'] }
	cc_tool := d.cfg.target_tool('CC', 'clang')
	mut args := d.cfg.sdk_arguments()!
	lto_cflags, _ := lto_compile_and_link_flags(d.cfg.lto, cc_tool, d.cfg.target.os)!
	pgo_cflags, _ := pgo_compile_and_link_flags(d.cfg.pgo, d.cfg.pgo_profile, cc_tool, d.cfg.target.os)!
	args << lto_cflags
	args << pgo_cflags
	return d.compile_native('v-runtime-gc', root, ['gc.c'], NativeCompileOptions{
		compiler:  cc_tool
		arguments: args
	}, flags)
}

pub fn wasm_vt_link_flags(root string, files []string) ![]string {
	return [
		'-ldflags', '-sSTANDALONE_WASM=1',
		'-ldflags', '--no-entry',
		'-ldflags', '-sMODULARIZE=1',
		'-ldflags', '-sEXPORT_NAME=GhosttyVT',
		// The selected V runtime rejects pointers in the first 64 KiB.
		// Place Wasm static data above that compiler-owned guard, too.
		'-ldflags', '-sGLOBAL_BASE=65536',
		// _vinit + terminal__gen_table allocate ~65 KiB of stack frames, which
		// overflows Emscripten's 64 KiB default stack into static .data/.bss.
		'-ldflags', '-sSTACK_SIZE=2097152',
		'-ldflags', '-sEXPORTED_RUNTIME_METHODS=HEAPU8,HEAPU16,HEAPU32',
		'-ldflags', '--js-library=' + compiler_argument(os.join_path(root, 'wasm_log', 'host.js')),
		'-ldflags', '-sALLOW_MEMORY_GROWTH=1',
		'-ldflags', wasm_export_argument(root, files)!,
	]
}

fn vt_exported_symbols(root string, files []string) ![]string {
	mut seen := map[string]bool{}
	mut symbols := []string{}
	for filename in files {
		for line in os.read_file(os.join_path(root, filename))!.split_into_lines() {
			if !line.starts_with("@[export: '") {
				continue
			}
			sym := line.all_after("@[export: '").all_before("'")
			if sym.len > 0 && sym !in seen {
				seen[sym] = true
				symbols << sym
			}
		}
	}
	symbols.sort()
	return symbols
}

// Zig @export has a named export list; Emscripten needs that same list at link
// time. Read the existing V export annotations rather than exporting private
// compiler or module symbols.
fn wasm_export_argument(root string, files []string) !string {
	raw := vt_exported_symbols(root, files)!
	mut symbols := []string{cap: raw.len}
	for sym in raw {
		symbols << "'_" + sym + "'"
	}
	return compiler_argument('-sEXPORTED_FUNCTIONS=[' + symbols.join(',') + ']')
}
