module agent

import apprt
import build_meta
import json2
import os
import terminal

fn windows_test_shell() string {
	windir := os.getenv_opt('WINDIR') or { r'C:\Windows' }
	return os.join_path(windir, 'System32', 'cmd.exe')
}

fn wait_timeout_ms_for_platform() int {
	$if windows {
		return 30000
	}
	return 4000
}

fn test_resolve_agent_term_honest_fallback() {
	tmp := os.join_path(os.temp_dir(), 'witty_w33_terminfo_${os.getpid()}')
	os.mkdir_all(tmp) or {}
	defer {
		os.rmdir_all(tmp) or {}
	}
	// When xterm-witty is not installed, fall back honestly to xterm-256color.
	// Note: system terminfo might have xterm-witty on some hosts, so check explicit helper behavior.
	assert !has_terminfo_entry('definitely-missing-terminfo-w33', [tmp])
	if !has_terminfo_entry('xterm-witty', [tmp]) {
		assert resolve_agent_term('', tmp) == 'xterm-256color'
	}
	assert resolve_agent_term('vt100', tmp) == 'vt100'
}

fn test_osc133_unknown_honesty_and_explicit_lifecycle() {
	mut tracker := BlockTracker.new(BlockTrackerConfig{})
	// Even if a prompt prints '$ 0' text, without OSC 133 command status must remain 'unknown'.
	no_osc := command_lifecycle_from_tracker(&tracker, '/tmp')
	assert !no_osc.has_osc133
	assert no_osc.status == 'unknown'
	assert !no_osc.has_exit_code
	assert no_osc.cwd == '/tmp'

	// Explicit OSC 133 A -> B -> C -> D;42 updates status & exit_code honestly.
	tracker.handle_osc133_raw('A', 100, 0) or { panic(err) }
	tracker.handle_osc133_raw('B', 110, 0) or { panic(err) }
	tracker.set_command_text('false')
	tracker.handle_osc133_raw('C', 120, 0) or { panic(err) }
	running := command_lifecycle_from_tracker(&tracker, '/tmp')
	assert running.has_osc133
	assert running.status == 'running'
	assert !running.has_exit_code

	tracker.handle_osc133_raw('D;42', 145, 1) or { panic(err) }
	done := command_lifecycle_from_tracker(&tracker, '/tmp')
	assert done.has_osc133
	assert done.status == 'completed'
	assert done.has_exit_code
	assert done.exit_code == 42
}

fn test_observation_history_diff_and_missed_resync() {
	mut hist := ObservationHistory.new(2)
	s1 := ObservationSnapshot{
		session_id: 'diff-test'
		sequence:   1
		dimensions: DimensionsSnapshot{
			cols: 80
			rows: 3
		}
		lines:      ['alpha', 'beta', '']
	}
	s2 := ObservationSnapshot{
		session_id: 'diff-test'
		sequence:   2
		dimensions: DimensionsSnapshot{
			cols: 80
			rows: 3
		}
		lines:      ['alpha', 'BETA-UPDATED', 'gamma']
	}
	s3 := ObservationSnapshot{
		session_id: 'diff-test'
		sequence:   3
		dimensions: DimensionsSnapshot{
			cols: 80
			rows: 3
		}
		lines:      ['alpha', 'BETA-UPDATED', 'delta']
	}
	hist.record(&s1)
	hist.record(&s2)

	// since_seq=0 skips blank rows and avoids duplicating full_lines.
	init_diff := hist.diff_since(&s1, 0)
	assert init_diff.full_resync_required
	assert !init_diff.missed_updates
	assert init_diff.changes.len == 2
	assert init_diff.full_lines.len == 0
	init_json := format_diff_json(&init_diff)
	assert !init_json.contains('"wrapped":false')
	assert !init_json.contains('"full_lines"')
	decoded_init := json2.decode[ObservationDiff](init_json) or { panic(err) }
	assert decoded_init.changes.len == 2
	assert decoded_init.changes[1].text == 'beta'

	diff := hist.diff_since(&s2, 1)
	assert !diff.missed_updates
	assert !diff.full_resync_required
	assert diff.base_sequence == 1
	assert diff.sequence == 2
	assert diff.changes.len == 2
	assert diff.changes[0].row == 1
	assert diff.changes[0].text == 'BETA-UPDATED'
	assert diff.changes[1].row == 2
	assert diff.changes[1].text == 'gamma'

	// Record s3 so s1 (capacity 2) is evicted -> asking since_seq=1 triggers honest missed_updates resync.
	hist.record(&s3)
	resync := hist.diff_since(&s3, 1)
	assert resync.missed_updates
	assert resync.full_resync_required
	assert resync.full_lines.len == 3
	assert resync.full_lines[2] == 'delta'
}

fn test_headless_session_echo_diff_osc133_and_screenshot() {
	shell_cmd := $if windows { [windows_test_shell()] } $else { ['/bin/sh'] }
	mut sess := HeadlessSession.start(HeadlessConfig{
		session_id: 'w33-test-echo-${os.getpid()}'
		command:    shell_cmd
		cols:       80
		rows:       12
		agent_mode: true
	}) or {
		panic('failed to start headless session: ${err}')
	}
	defer {
		sess.close()
	}

	s0 := sess.snapshot(SnapshotOptions{}) or { panic(err) }
	assert s0.schema_version == observation_schema_version
	assert s0.dimensions.cols == 80
	assert s0.dimensions.rows == 12
	// Minimal agent sessions use compact_pages: true (PR #47 on master).
	sess.renderer_state.mutex.lock()
	if prim := sess.io.terminal.screens.get(terminal.ScreenKey.primary) {
		assert prim.pages.compact_pages
	}
	sess.renderer_state.mutex.unlock()
	// No OSC 133 emitted yet -> must report unknown honestly.
	assert !s0.command.has_osc133
	assert s0.command.status == 'unknown'

	$if windows {
		boot := sess.wait(WaitOptions{
			contains:   '>'
			timeout_ms: wait_timeout_ms_for_platform()
		}) or { panic(err) }
		assert boot.matched, 'boot timed out: ${boot.snapshot.text}'
		sess.send_input('echo HEADLESS_OK_^W33'.bytes(), true) or { panic(err) }
	} $else {
		sess.send_input('printf "%s%s\\n" "HEADLESS_OK_" "W33"'.bytes(), true) or { panic(err) }
	}
	w1 := sess.wait(WaitOptions{
		contains:   'HEADLESS_OK_W33'
		timeout_ms: wait_timeout_ms_for_platform()
	}) or { panic(err) }
	assert w1.matched
	assert !w1.timed_out
	assert w1.snapshot.text.contains('HEADLESS_OK_W33')

	// Incremental diff since s0 should contain the updated rows cleanly.
	diff := sess.diff(s0.sequence, SnapshotOptions{}) or { panic(err) }
	assert diff.sequence >= w1.sequence
	assert !diff.missed_updates
	assert diff.changes.len > 0

	$if !windows {
		// Emit real OSC 133 sequence from the shell and verify lifecycle tracking updates.
		seq_before_osc := diff.sequence
		sess.send_input('printf "\\033]133;A\\007\\033]133;B\\007\\033]133;C\\007\\033]133;D;7\\007%s%s\\n" "OSC_" "DONE"'.bytes(),
			true) or { panic(err) }
		w2 := sess.wait(WaitOptions{
			since_seq:  seq_before_osc
			contains:   'OSC_DONE'
			timeout_ms: wait_timeout_ms_for_platform()
		}) or { panic(err) }
		assert w2.matched
		assert w2.snapshot.command.has_osc133
		assert w2.snapshot.command.status == 'completed'
		assert w2.snapshot.command.has_exit_code
		assert w2.snapshot.command.exit_code == 7
	}

	// Verify software offscreen PNG screenshot without any X11/OpenGL window.
	png_path := os.join_path(os.temp_dir(), 'witty_w33_shot_${os.getpid()}.png')
	defer {
		os.rm(png_path) or {}
	}
	$if (linux || windows) && !renderer_metal ? {
		sess.screenshot_png(png_path) or { panic('software screenshot failed: ${err}') }
		png_bytes := os.read_bytes(png_path) or { panic(err) }
		assert png_bytes.len > 100
		assert png_bytes[0] == 0x89
		assert png_bytes[1] == `P`
		assert png_bytes[2] == `N`
		assert png_bytes[3] == `G`
	} $else {
		mut got_metal_err := false
		if _ := sess.screenshot_png(png_path) {
			assert false, 'expected offscreen software screenshot unsupported error on macOS/Metal'
		} else {
			got_metal_err = err.msg().contains('only available on Linux/Windows')
		}
		assert got_metal_err
	}
}

fn test_session_ipc_0600_uid_and_roundtrip() {
	sid := 'w33-ipc-${os.getpid()}'
	$if windows {
		mut sess := HeadlessSession.start(HeadlessConfig{
			session_id: sid
			command:    [windows_test_shell()]
			cols:       60
			rows:       10
			agent_mode: true
		}) or { panic(err) }
		defer {
			sess.close()
		}
		mut got_unsupported := false
		if mut srv := start_session_ipc_server(mut sess) {
			srv.stop()
			assert false, 'expected Unix session IPC unsupported error on Windows'
		} else {
			got_unsupported = err.msg().contains('unsupported on Windows')
		}
		assert got_unsupported
		return
	} $else {
		// Isolate IPC sockets in a per-process runtime dir so parallel test binaries
		// (e.g. agent/session_test.v and cli/session_test.v) never scan each other's sockets.
		// Keep the path short to stay well under macOS's 104-byte sun_path limit.
		tmp_xdg := '/tmp/wa-${os.getpid()}'
		os.rmdir_all(tmp_xdg) or {}
		os.mkdir_all(tmp_xdg) or { panic(err) }
		os.chmod(tmp_xdg, 0o700) or { panic(err) }
		old_xdg := os.getenv_opt('XDG_RUNTIME_DIR')
		os.setenv('XDG_RUNTIME_DIR', tmp_xdg, true)
		defer {
			if val := old_xdg {
				os.setenv('XDG_RUNTIME_DIR', val, true)
			} else {
				os.unsetenv('XDG_RUNTIME_DIR')
			}
			os.rmdir_all(tmp_xdg) or {}
		}

		mut sess := HeadlessSession.start(HeadlessConfig{
			session_id: sid
			command:    ['/bin/sh']
			cols:       60
			rows:       10
			agent_mode: true
		}) or { panic(err) }
		mut srv := start_session_ipc_server(mut sess) or {
			sess.close()
			panic(err)
		}
		defer {
			srv.stop()
			sess.close()
		}

		dir_path := apprt.ipc_socket_dir()
		assert dir_path == os.join_path(tmp_xdg, 'witty')
		sock_path := session_socket_path(sid) or { panic(err) }
		assert os.exists(sock_path)
		st := os.stat(sock_path) or { panic(err) }
		assert (st.get_mode().bitmask() & 0o777) == 0o600
		dst := os.stat(dir_path) or { panic(err) }
		assert (dst.get_mode().bitmask() & 0o777) == 0o700

		live := list_live_sessions()
		mut found := false
		for item in live {
			if item.session_id == sid {
				found = true
				assert item.cols == 60
				assert item.rows == 10
			}
		}
		assert found

		send_resp := send_session_rpc(sid, SessionRpcRequest{
			op:       'send'
			input:    'printf "%s%s\\n" "IPC_HELLO_" "33"'
			linefeed: true
		}) or { panic(err) }
		assert send_resp.ok

		wait_resp := send_session_rpc(sid, SessionRpcRequest{
			op:         'wait'
			contains:   'IPC_HELLO_33'
			timeout_ms: wait_timeout_ms_for_platform()
		}) or { panic(err) }
		assert wait_resp.ok
		wr := wait_resp.wait_result or { panic('missing wait_result') }
		assert wr.matched
		assert wr.snapshot.text.contains('IPC_HELLO_33')

		resize_resp := send_session_rpc(sid, SessionRpcRequest{
			op:   'resize'
			cols: 90
			rows: 30
		}) or { panic(err) }
		assert resize_resp.ok
		ins := resize_resp.inspect or { panic('missing inspect') }
		assert ins.dimensions.cols == 90
		assert ins.dimensions.rows == 30
		assert ins.pid == os.getpid()
		assert ins.child_pid > 0
		assert ins.child_pid != ins.pid
		assert ins.compact_pages
		ins_json := json2.encode(ins, escape_unicode: true, time_as_unix: true)
		assert ins_json.contains('"compact_pages":true')
	}
}

fn test_mcp_server_gates_session_send_by_default() {
	sid := 'w33-mcp-readonly-${os.getpid()}'
	mut ro_srv := McpServer.new(sid)
	defer {
		ro_srv.deinit()
	}
	assert !ro_srv.allow_input
	tools_raw := ro_srv.handle_jsonrpc('{"jsonrpc":"2.0","id":1,"method":"tools/list"}') or {
		panic('missing tools/list response')
	}
	assert tools_raw.contains('terminal_screen')
	assert !tools_raw.contains('session_send')

	blocked := ro_srv.handle_jsonrpc('{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"session_send","arguments":{"session_id":"${sid}","input":"echo nope","linefeed":true}}}') or {
		panic('missing blocked session_send response')
	}
	assert blocked.contains('"isError":true')
	assert blocked.contains('--allow-input')
}

fn test_mcp_server_lists_owned_session_without_ipc() {
	sid := 'w33-mcp-owned-${os.getpid()}'
	shell_cmd := $if windows { [windows_test_shell()] } $else { ['/bin/sh'] }
	mut sess := HeadlessSession.start(HeadlessConfig{
		session_id: sid
		command:    shell_cmd
		cols:       64
		rows:       12
		agent_mode: true
	}) or { panic(err) }
	mut srv := McpServer.new_with_options(sid, false)
	srv.owned_sessions[sid] = sess
	defer {
		srv.deinit()
	}

	list_raw := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"session_list","arguments":{}}}') or {
		panic('missing session_list response')
	}
	assert !list_raw.contains('"isError":true')
	assert list_raw.contains(sid)
}

fn test_mcp_server_stdio_jsonrpc_roundtrip() {
	sid := 'w33-mcp-${os.getpid()}'
	mut srv := McpServer.new_with_options(sid, true)
	defer {
		srv.deinit()
	}

	init_resp_raw := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}') or {
		panic('missing initialize response')
	}
	init_doc := json2.decode[json2.Any](init_resp_raw) or { panic(err) }
	init_map := init_doc.as_map()
	assert init_map['id'] or { json2.Any(0) }.int() == 1
	init_result := (init_map['result'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	server_info := (init_result['serverInfo'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	assert (server_info['name'] or { json2.Any('') }).str() == 'witty-mcp'
	assert (server_info['version'] or { json2.Any('') }).str() == build_meta.version_string

	// Notifications must produce no response.
	assert srv.handle_jsonrpc('{"jsonrpc":"2.0","method":"notifications/initialized"}') == none

	tools_raw := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":2,"method":"tools/list"}') or {
		panic('missing tools/list response')
	}
	assert tools_raw.contains('terminal_screen')
	assert tools_raw.contains('session_create')
	assert tools_raw.contains('session_send')

	create_cmd := ($if windows { windows_test_shell() } $else { '/bin/sh' }).replace('\\',
		'\\\\')
	create_raw := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"session_create","arguments":{"session_id":"${sid}","command":["${create_cmd}"],"cols":80,"rows":16}}}') or {
		panic('missing session_create response')
	}
	assert !create_raw.contains('"isError":true')

	list_raw := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"session_list","arguments":{}}}') or {
		panic('missing session_list response')
	}
	assert !list_raw.contains('"isError":true')
	assert list_raw.contains(sid)

	inspect_raw := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"session_inspect","arguments":{"session_id":"${sid}"}}}') or {
		panic('missing session_inspect response')
	}
	assert !inspect_raw.contains('"isError":true')
	assert inspect_raw.contains(sid)

	boot_req := '{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"session_wait","arguments":{"session_id":"${sid}","contains":">","timeout_ms":${wait_timeout_ms_for_platform()}}}}'
	_ = json2.decode[json2.Any](boot_req) or { panic('invalid boot_req JSON: ${err}') }
	$if windows {
		boot_raw := srv.handle_jsonrpc(boot_req) or {
			panic('missing session_wait boot response')
		}
		boot_doc := json2.decode[json2.Any](boot_raw) or { panic(err) }
		boot_res := boot_doc.as_map()['result'] or { panic('missing result in: ${boot_raw}') }.as_map()
		assert !(boot_res['isError'] or { json2.Any(false) }).bool()
		boot_content := boot_res['content'] or { panic('missing content') }.as_array()
		assert boot_content.len == 1
		boot_text := boot_content[0].as_map()['text'] or { json2.Any('') }.str()
		boot_inner := json2.decode[json2.Any](boot_text) or { panic(err) }
		boot_matched := (boot_inner.as_map()['matched'] or { json2.Any(false) }).bool()
		assert boot_matched, 'mcp boot wait failed: ${boot_text}'
	}

	send_input_cmd := $if windows {
		'echo MCP_OK_^W33'
	} $else {
		'printf \\"%s%s\\\\n\\" \\"MCP_OK_\\" \\"W33\\"'
	}
	send_raw := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"session_send","arguments":{"session_id":"${sid}","input":"${send_input_cmd}","linefeed":true}}}') or {
		panic('missing session_send response')
	}
	assert !send_raw.contains('"isError":true')

	wait_req := '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"session_wait","arguments":{"session_id":"${sid}","contains":"MCP_OK_W33","timeout_ms":${wait_timeout_ms_for_platform()}}}}'
	_ = json2.decode[json2.Any](wait_req) or { panic('invalid wait_req JSON: ${err}') }
	wait_ok := srv.handle_jsonrpc(wait_req) or {
		panic('missing session_wait response')
	}
	assert !wait_ok.contains('"error"')
	assert !wait_ok.contains('"isError":true')
	assert wait_ok.contains('MCP_OK_W33')

	screen_raw := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"terminal_screen","arguments":{"session_id":"${sid}","diff":true,"since_seq":0}}}') or {
		panic('missing terminal_screen response')
	}
	assert !screen_raw.contains('"isError":true')
	assert screen_raw.contains('schema_version')

	close_raw := srv.handle_jsonrpc('{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"session_close","arguments":{"session_id":"${sid}"}}}') or {
		panic('missing session_close response')
	}
	assert !close_raw.contains('"isError":true')
	close_doc := json2.decode[json2.Any](close_raw) or { panic(err) }
	close_res := close_doc.as_map()['result'] or { panic('missing result') }.as_map()
	close_content := close_res['content'] or { panic('missing content') }.as_array()
	assert close_content.len == 1
	close_text := close_content[0].as_map()['text'] or { json2.Any('') }.str()
	assert close_text.contains('"closed":true')
}
