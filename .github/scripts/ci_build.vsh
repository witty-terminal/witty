#!/usr/bin/env -S v run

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
		fp.application('ci_build.vsh')
		fp.description('Build Witty in CI via tools/build with release flags and Linux TinyCC bootstrap.')
		fp.usage_example('install [BUILD_OPTIONS...]')
		fp.skip_executable()
		println(fp.usage())
		return
	}

	mut pass_args := args[1..].clone()
	release_tag := getenv_opt('RELEASE_TAG') or { '' }
	if release_tag != '' {
		// Release builds default to the C backend on Linux for portable ReleaseFast output.
		runner_os := getenv_opt('RUNNER_OS') or { '' }
		is_linux_runner := if runner_os != '' {
			runner_os == 'Linux'
		} else {
			$if linux {
				true
			} $else {
				false
			}
		}
		if is_linux_runner && (getenv_opt('WITTY_BACKEND') or { '' }) == '' {
			setenv('WITTY_BACKEND', 'c', true)
		}
		version := if release_tag.starts_with('v') { release_tag[1..] } else { release_tag }
		pass_args << [
			'-Dversion-string=${version}',
			'-Doptimize=ReleaseFast',
			'-Dstrip=true',
		]
	}

	v_exe := resolve_v() or {
		eprintln('ci_build.vsh: ${err}')
		exit(1)
	}
	v_root := dir(v_exe)

	// On Linux the build tool compiles with V's bundled TinyCC; it is short-lived, so it runs
	// without the garbage collector, which TinyCC does not compile.
	mut tool_cc := []string{}
	$if linux {
		tcc := join_path(v_root, 'thirdparty', 'tcc', 'tcc.exe')
		if is_file(tcc) && is_executable(tcc) {
			tool_cc = ['-cc', 'tcc', '-gc', 'none']
		}
	}

	runner_temp := getenv_opt('RUNNER_TEMP') or { '' }
	if runner_temp == '' {
		eprintln('ci_build.vsh: RUNNER_TEMP is not set')
		exit(1)
	}

	mut root := getwd()
	$if windows {
		root = root.replace('\\', '/')
	}

	mut cmd_args := ['-b', 'c']
	cmd_args << tool_cc
	cmd_args << ['-path', '${root}/modules|@vlib|@vmodules', 'run', 'tools/build']
	cmd_args << pass_args
	cmd_args << ['--prefix', join_path(runner_temp, 'witty')]

	mut p := new_process(v_exe)
	p.set_args(cmd_args)
	p.run()
	p.wait()
	code := p.code
	p.close()
	exit(code)
}
