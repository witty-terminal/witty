module build

import crypto.sha256
import build_meta
import help_strings

// The build driver derives the version from git, so pin it before hashing the
// manual pages; otherwise their digests change with every commit.
fn pinned_version(page string) string {
	return page.replace('Version ${build_meta.version_string} ', 'Version 1.3.0-dev+0000000 ')
}

fn test_web_document_generators_match_witty_output() {
	cases := {
		'web-commands':         [gen_web_actions(), 'e8032fa34692f3f4dc51916d96b21fab9636709efdd9d65cf7859d1b1fc0f54d']
		'web-config':           [gen_web_config(), '89699af0cd9ac4486af50d97a0610a4f4bea3831221af0300c12323ebbfc9389']
		'web-actions':          [gen_web_keybind_actions(), '3afb740ba6f9ce4b91b26a7202c5b7b28268a3b2cd38843617bb215177effa36']
		'man-actions':          [gen_actions(), 'b78dbfafbdf609b4ee4212c634dee81343928e2d1ff34f1843dc0f6e958aa025']
		'man-config-cli':       [gen_config(true), 'd3b235c2c933bc524b3dd4dcac3a770a2b22efbac28f10741d09ae6b64c30d58']
		'man-config':           [gen_config(false), '7e5067390278cc8836e6d7805312dc4a518d6bd5cfe48d69aacd51fc53eab6e2']
		'man-keybinds':         [gen_keybind_actions(), '0e038dfb0e449902bf7b0494984d09fd2e1a3e28da297ed38009385f77f132f5']
		'witty-1':              [pinned_version(witty_1()), 'e5e10c599fdfcce63f98e8128483e1f15be1cfd6829e6582ac4d9f8a07b1afb6']
		'witty-5':              [pinned_version(witty_5()), 'bd82f41edd6ef95cbc24c591671914b6944f9982bc650f74eaa368edcd111f63']
		'config-help-data':     [$embed_file('../configpkg/config_help.txt').to_string(), '5038b15320c3d6f2196df1f80d18f46e431d4af752d3336f1c951299c476a5d1']
		'cli-action-help-data': [$embed_file('../cli/cli_action_help.txt').to_string(), 'f44819bc44da3cfb5ace5639a76c4cbae95f42df650d81e677a9f559131bb6fe']
	}
	for name, values in cases {
		actual := sha256.sum(values[0].bytes()).hex()
		assert actual == values[1], '${name} documentation differs: ${actual}'
	}
}

fn test_manpage_generators_cover_all_translated_records() {
	actions := gen_actions()
	assert actions.contains('**`--version`**')
	assert actions.contains('**`--help`**')
	assert actions.contains('**`+new-window`**')
	assert actions.contains('**`+init-config`**')
	assert actions.contains('**`+ssh`**')
	assert actions.count('**`') == 17

	config_cli := gen_config(true)
	config_file := gen_config(false)
	assert config_cli.count('**`--') == help_strings.config_keys.len
	assert config_file.count('**`') == help_strings.config_keys.len
	assert config_cli.contains('**`--font-family-bold`**\n\n')
	assert config_file.contains('**`font-family-bold`**\n\n')

	keybinds := gen_keybind_actions()
	assert keybinds.count('**`') == 82
	assert keybinds.contains('**`ignore`**')
	assert keybinds.contains('**`crash`**')

	page_1 := witty_1()
	page_5 := witty_5()
	assert page_1.starts_with('% WITTY(1) Version ${build_meta.version_string}')
	assert page_1.ends_with('**witty(5)**\n')
	assert page_5.starts_with('% WITTY(5) Version ${build_meta.version_string}')
	assert page_5.ends_with('**witty(1)**\n')
}

fn test_web_config_rewrites_code_and_callout_blocks() {
	result := gen_web_config()
	assert result.contains('## `font-family-bold`\n## `font-family-italic`\n')
	assert result.contains('```\nwitty +list-fonts\n```')
	assert result.contains('<Note>\n')
	assert result.contains('</Note>\n')
	assert result.contains('<Warning>\n')
	assert result.contains('</Warning>\n')
}
