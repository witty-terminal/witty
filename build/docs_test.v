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
		'web-config':           [gen_web_config(), '2b85e5e9e0002fe978d4a534ad1a52f14dc56d8ae2c250df8c8f9aee04eb1f26']
		'web-actions':          [gen_web_keybind_actions(), '3afb740ba6f9ce4b91b26a7202c5b7b28268a3b2cd38843617bb215177effa36']
		'man-actions':          [gen_actions(), 'b78dbfafbdf609b4ee4212c634dee81343928e2d1ff34f1843dc0f6e958aa025']
		'man-config-cli':       [gen_config(true), '801a4ee69ca859fa73ef55024a40a905fe2ccfe755411d325b61668e53f42deb']
		'man-config':           [gen_config(false), '897ff7781016cee1dddd1009966c09012eb0ca08955b5b18958081662caf0091']
		'man-keybinds':         [gen_keybind_actions(), '0e038dfb0e449902bf7b0494984d09fd2e1a3e28da297ed38009385f77f132f5']
		'witty-1':              [pinned_version(witty_1()), '446d4704e9ecca278ba645769d6d1d688497ec26a6be197fc47b257a52d9a2b6']
		'witty-5':              [pinned_version(witty_5()), 'b1b4f20c6a9fc3ab2bf3054477194acec7686178fb71beedea0022d783312ef9']
		'config-help-data':     [$embed_file('../configpkg/config_help.txt').to_string(), '2f79b1267e9de68738067a6c476c9f38bbe4f5c2fcf448fb580f33a7b20edc1f']
		'cli-action-help-data': [$embed_file('../cli/cli_action_help.txt').to_string(), 'f44819bc44da3cfb5ace5639a76c4cbae95f42df650d81e677a9f559131bb6fe']
	}
	for name, values in cases {
		actual := sha256.sum(values[0].bytes()).hex()
		assert actual == values[1], '${name} documentation differs: ${actual}'
	}
}

fn test_multi_key_hint_delay_has_its_own_help_record() {
	docs := help_strings.gen_config().entries
	hints := find_doc(docs, 'multi-key-hint-delay') or { panic('missing shortcut hint help') }
	assert hints.contains('`500ms`')
	assert hints.contains('`0` disables')
	undo := find_doc(docs, 'undo-timeout') or { panic('missing undo help') }
	assert !undo.contains('multi-key-hint-delay')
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
