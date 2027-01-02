module main

import synthetic
import app_startup

fn main() {
	app_startup.prepare()
	synthetic.main() or {
		eprintln(err)
		exit(1)
	}
}
