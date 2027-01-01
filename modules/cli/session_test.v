module cli

import agent
import json2
import os

fn windows_test_shell() string {
	windir := os.getenv_opt('WINDIR') or { r'C:\Windows' }
	return os.join_path(windir, 'System32', 'cmd.exe')
}

fn test_is_headless_or_agent_invocation() {
	assert is_headless_or_agent_invocation(['--headless'], '', 'auto')
	assert is_headless_or_agent_invocation(['--agent', '-e', '/bin/sh'], '', 'auto')
	assert is_headless_or_agent_invocation(['session', 'list'], '', 'auto')
	assert is_headless_or_agent_invocation(['screen', '--json'], '', 'auto')
	assert is_headless_or_agent_invocation(['mcp'], '', 'auto')

	// Flags after `-e` belong to the guest command, not Witty itself.
	assert !is_headless_or_agent_invocation(['-e', 'tool', '--agent'], '', 'auto')
	assert !is_headless_or_agent_invocation(['-e', 'echo', 'session'], '', 'auto')
	assert is_headless_or_agent_invocation(['--screenshot=/tmp/s.png'], '/tmp/s.png',
		'software')
	assert !is_headless_or_agent_invocation(['--server', '--class=com.example.witty'], '',
		'auto')
}

fn test_server_and_client_dispatch_helpers() {
	assert has_server_flag(['--server', '--class=com.example.witty'])
	assert !has_server_flag(['--class=com.example.witty'])
	assert !has_server_flag(['-e', 'echo', '--server'])
	assert strip_server_flag_before_exec(['--class=main', '--server', '-e', 'tool', '--server']) == [
		'--class=main',
		'-e',
		'tool',
		'--server',
	]

	assert is_client_launch_invocation(['client', '--working-directory=/tmp'])
	assert is_client_launch_invocation(['+new-window', '-e', 'sh'])
	assert !is_client_launch_invocation(['--class=standalone'])
	assert !is_client_launch_invocation(['-e', 'client'])

	assert client_launch_args_for_ipc(['client', '--class=c1', '--title=hi', '-e', 'sh']) == [
		'--class=c1',
		'--title=hi',
		'-e',
		'sh',
	]
	assert client_launch_args_for_ipc(['+new-window', '--working-directory=/tmp']) == [
		'--working-directory=/tmp',
	]
}

fn test_parse_cli_flags_and_subcommands() {
	parsed := parse_cli_flags(['--session', 's1', '--region=1:4', '--diff', '--since=5', '-e',
		'/bin/sh', '-c', 'echo hi'])
	assert parsed.flags['session'] == 's1'
	assert parsed.flags['region'] == '1:4'
	assert parsed.bool_flags['diff']
	assert parsed.flags['since'] == '5'
	assert parsed.command == ['/bin/sh', '-c', 'echo hi']

	assert detect_subcommand(['session', 'list']) == 'session'
	assert detect_subcommand(['screen', '--json']) == 'screen'
	assert detect_subcommand(['mcp']) == 'mcp'
	assert detect_subcommand(['--font-size=12', 'session', 'create']) == 'session'
}

fn test_missing_display_fails_cleanly_on_linux() {
	$if linux && !vinix ? {
		old_disp := os.getenv('DISPLAY')
		old_wl := os.getenv('WAYLAND_DISPLAY')
		defer {
			if old_disp.len > 0 {
				os.setenv('DISPLAY', old_disp, true)
			} else {
				os.unsetenv('DISPLAY')
			}
			if old_wl.len > 0 {
				os.setenv('WAYLAND_DISPLAY', old_wl, true)
			} else {
				os.unsetenv('WAYLAND_DISPLAY')
			}
		}
		os.unsetenv('DISPLAY')
		os.unsetenv('WAYLAND_DISPLAY')
		assert !has_gui_display_env()
		msg := gui_display_error() or { panic('expected actionable display error') }
		assert msg.contains('DISPLAY')
		assert msg.contains('--headless')
		assert is_headless_or_agent_invocation(['--screenshot=/tmp/x.png'], '/tmp/x.png',
			'software')
	}
}

fn test_cli_session_ipc_roundtrip_and_screenshot() {
	configure_agent_logging()
	sid := 'cli-w33-${os.getpid()}'
	$if windows {
		mut sess := agent.HeadlessSession.start(agent.HeadlessConfig{
			session_id: sid
			command:    [windows_test_shell()]
			cols:       70
			rows:       14
			agent_mode: true
		}) or { panic(err) }
		defer {
			sess.close()
		}
		mut got_unsupported := false
		if mut srv := agent.start_session_ipc_server(mut sess) {
			srv.stop()
			assert false, 'expected Unix session IPC unsupported error on Windows'
		} else {
			got_unsupported = err.msg().contains('unsupported on Windows')
		}
		assert got_unsupported

		boot := sess.wait(agent.WaitOptions{
			contains:   '>'
			timeout_ms: 15000
		}) or { panic(err) }
		assert boot.matched
		sess.send_input('echo CLI_W33_^OK'.bytes(), true) or { panic(err) }
		w := sess.wait(agent.WaitOptions{
			contains:   'CLI_W33_OK'
			timeout_ms: 15000
		}) or { panic(err) }
		assert w.matched

		shot_path := os.join_path(os.temp_dir(), 'cli_w33_shot_${os.getpid()}.png')
		defer {
			os.rm(shot_path) or {}
		}
		sess.screenshot_png(shot_path) or { panic(err) }
		bytes := os.read_bytes(shot_path) or { panic(err) }
		assert bytes.len > 100
		assert bytes[0] == 0x89 && bytes[1] == `P` && bytes[2] == `N` && bytes[3] == `G`

		snap := sess.snapshot(agent.SnapshotOptions{}) or { panic(err) }
		raw := agent.format_observation_json(&snap)
		doc := json2.decode[json2.Any](raw) or { panic(err) }
		m := doc.as_map()
		assert m['schema_version'] or { json2.Any('') }.str() == agent.observation_schema_version
		assert (m['pid'] or { json2.Any(0) }).int() == os.getpid()
		assert (m['child_pid'] or { json2.Any(0) }).int() > 0
		assert !raw.contains('[INFO ')
	} $else {
		// Isolate IPC sockets in a per-process runtime dir so parallel test binaries
		// (e.g. cli/session_test.v and agent/session_test.v) never scan each other's sockets.
		// Keep the path short to stay well under macOS's 104-byte sun_path limit.
		tmp_xdg := '/tmp/wc-${os.getpid()}'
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

		mut sess := agent.HeadlessSession.start(agent.HeadlessConfig{
			session_id: sid
			command:    ['/bin/sh']
			cols:       70
			rows:       14
			agent_mode: true
		}) or { panic(err) }
		mut srv := agent.start_session_ipc_server(mut sess) or {
			sess.close()
			panic(err)
		}
		defer {
			srv.stop()
			sess.close()
		}

		assert (run_session_command(['list', '--json']) or { panic(err) }) == 0
		assert (run_session_command(['send', '--session=${sid}', '--linefeed',
			'--text=printf "%s%s\\n" "CLI_W33_" "OK"']) or { panic(err) }) == 0
		assert (run_session_command(['wait', '--session=${sid}', '--contains=CLI_W33_OK',
			'--timeout-ms=4000']) or { panic(err) }) == 0
		assert (run_screen_command(['--session=${sid}', '--json']) or { panic(err) }) == 0

		shot_path := os.join_path(os.temp_dir(), 'cli_w33_shot_${os.getpid()}.png')
		defer {
			os.rm(shot_path) or {}
		}
		$if (linux || windows) && !renderer_metal ? {
			assert (run_session_command(['screenshot', '--session=${sid}', '--output=${shot_path}']) or {
				panic(err)
			}) == 0
			assert (run_screenshot_subcommand(['--session=${sid}', '--output=${shot_path}'],
				0.02) or { panic(err) }) == 0
			bytes := os.read_bytes(shot_path) or { panic(err) }
			assert bytes.len > 100
			assert bytes[0] == 0x89 && bytes[1] == `P` && bytes[2] == `N` && bytes[3] == `G`
		} $else {
			mut got_session_shot_err := false
			if _ := run_session_command(['screenshot', '--session=${sid}', '--output=${shot_path}']) {
				assert false, 'expected session screenshot unsupported error on macOS/Metal'
			} else {
				got_session_shot_err = err.msg().contains('only available on Linux/Windows')
			}
			assert got_session_shot_err

			mut got_sub_shot_err := false
			if _ := run_screenshot_subcommand(['--session=${sid}', '--output=${shot_path}'],
				0.02) {
				assert false, 'expected screenshot subcommand unsupported error on macOS/Metal'
			} else {
				got_sub_shot_err = err.msg().contains('only available on Linux/Windows')
			}
			assert got_sub_shot_err
		}

		// Verify serialized JSON contract fields via direct snapshot encode.
		snap := sess.snapshot(agent.SnapshotOptions{}) or { panic(err) }
		raw := agent.format_observation_json(&snap)
		doc := json2.decode[json2.Any](raw) or { panic(err) }
		m := doc.as_map()
		assert m['schema_version'] or { json2.Any('') }.str() == agent.observation_schema_version
		assert (m['pid'] or { json2.Any(0) }).int() == os.getpid()
		assert (m['child_pid'] or { json2.Any(0) }).int() > 0
		assert !raw.contains('[INFO ')
	}
}

fn test_help_output_exposes_agent_capabilities() {
	h := help_output().to_lower()
	assert h.contains('--headless')
	assert h.contains('--agent')
	assert h.contains('session')
	assert h.contains('screen')
	assert h.contains('--screenshot')
	assert h.contains('screenshot')
	assert h.contains('--allow-input')
}

fn test_screenshot_subcommand_routing_and_bounds_validation() {
	configure_agent_logging()
	assert detect_subcommand(['screenshot', '--output=/tmp/x.png']) == 'screenshot'
	assert is_headless_or_agent_invocation(['screenshot', '--output=/tmp/x.png'], '',
		'auto')

	// Missing --output or unexpected positional arg must error cleanly.
	if _ := run_screenshot_subcommand(['--cols=80'], 0.02) {
		assert false, 'screenshot without --output must fail'
	}
	if _ := run_screenshot_subcommand(['unexpected', '--output=/tmp/x.png'], 0.02) {
		assert false, 'screenshot with unexpected positional arg must fail'
	}

	// Standalone display-free screenshot subcommand produces a valid PNG.
	out_png := os.join_path(os.temp_dir(), 'cli_w33_sub_shot_${os.getpid()}.png')
	defer {
		os.rm(out_png) or {}
	}
	shell_exe := $if windows { windows_test_shell() } $else { '/bin/sh' }
	shell_flag := $if windows { '/c' } $else { '-c' }
	$if (linux || windows) && !renderer_metal ? {
		assert (run_screenshot_subcommand(['--output=${out_png}', '--settle-ms=15', '-e', shell_exe,
			shell_flag, 'echo SUB_SHOT_OK'], 0.015) or { panic(err) }) == 0
		bytes := os.read_bytes(out_png) or { panic(err) }
		assert bytes.len > 100 && bytes[0] == 0x89 && bytes[1] == `P` && bytes[2] == `N`
			&& bytes[3] == `G`
	} $else {
		mut got_sub_err := false
		if _ := run_screenshot_subcommand(['--output=${out_png}', '--settle-ms=15', '-e', shell_exe,
			shell_flag, 'echo SUB_SHOT_OK'], 0.015) {
			assert false, 'expected standalone screenshot subcommand unsupported error on macOS/Metal'
		} else {
			got_sub_err = err.msg().contains('only available on Linux/Windows')
		}
		assert got_sub_err
	}

	// Bounded numeric flags reject negative, zero, non-numeric, and oversized values.
	if _ := run_screen_command(['--max-bytes=0', '-e', shell_exe, shell_flag, 'echo x']) {
		assert false, '--max-bytes=0 must fail'
	}
	if _ := run_screen_command(['--max-bytes=-5', '-e', shell_exe, shell_flag, 'echo x']) {
		assert false, '--max-bytes=-5 must fail'
	}
	if _ := run_screen_command(['--max-bytes=99999999', '-e', shell_exe, shell_flag, 'echo x']) {
		assert false, 'oversized --max-bytes must fail'
	}
	if _ := run_screen_command(['--limit=0', '-e', shell_exe, shell_flag, 'echo x']) {
		assert false, '--limit=0 must fail'
	}
	if _ := run_screen_command(['--limit=abc', '-e', shell_exe, shell_flag, 'echo x']) {
		assert false, 'non-numeric --limit must fail'
	}
	if _ := run_session_command(['events', '--max=0']) {
		assert false, 'events --max=0 must fail'
	}
	if _ := run_session_command(['create', '--scrollback-limit=-1']) {
		assert false, 'negative --scrollback-limit must fail'
	}
	if _ := run_headless_or_subcommand(['--headless', '--scrollback-limit=-10'], '', 0.0,
		true, '') {
		assert false, 'negative headless --scrollback-limit must fail'
	}

	// Valid --limit and --max-bytes work cleanly.
	lines_cmd := $if windows { 'echo a& echo b& echo c' } $else { 'printf "a\\nb\\nc\\n"' }
	assert (run_screen_command(['--text', '--limit=2', '--max-bytes=128', '-e', shell_exe, shell_flag,
		lines_cmd]) or { panic(err) }) == 0
}

fn test_extract_socket_flag() ! {
	sock1, rest1 := extract_socket_flag(['--server', '--socket=/tmp/a.sock', '--title=hi'])!
	assert sock1 == '/tmp/a.sock'
	assert rest1 == ['--server', '--title=hi']

	sock2, rest2 := extract_socket_flag(['--socket', '/tmp/b.sock', '-e', 'echo', '--socket=/no'])!
	assert sock2 == '/tmp/b.sock'
	assert rest2 == ['-e', 'echo', '--socket=/no']

	sock3, rest3 := extract_socket_flag(['--server'])!
	assert sock3 == ''
	assert rest3 == ['--server']

	if _, _ := extract_socket_flag(['--socket=']) {
		assert false, 'empty --socket= must fail'
	}
	if _, _ := extract_socket_flag(['--socket']) {
		assert false, 'missing --socket value must fail'
	}
}
