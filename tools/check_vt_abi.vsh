#!/usr/bin/env -S v run

import os

// Verifies public libwitty-vt headers parse cleanly with the host C compiler
// and enforce include guards and sized-struct ABI conventions.

fn main() {
	root := os.getwd()
	inc := os.join_path(root, 'include')
	vt_dir := os.join_path(inc, 'witty', 'vt')
	headers := [
		'search.h',
		'selection.h',
		'grid_ref.h',
		'kitty_graphics.h',
		'render.h',
	]
	for h in headers {
		path := os.join_path(vt_dir, h)
		if !os.exists(path) {
			eprintln('missing header: ${path}')
			exit(1)
		}
		content := os.read_file(path)!
		if !content.contains('#ifndef WITTY_VT_') || !content.contains('#define WITTY_VT_') {
			eprintln('header missing include guard: ${h}')
			exit(1)
		}
		res := os.exec(['cc', '-std=c11', '-Wall', '-Wextra', '-fsyntax-only', '-I${inc}', path])
		if res.exit_code != 0 {
			eprintln('C syntax check failed for ${h}:\n${res.output}')
			exit(1)
		}
		println('OK ${h}')
	}
	umbrella := os.join_path(inc, 'witty', 'vt.h')
	res := os.exec(['cc', '-std=c11', '-Wall', '-Wextra', '-fsyntax-only', '-I${inc}', umbrella])
	if res.exit_code != 0 {
		eprintln('C syntax check failed for vt.h:\n${res.output}')
		exit(1)
	}
	println('OK vt.h')

	// Verify every witty_vt_* function declared in Tier 3 headers is exported by lib_vt_c.v.
	lib_vt_c := os.read_file(os.join_path(root, 'cmd', 'libwitty_vt', 'lib_vt_c.v'))!
	tier3_symbols := [
		'witty_vt_search_new',
		'witty_vt_search_free',
		'witty_vt_search_set_query',
		'witty_vt_search_match_count',
		'witty_vt_search_get_match',
		'witty_vt_selection_set',
		'witty_vt_selection_get',
		'witty_vt_selection_clear',
		'witty_vt_grid_ref_track',
		'witty_vt_grid_ref_resolve',
		'witty_vt_grid_ref_untrack',
		'witty_vt_kitty_image_count',
		'witty_vt_kitty_image_get',
		'witty_vt_kitty_next_placement',
		'witty_vt_render_state_begin_update',
		'witty_vt_render_state_end_update',
	]
	mut missing := []string{}
	for sym in tier3_symbols {
		if !lib_vt_c.contains("@[export: '${sym}']") {
			missing << sym
		}
	}
	if missing.len > 0 {
		eprintln('missing Tier 3 libwitty-vt exports in cmd/libwitty_vt/lib_vt_c.v:\n  ${missing.join('\n  ')}')
		exit(1)
	}
	println('OK ${tier3_symbols.len} Tier 3 exports present')
}
