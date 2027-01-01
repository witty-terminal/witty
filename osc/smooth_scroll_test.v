module osc

fn parse_smooth_scroll_osc(input string, terminator u8) ?Command {
	mut p := Parser.init(unsafe { nil })
	for ch in input {
		p.next(ch)
	}
	return p.end(terminator)
}

fn test_osc2254_command_type_ordinal() {
	assert i32(CommandType.smooth_scroll) == 24
}

fn test_osc2254_define_scroll_remove_query() {
	def_cmd := parse_smooth_scroll_osc('2254;a=d:i=7:x=2:y=3:w=40:h=20', 0x1b) or {
		assert false, 'expected define command'
		return
	}
	assert def_cmd is SmoothScrollCommand
	d := def_cmd as SmoothScrollCommand
	assert d.action == .define
	assert d.id == 7
	assert d.x == 2
	assert d.y == 3
	assert d.width == 40
	assert d.height == 20
	assert d.terminator == .st

	scroll_cmd := parse_smooth_scroll_osc('2254;a=s:i=7:d=-18', 0x07) or {
		assert false, 'expected scroll command'
		return
	}
	s := scroll_cmd as SmoothScrollCommand
	assert s.action == .scroll
	assert s.id == 7
	assert s.delta_px == -18
	assert s.terminator == .bel

	pos_scroll := parse_smooth_scroll_osc('2254;a=s:i=7:d=+24', 0x1b) or {
		assert false, 'expected positive scroll command'
		return
	}
	assert (pos_scroll as SmoothScrollCommand).delta_px == 24

	remove_cmd := parse_smooth_scroll_osc('2254;a=r:i=7', 0x1b) or {
		assert false, 'expected remove command'
		return
	}
	assert (remove_cmd as SmoothScrollCommand).action == .remove
	assert (remove_cmd as SmoothScrollCommand).id == 7

	remove_all := parse_smooth_scroll_osc('2254;a=r', 0x1b) or {
		assert false, 'expected remove-all command'
		return
	}
	assert (remove_all as SmoothScrollCommand).action == .remove
	assert (remove_all as SmoothScrollCommand).id == 0

	query_cmd := parse_smooth_scroll_osc('2254;a=q:i=42', 0x07) or {
		assert false, 'expected query command'
		return
	}
	q := query_cmd as SmoothScrollCommand
	assert q.action == .query
	assert q.id == 42
	assert q.format_query_reply(true) == '\x1b]2254;a=q:ok=1:v=1:i=42\x07'
	assert q.format_query_reply(false) == '\x1b]2254;a=q:ok=0:v=1:i=42\x07'

	query_st := parse_smooth_scroll_osc('2254;a=q', 0x1b) or {
		assert false, 'expected st query command'
		return
	}
	assert (query_st as SmoothScrollCommand).format_query_reply(true) == '\x1b]2254;a=q:ok=1:v=1\x1b\\'
}

fn test_osc2254_ignores_unknown_keys_and_rejects_malformed() {
	// Unknown keys must be ignored cleanly without breaking parsing.
	with_unknown := parse_smooth_scroll_osc('2254;a=d:i=1:z=future:foo=bar:h=10', 0x1b) or {
		assert false, 'unknown keys should be ignored'
		return
	}
	d := with_unknown as SmoothScrollCommand
	assert d.action == .define
	assert d.id == 1
	assert d.height == 10

	// Malformed commands must return none cleanly.
	for bad in [
		'2254;',
		'2254;a=z:i=1',
		'2254;a=d',
		'2254;a=d:i=0',
		'2254;a=s',
		'2254;a=s:i=1',
		'2254;a=s::i=1:d=4',
		'2254;a=s:i=0:d=5',
		'2254;a=s:i=1:d=abc',
		'2254;a=s:i=1:d=99999999',
		'2254;a=s:i=1:d=-',
		'2254;noequals',
		'2254;=value',
		'2254;a=d:i=1:w=nope',
		'2254;a=d:i=1:x=99999',
		'225;a=q',
	] {
		assert parse_smooth_scroll_osc(bad, 0x1b) == none, 'expected rejection for: ${bad}'
	}
}

fn test_osc22_mouse_shape_unaffected() {
	cmd := parse_smooth_scroll_osc('22;pointer', 0x07) or {
		assert false, 'OSC 22 must remain intact'
		return
	}
	assert cmd is MouseShape
	assert (cmd as MouseShape).value == 'pointer'
}
