module main

import docgen
import os

fn main() {
	if os.args.len != 2 { eprintln('NoAction'); exit(1) }
	text := match os.args[1] {
		'mdgen_witty_1' { docgen.witty_1() }
		'mdgen_witty_5' { docgen.witty_5() }
		'webgen_config' { docgen.gen_web_config() }
		'webgen_actions' { docgen.gen_web_keybind_actions() }
		'webgen_commands' { docgen.gen_web_actions() }
		else { eprintln('InvalidAction'); exit(1) }
	}
	mut stdout := os.stdout()
	stdout.write_string(text) or { eprintln(err); exit(1) }
}
