module main

import crypto.sha256

fn test_build_data_action_names_match_source_spellings() {
	assert sizeof(BuildDataAction) == 1
	assert [BuildDataAction.bash, .fish, .zsh, .sublime, .vim_syntax, .vim_ftdetect,
		.vim_ftplugin, .vim_compiler, .terminfo].map(u8(it)) == [u8(0), 1, 2, 3, 4, 5,
		6, 7, 8]
	// These are the `+action` spellings main_build_data.zig accepts.
	assert BuildDataAction.bash.name() == 'bash'
	assert BuildDataAction.fish.name() == 'fish'
	assert BuildDataAction.zsh.name() == 'zsh'
	assert BuildDataAction.sublime.name() == 'sublime'
	assert BuildDataAction.vim_syntax.name() == 'vim-syntax'
	assert BuildDataAction.vim_ftdetect.name() == 'vim-ftdetect'
	assert BuildDataAction.vim_ftplugin.name() == 'vim-ftplugin'
	assert BuildDataAction.vim_compiler.name() == 'vim-compiler'
	assert BuildDataAction.terminfo.name() == 'terminfo'
}

fn test_build_data_action_parses_with_and_without_plus() {
	assert build_data_action('terminfo')? == .terminfo
	assert build_data_action('+terminfo')? == .terminfo
	assert build_data_action('+vim-ftplugin')? == .vim_ftplugin
	assert build_data_action('bash')? == .bash
	assert build_data_action('+fish')? == .fish
	assert build_data_action('zsh')? == .zsh
	assert build_data_action('nonsense') == none
}

fn test_generate_build_data_emits_each_artifact() {
	terminfo_src := generate_build_data(.terminfo)
	assert terminfo_src.starts_with('xterm-witty|witty|Witty,\n')
	assert terminfo_src.contains('\tam,\n')

	assert generate_build_data(.sublime).starts_with('%YAML 1.2\n')
	assert generate_build_data(.vim_syntax).starts_with('" Vim syntax file\n')
	assert generate_build_data(.vim_ftdetect).contains('setf witty')
	assert generate_build_data(.vim_ftplugin).contains('let b:did_ftplugin = 1')
	assert generate_build_data(.vim_compiler).contains('let current_compiler = "witty"')
}

fn test_generate_build_data_matches_witty_artifacts() {
	// Hashes pin the generated Witty artifacts.
	expected := {
		BuildDataAction.bash:         '3f988a153937cb11436a28e575650c6f318456d24b4ea959712a4eeb4cb218a5'
		BuildDataAction.fish:         '589cdfb2ad85e6f8afa705ac1938a5f66a9fdb89adfe9fdda085f638294b7275'
		BuildDataAction.zsh:          '53de9ef531ed64274337a82094cce3e76b461e439e53090c1be0b146cd86d34c'
		BuildDataAction.sublime:      '839d691f44df94a5add9c47fa0a4cd6cebae8ffbbd5bce67f2a8e8fa80fcf2e5'
		BuildDataAction.vim_syntax:   '533dba6b27034824c406ea8d4719e7c8bc22cec1e7b7554d36357982972bbb94'
		BuildDataAction.vim_ftdetect: '0d39522cbe44c40eeed72e7474dccd157f20130a4d1e73ac383e0f6556277076'
		BuildDataAction.vim_ftplugin: '90b46564eac99d4ad50e79ff07e57bb5d1df7c416baaed4580bf87f0463e0c82'
		BuildDataAction.vim_compiler: '137e96714e6adf30d7f31eac1a71c27064c371c57fce734333bcd2e823a2afce'
		BuildDataAction.terminfo:     '8e42d6d7f3538d6928a44b48e2b06195ee998f30b7af6074ad38fe17433b48c2'
	}
	for action, digest in expected {
		actual := sha256.sum(generate_build_data(action).bytes()).hex()
		assert actual == digest, '${action.name()} output changed'
	}
}
