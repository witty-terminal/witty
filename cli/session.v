module cli

import agent
import json2
import log
import os
import time

$if !windows {
	#include <unistd.h>

	fn C.dup2(oldfd int, newfd int) int
	fn C.setsid() int
}

fn detach_stdio_to_devnull() {
	$if !windows {
		_ = C.setsid()
		mut devnull := os.open_file('/dev/null', 'r+') or { return }
		_ = C.dup2(devnull.fd, 0)
		_ = C.dup2(devnull.fd, 1)
		_ = C.dup2(devnull.fd, 2)
		if devnull.fd > 2 {
			devnull.close()
		}
	}
}

pub struct SessionListResponse {
pub:
	schema_version string = agent.observation_schema_version
	sessions       []agent.SessionListEntry
}

// configure_agent_logging disables info/debug logging unless explicitly
// requested via WITTY_LOG or GHOSTTY_LOG, keeping stdout pure for machine output.
pub fn configure_agent_logging() {
	if os.getenv('WITTY_LOG').len == 0 && os.getenv('GHOSTTY_LOG').len == 0 {
		log.set_level(.disabled)
	}
}

pub fn has_gui_display_env() bool {
	$if linux && !vinix ? {
		display := os.getenv('DISPLAY').trim_space()
		wayland := os.getenv('WAYLAND_DISPLAY').trim_space()
		has_wayland := $if sokol_wayland ? { true } $else { false }
		return display.len > 0 || (has_wayland && wayland.len > 0)
	}
	return true
}

pub fn gui_display_error() ?string {
	$if linux && !vinix ? {
		if has_gui_display_env() {
			return none
		}
		wayland := os.getenv('WAYLAND_DISPLAY').trim_space()
		has_wayland := $if sokol_wayland ? { true } $else { false }
		if !has_wayland && wayland.len > 0 {
			return 'WAYLAND_DISPLAY is set, but DISPLAY is unset and this binary was built without native Wayland support (-Dwayland=true)'
		}
		return 'no display server found (neither DISPLAY nor WAYLAND_DISPLAY is set); use --headless or --agent for display-free execution'
	}
	return none
}

// is_headless_or_agent_invocation reports whether argv targets headless, agent,
// session, screen, mcp, or display-free software screenshot mode.
pub fn is_headless_or_agent_invocation(args []string, screenshot_path string, renderer_mode string) bool {
	if detect_subcommand(args) != '' {
		return true
	}
	for arg in args {
		if arg == '-e' || arg == '--' {
			break
		}
		if arg in ['--headless', '--agent'] {
			return true
		}
	}
	if screenshot_path != ''
		&& (renderer_mode == 'software' || (renderer_mode != 'opengl' && !has_gui_display_env())) {
		return true
	}
	return false
}

// is_client_launch_invocation reports whether argv targets single-instance
// client attachment (`witty client ...` or `witty +new-window ...`).
pub fn is_client_launch_invocation(args []string) bool {
	if args.len == 0 {
		return false
	}
	for i, arg in args {
		if arg == '-e' || arg == '--' {
			break
		}
		if i == 0 && arg == 'client' {
			return true
		}
		if arg == '+new-window' {
			return true
		}
	}
	return false
}

// client_launch_args_for_ipc returns argv normalized for `apprt.try_client_new_window_argv`,
// stripping the leading `client` subcommand or `+new-window` action token before `-e`.
pub fn client_launch_args_for_ipc(args []string) []string {
	mut out := []string{cap: args.len}
	mut after_exec := false
	for i, arg in args {
		if !after_exec && (arg == '-e' || arg == '--') {
			after_exec = true
			out << arg
			continue
		}
		if !after_exec && ((i == 0 && arg == 'client') || arg == '+new-window') {
			continue
		}
		out << arg
	}
	return out
}

// has_server_flag reports whether `--server` is present before `-e` / `--`.
pub fn has_server_flag(args []string) bool {
	for arg in args {
		if arg == '-e' || arg == '--' {
			break
		}
		if arg == '--server' {
			return true
		}
	}
	return false
}

// strip_server_flag_before_exec removes `--server` before `-e` / `--` so
// `global_state.detect_action` and `state.init_args` see clean config flags.
pub fn strip_server_flag_before_exec(args []string) []string {
	mut out := []string{cap: args.len}
	mut after_exec := false
	for arg in args {
		if !after_exec && (arg == '-e' || arg == '--') {
			after_exec = true
			out << arg
			continue
		}
		if !after_exec && arg == '--server' {
			continue
		}
		out << arg
	}
	return out
}

fn detect_subcommand(args []string) string {
	for arg in args {
		if arg == '-e' || arg == '--' {
			return ''
		}
		if arg.starts_with('-') || arg.starts_with('+') {
			continue
		}
		if arg in ['session', 'screen', 'mcp'] {
			return arg
		}
		return ''
	}
	return ''
}

fn subcommand_tail(args []string, cmd string) []string {
	for i, arg in args {
		if arg == cmd {
			return if i + 1 < args.len { args[i + 1..] } else { []string{} }
		}
	}
	return []string{}
}

// run_headless_or_subcommand executes witty session, witty screen, witty mcp,
// or witty --headless / --agent without initializing X11, Wayland, or OpenGL.
pub fn run_headless_or_subcommand(args []string, screenshot_path string, settle_delay f64, exit_on_eof bool, renderer_mode string) !int {
	configure_agent_logging()
	sub := detect_subcommand(args)
	return match sub {
		'session' { run_session_command(subcommand_tail(args, 'session'))! }
		'screen' { run_screen_command(subcommand_tail(args, 'screen'))! }
		'mcp' { run_mcp_command(subcommand_tail(args, 'mcp'))! }
		else {
			run_headless_entrypoint(args, screenshot_path, settle_delay, exit_on_eof, renderer_mode)!
		}
	}
}

struct ParsedFlagArgs {
mut:
	flags      map[string]string
	bool_flags map[string]bool
	positional []string
	command    []string
}

fn parse_cli_flags(args []string) ParsedFlagArgs {
	mut out := ParsedFlagArgs{}
	mut i := 0
	for i < args.len {
		arg := args[i]
		if arg == '-e' {
			if i + 1 < args.len {
				out.command = args[i + 1..].clone()
			}
			break
		}
		if arg == '--' {
			if i + 1 < args.len {
				out.command = args[i + 1..].clone()
			}
			break
		}
		if arg.starts_with('--') {
			raw := arg[2..]
			eq := raw.index_u8(`=`)
			if eq >= 0 {
				key := raw[..eq]
				val := raw[eq + 1..]
				out.flags[key] = val
				out.bool_flags[key] = val !in ['false', '0', 'no']
				i++
				continue
			}
			// Value-taking flags may use space separation (`--session foo`).
			if i + 1 < args.len && !args[i + 1].starts_with('-')
				&& raw in ['session', 'cols', 'rows', 'cwd', 'working-directory', 'scrollback',
					'scrollback-limit', 'term', 'region', 'since', 'since-seq', 'idle-ms', 'timeout-ms',
					'contains', 'max', 'text', 'output', 'screenshot', 'settle-ms', 'renderer'] {
				out.flags[raw] = args[i + 1]
				out.bool_flags[raw] = true
				i += 2
				continue
			}
			out.bool_flags[raw] = true
			i++
			continue
		}
		if arg == '-h' {
			out.bool_flags['help'] = true
			i++
			continue
		}
		out.positional << arg
		i++
	}
	return out
}

fn resolve_cli_session_id(parsed &ParsedFlagArgs) !string {
	if sid := parsed.flags['session'] {
		return agent.validate_session_id(sid)
	}
	if sid := parsed.flags['id'] {
		return agent.validate_session_id(sid)
	}
	sessions := agent.list_live_sessions()
	if sessions.len == 1 {
		return sessions[0].session_id
	}
	if sessions.len == 0 {
		return error('no active Witty session found; pass --session=<id> or create one first')
	}
	return error('multiple active Witty sessions found; specify --session=<id>')
}

pub fn session_help_text() string {
	return 'Usage: witty session <verb> [options]\n\n' +
		'Verbs:\n' +
		'  list                 List active local UID-owned headless sessions\n' +
		'  create               Start a headless terminal session\n' +
		'  inspect              Inspect session state, cursor, and OSC 133 command status\n' +
		'  snapshot             Capture full screen snapshot (--json|--text|--ansi|--region)\n' +
		'  wait                 Wait for idle, text match, sequence advance, or exit\n' +
		'  events               Fetch monotonic session events (--since=<seq>)\n' +
		'  send                 Write UTF-8 text or enter to session PTY\n' +
		'  resize               Resize terminal dimensions (--cols=<N> --rows=<N>)\n' +
		'  screenshot           Render software PNG screenshot (--output=<path.png>)\n' +
		'  close                Close session and remove its socket\n'
}

pub fn screen_help_text() string {
	return 'Usage: witty screen [options] [-e <command>...]\n\n' +
		'Options:\n' +
		'  --session=<id>       Target session ID (defaults to sole active session)\n' +
		'  --json               Emit structured JSON observation or diff\n' +
		'  --text               Emit plain UTF-8 screen text\n' +
		'  --ansi               Emit ANSI/VT formatted screen output\n' +
		'  --diff               Emit incremental row diff since --since=<seq>\n' +
		'  --since=<seq>        Base sequence number for --diff\n' +
		'  --cursor             Emit cursor position/style\n' +
		'  --region=<r1:r2>     Restrict output to row range or x1,y1:x2,y2\n' +
		'  --redact             Scrub secrets and private home paths\n'
}

pub fn run_session_command(args []string) !int {
	configure_agent_logging()
	if args.len == 0 || args[0] in ['-h', '--help', 'help'] {
		print(session_help_text())
		return 0
	}
	verb := args[0]
	rest := if args.len > 1 { args[1..] } else { []string{} }
	parsed := parse_cli_flags(rest)
	if parsed.bool_flags['help'] {
		print(session_help_text())
		return 0
	}
	match verb {
		'list' {
			sessions := agent.list_live_sessions()
			payload := SessionListResponse{
				schema_version: agent.observation_schema_version
				sessions:       sessions
			}
			println(json2.encode(payload, escape_unicode: true, time_as_unix: true))
			return 0
		}
		'create' {
			sid := parsed.flags['session'] or { agent.generate_session_id() }
			cols := u16((parsed.flags['cols'] or { '80' }).int())
			rows := u16((parsed.flags['rows'] or { '24' }).int())
			cwd := parsed.flags['cwd'] or { parsed.flags['working-directory'] or { '' } }
			scrollback := u32((parsed.flags['scrollback'] or {
				parsed.flags['scrollback-limit'] or { '${agent.default_agent_scrollback_limit}' }
			}).int())
			term_name := parsed.flags['term'] or { '' }
			detach := parsed.bool_flags['detach'] || parsed.bool_flags['daemon']
			if detach {
				return spawn_detached_session(sid, cols, rows, cwd, scrollback, term_name,
					parsed.bool_flags['agent'], parsed.command)
			}
			mut sess := agent.HeadlessSession.start(agent.HeadlessConfig{
				session_id:        sid
				command:           parsed.command
				working_directory: cwd
				cols:              cols
				rows:              rows
				scrollback_limit:  uint(scrollback)
				agent_mode:        true
				term:              term_name
			})!
			defer {
				sess.close()
			}
			mut srv := agent.start_session_ipc_server(mut sess)!
			defer {
				srv.stop()
			}
			println(json2.encode(sess.inspect(), escape_unicode: true, time_as_unix: true))
			for srv.running {
				_ = sess.poll()
				if !sess.alive && parsed.bool_flags['exit-on-eof'] {
					break
				}
				time.sleep(15 * time.millisecond)
			}
			return if sess.has_child_exit_code { sess.child_exit_code } else { 0 }
		}
		'inspect' {
			sid := resolve_cli_session_id(&parsed)!
			resp := agent.send_session_rpc(sid, agent.SessionRpcRequest{ op: 'inspect' })!
			info := resp.inspect or { return error('missing inspect payload') }
			println(json2.encode(info, escape_unicode: true, time_as_unix: true))
			return 0
		}
		'snapshot' {
			sid := resolve_cli_session_id(&parsed)!
			want_ansi := parsed.bool_flags['ansi']
			want_text := parsed.bool_flags['text']
			want_json := parsed.bool_flags['json'] || (!want_ansi && !want_text)
			region := parsed.flags['region'] or { '' }
			redact := parsed.bool_flags['redact']
			resp := agent.send_session_rpc(sid, agent.SessionRpcRequest{
				op:           'snapshot'
				include_ansi: want_ansi
				include_text: true
				region:       region
				redact:       redact
			})!
			snap := resp.snapshot or { return error('missing snapshot payload') }
			if want_json {
				println(agent.format_observation_json(&snap))
			} else if want_ansi {
				print(snap.ansi)
			} else if snap.text.len > 0 {
				println(snap.text)
			}
			return 0
		}
		'wait' {
			sid := resolve_cli_session_id(&parsed)!
			since_seq := u64((parsed.flags['since'] or {
				parsed.flags['since-seq'] or { '0' }
			}).i64())
			idle_ms := (parsed.flags['idle-ms'] or { '0' }).int()
			timeout_ms := (parsed.flags['timeout-ms'] or { '5000' }).int()
			contains := parsed.flags['contains'] or { '' }
			until_exit := parsed.bool_flags['exit'] || parsed.bool_flags['until-exit']
			resp := agent.send_session_rpc(sid, agent.SessionRpcRequest{
				op:         'wait'
				since_seq:  since_seq
				contains:   contains
				idle_ms:    idle_ms
				until_exit: until_exit
				timeout_ms: timeout_ms
			})!
			wr := resp.wait_result or { return error('missing wait result') }
			println(json2.encode(wr, escape_unicode: true, time_as_unix: true))
			return if wr.matched { 0 } else { 1 }
		}
		'events' {
			sid := resolve_cli_session_id(&parsed)!
			since_seq := u64((parsed.flags['since'] or {
				parsed.flags['since-seq'] or { '0' }
			}).i64())
			max_ev := (parsed.flags['max'] or { '64' }).int()
			resp := agent.send_session_rpc(sid, agent.SessionRpcRequest{
				op:         'events'
				since_seq:  since_seq
				max_events: max_ev
			})!
			ev := resp.events or { return error('missing events payload') }
			println(json2.encode(ev, escape_unicode: true, time_as_unix: true))
			return 0
		}
		'send' {
			sid := resolve_cli_session_id(&parsed)!
			text := parsed.flags['text'] or { parsed.positional.join(' ') }
			enter := parsed.bool_flags['enter'] || parsed.bool_flags['linefeed']
			resp := agent.send_session_rpc(sid, agent.SessionRpcRequest{
				op:       'send'
				input:    text
				linefeed: enter
			})!
			if parsed.bool_flags['json'] {
				if info := resp.inspect {
					println(json2.encode(info, escape_unicode: true, time_as_unix: true))
				}
			}
			return 0
		}
		'resize' {
			sid := resolve_cli_session_id(&parsed)!
			cols := u16((parsed.flags['cols'] or { '80' }).int())
			rows := u16((parsed.flags['rows'] or { '24' }).int())
			resp := agent.send_session_rpc(sid, agent.SessionRpcRequest{
				op:   'resize'
				cols: cols
				rows: rows
			})!
			if info := resp.inspect {
				println(json2.encode(info, escape_unicode: true, time_as_unix: true))
			}
			return 0
		}
		'screenshot' {
			sid := resolve_cli_session_id(&parsed)!
			out_path := parsed.flags['output'] or { parsed.flags['screenshot'] or { '' } }
			if out_path.len == 0 {
				return error('witty session screenshot requires --output=<path.png>')
			}
			_ = agent.send_session_rpc(sid, agent.SessionRpcRequest{
				op:          'screenshot'
				output_path: os.abs_path(out_path)
			})!
			return 0
		}
		'close' {
			sid := resolve_cli_session_id(&parsed)!
			_ = agent.send_session_rpc(sid, agent.SessionRpcRequest{ op: 'close' })!
			println('{"closed":true,"session_id":"${sid}"}')
			return 0
		}
		else {
			return error('unknown session verb: ${verb}')
		}
	}
}

fn spawn_detached_session(sid string, cols u16, rows u16, cwd string, scrollback u32, term_name string, agent_flag bool, command []string) !int {
	valid_sid := agent.validate_session_id(sid)!
	exe := os.executable()
	mut child_args := ['--headless', '--detach-worker', '--session=${valid_sid}', '--cols=${cols}',
		'--rows=${rows}', '--scrollback-limit=${scrollback}']
	if agent_flag {
		child_args << '--agent'
	}
	if cwd.len > 0 {
		child_args << '--cwd=${cwd}'
	}
	if term_name.len > 0 {
		child_args << '--term=${term_name}'
	}
	if command.len > 0 {
		child_args << '-e'
		child_args << command
	}
	mut proc := os.new_process(exe)
	mut child_env := os.environ()
	child_env['GC_MARKERS'] = '1'
	proc.set_environment(child_env)
	proc.set_args(child_args)
	proc.run()
	if proc.pid <= 0 {
		proc.close()
		return error('failed to spawn detached headless session')
	}
	// Wait briefly until the detached worker closes inherited stdio pipes and
	// accepts inspect on its Unix domain socket.
	deadline := time.sys_mono_now() + 2_000_000_000
	for time.sys_mono_now() < deadline {
		if resp := agent.send_session_rpc(valid_sid, agent.SessionRpcRequest{ op: 'inspect' }) {
			if info := resp.inspect {
				println(json2.encode(info, escape_unicode: true, time_as_unix: true))
				return 0
			}
		}
		if !proc.is_alive() {
			return error('detached session ${valid_sid} exited before socket became ready')
		}
		time.sleep(15 * time.millisecond)
	}
	return error('detached session ${valid_sid} did not become ready within 2s')
}

pub fn run_screen_command(args []string) !int {
	configure_agent_logging()
	parsed := parse_cli_flags(args)
	if parsed.bool_flags['help'] {
		print(screen_help_text())
		return 0
	}
	want_diff := parsed.bool_flags['diff']
	want_json := parsed.bool_flags['json'] || want_diff
	want_ansi := parsed.bool_flags['ansi']
	want_cursor := parsed.bool_flags['cursor']
	region := parsed.flags['region'] or { '' }
	redact := parsed.bool_flags['redact']
	since_seq := u64((parsed.flags['since'] or {
		parsed.flags['since-seq'] or { '0' }
	}).i64())

	if parsed.command.len > 0 {
		cols := u16((parsed.flags['cols'] or { '80' }).int())
		rows := u16((parsed.flags['rows'] or { '24' }).int())
		cwd := parsed.flags['cwd'] or { parsed.flags['working-directory'] or { '' } }
		mut sess := agent.HeadlessSession.start(agent.HeadlessConfig{
			command:           parsed.command
			working_directory: cwd
			cols:              cols
			rows:              rows
			agent_mode:        true
		})!
		defer {
			sess.close()
		}
		_ = sess.wait(agent.WaitOptions{ until_exit: true, timeout_ms: 10000 })!
		time.sleep(15 * time.millisecond)
		reg := agent.parse_region_spec(region)!
		snap := sess.snapshot(agent.SnapshotOptions{
			include_ansi: want_ansi
			include_text: true
			region:       reg
			redact:       redact
		})!
		return print_screen_output(&snap, none, want_json, want_ansi, want_cursor)
	}

	sid := resolve_cli_session_id(&parsed)!
	if want_diff {
		resp := agent.send_session_rpc(sid, agent.SessionRpcRequest{
			op:           'diff'
			since_seq:    since_seq
			include_ansi: want_ansi
			region:       region
			redact:       redact
		})!
		d := resp.diff or { return error('missing diff payload') }
		if parsed.bool_flags['text'] && !parsed.bool_flags['json'] {
			print(agent.format_diff_text(&d))
		} else {
			println(agent.format_diff_json(&d))
		}
		return 0
	}
	resp := agent.send_session_rpc(sid, agent.SessionRpcRequest{
		op:           'snapshot'
		include_ansi: want_ansi
		include_text: true
		region:       region
		redact:       redact
	})!
	snap := resp.snapshot or { return error('missing snapshot payload') }
	return print_screen_output(&snap, none, want_json, want_ansi, want_cursor)
}

fn print_screen_output(snap &agent.ObservationSnapshot, _ ?agent.ObservationDiff, want_json bool, want_ansi bool, want_cursor bool) int {
	if want_cursor {
		if want_json {
			println(agent.format_cursor_json(snap))
		} else {
			println('${snap.cursor.row},${snap.cursor.col}')
		}
		return 0
	}
	if want_json {
		println(agent.format_observation_json(snap))
		return 0
	}
	if want_ansi {
		print(snap.ansi)
		return 0
	}
	if snap.text.len > 0 {
		println(snap.text)
	}
	return 0
}

pub fn run_mcp_command(args []string) !int {
	configure_agent_logging()
	parsed := parse_cli_flags(args)
	if parsed.bool_flags['help'] {
		println('Usage: witty mcp [--session=<id>]')
		return 0
	}
	sid := parsed.flags['session'] or { '' }
	agent.run_mcp_stdio(sid)!
	return 0
}

fn run_headless_entrypoint(args []string, screenshot_path string, settle_delay f64, exit_on_eof bool, _renderer_mode string) !int {
	configure_agent_logging()
	parsed := parse_cli_flags(args)
	detached_worker := parsed.bool_flags['detach-worker']
	if detached_worker {
		detach_stdio_to_devnull()
	}
	agent_mode := parsed.bool_flags['agent']
	cols := u16((parsed.flags['cols'] or { '80' }).int())
	rows := u16((parsed.flags['rows'] or { '24' }).int())
	cwd := parsed.flags['cwd'] or { parsed.flags['working-directory'] or { '' } }
	scrollback := u32((parsed.flags['scrollback'] or {
		parsed.flags['scrollback-limit'] or { '${agent.default_agent_scrollback_limit}' }
	}).int())
	term_name := parsed.flags['term'] or { '' }
	sid := parsed.flags['session'] or { '' }

	if parsed.bool_flags['detach'] && sid.len > 0 {
		return spawn_detached_session(sid, cols, rows, cwd, scrollback, term_name, agent_mode,
			parsed.command)
	}

	mut sess := agent.HeadlessSession.start(agent.HeadlessConfig{
		session_id:        sid
		command:           parsed.command
		working_directory: cwd
		cols:              cols
		rows:              rows
		scrollback_limit:  uint(scrollback)
		agent_mode:        agent_mode || parsed.bool_flags['headless']
		term:              term_name
	})!
	defer {
		sess.close()
	}

	if screenshot_path != '' {
		settle_ms := if 'settle-ms' in parsed.flags || os.getenv_opt('SCREENSHOT_SETTLE_SECONDS') != none {
			int(settle_delay * 1000.0)
		} else {
			20
		}
		if parsed.command.len > 0 {
			_ = sess.wait(agent.WaitOptions{ until_exit: true, timeout_ms: 10000 })!
		} else if settle_ms > 0 {
			_ = sess.wait(agent.WaitOptions{ idle_ms: settle_ms, timeout_ms: settle_ms + 500 })!
		}
		if settle_ms > 0 {
			time.sleep(time.Duration(settle_ms) * time.millisecond)
		}
		sess.screenshot_png(screenshot_path)!
		return 0
	}

	if sid.len > 0 || parsed.command.len == 0 {
		mut srv := agent.start_session_ipc_server(mut sess)!
		defer {
			srv.stop()
		}
		if !detached_worker && (agent_mode || parsed.bool_flags['json']) {
			println(json2.encode(sess.inspect(), escape_unicode: true, time_as_unix: true))
		}
		for srv.running {
			_ = sess.poll()
			if !sess.alive && exit_on_eof {
				break
			}
			time.sleep(15 * time.millisecond)
		}
		return if sess.has_child_exit_code { sess.child_exit_code } else { 0 }
	}

	// One-shot command execution in headless/agent mode.
	_ = sess.wait(agent.WaitOptions{ until_exit: true, timeout_ms: 30000 })!
	time.sleep(15 * time.millisecond)
	snap := sess.snapshot(agent.SnapshotOptions{ include_text: true })!
	if agent_mode || parsed.bool_flags['json'] {
		println(agent.format_observation_json(&snap))
	} else if snap.text.len > 0 {
		println(snap.text)
	}
	return if sess.has_child_exit_code { sess.child_exit_code } else { 0 }
}
