module agent

import json2

fn test_encode_agent_key_sequences() ! {
	assert encode_agent_key('c', ['ctrl'], 'press')! == [u8(0x03)]
	assert encode_agent_key('tab', ['shift'], 'press')! == [u8(0x1b), `[`, `Z`]
	assert encode_agent_key('enter', ['alt'], 'press')! == [u8(0x1b), 0x0d]
	assert encode_agent_key('up', [], 'press')! == [u8(0x1b), `[`, `A`]
	assert encode_agent_key('right', ['ctrl'], 'press')! == '\x1b[1;5C'.bytes()
	assert encode_agent_key('f5', [], 'press')! == '\x1b[15~'.bytes()

	if _ := encode_agent_key('enter', [], 'release') {
		assert false, 'expected release action rejection'
	}
	if _ := encode_agent_key('c', ['bogus'], 'press') {
		assert false, 'expected unknown modifier rejection'
	}
}

fn test_mcp_exposes_screenshot_send_key_blocks_and_resources() ! {
	ro_names := mcp_tool_catalog(false).map(it.name)
	assert 'terminal_screenshot' in ro_names
	assert 'session_blocks' in ro_names
	assert 'session_send_key' !in ro_names

	rw_names := mcp_tool_catalog(true).map(it.name)
	assert 'session_send_key' in rw_names

	mut srv := McpServer.new_with_options('', false)
	defer {
		srv.deinit()
	}
	resp := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"session_send_key","arguments":{"key":"c","mods":["ctrl"]}}}') or {
		panic('expected error response')
	}
	decoded := json2.decode[json2.Any](resp)!.as_map()
	result := decoded['result']!.as_map()
	assert result['isError']!.bool()

	res_list := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":2,"method":"resources/list"}') or {
		panic('expected resources/list response')
	}
	assert res_list.contains('"resources"')
}

fn test_asciinema_v2_v3_roundtrip_and_deterministic_replay() ! {
	hdr := CastHeader{
		version:   2
		width:     80
		height:    24
		timestamp: 1700000000
		title:     'demo'
	}
	events := [
		CastEvent{ time: 0.1, kind: 'o', data: 'hello ' },
		CastEvent{ time: 0.35, kind: 'o', data: '\x1b[1;32mwitty\x1b[0m\r\n' },
		CastEvent{ time: 0.6, kind: 'o', data: 'done' },
	]

	v2 := encode_cast_v2(hdr, events)
	r2 := replay_cast_to_terminal(v2)!
	assert r2.header.version == 2
	assert r2.event_count == 3
	assert r2.text.contains('hello witty')
	assert r2.text.contains('done')

	v3 := encode_cast_v3(hdr, events)
	r3 := replay_cast_to_terminal(v3)!
	assert r3.header.version == 3
	assert r3.event_count == 3
	assert r3.text == r2.text
	assert r3.cursor_x == r2.cursor_x
	assert r3.cursor_y == r2.cursor_y
}
