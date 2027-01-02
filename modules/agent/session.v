module agent

import apprt
import configpkg
import crypto.sha256
import collections
import sys_os
import json2
import osc
import os
import renderer
import security
import sync
import terminal
import termio
import time
import eventloop

$if !windows {
	#include <sys/socket.h>
	#include <unistd.h>

	fn C.shutdown(sockfd int, how int) int
	fn C.read(fd int, buf voidptr, count uint) int
	fn C.write(fd int, buf voidptr, count uint) int
}

pub const default_agent_cols = u16(80)
pub const default_agent_rows = u16(24)
pub const default_agent_scrollback_limit = uint(262144) // 256 KiB bounded scrollback
pub const max_session_id_len = 64
pub const max_session_event_log = 128
pub const max_rpc_request_bytes = 256 * 1024
pub const max_rpc_response_bytes = 4 * 1024 * 1024

pub struct HeadlessConfig {
pub:
	session_id        string
	command           []string
	working_directory string
	cols              u16  = default_agent_cols
	rows              u16  = default_agent_rows
	scrollback_limit  uint = default_agent_scrollback_limit
	agent_mode        bool
	term              string
	resources_dir     ?string
	env               map[string]string
}

pub struct SessionEvent {
pub:
	sequence      u64
	kind          string
	detail        string
	has_exit_code bool
	exit_code     int
	timestamp_ms  i64
}

pub struct SessionEventsResponse {
pub:
	schema_version string = observation_schema_version
	session_id     string
	sequence       u64
	missed_updates bool
	events         []SessionEvent
}

pub struct SessionInspectInfo {
pub:
	schema_version      string = observation_schema_version
	session_id          string
	pid                 int
	child_pid           int
	compact_pages       bool
	alive               bool
	has_child_exit_code bool
	child_exit_code     int
	sequence            u64
	term                string
	agent_mode          bool
	dimensions          DimensionsSnapshot
	cursor              CursorSnapshot
	alternate_screen    bool
	title               string
	cwd                 string
	command             CommandLifecycleSnapshot
	socket_path         string
}

pub struct WaitOptions {
pub:
	since_seq  u64
	contains   string
	idle_ms    int
	until_exit bool
	timeout_ms int = 5000
}

pub struct WaitResult {
pub:
	schema_version      string = observation_schema_version
	session_id          string
	matched             bool
	timed_out           bool
	sequence            u64
	alive               bool
	has_child_exit_code bool
	child_exit_code     int
	snapshot            ObservationSnapshot
}

pub struct SessionListEntry {
pub:
	session_id       string
	pid              int
	child_pid        int
	compact_pages    bool
	alive            bool
	sequence         u64
	cols             u16
	rows             u16
	alternate_screen bool
	title            string
	cwd              string
	command          CommandLifecycleSnapshot
	socket_path      string
}

pub struct SessionRpcRequest {
pub:
	op                string
	session_id        string
	command           []string
	working_directory string
	scrollback_limit  uint
	term              string
	agent_mode        bool = true
	input             string
	linefeed          bool
	cols              u16
	rows              u16
	since_seq         u64
	include_ansi      bool
	include_text      bool = true
	region            string
	redact            bool
	contains          string
	idle_ms           int
	until_exit        bool
	timeout_ms        int = 5000
	max_events        int = 64
	output_path       string
}

pub struct SessionRpcResponse {
pub:
	ok          bool
	error       string
	inspect     ?SessionInspectInfo
	snapshot    ?ObservationSnapshot
	diff        ?ObservationDiff
	events      ?SessionEventsResponse
	wait_result ?WaitResult
	sessions    ?[]SessionListEntry
	blocks      ?[]CommandBlock
}

pub fn validate_session_id(raw string) !string {
	valid := security.validate_ipc_identifier(raw)!
	if valid.len > max_session_id_len {
		return error('session id must be 1..${max_session_id_len} characters')
	}
	for ch in valid.bytes() {
		allowed := (ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`)
			|| (ch >= `0` && ch <= `9`) || ch in [`_`, `-`, `.`]
		if !allowed {
			return error('session id contains invalid character')
		}
	}
	return valid
}

pub fn generate_session_id() string {
	now := u64(time.sys_mono_now())
	return 'witty-${os.getpid()}-${now % 1000000}'
}

// has_terminfo_entry checks standard terminfo search paths (plus optional
// extra dirs) for a compiled terminfo entry.
pub fn has_terminfo_entry(name string, extra_dirs []string) bool {
	if name.len == 0 {
		return false
	}
	mut dirs := []string{}
	if env_ti := os.getenv_opt('TERMINFO') {
		if env_ti.len > 0 {
			dirs << env_ti
		}
	}
	if env_dirs := os.getenv_opt('TERMINFO_DIRS') {
		for d in env_dirs.split(':') {
			if d.len > 0 {
				dirs << d
			}
		}
	}
	for d in extra_dirs {
		if d.len > 0 {
			dirs << d
		}
	}
	home := os.home_dir()
	if home.len > 0 {
		dirs << os.join_path(home, '.terminfo')
	}
	dirs << '/etc/terminfo'
	dirs << '/lib/terminfo'
	dirs << '/usr/share/terminfo'

	first_char := name[0..1]
	first_hex := '${name[0]:02x}'
	for dir in dirs {
		if os.is_file(os.join_path(dir, first_char, name))
			|| os.is_file(os.join_path(dir, first_hex, name)) {
			return true
		}
	}
	return false
}

// resolve_agent_term returns requested if it is an explicit non-witty TERM,
// or checks whether xterm-witty terminfo is actually installed before falling
// back honestly to xterm-256color.
pub fn resolve_agent_term(requested string, resources_dir ?string) string {
	if requested.len > 0 && requested != 'xterm-witty' {
		return requested
	}
	mut extra := []string{}
	if dir := resources_dir {
		parent := os.dir(dir)
		if parent.len > 0 {
			extra << os.join_path(parent, 'terminfo')
		}
	}
	if has_terminfo_entry('xterm-witty', extra) {
		return 'xterm-witty'
	}
	return 'xterm-256color'
}

pub fn session_socket_path(session_id string) !string {
	valid := validate_session_id(session_id)!
	dir := apprt.ipc_socket_dir()
	direct := os.join_path(dir, 's-${valid}.sock')
	if direct.len <= 103 {
		return direct
	}
	digest := sha256.sum(valid.bytes()).hex()[..16]
	hashed := os.join_path(dir, 's-${digest}.sock')
	if hashed.len > 103 {
		return error('session socket path exceeds sun_path limit')
	}
	return hashed
}

fn surface_message_push_headless(_ voidptr, queue_ptr voidptr, msg apprt.SurfaceMessage, timeout collections.BlockingQueueTimeout) u32 {
	if isnil(queue_ptr) {
		return 0
	}
	mut q := unsafe { &collections.BlockingQueue[apprt.SurfaceMessage](queue_ptr) }
	return q.push(msg, timeout)
}

fn headless_wakeup_cb(ud voidptr, _ &eventloop.Loop, _ &eventloop.Completion, r ?eventloop.ErrorKind) eventloop.CallbackAction {
	if _ := r {
		return .rearm
	}
	if !isnil(ud) {
		mut flag := unsafe { &bool(ud) }
		unsafe {
			*flag = true
		}
	}
	return .rearm
}

@[heap]
pub struct HeadlessSession {
pub:
	session_id string
	agent_mode bool
	term_name  string
pub mut:
	compact_pages       bool
	mu                  &sync.Mutex = unsafe { nil }
	config              configpkg.Config
	size                renderer.Size
	renderer_state      renderer.RenderState
	renderer_wakeup     eventloop.Async
	renderer_mailbox    &collections.BlockingQueue[renderer.RendererMessage] = unsafe { nil }
	surface_queue       &collections.BlockingQueue[apprt.SurfaceMessage]     = unsafe { nil }
	io                  termio.Termio
	io_thread           termio.Thread
	io_os_thread        ?thread
	loop                eventloop.Loop
	wakeup_c            eventloop.Completion
	wakeup_seen         bool
	block_tracker       BlockTracker
	history             ObservationHistory
	event_log           []SessionEvent
	oldest_event_seq    u64
	alive               bool = true
	has_child_exit_code bool
	child_exit_code     int
	title               string
	cwd                 string
	sequence            u64 = 1
	last_activity_ms    i64
	socket_path         string
	closed              bool
}

pub fn HeadlessSession.start(cfg HeadlessConfig) !&HeadlessSession {
	sid := if cfg.session_id.len > 0 {
		validate_session_id(cfg.session_id)!
	} else {
		generate_session_id()
	}

	cols := if cfg.cols > 0 { cfg.cols } else { default_agent_cols }
	rows := if cfg.rows > 0 { cfg.rows } else { default_agent_rows }

	mut base_cfg := configpkg.Config.default_config()
	if cfg.agent_mode {
		base_cfg.scrollback_limit = if cfg.scrollback_limit > 0 {
			cfg.scrollback_limit
		} else {
			default_agent_scrollback_limit
		}
		base_cfg.cursor_style_blink = false
		base_cfg.term = resolve_agent_term(cfg.term, cfg.resources_dir)
	} else {
		if cfg.scrollback_limit > 0 {
			base_cfg.scrollback_limit = cfg.scrollback_limit
		}
		base_cfg.term = resolve_agent_term(cfg.term, cfg.resources_dir)
	}
	if cfg.working_directory.len > 0 {
		base_cfg.working_directory = cfg.working_directory
	}

	// Deterministic cell metrics in headless mode (zero Fontconfig/GPU required).
	cell_w := u32(8)
	cell_h := u32(16)
	size := renderer.Size{
		screen: renderer.ScreenSize{
			width:  u32(cols) * cell_w
			height: u32(rows) * cell_h
		}
		cell:   renderer.CellSize{
			width:  cell_w
			height: cell_h
		}
	}

	mut env := sys_os.get_env_map() or { map[string]string{} }
	env.delete('GHOSTTY_LOG')
	env.delete('VTE_VERSION')
	for k, v in cfg.env {
		env[k] = v
	}
	if cfg.agent_mode {
		env['WITTY_AGENT'] = '1'
		env['WITTY_SESSION_ID'] = sid
	}

	// Keep resources_dir only if xterm-witty terminfo is actually present alongside it;
	// otherwise omit so Subprocess.init does not advertise a missing terminfo.
	effective_resources := if base_cfg.term == 'xterm-witty' {
		cfg.resources_dir
	} else {
		none
	}

	cmd_opt := if cfg.command.len > 0 {
		?configpkg.Command(configpkg.DirectCmd{ direct: cfg.command.clone() })
	} else {
		none
	}
	wd_opt := if cfg.working_directory.len > 0 {
		?string(cfg.working_directory)
	} else {
		none
	}

	mut init_ok := false
	mut render_state := renderer.RenderState{
		mutex: sync.new_mutex()
	}
	defer {
		if !init_ok {
			render_state.mutex.destroy()
		}
	}

	mut loop := eventloop.Loop.init(eventloop.Options{})!
	defer {
		if !init_ok {
			loop.deinit()
		}
	}

	mut wakeup := eventloop.Async.init()!
	defer {
		if !init_ok {
			wakeup.deinit()
		}
	}

	mut r_mailbox := collections.BlockingQueue.create[renderer.RendererMessage](64)!
	defer {
		if !init_ok {
			r_mailbox.destroy()
		}
	}

	mut s_queue := collections.BlockingQueue.create[apprt.SurfaceMessage](256)!
	defer {
		if !init_ok {
			s_queue.destroy()
		}
	}

	mut io_thread := termio.Thread.init()!
	defer {
		if !init_ok {
			io_thread.deinit()
		}
	}

	mut io_exec := termio.Exec.init(termiopkg_exec_cfg(cmd_opt, env, base_cfg, wd_opt,
		effective_resources))!
	mut io_owned := false
	defer {
		if !io_owned {
			io_exec.deinit()
		}
	}

	mut io_mailbox := termio.Mailbox.init_spsc()!
	defer {
		if !io_owned {
			io_mailbox.deinit()
		}
	}

	mut session := &HeadlessSession{
		session_id:       sid
		agent_mode:       cfg.agent_mode
		term_name:        base_cfg.term
		mu:               sync.new_mutex()
		config:           base_cfg
		size:             size
		renderer_state:   render_state
		renderer_wakeup:  wakeup
		renderer_mailbox: r_mailbox
		surface_queue:    s_queue
		io_thread:        io_thread
		loop:             loop
		block_tracker:    BlockTracker.new(BlockTrackerConfig{})
		history:          ObservationHistory.new(default_history_capacity)
		cwd:              cfg.working_directory
		last_activity_ms: i64(time.sys_mono_now() / 1_000_000)
	}
	defer {
		if !init_ok {
			if io_owned {
				session.io.deinit()
			}
			session.config.deinit()
			session.mu.destroy()
		}
	}
	if cfg.working_directory.len > 0 {
		session.block_tracker.set_cwd(cfg.working_directory)
	}

	session.io.init(termio.TermioOpts{
		size:             session.size
		full_config:      &session.config
		config:           termio.DerivedConfig.init(&session.config)!
		backend:          termio.Backend{ exec: io_exec }
		mailbox:          io_mailbox
		renderer_state:   &session.renderer_state
		renderer_wakeup:  session.renderer_wakeup
		renderer_mailbox: session.renderer_mailbox
		surface_mailbox:  apprt.SurfaceMailbox{
			surface: voidptr(session.surface_queue)
			app:     unsafe { nil }
			push_fn: surface_message_push_headless
		}
	})!
	io_owned = true

	// Re-initialize the primary ScreenSet with compact_pages: true (PR #47) on
	// minimal --agent/--headless sessions while honoring explicit --scrollback.
	if cfg.agent_mode || cfg.scrollback_limit == 0
		|| cfg.scrollback_limit <= default_agent_scrollback_limit {
		mut compact_term := terminal.Terminal.init(terminal.Options{
			cols:           cols
			rows:           rows
			max_scrollback: uint(session.config.scrollback_limit)
			compact_pages:  true
			colors:         session.io.terminal.colors
			default_modes:  session.io.terminal.modes.default
		})!
		compact_term.modes = session.io.terminal.modes
		compact_term.screens.active.cursor.cursor_style = session.io.terminal.screens.active.cursor.cursor_style
		compact_term.width_px = session.io.terminal.width_px
		compact_term.height_px = session.io.terminal.height_px
		for key in [terminal.ScreenKey.primary, .alternate] {
			if mut screen := compact_term.screens.get(key) {
				screen.kitty_images.set_limit(mut screen, uint(session.io.config.image_storage_limit))
			}
		}
		if cfg.working_directory.len > 0 {
			compact_term.set_pwd(cfg.working_directory) or {}
		}
		session.io.terminal.deinit()
		session.io.terminal = compact_term
		session.compact_pages = true
	}

	session.renderer_wakeup.wait(mut session.loop, &session.wakeup_c, &session.wakeup_seen,
		headless_wakeup_cb)

	// Record initial sequence=1 frame cleanly before launching the IO thread.
	session.record_current_frame_locked()
	session.push_event_locked('created', '', false, 0)

	mut writer := &session.io_thread
	mut tio := &session.io
	session.io_os_thread = spawn writer.thread_main(mut tio)
	init_ok = true
	return session
}

fn termiopkg_exec_cfg(cmd ?configpkg.Command, env map[string]string, cfg configpkg.Config, wd ?string, resources_dir ?string) termio.ExecConfig {
	return termio.ExecConfig{
		command:                    cmd
		env:                        env
		env_override:               cfg.env
		shell_integration:          cfg.shell_integration
		shell_integration_features: cfg.shell_integration_features
		working_directory:          wd
		resources_dir:              resources_dir
		term:                       cfg.term
	}
}

fn (mut s HeadlessSession) push_event_locked(kind string, detail string, has_code bool, code int) {
	if s.event_log.len >= max_session_event_log {
		s.event_log.delete(0)
	}
	ev := SessionEvent{
		sequence:      s.sequence
		kind:          kind
		detail:        detail
		has_exit_code: has_code
		exit_code:     code
		timestamp_ms:  i64(time.sys_mono_now() / 1_000_000)
	}
	s.event_log << ev
	s.oldest_event_seq = s.event_log[0].sequence
}

fn (mut s HeadlessSession) record_current_frame_locked() {
	if isnil(s.renderer_state.terminal_) {
		return
	}
	s.renderer_state.mutex.lock()
	snap := capture_observation_snapshot(s.renderer_state.terminal_, s.meta_locked(),
		SnapshotOptions{ include_text: false }) or {
		s.renderer_state.mutex.unlock()
		return
	}
	s.renderer_state.mutex.unlock()
	s.history.record(&snap)
}

fn (s &HeadlessSession) meta_locked() SessionMetaSnapshot {
	return SessionMetaSnapshot{
		session_id:          s.session_id
		pid:                 os.getpid()
		child_pid:           s.child_pid_locked()
		alive:               s.alive
		has_child_exit_code: s.has_child_exit_code
		child_exit_code:     s.child_exit_code
		sequence:            s.sequence
		title:               s.title
		cwd:                 s.cwd
		command:             command_lifecycle_from_tracker(&s.block_tracker, s.cwd)
	}
}

fn (s &HeadlessSession) child_pid_locked() int {
	proc := s.io.backend.exec.subprocess.process or { return 0 }
	return match proc {
		termio.SubprocessForkExec { proc.command.pid or { 0 } }
		termio.SubprocessFlatpak { 0 }
	}
}

// poll drains pending wakeup signals and surface events, advancing the
// monotonic sequence whenever PTY output or surface state changes.
pub fn (mut s HeadlessSession) poll() bool {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	return s.poll_locked()
}

fn (mut s HeadlessSession) drain_surface_queue_locked(now_ms i64) (bool, bool) {
	mut drained := false
	mut changed := false
	for {
		msg := s.surface_queue.pop() or { break }
		drained = true
		match msg {
			apprt.ChildExited {
				s.alive = false
				s.has_child_exit_code = true
				s.child_exit_code = int(msg.exit_code)
				s.sequence++
				s.last_activity_ms = now_ms
				s.push_event_locked('exited', '', true, int(msg.exit_code))
				changed = false // sequence already bumped
			}
			apprt.SurfaceMessagePwdChange {
				mut req := msg.req
				new_cwd := req.slice().bytestr()
				req.deinit()
				if new_cwd.len > 0 {
					s.cwd = new_cwd
					s.block_tracker.set_cwd(new_cwd)
					s.sequence++
					s.last_activity_ms = now_ms
					s.push_event_locked('cwd', new_cwd, false, 0)
					changed = false
				}
			}
			apprt.SurfaceMessageSetTitle {
				mut title_len := 0
				for title_len < msg.title.len && msg.title[title_len] != 0 {
					title_len++
				}
				new_title := msg.title[..title_len].bytestr()
				if new_title != s.title {
					s.title = new_title
					s.sequence++
					s.last_activity_ms = now_ms
					s.push_event_locked('title', new_title, false, 0)
					changed = false
				}
			}
			apprt.SurfaceMessageStartCommand {
				s.block_tracker.handle_osc133(osc.SemanticPrompt{
					action: .fresh_line_new_prompt
				}, now_ms, 0)
				s.block_tracker.handle_osc133(osc.SemanticPrompt{
					action: .end_input_start_output
				}, now_ms, 0)
				s.sequence++
				s.last_activity_ms = now_ms
				s.push_event_locked('command_start', '', false, 0)
				changed = false
			}
			apprt.SurfaceMessageStopCommand {
				exit_opts := if code := msg.exit_code { '${code}' } else { '' }
				if s.block_tracker.active_block() == none {
					s.block_tracker.handle_osc133(osc.SemanticPrompt{
						action: .fresh_line_new_prompt
					}, now_ms, 0)
					s.block_tracker.handle_osc133(osc.SemanticPrompt{
						action: .end_input_start_output
					}, now_ms, 0)
				}
				s.block_tracker.handle_osc133(osc.SemanticPrompt{
					action:              .end_command
					options_unvalidated: exit_opts
				}, now_ms, 0)
				has_code := msg.exit_code != none
				code := if c := msg.exit_code { int(c) } else { 0 }
				s.sequence++
				s.last_activity_ms = now_ms
				s.push_event_locked('command_finished', '', has_code, code)
				changed = false
			}
			apprt.SurfaceMessageClipboardWrite {
				mut req := msg.req
				req.deinit()
			}
			apprt.SurfaceMessageClose {
				s.alive = false
			}
			else {}
		}
	}
	return drained, changed
}

fn (mut s HeadlessSession) poll_locked() bool {
	if s.closed {
		return false
	}
	mut changed := false
	s.wakeup_seen = false
	s.loop.run(.no_wait) or {}
	if s.wakeup_seen {
		changed = true
	}
	for {
		_ = s.renderer_mailbox.pop() or { break }
		changed = true
	}

	now_ms := i64(time.sys_mono_now() / 1_000_000)
	_, queue_changed := s.drain_surface_queue_locked(now_ms)
	if queue_changed {
		changed = true
	}

	if changed {
		s.sequence++
		s.last_activity_ms = now_ms
		s.record_current_frame_locked()
		s.push_event_locked('output', '', false, 0)
		return true
	}
	if s.history.frames.len == 0 || s.history.frames[s.history.frames.len - 1].sequence != s.sequence {
		s.record_current_frame_locked()
	}
	return s.event_log.len > 0 && s.event_log[s.event_log.len - 1].sequence == s.sequence
}

pub fn (mut s HeadlessSession) send_input(data []u8, linefeed bool) ! {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	if s.closed {
		return error('session is closed')
	}
	if !s.alive {
		return error('session child process has exited')
	}
	mut payload := data.bytestr()
	if linefeed {
		$if windows {
			payload += '\r'
		} $else {
			payload += '\n'
		}
	}
	if payload.len == 0 {
		return
	}
	s.io.queue_message(termio.Message(termio.MessageWriteAlloc{ data: payload }), .unlocked)
	s.last_activity_ms = i64(time.sys_mono_now() / 1_000_000)
}

pub fn (mut s HeadlessSession) resize(cols u16, rows u16) ! {
	if cols == 0 || rows == 0 || cols > 1000 || rows > 1000 {
		return error('invalid terminal dimensions ${cols}x${rows}')
	}
	s.mu.lock()
	if s.closed {
		s.mu.unlock()
		return error('session is closed')
	}
	new_size := renderer.Size{
		screen: renderer.ScreenSize{
			width:  u32(cols) * s.size.cell.width
			height: u32(rows) * s.size.cell.height
		}
		cell:   s.size.cell
	}
	s.size = new_size
	s.io.queue_message(termio.Message(new_size), .unlocked)
	s.sequence++
	s.last_activity_ms = i64(time.sys_mono_now() / 1_000_000)
	s.push_event_locked('resize', '${cols}x${rows}', false, 0)
	s.mu.unlock()

	// termio coalesces resize events on a short timer (coalesce_min_ms); wait
	// briefly so callers calling inspect/snapshot immediately observe the new size.
	deadline := time.sys_mono_now() + 500_000_000
	for time.sys_mono_now() < deadline {
		s.mu.lock()
		closed := s.closed || isnil(s.renderer_state.terminal_)
		mut applied := false
		if !closed {
			s.renderer_state.mutex.lock()
			applied = s.renderer_state.terminal_.cols == cols
				&& s.renderer_state.terminal_.rows == rows
			s.renderer_state.mutex.unlock()
		}
		s.mu.unlock()
		if closed || applied {
			break
		}
		time.sleep(5 * time.millisecond)
	}
}

pub fn (mut s HeadlessSession) snapshot(opts SnapshotOptions) !ObservationSnapshot {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	s.poll_locked()
	return s.snapshot_locked(opts)
}

fn (mut s HeadlessSession) snapshot_locked(opts SnapshotOptions) !ObservationSnapshot {
	if s.closed || isnil(s.renderer_state.terminal_) {
		return error('session is closed')
	}
	s.renderer_state.mutex.lock()
	snap := capture_observation_snapshot(s.renderer_state.terminal_, s.meta_locked(),
		opts) or {
		s.renderer_state.mutex.unlock()
		return err
	}
	s.renderer_state.mutex.unlock()
	security.validate_agent_snapshot_request(u32(snap.lines.len), s.block_tracker.block_count(),
		uint(snap.text.len + snap.ansi.len), security.AgentResourceLimits{})!
	if !opts.region.active && !opts.redact {
		s.history.record(&snap)
	}
	return snap
}

pub fn (mut s HeadlessSession) diff(since_seq u64, opts SnapshotOptions) !ObservationDiff {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	s.poll_locked()
	snap := s.snapshot_locked(SnapshotOptions{
		include_ansi: opts.include_ansi
		include_text: false
		region:       opts.region
		redact:       opts.redact
		redaction:    opts.redaction
	})!
	return s.history.diff_since(&snap, since_seq)
}

pub fn (mut s HeadlessSession) events(since_seq u64, max_events int) SessionEventsResponse {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	s.poll_locked()
	limit := if max_events > 0 { max_events } else { max_session_event_log }
	missed := since_seq > 0 && s.oldest_event_seq > 1 && since_seq < s.oldest_event_seq - 1
	mut out := []SessionEvent{}
	for ev in s.event_log {
		if ev.sequence > since_seq {
			out << ev
			if out.len >= limit {
				break
			}
		}
	}
	return SessionEventsResponse{
		schema_version: observation_schema_version
		session_id:     s.session_id
		sequence:       s.sequence
		missed_updates: missed
		events:         out
	}
}

pub fn (mut s HeadlessSession) inspect() SessionInspectInfo {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	s.poll_locked()
	snap := s.snapshot_locked(SnapshotOptions{ include_text: false }) or { ObservationSnapshot{} }
	// Re-drain surface messages queued between poll_locked() and snapshot_locked()
	// so command/title/cwd/exit state cannot lag behind the captured screen state.
	s.drain_surface_queue_locked(i64(time.sys_mono_now() / 1_000_000))
	return SessionInspectInfo{
		schema_version:      observation_schema_version
		session_id:          s.session_id
		pid:                 os.getpid()
		child_pid:           s.child_pid_locked()
		compact_pages:       s.compact_pages
		alive:               s.alive
		has_child_exit_code: s.has_child_exit_code
		child_exit_code:     s.child_exit_code
		sequence:            s.sequence
		term:                s.term_name
		agent_mode:          s.agent_mode
		dimensions:          snap.dimensions
		cursor:              snap.cursor
		alternate_screen:    snap.alternate_screen
		title:               s.title
		cwd:                 s.cwd
		command:             command_lifecycle_from_tracker(&s.block_tracker, s.cwd)
		socket_path:         s.socket_path
	}
}

pub fn (mut s HeadlessSession) wait(opts WaitOptions) !WaitResult {
	timeout := if opts.timeout_ms > 0 { opts.timeout_ms } else { 5000 }
	deadline := time.sys_mono_now() + u64(timeout) * 1_000_000
	for {
		s.mu.lock()
		s.poll_locked()
		mut snap := s.snapshot_locked(SnapshotOptions{ include_text: true })!
		now_ms := i64(time.sys_mono_now() / 1_000_000)
		// Re-drain surface messages emitted before the text read above (for example,
		// OSC 133;D written in the same chunk as visible terminal output) so metadata
		// is never behind the matched screen text.
		drained, _ := s.drain_surface_queue_locked(now_ms)
		if drained {
			meta := s.meta_locked()
			snap = ObservationSnapshot{
				...snap
				alive:               meta.alive
				has_child_exit_code: meta.has_child_exit_code
				child_exit_code:     meta.child_exit_code
				sequence:            meta.sequence
				title:               meta.title
				cwd:                 meta.cwd
				command:             meta.command
			}
		}
		idle_elapsed := now_ms - s.last_activity_ms
		alive := s.alive
		has_code := s.has_child_exit_code
		code := s.child_exit_code
		seq := s.sequence
		s.mu.unlock()

		mut matched := true
		if opts.since_seq > 0 && seq <= opts.since_seq {
			matched = false
		}
		if matched && opts.until_exit && alive {
			matched = false
		}
		if matched && opts.contains.len > 0 && !snap.text.contains(opts.contains) {
			matched = false
		}
		if matched && opts.idle_ms > 0 && idle_elapsed < i64(opts.idle_ms) && alive {
			matched = false
		}
		if matched {
			return WaitResult{
				schema_version:      observation_schema_version
				session_id:          s.session_id
				matched:             true
				timed_out:           false
				sequence:            seq
				alive:               alive
				has_child_exit_code: has_code
				child_exit_code:     code
				snapshot:            snap
			}
		}
		if time.sys_mono_now() >= deadline {
			return WaitResult{
				schema_version:      observation_schema_version
				session_id:          s.session_id
				matched:             false
				timed_out:           true
				sequence:            seq
				alive:               alive
				has_child_exit_code: has_code
				child_exit_code:     code
				snapshot:            snap
			}
		}
		time.sleep(10 * time.millisecond)
	}
	return error('unreachable')
}

pub fn (mut s HeadlessSession) screenshot_png(output_path string) ! {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	s.poll_locked()
	render_state_screenshot_png(&s.renderer_state, &s.config, output_path)!
}

pub fn (mut s HeadlessSession) recent_blocks_redacted(limit int, redact bool) []CommandBlock {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	lim := if limit > 0 { limit } else { 32 }
	raw := s.block_tracker.recent_blocks(lim)
	if !redact {
		return raw
	}
	return redact_blocks(raw, default_redaction_policy())
}

pub fn (mut s HeadlessSession) close() {
	s.mu.lock()
	if s.closed {
		s.mu.unlock()
		return
	}
	s.closed = true
	if s.socket_path.len > 0 {
		os.rm(s.socket_path) or {}
		s.socket_path = ''
	}
	s.mu.unlock()

	s.io_thread.stop.notify() or {}
	if thr := s.io_os_thread {
		thr.wait()
		s.io_os_thread = none
	}
	s.io_thread.deinit()
	s.io.deinit()
	s.renderer_state.terminal_ = unsafe { nil }
	s.renderer_state.mutex.destroy()
	s.renderer_wakeup.deinit()
	if !isnil(s.renderer_mailbox) {
		s.renderer_mailbox.destroy()
		s.renderer_mailbox = unsafe { nil }
	}
	if !isnil(s.surface_queue) {
		for {
			mut msg := s.surface_queue.pop() or { break }
			match mut msg {
				apprt.SurfaceMessagePwdChange { msg.req.deinit() }
				apprt.SurfaceMessageClipboardWrite { msg.req.deinit() }
				else {}
			}
		}
		s.surface_queue.destroy()
		s.surface_queue = unsafe { nil }
	}
	s.loop.deinit()
}

pub struct SessionIpcServer {
pub mut:
	session     &HeadlessSession = unsafe { nil }
	socket_path string
	server_fd   int = -1
	running     bool
	worker      ?thread
}

pub fn start_session_ipc_server(mut session HeadlessSession) !&SessionIpcServer {
	$if windows {
		return error('Unix session IPC is unsupported on Windows')
	} $else {
		sock_path := session_socket_path(session.session_id)!
		fd := security.listen_authenticated_unix_socket(sock_path)!
		session.mu.lock()
		session.socket_path = sock_path
		session.mu.unlock()
		mut srv := &SessionIpcServer{
			session:     unsafe { session }
			socket_path: sock_path
			server_fd:   fd
			running:     true
		}
		srv.worker = spawn session_ipc_accept_loop(mut srv)
		return srv
	}
}

pub fn (mut srv SessionIpcServer) stop() {
	srv.running = false
	$if !windows {
		if srv.server_fd >= 0 {
			C.shutdown(srv.server_fd, C.SHUT_RDWR)
		}
	}
	if w := srv.worker {
		w.wait()
		srv.worker = none
	}
	if srv.server_fd >= 0 {
		os.fd_close(srv.server_fd)
		srv.server_fd = -1
	}
	if srv.socket_path.len > 0 {
		os.rm(srv.socket_path) or {}
		srv.socket_path = ''
	}
}

fn session_ipc_accept_loop(mut srv SessionIpcServer) {
	$if !windows && !wasm32_emscripten && !freestanding {
		for srv.running && srv.server_fd >= 0 {
			// On macOS/BSD shutdown() on a listening AF_UNIX socket does not
			// wake a thread blocked in accept(). Poll with a bounded timeout
			// (matching session_daemon_accept_loop) so stop() always returns.
			mut pfd := DaemonPollFd{
				fd:     i32(srv.server_fd)
				events: i16(C.POLLIN)
			}
			rc := C.witty_posix_poll(&pfd, 1, 50)
			if rc == 0 {
				continue
			}
			if rc < 0 {
				if !srv.running {
					break
				}
				continue
			}
			if !srv.running {
				break
			}
			client_fd, _ := security.accept_authenticated_unix_client(srv.server_fd) or {
				if !srv.running {
					break
				}
				continue
			}
			handle_session_rpc_client(mut srv, client_fd)
			os.fd_close(client_fd)
		}
	}
}

fn handle_session_rpc_client(mut srv SessionIpcServer, client_fd int) {
	raw_line := read_fd_line_bounded(client_fd, max_rpc_request_bytes) or {
		resp := SessionRpcResponse{ ok: false, error: err.msg() }
		write_fd_line_bounded(client_fd, json2.encode(resp,
			escape_unicode: true
			time_as_unix:   true
		)) or {}
		return
	}
	req := json2.decode[SessionRpcRequest](raw_line) or {
		resp := SessionRpcResponse{ ok: false, error: 'invalid JSON request: ${err}' }
		write_fd_line_bounded(client_fd, json2.encode(resp,
			escape_unicode: true
			time_as_unix:   true
		)) or {}
		return
	}
	security.validate_mcp_payload('session.' + req.op, uint(raw_line.len), security.AgentResourceLimits{}) or {
		resp := SessionRpcResponse{ ok: false, error: err.msg() }
		write_fd_line_bounded(client_fd, json2.encode(resp,
			escape_unicode: true
			time_as_unix:   true
		)) or {}
		return
	}
	if req.op == 'subscribe' {
		stream_session_events(mut srv, client_fd, req)
		return
	}
	resp := dispatch_session_rpc(mut srv, req)
	encoded := json2.encode(resp, escape_unicode: true, time_as_unix: true)
	if encoded.len > max_rpc_response_bytes {
		err_resp := SessionRpcResponse{ ok: false, error: 'response exceeds ${max_rpc_response_bytes} byte cap' }
		write_fd_line_bounded(client_fd, json2.encode(err_resp,
			escape_unicode: true
			time_as_unix:   true
		)) or {}
		return
	}
	write_fd_line_bounded(client_fd, encoded) or {}
}

pub fn dispatch_session_request(mut s HeadlessSession, req SessionRpcRequest) (SessionRpcResponse, bool) {
	match req.op {
		'ping', 'inspect' {
			return SessionRpcResponse{ ok: true, inspect: s.inspect() }, false
		}
		'snapshot' {
			reg := parse_region_spec(req.region) or {
				return SessionRpcResponse{ ok: false, error: err.msg() }, false
			}
			snap := s.snapshot(SnapshotOptions{
				include_ansi: req.include_ansi
				include_text: req.include_text
				region:       reg
				redact:       req.redact
			}) or { return SessionRpcResponse{ ok: false, error: err.msg() }, false }
			return SessionRpcResponse{ ok: true, snapshot: snap }, false
		}
		'diff' {
			reg := parse_region_spec(req.region) or {
				return SessionRpcResponse{ ok: false, error: err.msg() }, false
			}
			d := s.diff(req.since_seq, SnapshotOptions{
				include_ansi: req.include_ansi
				region:       reg
				redact:       req.redact
			}) or { return SessionRpcResponse{ ok: false, error: err.msg() }, false }
			return SessionRpcResponse{ ok: true, diff: d }, false
		}
		'events' {
			ev := s.events(req.since_seq, req.max_events)
			return SessionRpcResponse{ ok: true, events: ev }, false
		}
		'send' {
			s.send_input(req.input.bytes(), req.linefeed) or {
				return SessionRpcResponse{ ok: false, error: err.msg() }, false
			}
			return SessionRpcResponse{ ok: true, inspect: s.inspect() }, false
		}
		'resize' {
			s.resize(req.cols, req.rows) or {
				return SessionRpcResponse{ ok: false, error: err.msg() }, false
			}
			return SessionRpcResponse{ ok: true, inspect: s.inspect() }, false
		}
		'wait' {
			w := s.wait(WaitOptions{
				since_seq:  req.since_seq
				contains:   req.contains
				idle_ms:    req.idle_ms
				until_exit: req.until_exit
				timeout_ms: req.timeout_ms
			}) or { return SessionRpcResponse{ ok: false, error: err.msg() }, false }
			return SessionRpcResponse{ ok: true, wait_result: w }, false
		}
		'screenshot' {
			s.screenshot_png(req.output_path) or {
				return SessionRpcResponse{ ok: false, error: err.msg() }, false
			}
			return SessionRpcResponse{ ok: true, inspect: s.inspect() }, false
		}
		'blocks' {
			lim := if req.max_events > 0 { req.max_events } else { 32 }
			blks := s.recent_blocks_redacted(lim, req.redact)
			return SessionRpcResponse{ ok: true, blocks: blks }, false
		}
		'close' {
			s.close()
			return SessionRpcResponse{ ok: true }, true
		}
		else {
			return SessionRpcResponse{ ok: false, error: 'unknown session RPC op: ${req.op}' }, false
		}
	}
}

pub fn dispatch_session_rpc(mut srv SessionIpcServer, req SessionRpcRequest) SessionRpcResponse {
	if isnil(srv.session) {
		return SessionRpcResponse{ ok: false, error: 'session unavailable' }
	}
	mut s := unsafe { srv.session }
	resp, should_close := dispatch_session_request(mut s, req)
	if should_close {
		srv.running = false
	}
	return resp
}

fn stream_session_events_with_flag(mut s HeadlessSession, running &bool, client_fd int, req SessionRpcRequest) {
	mut last_seq := req.since_seq
	mut last_title := s.inspect().title
	mut max_emits := if req.max_events > 0 { req.max_events } else { 1000 }
	timeout_ms := if req.timeout_ms > 0 { req.timeout_ms } else { 30000 }
	deadline := time.sys_mono_now() + i64(timeout_ms) * 1_000_000
	mut emitted := 0
	for unsafe { *running } && emitted < max_emits && time.sys_mono_now() < deadline {
		_ = s.poll()
		info := s.inspect()
		if info.title != last_title {
			last_title = info.title
			ev := SessionEvent{
				sequence:     info.sequence
				kind:         'title_changed'
				detail:       info.title
				timestamp_ms: time.now().unix_milli()
			}
			write_fd_line_bounded(client_fd, json2.encode(ev, escape_unicode: true, time_as_unix: true)) or {
				return
			}
			emitted++
		}
		if info.sequence > last_seq {
			if diff := s.diff(last_seq, SnapshotOptions{ redact: req.redact }) {
				ev_json := json2.encode(json2.Any({
					'kind':     json2.Any('screen_diff')
					'sequence': json2.Any(i64(diff.sequence))
					'changed':  json2.Any(diff.changes.len > 0 || diff.full_resync_required)
					'diff':     json2.Any(format_diff_json(&diff))
				}), escape_unicode: true, time_as_unix: true)
				write_fd_line_bounded(client_fd, ev_json) or { return }
				emitted++
			}
			ev_resp := s.events(last_seq, 16)
			for ev in ev_resp.events {
				write_fd_line_bounded(client_fd, json2.encode(ev, escape_unicode: true, time_as_unix: true)) or {
					return
				}
				emitted++
			}
			last_seq = info.sequence
		}
		if !info.alive {
			ev := SessionEvent{
				sequence:      info.sequence
				kind:          'child_exited'
				has_exit_code: info.has_child_exit_code
				exit_code:     info.child_exit_code
				timestamp_ms:  time.now().unix_milli()
			}
			write_fd_line_bounded(client_fd, json2.encode(ev, escape_unicode: true, time_as_unix: true)) or {}
			return
		}
		time.sleep(2 * time.millisecond)
	}
}

fn stream_session_events(mut srv SessionIpcServer, client_fd int, req SessionRpcRequest) {
	if isnil(srv.session) {
		return
	}
	mut s := unsafe { srv.session }
	stream_session_events_with_flag(mut s, &srv.running, client_fd, req)
}

pub fn send_session_rpc(session_id string, req SessionRpcRequest) !SessionRpcResponse {
	$if windows {
		return error('Unix session IPC is unsupported on Windows')
	} $else {
		sock_path := session_socket_path(session_id)!
		if os.exists(sock_path) {
			return send_unix_session_rpc(sock_path, req)
		}
		daemon_sock := daemon_socket_path()!
		if os.exists(daemon_sock) {
			pooled_req := SessionRpcRequest{
				...req
				session_id: session_id
			}
			return send_unix_session_rpc(daemon_sock, pooled_req)
		}
		return send_unix_session_rpc(sock_path, req)
	}
}

fn send_unix_session_rpc(sock_path string, req SessionRpcRequest) !SessionRpcResponse {
	fd, _ := security.connect_authenticated_unix_socket(sock_path)!
	defer {
		os.fd_close(fd)
	}
	encoded := json2.encode(req, escape_unicode: true, time_as_unix: true)
	security.validate_mcp_payload('session.' + req.op, uint(encoded.len), security.AgentResourceLimits{})!
	if encoded.len + 1 > max_rpc_request_bytes {
		return error('session RPC request exceeds ${max_rpc_request_bytes} bytes')
	}
	write_fd_line_bounded(fd, encoded)!
	raw_resp := read_fd_line_bounded(fd, max_rpc_response_bytes)!
	resp := json2.decode[SessionRpcResponse](raw_resp)!
	if !resp.ok {
		return error(if resp.error.len > 0 { resp.error } else { 'session RPC failed' })
	}
	return resp
}

pub fn list_live_sessions() []SessionListEntry {
	dir := apprt.ipc_socket_dir()
	if !os.is_dir(dir) {
		return []
	}
	security.verify_ipc_dir_permissions(dir) or { return [] }
	names := os.ls(dir) or { return [] }
	mut out := []SessionListEntry{}
	mut seen := map[string]bool{}
	if daemon_sock := daemon_socket_path() {
		if os.exists(daemon_sock) {
			if resp := send_unix_session_rpc(daemon_sock, SessionRpcRequest{ op: 'daemon_list' }) {
				if pooled := resp.sessions {
					for entry in pooled {
						out << entry
						seen[entry.session_id] = true
					}
				}
			}
		}
	}
	for name in names {
		if !name.starts_with('s-') || !name.ends_with('.sock') {
			continue
		}
		sock_path := os.join_path(dir, name)
		security.verify_ipc_socket_permissions(sock_path) or { continue }
		fd, _ := security.connect_authenticated_unix_socket(sock_path) or {
			// Stale dead socket owned by current user: reap safely.
			os.rm(sock_path) or {}
			continue
		}
		req := json2.encode(SessionRpcRequest{ op: 'inspect' },
			escape_unicode: true
			time_as_unix:   true
		)
		write_fd_line_bounded(fd, req) or {
			os.fd_close(fd)
			continue
		}
		raw_resp := read_fd_line_bounded(fd, max_rpc_response_bytes) or {
			os.fd_close(fd)
			continue
		}
		os.fd_close(fd)
		resp := json2.decode[SessionRpcResponse](raw_resp) or { continue }
		if resp.ok {
			if info := resp.inspect {
				if info.session_id !in seen {
					out << SessionListEntry{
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
						socket_path:      sock_path
					}
				}
			}
		}
	}
	out.sort_with_compare(fn (a &SessionListEntry, b &SessionListEntry) int {
		return compare_strings(a.session_id, b.session_id)
	})
	return out
}

fn read_fd_line_bounded(fd int, max_bytes int) !string {
	$if windows {
		return error('unsupported on Windows')
	} $else {
		mut buf := []u8{}
		mut ch := [1]u8{}
		for buf.len < max_bytes {
			n := unsafe { C.read(fd, &ch[0], 1) }
			if n < 0 {
				if C.errno == C.EINTR {
					continue
				}
				return error('failed reading session RPC message')
			}
			if n == 0 {
				break
			}
			if ch[0] == `\n` {
				return buf.bytestr()
			}
			buf << ch[0]
		}
		if buf.len >= max_bytes {
			return error('session RPC message exceeded ${max_bytes} byte cap')
		}
		if buf.len == 0 {
			return error('unexpected EOF reading session RPC message')
		}
		return buf.bytestr()
	}
}

fn write_fd_line_bounded(fd int, line string) ! {
	$if windows {
		return error('unsupported on Windows')
	} $else {
		payload := line + '\n'
		mut offset := 0
		for offset < payload.len {
			n := unsafe { C.write(fd, voidptr(&u8(payload.str) + offset), uint(payload.len - offset)) }
			if n < 0 {
				if C.errno == C.EINTR {
					continue
				}
				return error('failed writing session RPC message')
			}
			if n == 0 {
				return error('session socket closed while writing')
			}
			offset += int(n)
		}
	}
}
