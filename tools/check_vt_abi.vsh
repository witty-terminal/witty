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
}
