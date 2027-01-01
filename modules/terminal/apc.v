module terminal

// ApcHandler parses Application Program Command sequences. The start, feed,
// and end methods are called by a terminal stream handler for APC actions.
pub struct ApcHandler {
mut:
	state ApcState = ApcStateInactive{}
}

pub struct ApcStateInactive {}

pub struct ApcStateIgnore {}

pub struct ApcStateIdentify {}

pub struct ApcStateKitty {
mut:
	parser CommandParser
}

// ApcState retains parser storage only while a Kitty graphics command is
// active, matching terminal/apc.zig's tagged State union.
pub type ApcState = ApcStateInactive | ApcStateIgnore | ApcStateIdentify | ApcStateKitty

fn apc_state_deinit(mut state ApcState) {
	match mut state {
		ApcStateInactive, ApcStateIgnore, ApcStateIdentify {}
		ApcStateKitty { state.parser.deinit() }
	}
}

// ApcCommand is the source's currently one-arm Command union. A struct is the
// lossless V representation of a union with exactly one possible active arm.
pub struct ApcCommand {
pub mut:
	kitty Command
}

// deinit frees any resources held by the parsed APC command.
pub fn (mut self ApcCommand) deinit() {
	self.kitty.deinit()
}

// deinit resets the APC handler and releases active parser state.
pub fn (mut self ApcHandler) deinit() {
	apc_state_deinit(mut self.state)
	self.state = ApcStateInactive{}
}

// start prepares the APC handler for a new incoming APC payload.
pub fn (mut self ApcHandler) start() {
	self.deinit()
	self.state = ApcStateIdentify{}
}

// feed processes a single byte of an active APC payload.
pub fn (mut self ApcHandler) feed(byte_val u8) {
	if self.state is ApcStateInactive {
		panic('ApcHandler.feed called while inactive')
	}
	if self.state is ApcStateIgnore {
		return
	}
	mut identified := ?ApcState(none)
	if self.state is ApcStateIdentify {
		identified = if byte_val == `G` && kitty_graphics {
			ApcState(ApcStateKitty{ parser: CommandParser.init() })
		} else {
			ApcState(ApcStateIgnore{})
		}
	}
	if next_state := identified {
		self.state = next_state
		return
	}

	mut invalid := false
	match mut self.state {
		ApcStateKitty {
			self.state.parser.feed(byte_val) or { invalid = true }
		}
		else {}
	}
	if invalid {
		apc_state_deinit(mut self.state)
		self.state = ApcStateIgnore{}
	}
}

// feed_slice processes a contiguous chunk of APC payload bytes in bulk.
pub fn (mut self ApcHandler) feed_slice(bytes []u8) {
	if self.state is ApcStateInactive {
		panic('ApcHandler.feed_slice called while inactive')
	}
	if self.state is ApcStateIgnore {
		return
	}
	for b in bytes {
		self.feed(b)
		if self.state is ApcStateIgnore {
			return
		}
	}
}

// end finalizes the active APC sequence and returns a parsed command if valid.
pub fn (mut self ApcHandler) end() ?ApcCommand {
	defer {
		apc_state_deinit(mut self.state)
		self.state = ApcStateInactive{}
	}

	if self.state is ApcStateInactive {
		panic('ApcHandler.end called while inactive')
	}
	match mut self.state {
		ApcStateKitty {
			command := self.state.parser.complete() or { return none }
			return ApcCommand{ kitty: command }
		}
		else {
			return none
		}
	}
}
