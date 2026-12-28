module build_support

import buildcfg
import os
import strings

// find_llvm_profdata locates llvm-profdata matching cc when possible, falling back to PATH.
pub fn find_llvm_profdata(cc string) !string {
	if tool := os.getenv_opt('LLVM_PROFDATA') {
		return resolve_executable(tool)
	}
	if resolved := resolve_executable(cc) {
		sibling := os.join_path(os.dir(os.real_path(resolved)), 'llvm-profdata')
		if os.is_executable(sibling) {
			return sibling
		}
	}
	return resolve_executable('llvm-profdata') or {
		return error('llvm-profdata not found (required to merge Clang PGO profiles)')
	}
}

// write_pgo_training_corpus writes deterministic headless VT workloads for Clang PGO training.
pub fn write_pgo_training_corpus(dir string) ![]string {
	os.mkdir_all(dir)!
	mut files := []string{}

	ascii_path := os.join_path(dir, 'dense_ascii.vt')
	mut ascii_buf := strings.new_builder(512 * 1024)
	ascii_line := '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz!@#%^&*()_+-=\r\n'
	for _ in 0 .. 6000 {
		ascii_buf.write_string(ascii_line)
	}
	os.write_file(ascii_path, ascii_buf.str())!
	files << ascii_path

	sgr_path := os.join_path(dir, 'sgr_color_flood.vt')
	mut sgr_buf := strings.new_builder(512 * 1024)
	for i in 0 .. 8000 {
		r := (i * 17) % 256
		g := (i * 31) % 256
		b := (i * 47) % 256
		r2 := (255 - r) % 256
		sgr_buf.write_string('\x1b[38;2;${r};${g};${b};48;2;${r2};${g};${b}mWittyVT')
		if i % 16 == 15 {
			sgr_buf.write_string('\x1b[0m\r\n')
		}
	}
	sgr_buf.write_string('\x1b[0m\r\n')
	os.write_file(sgr_path, sgr_buf.str())!
	files << sgr_path

	unicode_path := os.join_path(dir, 'unicode_grapheme.vt')
	mut uni_buf := strings.new_builder(256 * 1024)
	uni_line := '日本語テスト cafe\u0301 \u250c\u2500\u2500\u2510 \U0001f469\u200d\U0001f469\u200d\U0001f467\u200d\U0001f466 \u2713 \u2192\r\n'
	for _ in 0 .. 4000 {
		uni_buf.write_string(uni_line)
	}
	os.write_file(unicode_path, uni_buf.str())!
	files << unicode_path

	tui_path := os.join_path(dir, 'alt_screen_tui.vt')
	mut tui_buf := strings.new_builder(256 * 1024)
	tui_buf.write_string('\x1b[?1049h\x1b[2J')
	for frame in 0 .. 250 {
		for row in 1 .. 25 {
			col := ((frame + row) % 40) + 1
			tui_buf.write_string('\x1b[${row};${col}H\x1b[K\x1b[1;36mpane\x1b[0m line ${row}')
		}
	}
	tui_buf.write_string('\x1b[?1049l')
	os.write_file(tui_path, tui_buf.str())!
	files << tui_path

	return files
}

// build_pgo runs a two-pass Clang ThinLTO + PGO build: instrumented training against a
// deterministic headless VT corpus, llvm-profdata merge, and final optimized install.
pub fn (d Driver) build_pgo() ! {
	host := host_target()
	if d.cfg.target.wasm() || d.cfg.target.os == 'vinix' {
		return error('PGO is not supported for target ${d.cfg.target.os}')
	}
	if d.cfg.target.os != host.os || d.cfg.target.arch != host.arch {
		return error('two-pass PGO requires a native host target (got ${d.cfg.target.arch}-${d.cfg.target.os})')
	}
	cc := d.cfg.target_tool('CC', 'clang')
	lto := if d.cfg.lto == .none { LtoMode.thin } else { d.cfg.lto }
	lto_compile_and_link_flags(lto, cc, d.cfg.target.os)!
	pgo_compile_and_link_flags(.generate, '/tmp', cc, d.cfg.target.os)!
	llvm_profdata := find_llvm_profdata(cc)!

	mode := if d.cfg.mode == .debug { Mode.release_fast } else { d.cfg.mode }
	strip := if d.cfg.mode == .debug { true } else { d.cfg.strip }

	pgo_root := d.cache_path('pgo')
	raw_dir := os.join_path(pgo_root, 'raw')
	corpus_dir := os.join_path(pgo_root, 'corpus')
	stage_prefix := os.join_path(pgo_root, 'stage-prefix')
	profdata := if d.cfg.pgo_profile.len > 0 {
		d.cfg.pgo_profile
	} else {
		os.join_path(pgo_root, 'witty.profdata')
	}

	if os.exists(raw_dir) { os.rmdir_all(raw_dir)! }
	if os.exists(corpus_dir) { os.rmdir_all(corpus_dir)! }
	if os.exists(stage_prefix) { os.rmdir_all(stage_prefix)! }
	os.mkdir_all(raw_dir)!
	os.mkdir_all(corpus_dir)!
	os.mkdir_all(os.dir(profdata))!

	corpus_files := write_pgo_training_corpus(corpus_dir)!
	sample_cfg := os.join_path(corpus_dir, 'sample.conf')
	os.write_file(sample_cfg, 'font-size = 13\nscrollback-limit = 10000\n')!

	gen_cfg := Config{
		...d.cfg
		prefix:           stage_prefix
		mode:             mode
		lto:              lto
		pgo:              .generate
		pgo_profile:      raw_dir
		strip:            false
		emit_bench:       true
		emit_docs:        false
		emit_macos_app:   false
		emit_xcframework: false
	}
	(Driver{ cfg: gen_cfg }).install()!

	exe_ext := if d.cfg.target.os == 'windows' { '.exe' } else { '' }
	bench_exe := os.join_path(stage_prefix, 'bin', 'witty-bench' + exe_ext)
	train_env := {
		'LLVM_PROFILE_FILE': os.join_path(raw_dir, 'witty-%p-%m.profraw')
	}
	for corpus_file in corpus_files {
		checked_process_env(d.cfg.root, [bench_exe, '+terminal-stream', '--data=' + corpus_file],
			train_env, false)!
	}
	checked_process_env(d.cfg.root, [bench_exe, '+screen-clone', '--mode=clone',
		'--data=' + corpus_files.last()], train_env, false)!
	if gen_cfg.emit_exe {
		witty_exe := os.join_path(stage_prefix, 'bin', buildcfg.cli_command + exe_ext)
		if os.is_file(witty_exe) {
			checked_process_env(d.cfg.root, [witty_exe, '--help'], train_env, false)!
			checked_process_env(d.cfg.root, [witty_exe, '+version'], train_env, false)!
			checked_process_env(d.cfg.root, [witty_exe, '+validate-config',
				'--config-file=' + sample_cfg], train_env, false)!
		}
	}

	raw_files := os.walk_ext(raw_dir, '.profraw')
	if raw_files.len == 0 {
		return error('PGO training produced no .profraw files in ${raw_dir}')
	}
	mut merge_cmd := [llvm_profdata, 'merge', '-output=' + profdata]
	merge_cmd << raw_files
	checked_process(d.cfg.root, merge_cmd)!

	use_cfg := Config{
		...d.cfg
		mode:        mode
		lto:         lto
		pgo:         .use
		pgo_profile: profdata
		strip:       strip
	}
	(Driver{ cfg: use_cfg }).install()!

	os.rmdir_all(raw_dir) or {}
	os.rmdir_all(corpus_dir) or {}
	os.rmdir_all(stage_prefix) or {}
}
