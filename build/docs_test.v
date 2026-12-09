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
		'web-commands':    [gen_web_actions(), '207e9e6a6b41124284eb38309ab3d587814c81604658d026830110c4ce08b62b']
		'web-config':      [gen_web_config(), '6ce236084c04140c2037a63e4b35cc966ca88aeffc849976d56d95169e2c1448']
		'web-actions':     [gen_web_keybind_actions(), '3afb740ba6f9ce4b91b26a7202c5b7b28268a3b2cd38843617bb215177effa36']
		'man-actions':     [gen_actions(), '44414377d1a221ac0e265bf76ebb7a038c656431248c50c1962eaa5488e3290c']
		'man-config-cli':  [gen_config(true), '0ddbdd0c2ab7b62c60e99b338a43c4042f3b4f3390f6f841f9d1d95daca90c57']
		'man-config':      [gen_config(false), '79cfeb3af9d8736bce00ef1fc2b29fc9d2294a4bf44eabed8e167e24062d473d']
		'man-keybinds':    [gen_keybind_actions(), '0e038dfb0e449902bf7b0494984d09fd2e1a3e28da297ed38009385f77f132f5']
		'witty-1':       [pinned_version(witty_1()), '25cf83a81039c2f4277d4dc75d782a481319eb6f347c829ae99dd798f9ec91b8']
		'witty-5':       [pinned_version(witty_5()), 'f3509860797dfb5a16b023617931acdb26394f210aefbb7e816e41eff82f6e9e']
		'config-help-data': [$embed_file('../configpkg/config_help.txt').to_string(), '297691f3f27940965d34869f1508a476b7e84e98d0ceb6b5e229be499d784213']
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
