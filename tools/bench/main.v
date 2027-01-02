module main

import witty_bench
import app_startup

fn main() {
	app_startup.prepare()
	witty_bench.main() or {
		eprintln(err)
		exit(1)
	}
}
