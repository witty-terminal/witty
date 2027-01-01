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
		'web-config':           [gen_web_config(), '049e4ef57ac4983d89dff0cac21783d4d383c01eb4626cac058c2e98bcffd1a9']
		'web-actions':          [gen_web_keybind_actions(), 'd4049d89ccd5f457b40ad907f5845e0712e245b4465eb68d7b1363a650a2e313']
		'man-actions':          [gen_actions(), 'b78dbfafbdf609b4ee4212c634dee81343928e2d1ff34f1843dc0f6e958aa025']
		'man-config-cli':       [gen_config(true), 'a71caaa2d763ee65caf9d545f1de836c69baf9429fe44591238ce205ffa5fb71']
		'man-config':           [gen_config(false), '84759b0166a4bdb1139f4a1a39e4291037332811bc989e561e5749c610eb118c']
		'man-keybinds':         [gen_keybind_actions(), 'ce181e98240390bac475388ab77a16f6550a3ea9e1be8f79094461c1004faed0']
		'witty-1':              [pinned_version(witty_1()), '4210fba65eafa8a6080d88f09ae80bc6b39359b0f7fc3337a16d2b269f2f6bee']
		'witty-5':              [pinned_version(witty_5()), 'd642476c2e851dab87316c10d973f8e0c0d21db3c254358bd719c893c42f2918']
		'config-help-data':     [$embed_file('../configpkg/config_help.txt').to_string(), 'ab526456e26e1adcfc7a5425df4829670869620481ab8dfcc86307bfb3e4bab7']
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
	assert keybinds.count('**`') == 85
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
