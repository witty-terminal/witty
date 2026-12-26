#!/usr/bin/env -S v run

// Compile and run every *_test.v for the host target. Failures are collected
// and reported together; any failure fails the step.
import flag

fn resolve_v() !string {
	vexe := getenv_opt('VEXE') or { '' }
	if vexe != '' && is_file(vexe) {
		return real_path(vexe)
	}
	return find_abs_path_of_executable('v') or { error('v executable not found in PATH') }
}

fn main() {
	if args.len == 2 && args[1] in ['-h', '--help'] {
		mut fp := flag.new_flag_parser(args)
		fp.application('ci_test.vsh')
		fp.description('Compile and run all *_test.v suites via tools/build test.')
		fp.usage_example('[TEST_OPTIONS...]')
		fp.skip_executable()
		println(fp.usage())
		return
	}

	mut root := getwd()
	$if windows {
		root = root.replace('\\', '/')
	}

	ktf_path := join_path(root, 'build_support', 'known_test_failures.txt')
	if is_file(ktf_path) {
		ktf_text := read_file(ktf_path) or {
			eprintln('ci_test.vsh: failed to read ${ktf_path}: ${err}')
			exit(1)
		}
		mut active := []string{}
		for line in ktf_text.split_into_lines() {
			trimmed := line.all_before('#').trim_space()
			if trimmed != '' {
				active << trimmed
			}
		}
		if active.len > 0 {
			eprintln('build_support/known_test_failures.txt must be empty (no silent xfails):')
			for entry in active {
				eprintln('  ${entry}')
			}
			exit(1)
		}
	}

	mut pass_args := args[1..].clone()
	// Tests are Debug builds of the tip channel, as on branches, so on a release
	// tag checkout give them a -test prerelease of the normalized tag version.
	release_tag := getenv_opt('RELEASE_TAG') or { '' }
	if release_tag != '' {
		version := if release_tag.starts_with('v') { release_tag[1..] } else { release_tag }
		pass_args << '-Dversion-string=${version}-test'
	}

	v_exe := resolve_v() or {
		eprintln('ci_test.vsh: ${err}')
		exit(1)
	}

	mut cmd_args := ['-b', 'c', '-path', '${root}|@vlib|@vmodules', 'run', 'tools/build', 'test']
	cmd_args << pass_args

	mut p := new_process(v_exe)
	p.set_args(cmd_args)
	p.run()
	p.wait()
	code := p.code
	p.close()
	exit(code)
}
