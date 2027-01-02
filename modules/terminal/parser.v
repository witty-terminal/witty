module terminal

import osc

// --- Original Ghostty Comments Start: src/terminal/Parser.zig
//
// Source: /Users/alexander/code/3rd/ghostty/src/terminal/Parser.zig
//
// VT-series parser for escape and control sequences.
//
// This is implemented directly as the state machine described on
// vt100.net: https://vt100.net/emu/dec_ansi_parser
// States for the state machine
// Transition action is an action that can be taken during a state
// transition. This is more of an internal action, not one used by
// end users, typically.
// Action is the action that a caller of the parser is expected to
// take as a result of some input character.
// Draw character to the screen. This is a unicode codepoint.
// Execute the C0 or C1 function.
// Execute the CSI command. Note that pointers within this
// structure are only valid until the next call to "next".
// Execute the ESC command.
// Execute the OSC command.
// DCS-related events.
// APC data
// The list of separators used for CSI params. The value of the
// bit can be mapped to Sep. The index of this bit set specifies
// the separator AFTER that param. For example: 0;4:3 would have
// index 1 set.
// The separator used for CSI params.
// Implement formatter for logging
// Implement formatter for logging
// Implement formatter for logging. This is mostly copied from the
// std.fmt implementation, but we modify it slightly so that we can
// print out custom formats for some of our primitives.
// If this is the active field...
// Unicode
// Byte
// Note: we don't do ASCII (u8) because there are a lot
// of invisible characters we don't want to handle right
// now.
// All others do the default behavior
// Maximum number of intermediate characters during parsing. This is
// 4 because we also use the intermediates array for UTF8 decoding which
// can be at most 4 bytes.
// Maximum number of CSI parameters. This is arbitrary. Practically, the
// only CSI command that uses more than 3 parameters is the SGR command
// which can be infinitely long. 24 is a reasonable limit based on empirical
// data. This used to be 16 but Kakoune has a SGR command that uses 17
// parameters.
//
// We could in the future make this the static limit and then allocate after
// but that's a lot more work and practically its so rare to exceed this
// number. I implore TUI authors to not use more than this number of CSI
// params, but I suspect we'll introduce a slow path with heap allocation
// one day.
// Current state of the state machine
// Intermediate tracking.
// Param tracking, building
// Parser for OSC sequences
// Initialize our undefined fields so Valgrind can catch it.
// https://github.com/ziglang/zig/issues/19148
// Next consumes the next character c and returns the actions to execute.
// Up to 3 actions may need to be executed -- in order -- representing
// the state exit, transition, and entry actions.
// log.info("next: {x}", .{c});
// After generating the actions, we set our next state.
// When going from one state to another, the actions take place in this order:
//
// 1. exit action from old state
// 2. transition action
// 3. entry action to new state
// Exit depends on current state
// Entry depends on new state
// Finalize parameters
// Semicolon separates parameters. If we encounter a semicolon
// we need to store and move on to the next parameter.
// Ignore too many parameters
// Set param final value
// Reset current param value to 0
// A numeric value. Add it to our accumulator.
// Increment our accumulator index. If we overflow then
// we're out of bounds and we exit immediately.
// The client is expected to perform no action.
// Ignore too many parameters
// Finalize parameters if we have one
// We only allow colon or mixed separators for the 'm' command.
// This is from a Kakoune actual SGR sequence.
// This is from a Kakoune actual SGR sequence also.
// https://github.com/darrenstarr/VtNetCore/pull/14
// Saw this on HN, decided to add a test case because why not.
// Has to be +2 for the loops below
//
// --- Original Ghostty Comments End: src/terminal/Parser.zig

// VT Parser state machine based on Paul Williams' DEC-compatible parser.
// https://vt100.net/emu/dec_ansi_parser
//
// This implements the standard VT parser that processes a byte stream
// and produces actions (print, execute, csi_dispatch, esc_dispatch,
// osc_dispatch, dcs_hook, dcs_put, dcs_unhook, apc_start, apc_put,
// apc_end).

// Maximum number of CSI parameters.
pub const max_params = 24

// Maximum number of intermediate bytes.
pub const max_intermediate = 4

// ============================================================
// Parser state
// ============================================================

// ParserState represents the state of the VT parser state machine.
pub enum ParserState as u8 {
	ground
	escape
	escape_intermediate
	csi_entry
	csi_intermediate
	csi_param
	csi_ignore
	dcs_entry
	dcs_param
	dcs_intermediate
	dcs_passthrough
	dcs_ignore
	osc_string
	sos_pm_apc_string
}

// ============================================================
// Separator list for CSI params (tracks ; vs : separators)
// ============================================================

// SepList tracks whether each CSI parameter separator was a colon (:)
// vs semicolon (;). The bit at index N indicates the separator AFTER
// param N. A set bit means colon, unset means semicolon.
pub struct SepList {
mut:
	bits u32
}

// is_set reports whether parameter idx is followed by a colon separator.
pub fn (self SepList) is_set(idx uint) bool {
	assert idx < uint(max_params), 'CSI separator index exceeds MAX_PARAMS'
	return (self.bits & (u32(1) << u32(idx))) != 0
}

// set records that parameter idx is followed by a colon separator.
pub fn (mut self SepList) set(idx uint) {
	assert idx < uint(max_params), 'CSI separator index exceeds MAX_PARAMS'
	self.bits |= u32(1) << u32(idx)
}

// Sep identifies the separator following a CSI parameter.
pub enum Sep as u8 {
	semicolon = 0
	colon     = 1
}

// SepList.init_empty returns an empty SepList with all separator bits cleared.
pub fn SepList.init_empty() SepList {
	return SepList{}
}

// count returns the number of set bits, i.e. how many colon (:) separators
// were used. A non-zero count means at least one colon/mixed separator was
// present in the CSI parameters.
@[noalloc]
pub fn (self SepList) count() uint {
	mut c := uint(0)
	mut v := self.bits
	for v != 0 {
		v &= v - 1
		c += 1
	}
	return c
}

// ============================================================
// Parser action data types
// ============================================================

// CSIAction contains the data for a CSI dispatch action.
pub struct CSIAction {
pub:
	intermediates []u8
	params        []u16
	params_sep    SepList
	final_byte    u8
}

// ESCAction contains the data for an ESC dispatch action.
pub struct ESCAction {
pub:
	intermediates []u8
	final_byte    u8
}

// DCSAction contains the data for a DCS hook action.
pub struct DCSAction {
pub:
	intermediates []u8
	params        []u16
	final_byte    u8
}

// ============================================================
// Parser action
// ============================================================

// ParserActionType identifies the type of parser action.
pub enum ParserActionType as u8 {
	print_action
	execute_action
	csi_dispatch_action
	esc_dispatch_action
	osc_dispatch_action
	dcs_hook_action
	dcs_put_action
	dcs_unhook_action
	apc_start_action
	apc_put_action
	apc_end_action
}

// Draw character to the screen. This is a unicode codepoint.
pub struct ParserPrint {
pub:
	cp u32
}

// Execute the C0 or C1 function.
pub struct ParserExecute {
pub:
	code u8
}

// DCS-related events.
pub struct ParserDcsPut {
pub:
	code u8
}

pub struct ParserDcsUnhook {}

// APC data
pub struct ParserApcStart {}

pub struct ParserApcPut {
pub:
	code u8
}

pub struct ParserApcEnd {}

// ParserAction represents an action produced by the VT parser: the source's
// `Action` union. The CSI, ESC, OSC, and DCS variants carry their payload
// types directly.
pub type ParserAction = CSIAction
	| DCSAction
	| ESCAction
	| ParserApcEnd
	| ParserApcPut
	| ParserApcStart
	| ParserDcsPut
	| ParserDcsUnhook
	| ParserExecute
	| ParserPrint
	| osc.Command

// tag returns the tag of the active action variant.
@[noalloc]
pub fn (self ParserAction) tag() ParserActionType {
	return match self {
		ParserPrint { .print_action }
		ParserExecute { .execute_action }
		CSIAction { .csi_dispatch_action }
		ESCAction { .esc_dispatch_action }
		osc.Command { .osc_dispatch_action }
		DCSAction { .dcs_hook_action }
		ParserDcsPut { .dcs_put_action }
		ParserDcsUnhook { .dcs_unhook_action }
		ParserApcStart { .apc_start_action }
		ParserApcPut { .apc_put_action }
		ParserApcEnd { .apc_end_action }
	}
}


// ParserActions preserves the three ordered action positions returned by
// Parser.next. The pinned V compiler emits invalid C for a returned
// `[3]?ParserAction`, so the source tuple is represented by named fields.
pub struct ParserActions {
pub mut:
	exit_action       ?ParserAction
	transition_action ?ParserAction
	entry_action      ?ParserAction
}

// ============================================================
// Parser
// ============================================================

// Parser processes a stream of bytes according to the VT parser
// state machine and produces parser actions.
pub struct Parser {
pub mut:
	state ParserState = .ground

	// CSI/ESC/DCS parameter tracking
	params        []u16 = []u16{len: max_params}
	params_idx    u8
	param_acc     u16
	param_acc_idx u8
	params_sep    SepList

	intermediates     []u8 = []u8{len: max_intermediate}
	intermediates_idx u8

	// Parser for OSC sequences.
	osc_parser osc.Parser
}

// Parser.init initializes a parser and its OSC sub-parser.
pub fn Parser.init() Parser {
	return Parser{
		osc_parser: osc.Parser.init(unsafe { nil })
	}
}

// clear resets the parser's parameter accumulation state.
@[inline; noalloc]
fn (mut self Parser) clear() {
	self.intermediates_idx = 0
	self.params_idx = 0
	self.params_sep = SepList.init_empty()
	self.param_acc = 0
	self.param_acc_idx = 0
}

// deinit frees any allocated resources.
pub fn (mut self Parser) deinit() {
	self.osc_parser.deinit()
}

// next consumes the next character c and returns the actions to execute.
// Up to 3 actions may need to be executed -- in order -- representing the
// state exit, transition, and entry actions.
//
// This is driven by the DEC ANSI parse table (parse_table.v). Each optional
// slot preserves Ghostty's exit, transition, and entry action positions.
@[direct_array_access; inline]
pub fn (mut self Parser) next(c u8) ParserActions {
	if self.state == .ground {
		if c >= 0x20 && c <= 0x7f {
			return ParserActions{
				transition_action: ParserAction(ParserPrint{
					cp: u32(c)
				})
			}
		}
		if c < 0x20 && c != 0x1b {
			return ParserActions{
				transition_action: ParserAction(ParserExecute{
					code: c
				})
			}
		}
		if c >= 0xa0 {
			return ParserActions{}
		}
	}

	mut actions := ParserActions{}

	effect := table_lookup(c, self.state)
	next_state := effect.state
	action := effect.action

	// When going from one state to another, the actions take place in this
	// order:
	//   1. exit action from old state
	//   2. transition action
	//   3. entry action to new state

	// 1. Exit action from old state (only when the state changes).
	if self.state != next_state {
		match self.state {
			.osc_string {
				if cmd := self.osc_parser.end(c) {
					actions.exit_action = ParserAction(cmd)
				}
			}
			.dcs_passthrough {
				actions.exit_action = ParserDcsUnhook{}
			}
			.sos_pm_apc_string {
				actions.exit_action = ParserApcEnd{}
			}
			else {}
		}
	}

	// 2. Transition action.
	if a := self.do_action(action, c) {
		actions.transition_action = a
	}

	// 3. Entry action to new state (only when the state changes).
	if self.state != next_state {
		match next_state {
			.escape, .dcs_entry, .csi_entry {
				self.clear()
			}
			.osc_string {
				self.osc_parser.reset()
			}
			.dcs_passthrough {
				// build_dcs_hook_action finalizes the pending parameter
				// (mirrors Ghostty's inline dcs_hook entry action).
				actions.entry_action = self.build_dcs_hook_action(c)
			}
			.sos_pm_apc_string {
				actions.entry_action = ParserApcStart{}
			}
			else {}
		}
	}

	self.state = next_state
	return actions
}

// do_action performs a transition action, returning an action to append
// (or none). This mirrors Ghostty's doAction.
@[inline]
fn (mut self Parser) do_action(action TransitionAction, c u8) ?ParserAction {
	match action {
		.ta_none, .ta_ignore {
			return none
		}
		.ta_print {
			return ParserPrint{
				cp: u32(c)
			}
		}
		.ta_execute {
			return ParserExecute{
				code: c
			}
		}
		.ta_collect {
			self.collect(c)
			return none
		}
		.ta_param {
			self.process_csi_param_byte(c)
			return none
		}
		.ta_osc_put {
			self.osc_parser.next(c)
			return none
		}
		.ta_csi_dispatch {
			return self.build_csi_action(c)
		}
		.ta_esc_dispatch {
			return self.build_esc_action(c)
		}
		.ta_put {
			return ParserDcsPut{
				code: c
			}
		}
		.ta_apc_put {
			return ParserApcPut{
				code: c
			}
		}
	}
}

// ============================================================
// Helper methods
// ============================================================

// collect appends a CSI/ESC intermediate byte to the parser intermediate buffer.
@[direct_array_access; inline; noalloc]
fn (mut self Parser) collect(c u8) {
	if self.intermediates_idx >= max_intermediate {
		return
	}

	self.intermediates[self.intermediates_idx] = c
	self.intermediates_idx = self.intermediates_idx + 1
}

// process_csi_param_byte handles a digit, semicolon, or colon in CSI param state.
@[direct_array_access; inline; noalloc]
fn (mut self Parser) process_csi_param_byte(c u8) {
	if c >= 0x30 && c <= 0x39 {
		// Digit
		// Saturating multiply and add.
		v := u32(self.param_acc) * 10 + u32(c - 0x30)
		self.param_acc = if v > 65535 { u16(65535) } else { u16(v) }

		// Saturate digit counter so >=256 digits still finalize the parameter.
		if self.param_acc_idx < 255 {
			self.param_acc_idx = self.param_acc_idx + 1
		}
	} else if c == 0x3A || c == 0x3B {
		// Colon or semicolon separator
		if self.params_idx < max_params {
			self.params[self.params_idx] = self.param_acc
			if c == 0x3A {
				self.params_sep.bits = self.params_sep.bits | (u32(1) << u32(self.params_idx))
			}
			self.params_idx = self.params_idx + 1
			self.param_acc = 0
			self.param_acc_idx = 0
		}
	}
}

// build_csi_action creates a CSI dispatch action from the current parser state.
@[direct_array_access]
fn (mut self Parser) build_csi_action(final_byte u8) ?ParserAction {
	// Ignore too many parameters: if we've hit the max, the whole sequence
	// is dropped (matches Ghostty).
	if self.params_idx >= max_params {
		return none
	}

	// Finalize params: add accumulator if digits were seen
	if self.param_acc_idx > 0 {
		self.params[self.params_idx] = self.param_acc
		self.params_idx += 1
	}

	// We only allow colon or mixed separators for the 'm' command.
	// If any colon separator was used for a non-'m' command, we discard
	// the sequence entirely (no dispatch). This matches Ghostty and is
	// derived from real-world Kakoune SGR sequences.
	if final_byte != u8(`m`) && self.params_sep.count() > 0 {
		return none
	}

	intermediates := if self.intermediates_idx == 0 {
		[]u8{}
	} else {
		self.intermediates[..int(self.intermediates_idx)].clone()
	}
	params := if self.params_idx == 0 {
		[]u16{}
	} else {
		self.params[..int(self.params_idx)].clone()
	}
	return CSIAction{
			intermediates: intermediates
			params: params
			params_sep: self.params_sep
			final_byte: final_byte
		}
}

// build_esc_action creates an ESC dispatch action from the current parser state.
@[direct_array_access]
fn (mut self Parser) build_esc_action(final_byte u8) ParserAction {
	intermediates := if self.intermediates_idx == 0 {
		[]u8{}
	} else {
		self.intermediates[..int(self.intermediates_idx)].clone()
	}
	return ESCAction{
			intermediates: intermediates
			final_byte: final_byte
		}
}

// build_dcs_hook_action creates a DCS hook action from the current parser state.
@[direct_array_access]
fn (mut self Parser) build_dcs_hook_action(final_byte u8) ParserAction {
	if self.param_acc_idx > 0 && self.params_idx < max_params {
		self.params[self.params_idx] = self.param_acc
		self.params_idx += 1
	}

	intermediates := if self.intermediates_idx == 0 {
		[]u8{}
	} else {
		self.intermediates[..int(self.intermediates_idx)].clone()
	}
	params := if self.params_idx == 0 {
		[]u16{}
	} else {
		self.params[..int(self.params_idx)].clone()
	}
	return DCSAction{
			intermediates: intermediates
			params: params
			final_byte: final_byte
		}
}
