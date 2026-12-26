#!/usr/bin/env -S v run

import flag
import time

const ui_revision = 'f4e1cfb82d6f304e5b59592506b6f50d58e0083e'

@[noreturn]
fn fail(msg string) {
	eprintln('install_ui.vsh: ${msg}')
	exit(1)
}

fn run_git(git_exe string, git_args []string) ! {
	mut p := new_process(git_exe)
	p.set_args(git_args)
	p.run()
	p.wait()
	code := p.code
	p.close()
	if code != 0 {
		return error('git ${git_args.join(' ')} failed with exit code ${code}')
	}
}

fn main() {
	mut fp := flag.new_flag_parser(args)
	fp.application('install_ui.vsh')
	fp.description('Fetch and pin the vlang/ui checkout into the local Witty UI module cache.')
	fp.usage_example('[MODULES_DIR]')
	fp.skip_executable()
	fp.limit_free_args(0, 1) or {
		eprintln(fp.usage())
		fail(err.msg())
	}
	positional := fp.finalize() or {
		eprintln(fp.usage())
		fail(err.msg())
	}

	root := dir(dir(dir(real_path(@FILE))))
	modules := if positional.len > 0 {
		positional[0]
	} else {
		join_path(root, '.witty-build', 'ui-modules')
	}
	destination := join_path(modules, 'ui')
	marker := join_path(destination, '.witty-ui')

	if is_file(marker) && (read_file(marker) or { '' }).trim_space() == ui_revision {
		return
	}

	if exists(destination) && !is_file(marker) {
		eprintln('UI cache path already exists: ${destination}')
		exit(1)
	}

	mkdir_all(modules) or { fail('failed to create ${modules}: ${err}') }
	temporary := join_path(modules, 'ui.${getpid()}.${time.now().unix_nano()}')
	mkdir_all(temporary) or { fail('failed to create temp dir ${temporary}: ${err}') }
	defer {
		if exists(temporary) {
			rmdir_all(temporary) or {}
		}
	}

	git_exe := find_abs_path_of_executable('git') or { fail('git not found in PATH') }
	source_env := getenv_opt('WITTY_UI_SOURCE') or { '' }
	source := if source_env != '' { source_env } else { 'https://github.com/vlang/ui.git' }

	run_git(git_exe, ['init', '--quiet', temporary]) or { fail(err.msg()) }
	run_git(git_exe, ['-C', temporary, 'fetch', '--quiet', '--depth', '1', source, ui_revision]) or {
		fail(err.msg())
	}
	run_git(git_exe, ['-C', temporary, '-c', 'core.autocrlf=false', 'checkout', '--quiet', '--detach',
		'FETCH_HEAD']) or { fail(err.msg()) }
	write_file(join_path(temporary, '.witty-ui'), '${ui_revision}\n') or {
		fail('failed to write UI revision marker: ${err}')
	}

	if is_file(marker) {
		rmdir_all(destination) or { fail('failed to replace existing UI cache: ${err}') }
	}
	mv(temporary, destination) or { fail('failed to move ${temporary} to ${destination}: ${err}') }
}
