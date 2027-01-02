module agent

import build_meta
import encoding.base64
import json2
import os
import security

pub const mcp_protocol_version = '2024-11-05'
pub const max_mcp_message_bytes = 1024 * 1024

pub struct McpToolSpec {
pub:
	name        string
	description string
	schema      map[string]json2.Any
}

pub struct McpServer {
pub:
	default_session_id string
	allow_input        bool
pub mut:
	owned_sessions map[string]&HeadlessSession
	owned_servers  map[string]&SessionIpcServer
}

pub fn McpServer.new(default_session_id string) McpServer {
	return McpServer{
		default_session_id: default_session_id
		allow_input:        false
	}
}

pub fn McpServer.new_with_options(default_session_id string, allow_input bool) McpServer {
	return McpServer{
		default_session_id: default_session_id
		allow_input:        allow_input
	}
}

pub fn (mut m McpServer) deinit() {
	for _, mut srv in m.owned_servers {
		srv.stop()
	}
	m.owned_servers.clear()
	for _, mut sess in m.owned_sessions {
		sess.close()
	}
	m.owned_sessions.clear()
}

pub fn mcp_tool_catalog(allow_input bool) []McpToolSpec {
	mut tools := [
		McpToolSpec{
			name:        'session_list'
			description: 'List active local UID-owned headless Witty terminal sessions.'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any(map[string]json2.Any{})
			}
		},
		McpToolSpec{
			name:        'session_create'
			description: 'Start a local headless Witty terminal session with explicit command or shell.'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any({
					'session_id': json2.Any({
						'type': json2.Any('string')
					})
					'command':    json2.Any({
						'type':  json2.Any('array')
						'items': json2.Any({
							'type': json2.Any('string')
						})
					})
					'cwd':        json2.Any({
						'type': json2.Any('string')
					})
					'cols':       json2.Any({
						'type': json2.Any('integer')
					})
					'rows':       json2.Any({
						'type': json2.Any('integer')
					})
				})
			}
		},
		McpToolSpec{
			name:        'session_inspect'
			description: 'Inspect session dimensions, cursor, alt_screen, sequence, and honest OSC 133 command status.'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any({
					'session_id': json2.Any({
						'type': json2.Any('string')
					})
				})
			}
		},
		McpToolSpec{
			name:        'terminal_screen'
			description: 'Observe terminal screen snapshot or incremental diff since a sequence number.'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any({
					'session_id': json2.Any({
						'type': json2.Any('string')
					})
					'diff':       json2.Any({
						'type': json2.Any('boolean')
					})
					'since_seq':  json2.Any({
						'type': json2.Any('integer')
					})
					'ansi':       json2.Any({
						'type': json2.Any('boolean')
					})
					'region':     json2.Any({
						'type': json2.Any('string')
					})
					'redact':     json2.Any({
						'type': json2.Any('boolean')
					})
				})
			}
		},
	]
	if allow_input {
		tools << McpToolSpec{
			name:        'session_send'
			description: 'Write UTF-8 text or control bytes directly into a local terminal session PTY.'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any({
					'session_id': json2.Any({
						'type': json2.Any('string')
					})
					'input':      json2.Any({
						'type': json2.Any('string')
					})
					'linefeed':   json2.Any({
						'type': json2.Any('boolean')
					})
				})
				'required':   json2.Any([json2.Any('input')])
			}
		}
		tools << McpToolSpec{
			name:        'session_send_key'
			description: 'Send a structured named key and modifier chord (e.g. Ctrl+C, Shift+Tab, Alt+Enter, ArrowUp, F5) encoded via Witty VT key encoder.'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any({
					'session_id': json2.Any({
						'type': json2.Any('string')
					})
					'key':        json2.Any({
						'type': json2.Any('string')
					})
					'mods':       json2.Any({
						'type':  json2.Any('array')
						'items': json2.Any({
							'type': json2.Any('string')
						})
					})
					'action':     json2.Any({
						'type': json2.Any('string')
					})
				})
				'required':   json2.Any([json2.Any('key')])
			}
		}
	}
	tools << [
		McpToolSpec{
			name:        'terminal_screenshot'
			description: 'Render a headless software PNG screenshot of a terminal session without requiring X11/Wayland.'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any({
					'session_id':  json2.Any({
						'type': json2.Any('string')
					})
					'output_path': json2.Any({
						'type': json2.Any('string')
					})
					'base64':      json2.Any({
						'type': json2.Any('boolean')
					})
				})
			}
		},
		McpToolSpec{
			name:        'session_blocks'
			description: 'Return recent OSC 133 semantic command blocks (command text, cwd, exit code, duration, bounded output) with optional secret redaction.'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any({
					'session_id': json2.Any({
						'type': json2.Any('string')
					})
					'limit':      json2.Any({
						'type': json2.Any('integer')
					})
					'redact':     json2.Any({
						'type': json2.Any('boolean')
					})
				})
			}
		},
	]
	tools << [
		McpToolSpec{
			name:        'session_resize'
			description: 'Resize a local terminal session (updates grid and delivers SIGWINCH).'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any({
					'session_id': json2.Any({
						'type': json2.Any('string')
					})
					'cols':       json2.Any({
						'type': json2.Any('integer')
					})
					'rows':       json2.Any({
						'type': json2.Any('integer')
					})
				})
				'required':   json2.Any([json2.Any('cols'), json2.Any('rows')])
			}
		},
		McpToolSpec{
			name:        'session_wait'
			description: 'Wait for terminal idle, substring match, sequence advance, or child exit.'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any({
					'session_id': json2.Any({
						'type': json2.Any('string')
					})
					'since_seq':  json2.Any({
						'type': json2.Any('integer')
					})
					'contains':   json2.Any({
						'type': json2.Any('string')
					})
					'idle_ms':    json2.Any({
						'type': json2.Any('integer')
					})
					'until_exit': json2.Any({
						'type': json2.Any('boolean')
					})
					'timeout_ms': json2.Any({
						'type': json2.Any('integer')
					})
				})
			}
		},
		McpToolSpec{
			name:        'session_close'
			description: 'Close a local headless terminal session and clean up its PTY and socket.'
			schema:      {
				'type':       json2.Any('object')
				'properties': json2.Any({
					'session_id': json2.Any({
						'type': json2.Any('string')
					})
				})
			}
		},
	]
	return tools
}

// handle_jsonrpc parses a single JSON-RPC 2.0 request/notification and returns
// the serialized JSON-RPC response (or none for notifications).
pub fn (mut m McpServer) handle_jsonrpc(raw_json string) ?string {
	parsed := json2.decode[json2.Any](raw_json) or {
		return mcp_error_response(json2.Null{}, -32700, 'parse error: ${err}')
	}
	obj := parsed.as_map()
	has_id := 'id' in obj
	id_val := obj['id'] or { json2.Any(json2.Null{}) }
	method := (obj['method'] or { json2.Any('') }).str()
	if method.len == 0 {
		if !has_id {
			return none
		}
		return mcp_error_response(id_val, -32600, 'missing method')
	}

	if method == 'notifications/initialized' || method.starts_with('notifications/') {
		return none
	}
	if !has_id {
		return none
	}
	security.validate_mcp_payload(method, uint(raw_json.len), security.AgentResourceLimits{}) or {
		return mcp_error_response(id_val, -32600, err.msg())
	}

	params := if p := obj['params'] { p.as_map() } else { map[string]json2.Any{} }
	match method {
		'initialize' {
			result := json2.Any({
				'protocolVersion': json2.Any(mcp_protocol_version)
				'capabilities':    json2.Any({
					'tools':     json2.Any(map[string]json2.Any{})
					'resources': json2.Any({
						'subscribe': json2.Any(true)
					})
				})
				'serverInfo':      json2.Any({
					'name':    json2.Any('witty-mcp')
					'version': json2.Any(build_meta.version_string)
				})
			})
			return mcp_result_response(id_val, result)
		}
		'ping' {
			return mcp_result_response(id_val, json2.Any(map[string]json2.Any{}))
		}
		'resources/list' {
			mut resources := []json2.Any{}
			mut seen := map[string]bool{}
			for entry in list_live_sessions() {
				seen[entry.session_id] = true
				resources << json2.Any({
					'uri':      json2.Any('witty://session/${entry.session_id}/screen')
					'name':     json2.Any('${entry.session_id} screen')
					'mimeType': json2.Any('application/json')
				})
				resources << json2.Any({
					'uri':      json2.Any('witty://session/${entry.session_id}/blocks')
					'name':     json2.Any('${entry.session_id} blocks')
					'mimeType': json2.Any('application/json')
				})
			}
			for sid, _ in m.owned_sessions {
				if sid in seen {
					continue
				}
				resources << json2.Any({
					'uri':      json2.Any('witty://session/${sid}/screen')
					'name':     json2.Any('${sid} screen')
					'mimeType': json2.Any('application/json')
				})
				resources << json2.Any({
					'uri':      json2.Any('witty://session/${sid}/blocks')
					'name':     json2.Any('${sid} blocks')
					'mimeType': json2.Any('application/json')
				})
			}
			return mcp_result_response(id_val, json2.Any({
				'resources': json2.Any(resources)
			}))
		}
		'resources/read' {
			uri := (params['uri'] or { json2.Any('') }).str()
			if !uri.starts_with('witty://session/') {
				return mcp_error_response(id_val, -32602, 'unsupported resource URI: ${uri}')
			}
			rest := uri.all_after('witty://session/')
			slash := rest.index_u8(`/`)
			if slash <= 0 {
				return mcp_error_response(id_val, -32602, 'invalid session resource URI: ${uri}')
			}
			sid := rest[..slash]
			kind := rest[slash + 1..]
			tool := match kind {
				'screen' { 'terminal_screen' }
				'blocks' { 'session_blocks' }
				else { return mcp_error_response(id_val, -32602, 'unknown resource kind: ${kind}') }
			}
			text, is_err := m.call_tool(tool, {
				'session_id': json2.Any(sid)
				'redact':     json2.Any(true)
			})
			if is_err {
				return mcp_error_response(id_val, -32603, text)
			}
			return mcp_result_response(id_val, json2.Any({
				'contents': json2.Any([
					json2.Any({
						'uri':      json2.Any(uri)
						'mimeType': json2.Any('application/json')
						'text':     json2.Any(text)
					}),
				])
			}))
		}
		'resources/subscribe' {
			return mcp_result_response(id_val, json2.Any(map[string]json2.Any{}))
		}
		'tools/list' {
			mut tools_arr := []json2.Any{}
			for spec in mcp_tool_catalog(m.allow_input) {
				tools_arr << json2.Any({
					'name':        json2.Any(spec.name)
					'description': json2.Any(spec.description)
					'inputSchema': json2.Any(spec.schema)
				})
			}
			return mcp_result_response(id_val, json2.Any({
				'tools': json2.Any(tools_arr)
			}))
		}
		'tools/call' {
			tool_name := (params['name'] or { json2.Any('') }).str()
			args := if a := params['arguments'] { a.as_map() } else { map[string]json2.Any{} }
			text, is_err := m.call_tool(tool_name, args)
			return mcp_result_response(id_val, json2.Any({
				'content': json2.Any([
					json2.Any({
						'type': json2.Any('text')
						'text': json2.Any(text)
					}),
				])
				'isError': json2.Any(is_err)
			}))
		}
		else {
			return mcp_error_response(id_val, -32601, 'method not found: ${method}')
		}
	}
}

fn (mut m McpServer) resolve_target_session_id(args map[string]json2.Any) !string {
	explicit := (args['session_id'] or { json2.Any('') }).str()
	if explicit.len > 0 {
		return validate_session_id(explicit)
	}
	if m.default_session_id.len > 0 {
		return validate_session_id(m.default_session_id)
	}
	if m.owned_sessions.len == 1 {
		for sid, _ in m.owned_sessions {
			return sid
		}
	}
	live := list_live_sessions()
	if live.len == 1 {
		return live[0].session_id
	}
	if live.len == 0 && m.owned_sessions.len == 0 {
		return error('no active session; pass session_id or call session_create first')
	}
	return error('multiple active sessions; pass explicit session_id')
}

fn (mut m McpServer) call_tool(name string, args map[string]json2.Any) (string, bool) {
	out := m.call_tool_inner(name, args) or {
		err_json := json2.encode(map[string]string{
			'error': err.msg()
		})
		return err_json, true
	}
	return out, false
}

fn (mut m McpServer) call_tool_inner(name string, args map[string]json2.Any) !string {
	match name {
		'session_list' {
			mut entries := list_live_sessions()
			for sid, _ in m.owned_sessions {
				if entries.any(it.session_id == sid) {
					continue
				}
				if mut sess := m.owned_sessions[sid] {
					info := sess.inspect()
					entries << SessionListEntry{
						session_id:       info.session_id
						pid:              info.pid
						child_pid:        info.child_pid
						compact_pages:    info.compact_pages
						alive:            info.alive
						sequence:         info.sequence
						cols:             info.dimensions.cols
						rows:             info.dimensions.rows
						alternate_screen: info.alternate_screen
						title:            info.title
						cwd:              info.cwd
						command:          info.command
						socket_path:      info.socket_path
					}
				}
			}
			return json2.encode(entries, escape_unicode: true, time_as_unix: true)
		}
		'session_create' {
			sid := (args['session_id'] or { json2.Any('') }).str()
			cwd := (args['cwd'] or { json2.Any('') }).str()
			cols_i := (args['cols'] or { json2.Any(80) }).int()
			rows_i := (args['rows'] or { json2.Any(24) }).int()
			mut cmd := []string{}
			if cmd_raw := args['command'] {
				for item in cmd_raw.as_array() {
					cmd << item.str()
				}
			}
			mut sess := HeadlessSession.start(HeadlessConfig{
				session_id:        sid
				command:           cmd
				working_directory: cwd
				cols:              u16(if cols_i > 0 { cols_i } else { 80 })
				rows:              u16(if rows_i > 0 { rows_i } else { 24 })
				agent_mode:        true
			})!
			$if !windows {
				srv := start_session_ipc_server(mut sess) or {
					sess.close()
					return err
				}
				m.owned_servers[sess.session_id] = srv
			}
			m.owned_sessions[sess.session_id] = sess
			return json2.encode(sess.inspect(), escape_unicode: true, time_as_unix: true)
		}
		'session_inspect' {
			sid := m.resolve_target_session_id(args)!
			if mut sess := m.owned_sessions[sid] {
				return json2.encode(sess.inspect(), escape_unicode: true, time_as_unix: true)
			}
			resp := send_session_rpc(sid, SessionRpcRequest{ op: 'inspect' })!
			info := resp.inspect or { return error('missing inspect payload') }
			return json2.encode(info, escape_unicode: true, time_as_unix: true)
		}
		'terminal_screen' {
			sid := m.resolve_target_session_id(args)!
			want_diff := (args['diff'] or { json2.Any(false) }).bool()
			since_seq := u64((args['since_seq'] or { json2.Any(0) }).i64())
			want_ansi := (args['ansi'] or { json2.Any(false) }).bool()
			region_str := (args['region'] or { json2.Any('') }).str()
			want_redact := (args['redact'] or { json2.Any(false) }).bool()
			reg := parse_region_spec(region_str)!
			if mut sess := m.owned_sessions[sid] {
				if want_diff {
					d := sess.diff(since_seq, SnapshotOptions{
						include_ansi: want_ansi
						region:       reg
						redact:       want_redact
					})!
					return format_diff_json(&d)
				}
				snap := sess.snapshot(SnapshotOptions{
					include_ansi: want_ansi
					include_text: true
					region:       reg
					redact:       want_redact
				})!
				return format_observation_json(&snap)
			}
			if want_diff {
				resp := send_session_rpc(sid, SessionRpcRequest{
					op:           'diff'
					since_seq:    since_seq
					include_ansi: want_ansi
					region:       region_str
					redact:       want_redact
				})!
				d := resp.diff or { return error('missing diff payload') }
				return format_diff_json(&d)
			}
			resp := send_session_rpc(sid, SessionRpcRequest{
				op:           'snapshot'
				include_ansi: want_ansi
				include_text: true
				region:       region_str
				redact:       want_redact
			})!
			snap := resp.snapshot or { return error('missing snapshot payload') }
			return format_observation_json(&snap)
		}
		'session_send' {
			if !m.allow_input {
				return error('session_send disabled unless --allow-input is passed')
			}
			sid := m.resolve_target_session_id(args)!
			input_str := (args['input'] or { json2.Any('') }).str()
			lf := (args['linefeed'] or { json2.Any(false) }).bool()
			if mut sess := m.owned_sessions[sid] {
				sess.send_input(input_str.bytes(), lf)!
				return json2.encode(sess.inspect(), escape_unicode: true, time_as_unix: true)
			}
			resp := send_session_rpc(sid, SessionRpcRequest{
				op:       'send'
				input:    input_str
				linefeed: lf
			})!
			info := resp.inspect or { return error('missing inspect payload') }
			return json2.encode(info, escape_unicode: true, time_as_unix: true)
		}
		'session_send_key' {
			if !m.allow_input {
				return error('session_send_key disabled unless --allow-input is passed')
			}
			sid := m.resolve_target_session_id(args)!
			key_name := (args['key'] or { json2.Any('') }).str()
			action := (args['action'] or { json2.Any('press') }).str()
			mut mods := []string{}
			if mods_raw := args['mods'] {
				for item in mods_raw.as_array() {
					mods << item.str()
				}
			}
			encoded := encode_agent_key(key_name, mods, action)!
			if mut sess := m.owned_sessions[sid] {
				sess.send_input(encoded, false)!
				return json2.encode(sess.inspect(), escape_unicode: true, time_as_unix: true)
			}
			resp := send_session_rpc(sid, SessionRpcRequest{
				op:       'send'
				input:    encoded.bytestr()
				linefeed: false
			})!
			info := resp.inspect or { return error('missing inspect payload') }
			return json2.encode(info, escape_unicode: true, time_as_unix: true)
		}
		'terminal_screenshot' {
			sid := m.resolve_target_session_id(args)!
			want_b64 := (args['base64'] or { json2.Any(false) }).bool()
			raw_out := (args['output_path'] or { json2.Any('') }).str()
			out_path := if raw_out.len > 0 {
				candidate := os.abs_path(raw_out)
				if candidate.contains('\x00') || !candidate.to_lower().ends_with('.png') {
					return error('output_path must be a .png file path without NUL bytes')
				}
				parent := os.dir(candidate)
				if !os.is_dir(parent) {
					return error('output_path parent directory does not exist: ${parent}')
				}
				if os.is_dir(candidate) {
					return error('output_path points to a directory: ${candidate}')
				}
				candidate
			} else {
				os.join_path(os.temp_dir(), 'witty-mcp-${sid}-${os.getpid()}.png')
			}
			if mut sess := m.owned_sessions[sid] {
				sess.screenshot_png(out_path)!
			} else {
				_ = send_session_rpc(sid, SessionRpcRequest{
					op:          'screenshot'
					output_path: out_path
				})!
			}
			if want_b64 {
				bytes := os.read_bytes(out_path)!
				if raw_out.len == 0 {
					os.rm(out_path) or {}
				}
				return json2.encode(json2.Any({
					'mimeType': json2.Any('image/png')
					'data':     json2.Any(base64.encode(bytes))
					'bytes':    json2.Any(bytes.len)
				}), escape_unicode: true, time_as_unix: true)
			}
			return json2.encode(json2.Any({
				'path': json2.Any(out_path)
			}), escape_unicode: true, time_as_unix: true)
		}
		'session_blocks' {
			sid := m.resolve_target_session_id(args)!
			limit := (args['limit'] or { json2.Any(32) }).int()
			want_redact := (args['redact'] or { json2.Any(true) }).bool()
			if mut sess := m.owned_sessions[sid] {
				blks := sess.recent_blocks_redacted(limit, want_redact)
				return json2.encode(blks, escape_unicode: true, time_as_unix: true)
			}
			resp := send_session_rpc(sid, SessionRpcRequest{
				op:         'blocks'
				max_events: limit
				redact:     want_redact
			})!
			blks := resp.blocks or { []CommandBlock{} }
			return json2.encode(blks, escape_unicode: true, time_as_unix: true)
		}
		'session_resize' {
			sid := m.resolve_target_session_id(args)!
			cols := u16((args['cols'] or { json2.Any(80) }).int())
			rows := u16((args['rows'] or { json2.Any(24) }).int())
			if mut sess := m.owned_sessions[sid] {
				sess.resize(cols, rows)!
				return json2.encode(sess.inspect(), escape_unicode: true, time_as_unix: true)
			}
			resp := send_session_rpc(sid, SessionRpcRequest{
				op:   'resize'
				cols: cols
				rows: rows
			})!
			info := resp.inspect or { return error('missing inspect payload') }
			return json2.encode(info, escape_unicode: true, time_as_unix: true)
		}
		'session_wait' {
			sid := m.resolve_target_session_id(args)!
			since_seq := u64((args['since_seq'] or { json2.Any(0) }).i64())
			contains := (args['contains'] or { json2.Any('') }).str()
			idle_ms := (args['idle_ms'] or { json2.Any(0) }).int()
			until_exit := (args['until_exit'] or { json2.Any(false) }).bool()
			timeout_ms := (args['timeout_ms'] or { json2.Any(5000) }).int()
			if mut sess := m.owned_sessions[sid] {
				wr := sess.wait(WaitOptions{
					since_seq:  since_seq
					contains:   contains
					idle_ms:    idle_ms
					until_exit: until_exit
					timeout_ms: timeout_ms
				})!
				return json2.encode(wr, escape_unicode: true, time_as_unix: true)
			}
			resp := send_session_rpc(sid, SessionRpcRequest{
				op:         'wait'
				since_seq:  since_seq
				contains:   contains
				idle_ms:    idle_ms
				until_exit: until_exit
				timeout_ms: timeout_ms
			})!
			wr := resp.wait_result or { return error('missing wait result') }
			return json2.encode(wr, escape_unicode: true, time_as_unix: true)
		}
		'session_close' {
			sid := m.resolve_target_session_id(args)!
			if mut srv := m.owned_servers[sid] {
				srv.stop()
				m.owned_servers.delete(sid)
			}
			if mut sess := m.owned_sessions[sid] {
				sess.close()
				m.owned_sessions.delete(sid)
				return '{"closed":true,"session_id":"${sid}"}'
			}
			_ = send_session_rpc(sid, SessionRpcRequest{ op: 'close' })!
			return '{"closed":true,"session_id":"${sid}"}'
		}
		else {
			return error('unknown tool: ${name}')
		}
	}
}

fn mcp_result_response(id json2.Any, result json2.Any) string {
	return json2.encode(json2.Any({
		'jsonrpc': json2.Any('2.0')
		'id':      id
		'result':  result
	}), escape_unicode: true, time_as_unix: true)
}

fn mcp_error_response(id json2.Any, code int, message string) string {
	return json2.encode(json2.Any({
		'jsonrpc': json2.Any('2.0')
		'id':      id
		'error':   json2.Any({
			'code':    json2.Any(code)
			'message': json2.Any(message)
		})
	}), escape_unicode: true, time_as_unix: true)
}

// run_mcp_stdio executes an opt-in local-first MCP JSON-RPC 2.0 loop on
// stdin/stdout, supporting both newline-delimited JSON and Content-Length framing.
pub fn run_mcp_stdio(default_session_id string, allow_input bool) ! {
	mut server := McpServer.new_with_options(default_session_id, allow_input)
	defer {
		server.deinit()
	}
	mut stdin_file := os.stdin()
	mut stdout_file := os.stdout()
	for {
		line := read_stdin_line(mut stdin_file) or { break }
		trimmed := line.trim_space()
		if trimmed.len == 0 {
			continue
		}
		if trimmed.to_lower().starts_with('content-length:') {
			len_str := trimmed['content-length:'.len..].trim_space()
			body_len := len_str.int()
			if body_len <= 0 || body_len > max_mcp_message_bytes {
				return error('invalid Content-Length header')
			}
			// Drain headers until blank line.
			for {
				hdr := read_stdin_line(mut stdin_file) or { return }
				if hdr.trim_space().len == 0 {
					break
				}
			}
			mut body := []u8{len: body_len}
			mut got := 0
			for got < body_len {
				n := stdin_file.read(mut body[got..]) or { return }
				if n <= 0 {
					return
				}
				got += n
			}
			if resp := server.handle_jsonrpc(body.bytestr()) {
				framed := 'Content-Length: ${resp.len}\r\n\r\n${resp}'
				stdout_file.write(framed.bytes())!
				stdout_file.flush()
			}
			continue
		}
		if resp := server.handle_jsonrpc(trimmed) {
			stdout_file.write((resp + '\n').bytes())!
			stdout_file.flush()
		}
	}
}

fn read_stdin_line(mut f os.File) ?string {
	mut buf := []u8{}
	mut ch := []u8{len: 1}
	for buf.len < max_mcp_message_bytes {
		n := f.read(mut ch) or { return none }
		if n == 0 {
			if buf.len == 0 {
				return none
			}
			return buf.bytestr()
		}
		if ch[0] == `\n` {
			return buf.bytestr()
		}
		buf << ch[0]
	}
	return buf.bytestr()
}
