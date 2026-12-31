module osc

fn parse_osc72_bytes(input string, term u8) ?KittyDnd {
	mut p := Parser.init(unsafe { nil })
	defer { p.deinit() }
	for ch in input.bytes() {
		p.next(ch)
	}
	cmd := p.end(term) or { return none }
	if cmd is KittyDnd {
		return cmd
	}
	return none
}

fn parse_osc72_alloc(input string, term u8) ?KittyDnd {
	mut p := Parser.init(voidptr(1))
	defer { p.deinit() }
	p.next_slice(input.bytes())
	cmd := p.end(term) or { return none }
	if cmd is KittyDnd {
		return cmd
	}
	return none
}

struct DndTestCase {
	raw     string
	kind    KittyDndType
	payload string
}

fn test_kitty_dnd_parse_all_types() {
	cases := [
		DndTestCase{'72;t=a;text/plain text/uri-list', .accept_drops, 'text/plain text/uri-list'},
		DndTestCase{'72;t=A', .stop_accepting_drops, ''},
		DndTestCase{'72;t=m:x=10:y=5:X=100:Y=80:o=3;text/plain', .drag_move, 'text/plain'},
		DndTestCase{'72;t=M:x=2:y=3:X=20:Y=30:o=1;text/uri-list', .drop, 'text/uri-list'},
		DndTestCase{'72;t=r:x=1:y=2:Y=7', .read_data, ''},
		DndTestCase{'72;t=R:x=1;EPERM:denied', .read_error, 'EPERM:denied'},
		DndTestCase{'72;t=o:x=1;1:abcdef', .offer, '1:abcdef'},
		DndTestCase{'72;t=p:x=0:m=1;SGVsbG8=', .present_data, 'SGVsbG8='},
		DndTestCase{'72;t=P:x=-1', .present_image_or_start, ''},
		DndTestCase{'72;t=e:y=0:m=0;YQ==', .drag_event, 'YQ=='},
		DndTestCase{'72;t=E:y=-1;EINVAL:bad', .drag_error, 'EINVAL:bad'},
		DndTestCase{'72;t=k:x=1:X=1:m=0;L3RtcA==', .uri_list_data, 'L3RtcA=='},
		DndTestCase{'72;t=q:i=42', .query, ''},
		DndTestCase{'72;t=Q:i=9', .query_alt, ''},
	]
	for case in cases {
		cmd := parse_osc72_alloc(case.raw, 0x1b) or {
			assert false, 'failed to parse ${case.raw}'
			return
		}
		assert cmd.dnd_type == case.kind
		assert cmd.payload == case.payload
		assert cmd.terminator == .st
	}
}

fn test_kitty_dnd_defaults_negative_coords_and_bel_terminator() {
	// Default t is accept_drops (`a`).
	d := parse_osc72_bytes('72;;text/plain', 0x07) or { panic('expected default t=a') }
	assert d.dnd_type == .accept_drops
	assert d.payload == 'text/plain'
	assert d.terminator == .bel

	// Negative coordinates and indices allowed on x, y, X, Y.
	leave := parse_osc72_bytes('72;t=m:x=-1:y=-1:X=0:Y=0:o=0', 0x07) or { panic('expected leave') }
	assert leave.x == -1
	assert leave.y == -1
	assert leave.big_x == 0
	assert leave.big_y == 0
	assert leave.operation == 0
	assert leave.terminator == .bel
	assert leave.encode() == '\x1b]72;t=m:o=0:x=-1:y=-1:X=0:Y=0\x07'
}

fn test_kitty_dnd_payload_4096_limit() {
	ok_payload := 'A'.repeat(max_dnd_payload_bytes)
	cmd := parse_osc72_alloc('72;t=p:x=0:m=1;${ok_payload}', 0x1b) or {
		panic('expected 4096-byte payload to succeed')
	}
	assert cmd.payload.len == 4096
	assert cmd.more

	too_long := 'A'.repeat(max_dnd_payload_bytes + 1)
	assert parse_osc72_alloc('72;t=p:x=0:m=1;${too_long}', 0x1b) == none
}

fn test_kitty_dnd_rejects_malformed_metadata() {
	bad := [
		'72;t=z',
		'72;t=ab',
		'72;m=2',
		'72;i=-1',
		'72;o=-1',
		'72;x=abc',
		'72;x=99999999999999',
		'72;k=1',
		'72;badentry',
		'72;t=a:',
		'72;t=',
	]
	for raw in bad {
		assert parse_osc72_alloc(raw, 0x1b) == none, 'expected rejection for ${raw}'
	}
}

fn test_kitty_dnd_machine_id_validation() {
	ver, hash := parse_dnd_machine_id('1:deadbeef0123') or { panic('expected valid machine id') }
	assert ver == 1
	assert hash == 'deadbeef0123'
	assert is_valid_dnd_machine_id('2:abc-DEF_123')
	assert !is_valid_dnd_machine_id('')
	assert !is_valid_dnd_machine_id('1:')
	assert !is_valid_dnd_machine_id(':abc')
	assert !is_valid_dnd_machine_id('0:abc')
	assert !is_valid_dnd_machine_id('x:abc')
	assert !is_valid_dnd_machine_id('1:bad space')
}
