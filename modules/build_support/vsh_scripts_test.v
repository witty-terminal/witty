module build_support

import os

const vsh_scripts = [
	'make.vsh',
	'.github/scripts/check_vt.vsh',
	'.github/scripts/ci_build.vsh',
	'.github/scripts/ci_test.vsh',
	'.github/scripts/install_ui.vsh',
	'.github/scripts/linux_render_parity.vsh',
	'.github/scripts/sign_macos.vsh',
	'.github/scripts/windows_smoke.vsh',
	'modules/build_support/reference_probes/render_parity/smoke_linux.vsh',
]

fn test_vsh_scripts_check_fmt_and_vet() ! {
	root := os.dir(os.dir(os.dir(@FILE)))
	compiler := os.getenv_opt('VEXE') or { resolve_executable('v')! }
	for rel in vsh_scripts {
		path := os.join_path(root, rel)
		assert os.is_file(path), 'missing script: ${rel}'
		checked_process(root, [compiler, '-check', path])!
		checked_process(root, [compiler, 'fmt', '-verify', path])!
		checked_process(root, [compiler, 'vet', path])!
	}
}
