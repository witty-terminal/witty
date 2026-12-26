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
		'web-commands':         [gen_web_actions(), 'fdd596a222503608cda059742603a447ee07280df799913b8b84d9377220eaee']
		'web-config':           [gen_web_config(), 'cc84a984e5573261922757121ef0915ae454695d6ccf27867704348b68dcefa2']
		'web-actions':          [gen_web_keybind_actions(), '3afb740ba6f9ce4b91b26a7202c5b7b28268a3b2cd38843617bb215177effa36']
		'man-actions':          [gen_actions(), '470cba4c529246be1be5881f36c55bf7220034c79d05e853a375c5da32aa560c']
		'man-config-cli':       [gen_config(true), '29c76ae12e44f78065071832a71a566f844847f599f1c6c8069616fe4a9b07a6']
		'man-config':           [gen_config(false), '2bf344b2f3c9a89dd91db0d2e419db59a11a8499888559e02005a1254e376633']
		'man-keybinds':         [gen_keybind_actions(), '0e038dfb0e449902bf7b0494984d09fd2e1a3e28da297ed38009385f77f132f5']
		'witty-1':              [pinned_version(witty_1()), '1780a6977c51074aa0bde0a8bcb73dc52368fc3a4a1182dced15779179256426']
		'witty-5':              [pinned_version(witty_5()), '7d23f2069ece139cf93f6d7d859a29acf82235389e714cc526f54bd5b02e50de']
		'config-help-data':     [$embed_file('../configpkg/config_help.txt').to_string(), '2977d6993aefddc548b7d8b97c6947488b618ab65f6c3ed9765ec10ddaae0f37']
		'cli-action-help-data': [$embed_file('../cli/cli_action_help.txt').to_string(), 'aba7a5d3244da2e79d0a8acbfcffbebbd4e07c95daf43caa1c15814f3646fd63']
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
	assert actions.count('**`') == 15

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
