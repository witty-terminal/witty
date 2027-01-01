module terminal

// Clean-room Kitty Drag-and-Drop protocol (OSC 72) state machine and
// embedder-independent event bridge.
//
// Specification: https://sw.kovidgoyal.net/kitty/dnd-protocol/
//
// Native OS backends (macOS AppKit, Windows OLE/Win32, Linux Wayland via #109)
// feed OS drag/drop callbacks into KittyDndState methods and consume the
// returned replies (written to the PTY) and events (applied to the OS DnD API).

import encoding.base64
import osc

pub const dnd_op_none = u32(0)
pub const dnd_op_copy = u32(1)
pub const dnd_op_move = u32(2)
pub const dnd_op_both = u32(3)

pub const dnd_chunk_max_bytes = 4096
pub const default_dnd_max_presented_bytes = u64(64 * 1024 * 1024)
pub const default_dnd_max_image_bytes = u64(16 * 1024 * 1024)
pub const default_dnd_max_mimes_bytes = 64 * 1024
pub const default_dnd_max_mime_count = 256
pub const default_dnd_max_pending_reads = 64
pub const default_dnd_max_unread_event_bytes = u64(4 * 1024 * 1024)
pub const default_dnd_max_dir_handles = 64

// KittyDndError enumerates the POSIX-style symbolic error names defined by OSC 72.
pub enum KittyDndError as u8 {
	ok
	eperm
	einval
	enoent
	efbig
	emfile
	enomem
	eio
	eunknown
}

pub fn (e KittyDndError) str() string {
	return match e {
		.ok { 'OK' }
		.eperm { 'EPERM' }
		.einval { 'EINVAL' }
		.enoent { 'ENOENT' }
		.efbig { 'EFBIG' }
		.emfile { 'EMFILE' }
		.enomem { 'ENOMEM' }
		.eio { 'EIO' }
		.eunknown { 'EUNKNOWN' }
	}
}

// KittyDndPhase tracks the active protocol lifecycle phase.
pub enum KittyDndPhase as u8 {
	idle
	drag_over
	dropped
	offer_possible
	offer_building
	offer_active
}

// KittyDndImage holds a drag thumbnail image registered via `t=p:x=-1...`.
pub struct KittyDndImage {
pub:
	format  i32 // 0=UTF-8 text, 24=RGB, 32=RGBA, 100=PNG
	width   i32
	height  i32
	opacity u32 // 0..1024 background opacity for format==0
	data    []u8
}

// Protocol-independent events emitted to native platform backends.
pub struct KittyDndEventAcceptChanged {
pub:
	accepting  bool
	mimes      []string
	machine_id string
	is_remote  bool
}

pub struct KittyDndEventDropResponse {
pub:
	operation u32
	mimes     []string
}

pub struct KittyDndEventDataRequest {
pub:
	mime_idx   i32
	sub_idx    i32
	dir_handle i32
}

pub struct KittyDndEventDirClose {
pub:
	handle i32
}

pub struct KittyDndEventDropComplete {
pub:
	operation u32
}

pub struct KittyDndEventOfferEnabled {
pub:
	enabled    bool
	machine_id string
	is_remote  bool
}

pub struct KittyDndEventOfferPrepared {
pub:
	operations u32
	mimes      []string
	presented  [][]u8
	images     []KittyDndImage
}

pub struct KittyDndEventOfferImageChanged {
pub:
	index i32
}

pub struct KittyDndEventOfferData {
pub:
	mime_idx i32
	data     []u8
	done     bool
}

pub struct KittyDndEventOfferCancelled {
pub:
	err     KittyDndError
	message string
}

pub struct KittyDndEventUriData {
pub:
	uri_idx       i32
	dir_handle    i32
	parent_handle i32
	entry_idx     i32
	data          []u8
	done          bool
}

pub type KittyDndEvent = KittyDndEventAcceptChanged
	| KittyDndEventDataRequest
	| KittyDndEventDirClose
	| KittyDndEventDropComplete
	| KittyDndEventDropResponse
	| KittyDndEventOfferCancelled
	| KittyDndEventOfferData
	| KittyDndEventOfferEnabled
	| KittyDndEventOfferImageChanged
	| KittyDndEventOfferPrepared
	| KittyDndEventUriData

// KittyDndOutput collects wire responses (to write to the PTY) and embedder events.
pub struct KittyDndOutput {
pub mut:
	replies []string
	events  []KittyDndEvent
}

// KittyDndLimits bounds memory and concurrency for untrusted PTY sequences.
pub struct KittyDndLimits {
pub mut:
	max_presented_bytes    u64 = default_dnd_max_presented_bytes
	max_image_bytes        u64 = default_dnd_max_image_bytes
	max_mimes_bytes        int = default_dnd_max_mimes_bytes
	max_mime_count         int = default_dnd_max_mime_count
	max_pending_reads      int = default_dnd_max_pending_reads
	max_unread_event_bytes u64 = default_dnd_max_unread_event_bytes
	max_dir_handles        int = default_dnd_max_dir_handles
}

enum KittyDndChunkKind as u8 {
	none
	offer_mimes
	present_mime
	present_image
	drag_event_data
	uri_list_data
}

struct KittyDndPendingImage {
mut:
	format  i32
	width   i32
	height  i32
	opacity u32
	buf     []u8
}

// KittyDndState holds per-terminal Kitty Drag-and-Drop protocol state.
// A zero-initialized struct is ready to use.
pub struct KittyDndState {
pub mut:
	limits              KittyDndLimits
	local_machine_id    string
	phase               KittyDndPhase = .idle
	accepting_drops     bool
	accept_mimes        []string
	drop_machine_id     string
	drop_is_remote      bool
	drop_client_id      i32
	drop_terminator     osc.Terminator = .st
	offering_drags      bool
	offer_machine_id    string
	offer_is_remote     bool
	offer_client_id     i32
	offer_terminator    osc.Terminator = .st
	active_mimes        []string
	last_sent_mimes     []string
	same_window_drop    bool
	uri_list_requested  bool
	pending_reads       int
	active_dir_handles  []i32
	offer_ops           u32
	offer_mimes         []string
	offer_presented     [][]u8
	offer_presented_sum u64
	offer_images        []KittyDndImage
	offer_images_sum    u64
	unread_event_bytes  u64
	// Active chunk reassembly state
	chunk_kind          KittyDndChunkKind = .none
	chunk_idx           i32
	chunk_dir_handle    i32
	chunk_parent_handle i32
	chunk_entry_idx     i32
	chunk_buf           []u8
	chunk_image         KittyDndPendingImage
}

// reset clears all active drag/drop sessions while preserving local_machine_id and limits.
pub fn (mut s KittyDndState) reset() {
	s.phase = .idle
	s.accepting_drops = false
	s.accept_mimes = []
	s.drop_machine_id = ''
	s.drop_is_remote = false
	s.drop_client_id = 0
	s.drop_terminator = .st
	s.offering_drags = false
	s.offer_machine_id = ''
	s.offer_is_remote = false
	s.offer_client_id = 0
	s.offer_terminator = .st
	s.clear_drop_session()
	s.clear_offer_session()
}

fn (mut s KittyDndState) clear_drop_session() {
	s.active_mimes = []
	s.last_sent_mimes = []
	s.same_window_drop = false
	s.uri_list_requested = false
	s.pending_reads = 0
	s.active_dir_handles = []
	if s.phase in [.drag_over, .dropped] {
		s.phase = .idle
	}
}

fn (mut s KittyDndState) clear_offer_session() {
	s.offer_ops = 0
	s.offer_mimes = []
	s.offer_presented = []
	s.offer_presented_sum = 0
	s.offer_images = []
	s.offer_images_sum = 0
	s.unread_event_bytes = 0
	s.clear_chunk()
	if s.phase in [.offer_possible, .offer_building, .offer_active] {
		s.phase = .idle
	}
}

fn (mut s KittyDndState) clear_chunk() {
	s.chunk_kind = .none
	s.chunk_idx = 0
	s.chunk_dir_handle = 0
	s.chunk_parent_handle = 0
	s.chunk_entry_idx = 0
	s.chunk_buf = []
	s.chunk_image = KittyDndPendingImage{}
}

// is_remote_machine_id returns true when client_id indicates a different machine
// (or an unrecognized version) relative to local_machine_id.
fn (s &KittyDndState) is_remote_machine_id(client_id string) bool {
	if client_id.len == 0 {
		return false
	}
	c_ver, c_hash := osc.parse_dnd_machine_id(client_id) or { return true }
	if s.local_machine_id.len == 0 {
		return true
	}
	l_ver, l_hash := osc.parse_dnd_machine_id(s.local_machine_id) or { return true }
	if c_ver != l_ver {
		return true
	}
	return c_hash != l_hash
}

fn (s &KittyDndState) effective_terminator(cmd_term osc.Terminator, use_offer bool) osc.Terminator {
	_ = cmd_term
	return if use_offer { s.offer_terminator } else { s.drop_terminator }
}

fn with_client_id(meta string, client_id i32) string {
	if client_id > 0 {
		return '${meta}:i=${client_id}'
	}
	return meta
}

fn format_drag_error(err KittyDndError, desc string, y_opt ?i32, client_id i32, terminator osc.Terminator) string {
	mut meta := 't=E'
	if y := y_opt {
		meta += ':y=${y}'
	}
	meta = with_client_id(meta, client_id)
	payload := if desc.len > 0 { '${err.str()}:${desc}' } else { err.str() }
	return osc.format_kitty_dnd_response(meta, payload, terminator)
}

fn format_read_error(mime_idx ?i32, sub_idx ?i32, dir_handle ?i32, err KittyDndError, desc string, client_id i32, terminator osc.Terminator) string {
	mut meta := 't=R'
	if h := dir_handle {
		meta += ':Y=${h}'
	}
	if idx := mime_idx {
		meta += ':x=${idx}'
	}
	if sub := sub_idx {
		meta += ':y=${sub}'
	}
	meta = with_client_id(meta, client_id)
	payload := if desc.len > 0 { '${err.str()}:${desc}' } else { err.str() }
	return osc.format_kitty_dnd_response(meta, payload, terminator)
}

// register_dir_handle tracks a remote directory handle returned to the client.
// Returns ENOMEM if max_dir_handles would be exceeded.
pub fn (mut s KittyDndState) register_dir_handle(handle i32) ?KittyDndError {
	if handle == 0 || handle == 1 {
		return .einval
	}
	if handle in s.active_dir_handles {
		return none
	}
	cap := if s.limits.max_dir_handles > 0 {
		s.limits.max_dir_handles
	} else {
		default_dnd_max_dir_handles
	}
	if s.active_dir_handles.len >= cap {
		return .enomem
	}
	s.active_dir_handles << handle
	return none
}

// complete_read decrements the outstanding read request counter when the
// embedder finishes responding to a KittyDndEventDataRequest.
pub fn (mut s KittyDndState) complete_read() {
	if s.pending_reads > 0 {
		s.pending_reads--
	}
}

// consume_unread_event_bytes decrements the buffered drag-event byte counter
// once the embedder has drained bytes from KittyDndEventOfferData/UriData.
pub fn (mut s KittyDndState) consume_unread_event_bytes(n u64) {
	if n >= s.unread_event_bytes {
		s.unread_event_bytes = 0
	} else {
		s.unread_event_bytes -= n
	}
}

// handle_osc processes a parsed client-to-terminal OSC 72 frame.
pub fn (mut s KittyDndState) handle_osc(cmd osc.KittyDnd) KittyDndOutput {
	mut out := KittyDndOutput{}

	// Support queries are always valid, even in the middle of a chunked transfer.
	if cmd.dnd_type in [.query, .query_alt] {
		cid := if cmd.has_i { cmd.client_id } else { 0 }
		meta := with_client_id('t=q', cid)
		out.replies << osc.format_kitty_dnd_response(meta, '', cmd.terminator)
		return out
	}

	// While a chunked transfer is active, only continuation frames of the
	// same transfer are permitted (besides t=q|Q handled above).
	if s.chunk_kind != .none {
		s.handle_chunk_continuation(cmd, mut out)
		return out
	}

	match cmd.dnd_type {
		.accept_drops {
			s.handle_accept_drops(cmd, mut out)
		}
		.stop_accepting_drops {
			s.accepting_drops = false
			s.accept_mimes = []
			s.drop_machine_id = ''
			s.drop_is_remote = false
			s.clear_drop_session()
			out.events << KittyDndEventAcceptChanged{
				accepting: false
			}
		}
		.drag_move {
			s.handle_drag_move_response(cmd, mut out)
		}
		.read_data {
			s.handle_read_data(cmd, mut out)
		}
		.offer {
			s.handle_offer(cmd, mut out)
		}
		.present_data {
			s.handle_present_data(cmd, mut out)
		}
		.present_image_or_start {
			s.handle_present_image_or_start(cmd, mut out)
		}
		.drag_event {
			s.handle_drag_event_data(cmd, mut out)
		}
		.drag_error {
			s.handle_drag_error(cmd, mut out)
		}
		.uri_list_data {
			s.handle_uri_list_data(cmd, mut out)
		}
		.drop, .read_error {
			// Terminal-to-client frame types; ignore if sent by client.
		}
		.query, .query_alt {}
	}
	return out
}

fn (mut s KittyDndState) handle_accept_drops(cmd osc.KittyDnd, mut out KittyDndOutput) {
	if cmd.has_i {
		s.drop_client_id = cmd.client_id
	}
	s.drop_terminator = cmd.terminator
	if cmd.has_x && cmd.x == 1 {
		// Remote drop machine ID registration: OSC 72 ; t=a:x=1 ; <machine id> ST
		s.drop_machine_id = cmd.payload
		s.drop_is_remote = s.is_remote_machine_id(cmd.payload)
		out.events << KittyDndEventAcceptChanged{
			accepting:  s.accepting_drops
			mimes:      s.accept_mimes.clone()
			machine_id: s.drop_machine_id
			is_remote:  s.drop_is_remote
		}
		return
	}
	max_mimes := if s.limits.max_mime_count > 0 { s.limits.max_mime_count } else { default_dnd_max_mime_count }
	mimes := split_mime_list(cmd.payload, max_mimes)
	s.accepting_drops = true
	s.accept_mimes = mimes.clone()
	out.events << KittyDndEventAcceptChanged{
		accepting:  true
		mimes:      mimes
		machine_id: s.drop_machine_id
		is_remote:  s.drop_is_remote
	}
}

fn (mut s KittyDndState) handle_drag_move_response(cmd osc.KittyDnd, mut out KittyDndOutput) {
	if cmd.operation > dnd_op_both {
		return
	}
	if s.phase != .drag_over {
		return
	}
	max_mimes := if s.limits.max_mime_count > 0 { s.limits.max_mime_count } else { default_dnd_max_mime_count }
	mimes := split_mime_list(cmd.payload, max_mimes)
	out.events << KittyDndEventDropResponse{
		operation: cmd.operation
		mimes:     mimes
	}
}

fn (mut s KittyDndState) handle_read_data(cmd osc.KittyDnd, mut out KittyDndOutput) {
	if s.phase != .dropped {
		x_opt := if cmd.has_x { ?i32(cmd.x) } else { none }
		y_opt := if cmd.has_y { ?i32(cmd.y) } else { none }
		h_opt := if cmd.has_big_y { ?i32(cmd.big_y) } else { none }
		out.replies << format_read_error(x_opt, y_opt, h_opt, .eperm, 'no active drop',
			s.drop_client_id, s.drop_terminator)
		return
	}

	// Complete drop: t=r:o=operation (no x or Y)
	if !cmd.has_x && !cmd.has_big_y {
		op := if cmd.has_o { cmd.operation } else { dnd_op_none }
		s.clear_drop_session()
		out.events << KittyDndEventDropComplete{
			operation: op
		}
		return
	}

	// Close directory handle: t=r:Y=handle (no x)
	if cmd.has_big_y && !cmd.has_x {
		idx := s.active_dir_handles.index(cmd.big_y)
		if idx < 0 {
			out.replies << format_read_error(none, none, cmd.big_y, .einval,
				'invalid directory handle', s.drop_client_id, s.drop_terminator)
			return
		}
		s.active_dir_handles.delete(idx)
		out.events << KittyDndEventDirClose{
			handle: cmd.big_y
		}
		return
	}

	// Read entry inside an open directory: t=r:Y=handle:x=num
	if cmd.has_big_y && cmd.has_x {
		if cmd.big_y !in s.active_dir_handles {
			out.replies << format_read_error(cmd.x, none, cmd.big_y, .einval,
				'invalid directory handle', s.drop_client_id, s.drop_terminator)
			return
		}
		if cmd.x <= 0 {
			out.replies << format_read_error(cmd.x, none, cmd.big_y, .enoent,
				'directory index out of range', s.drop_client_id, s.drop_terminator)
			return
		}
		if !s.reserve_pending_read(cmd, mut out) {
			return
		}
		out.events << KittyDndEventDataRequest{
			mime_idx:   cmd.x
			sub_idx:    0
			dir_handle: cmd.big_y
		}
		return
	}

	// Direct MIME data request: t=r:x=idx (1-based)
	if cmd.x <= 0 || int(cmd.x) > s.active_mimes.len {
		y_opt := if cmd.has_y { ?i32(cmd.y) } else { none }
		out.replies << format_read_error(cmd.x, y_opt, none, .enoent, 'mime index out of range',
			s.drop_client_id, s.drop_terminator)
		return
	}

	// Remote URI-list item request: t=r:x=idx:y=subidx
	if cmd.has_y {
		if s.same_window_drop {
			out.replies << format_read_error(cmd.x, cmd.y, none, .eperm,
				'self-window file read denied', s.drop_client_id, s.drop_terminator)
			return
		}
		if !s.uri_list_requested || s.active_mimes[int(cmd.x) - 1] != 'text/uri-list' {
			out.replies << format_read_error(cmd.x, cmd.y, none, .einval,
				'text/uri-list must be requested first', s.drop_client_id, s.drop_terminator)
			return
		}
		if cmd.y <= 0 {
			out.replies << format_read_error(cmd.x, cmd.y, none, .enoent,
				'uri index out of range', s.drop_client_id, s.drop_terminator)
			return
		}
		if !s.reserve_pending_read(cmd, mut out) {
			return
		}
		out.events << KittyDndEventDataRequest{
			mime_idx: cmd.x
			sub_idx:  cmd.y
		}
		return
	}

	if s.active_mimes[int(cmd.x) - 1] == 'text/uri-list' {
		s.uri_list_requested = true
	}
	if !s.reserve_pending_read(cmd, mut out) {
		return
	}
	out.events << KittyDndEventDataRequest{
		mime_idx: cmd.x
	}
}

fn (mut s KittyDndState) reserve_pending_read(cmd osc.KittyDnd, mut out KittyDndOutput) bool {
	max_reads := if s.limits.max_pending_reads > 0 {
		s.limits.max_pending_reads
	} else {
		default_dnd_max_pending_reads
	}
	if s.pending_reads >= max_reads {
		x_opt := if cmd.has_x { ?i32(cmd.x) } else { none }
		y_opt := if cmd.has_y { ?i32(cmd.y) } else { none }
		h_opt := if cmd.has_big_y { ?i32(cmd.big_y) } else { none }
		out.replies << format_read_error(x_opt, y_opt, h_opt, .emfile, 'too many pending reads',
			s.drop_client_id, s.drop_terminator)
		s.clear_drop_session()
		return false
	}
	s.pending_reads++
	return true
}

fn (mut s KittyDndState) handle_offer(cmd osc.KittyDnd, mut out KittyDndOutput) {
	if cmd.has_i {
		s.offer_client_id = cmd.client_id
	}
	s.offer_terminator = cmd.terminator

	// Enable drag offers: t=o:x=1 ; optional machine id
	if cmd.has_x && cmd.x == 1 {
		s.offering_drags = true
		s.offer_machine_id = cmd.payload
		s.offer_is_remote = s.is_remote_machine_id(cmd.payload)
		out.events << KittyDndEventOfferEnabled{
			enabled:    true
			machine_id: s.offer_machine_id
			is_remote:  s.offer_is_remote
		}
		return
	}

	// Disable drag offers: t=o:x=2
	if cmd.has_x && cmd.x == 2 {
		s.offering_drags = false
		s.offer_machine_id = ''
		s.offer_is_remote = false
		s.clear_offer_session()
		out.events << KittyDndEventOfferEnabled{
			enabled: false
		}
		return
	}

	// Start building a drag offer: t=o:o=flags ; MIME list
	if s.phase != .offer_possible {
		out.replies << format_drag_error(.eperm, 'no drag gesture active', none,
			s.offer_client_id, s.offer_terminator)
		return
	}
	if !cmd.has_o || cmd.operation == 0 || cmd.operation > dnd_op_both {
		out.replies << format_drag_error(.einval, 'invalid offer operations', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	max_mimes_bytes := if s.limits.max_mimes_bytes > 0 {
		s.limits.max_mimes_bytes
	} else {
		default_dnd_max_mimes_bytes
	}
	if cmd.payload.len > max_mimes_bytes {
		out.replies << format_drag_error(.efbig, 'mime list too large', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	s.offer_ops = cmd.operation
	if cmd.more {
		s.chunk_kind = .offer_mimes
		s.chunk_buf = cmd.payload.bytes()
		return
	}
	s.finalize_offer_mimes(cmd.payload, mut out)
}

fn (mut s KittyDndState) finalize_offer_mimes(raw string, mut out KittyDndOutput) {
	max_mimes := if s.limits.max_mime_count > 0 {
		s.limits.max_mime_count
	} else {
		default_dnd_max_mime_count
	}
	mimes := split_mime_list(raw, max_mimes)
	if mimes.len == 0 {
		out.replies << format_drag_error(.einval, 'empty mime list', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	s.offer_mimes = mimes
	s.offer_presented = [][]u8{len: s.offer_mimes.len}
	s.phase = .offer_building
}

fn (mut s KittyDndState) handle_present_data(cmd osc.KittyDnd, mut out KittyDndOutput) {
	if s.phase != .offer_building {
		out.replies << format_drag_error(.einval, 'not building drag offer', none,
			s.offer_client_id, s.offer_terminator)
		return
	}
	if cmd.x >= 0 {
		if int(cmd.x) >= s.offer_mimes.len {
			out.replies << format_drag_error(.einval, 'mime index out of bounds', none,
				s.offer_client_id, s.offer_terminator)
			s.clear_offer_session()
			return
		}
		decoded := decode_dnd_base64(cmd.payload) or {
			out.replies << format_drag_error(.einval, 'invalid base64 payload', none,
				s.offer_client_id, s.offer_terminator)
			s.clear_offer_session()
			return
		}
		max_bytes := if s.limits.max_presented_bytes > 0 {
			s.limits.max_presented_bytes
		} else {
			default_dnd_max_presented_bytes
		}
		if s.offer_presented_sum + u64(decoded.len) > max_bytes {
			out.replies << format_drag_error(.efbig, 'presented data exceeds limit', none,
				s.offer_client_id, s.offer_terminator)
			s.clear_offer_session()
			return
		}
		s.offer_presented_sum += u64(decoded.len)
		if cmd.more {
			s.chunk_kind = .present_mime
			s.chunk_idx = cmd.x
			s.chunk_buf = decoded
			return
		}
		s.offer_presented[int(cmd.x)] = decoded
		return
	}

	// Negative x denotes drag image: -1 for first image, -2 for second, etc.
	expected_idx := -i32(s.offer_images.len + 1)
	if cmd.x != expected_idx {
		out.replies << format_drag_error(.einval, 'drag images must be consecutive starting at -1',
			none, s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	if cmd.y !in [i32(0), 24, 32, 100] {
		out.replies << format_drag_error(.einval, 'unsupported drag image format', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	decoded := decode_dnd_base64(cmd.payload) or {
		out.replies << format_drag_error(.einval, 'invalid base64 image payload', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	max_img := if s.limits.max_image_bytes > 0 {
		s.limits.max_image_bytes
	} else {
		default_dnd_max_image_bytes
	}
	if s.offer_images_sum + u64(decoded.len) > max_img {
		out.replies << format_drag_error(.efbig, 'drag image data exceeds limit', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	s.offer_images_sum += u64(decoded.len)
	pending := KittyDndPendingImage{
		format:  cmd.y
		width:   cmd.big_x
		height:  cmd.big_y
		opacity: if cmd.has_o { cmd.operation } else { 0 }
		buf:     decoded
	}
	if cmd.more {
		s.chunk_kind = .present_image
		s.chunk_idx = cmd.x
		s.chunk_image = pending
		return
	}
	s.finalize_image(pending, mut out)
}

fn (mut s KittyDndState) finalize_image(pending KittyDndPendingImage, mut out KittyDndOutput) {
	match pending.format {
		0 {
			if pending.height <= 0 {
				out.replies << format_drag_error(.einval, 'text image requires positive Y', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			if pending.opacity > 1024 {
				out.replies << format_drag_error(.einval, 'text image opacity exceeds 1024', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
		}
		24, 32 {
			if pending.width <= 0 || pending.height <= 0 {
				out.replies << format_drag_error(.einval, 'image dimensions must be positive',
					none, s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			bpp := if pending.format == 24 { u64(3) } else { u64(4) }
			expected := u64(pending.width) * u64(pending.height) * bpp
			if u64(pending.buf.len) != expected {
				out.replies << format_drag_error(.einval, 'image payload size mismatch', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
		}
		100 {
			if pending.width <= 0 || pending.height <= 0 {
				out.replies << format_drag_error(.einval, 'png dimensions must be positive', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
		}
		else {
			out.replies << format_drag_error(.einval, 'unsupported image format', none,
				s.offer_client_id, s.offer_terminator)
			s.clear_offer_session()
			return
		}
	}
	s.offer_images << KittyDndImage{
		format:  pending.format
		width:   pending.width
		height:  pending.height
		opacity: pending.opacity
		data:    pending.buf
	}
}

fn (mut s KittyDndState) handle_present_image_or_start(cmd osc.KittyDnd, mut out KittyDndOutput) {
	if cmd.x == -1 {
		if s.phase != .offer_building {
			out.replies << format_drag_error(.eperm, 'drag offer not ready to start', none,
				s.offer_client_id, s.offer_terminator)
			return
		}
		s.phase = .offer_active
		out.events << KittyDndEventOfferPrepared{
			operations: s.offer_ops
			mimes:      s.offer_mimes.clone()
			presented:  clone_byte_slices(s.offer_presented)
			images:     s.offer_images.clone()
		}
		out.replies << format_drag_error(.ok, '', none, s.offer_client_id, s.offer_terminator)
		return
	}
	if s.phase != .offer_active {
		out.replies << format_drag_error(.einval, 'no active drag to update image', none,
			s.offer_client_id, s.offer_terminator)
		return
	}
	out.events << KittyDndEventOfferImageChanged{
		index: cmd.x
	}
}

fn (mut s KittyDndState) handle_drag_event_data(cmd osc.KittyDnd, mut out KittyDndOutput) {
	if s.phase != .offer_active {
		out.replies << format_drag_error(.einval, 'drag not started', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	if cmd.y < 0 || int(cmd.y) >= s.offer_mimes.len {
		out.replies << format_drag_error(.enoent, 'mime index out of bounds', cmd.y,
			s.offer_client_id, s.offer_terminator)
		return
	}
	decoded := decode_dnd_base64(cmd.payload) or {
		out.replies << format_drag_error(.einval, 'invalid base64 drag data', cmd.y,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	if !s.reserve_unread_event_bytes(u64(decoded.len), mut out) {
		return
	}
	done := !cmd.more && decoded.len == 0
	if cmd.more {
		s.chunk_kind = .drag_event_data
		s.chunk_idx = cmd.y
	}
	out.events << KittyDndEventOfferData{
		mime_idx: cmd.y
		data:     decoded
		done:     done
	}
}

fn (mut s KittyDndState) handle_drag_error(cmd osc.KittyDnd, mut out KittyDndOutput) {
	if s.phase != .offer_active {
		out.replies << format_drag_error(.einval, 'drag not started', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	err, desc := parse_error_payload(cmd.payload)
	if cmd.has_y && cmd.y == -1 {
		s.clear_offer_session()
		out.events << KittyDndEventOfferCancelled{
			err:     err
			message: desc
		}
		return
	}
	if !cmd.has_y {
		s.clear_offer_session()
	}
	out.events << KittyDndEventOfferCancelled{
		err:     err
		message: desc
	}
}

fn (mut s KittyDndState) handle_uri_list_data(cmd osc.KittyDnd, mut out KittyDndOutput) {
	if s.phase != .offer_active {
		out.replies << format_drag_error(.einval, 'drag not started', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	decoded := decode_dnd_base64(cmd.payload) or {
		out.replies << format_drag_error(.einval, 'invalid base64 uri data', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return
	}
	if !s.reserve_unread_event_bytes(u64(decoded.len), mut out) {
		return
	}
	done := !cmd.more && decoded.len == 0
	if cmd.more {
		s.chunk_kind = .uri_list_data
		s.chunk_idx = cmd.x
		s.chunk_dir_handle = cmd.big_x
		s.chunk_parent_handle = cmd.big_y
		s.chunk_entry_idx = cmd.y
	}
	out.events << KittyDndEventUriData{
		uri_idx:       cmd.x
		dir_handle:    cmd.big_x
		parent_handle: cmd.big_y
		entry_idx:     cmd.y
		data:          decoded
		done:          done
	}
}

fn (mut s KittyDndState) reserve_unread_event_bytes(n u64, mut out KittyDndOutput) bool {
	cap := if s.limits.max_unread_event_bytes > 0 {
		s.limits.max_unread_event_bytes
	} else {
		default_dnd_max_unread_event_bytes
	}
	if s.unread_event_bytes + n > cap {
		out.replies << format_drag_error(.emfile, 'unread drag buffer exceeded', none,
			s.offer_client_id, s.offer_terminator)
		s.clear_offer_session()
		return false
	}
	s.unread_event_bytes += n
	return true
}

fn (mut s KittyDndState) handle_chunk_continuation(cmd osc.KittyDnd, mut out KittyDndOutput) {
	match s.chunk_kind {
		.offer_mimes {
			if cmd.dnd_type != .offer && cmd.dnd_type != .accept_drops {
				out.replies << format_drag_error(.einval, 'unexpected command during chunk transfer',
					none, s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			max_bytes := if s.limits.max_mimes_bytes > 0 {
				s.limits.max_mimes_bytes
			} else {
				default_dnd_max_mimes_bytes
			}
			if s.chunk_buf.len + cmd.payload.len > max_bytes {
				out.replies << format_drag_error(.efbig, 'mime list too large', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			s.chunk_buf << cmd.payload.bytes()
			if !cmd.more {
				raw := s.chunk_buf.bytestr()
				s.clear_chunk()
				s.finalize_offer_mimes(raw, mut out)
			}
		}
		.present_mime {
			if cmd.dnd_type != .present_data && cmd.dnd_type != .accept_drops {
				out.replies << format_drag_error(.einval, 'unexpected command during chunk transfer',
					none, s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			decoded := decode_dnd_base64(cmd.payload) or {
				out.replies << format_drag_error(.einval, 'invalid base64 chunk', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			max_bytes := if s.limits.max_presented_bytes > 0 {
				s.limits.max_presented_bytes
			} else {
				default_dnd_max_presented_bytes
			}
			if s.offer_presented_sum + u64(decoded.len) > max_bytes {
				out.replies << format_drag_error(.efbig, 'presented data exceeds limit', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			s.offer_presented_sum += u64(decoded.len)
			s.chunk_buf << decoded
			if !cmd.more {
				idx := int(s.chunk_idx)
				data := s.chunk_buf.clone()
				s.clear_chunk()
				if idx >= 0 && idx < s.offer_presented.len {
					s.offer_presented[idx] = data
				}
			}
		}
		.present_image {
			if cmd.dnd_type != .present_data && cmd.dnd_type != .accept_drops {
				out.replies << format_drag_error(.einval, 'unexpected command during chunk transfer',
					none, s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			decoded := decode_dnd_base64(cmd.payload) or {
				out.replies << format_drag_error(.einval, 'invalid base64 image chunk', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			max_img := if s.limits.max_image_bytes > 0 {
				s.limits.max_image_bytes
			} else {
				default_dnd_max_image_bytes
			}
			if s.offer_images_sum + u64(decoded.len) > max_img {
				out.replies << format_drag_error(.efbig, 'drag image data exceeds limit', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			s.offer_images_sum += u64(decoded.len)
			s.chunk_image.buf << decoded
			if !cmd.more {
				pending := s.chunk_image
				s.clear_chunk()
				s.finalize_image(pending, mut out)
			}
		}
		.drag_event_data {
			if cmd.dnd_type != .drag_event && cmd.dnd_type != .accept_drops {
				out.replies << format_drag_error(.einval, 'unexpected command during chunk transfer',
					none, s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			decoded := decode_dnd_base64(cmd.payload) or {
				out.replies << format_drag_error(.einval, 'invalid base64 drag data chunk', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			if !s.reserve_unread_event_bytes(u64(decoded.len), mut out) {
				return
			}
			mime_idx := s.chunk_idx
			done := !cmd.more
			if done {
				s.clear_chunk()
			}
			out.events << KittyDndEventOfferData{
				mime_idx: mime_idx
				data:     decoded
				done:     done
			}
		}
		.uri_list_data {
			if cmd.dnd_type != .uri_list_data && cmd.dnd_type != .accept_drops {
				out.replies << format_drag_error(.einval, 'unexpected command during chunk transfer',
					none, s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			decoded := decode_dnd_base64(cmd.payload) or {
				out.replies << format_drag_error(.einval, 'invalid base64 uri chunk', none,
					s.offer_client_id, s.offer_terminator)
				s.clear_offer_session()
				return
			}
			if !s.reserve_unread_event_bytes(u64(decoded.len), mut out) {
				return
			}
			ev := KittyDndEventUriData{
				uri_idx:       s.chunk_idx
				dir_handle:    s.chunk_dir_handle
				parent_handle: s.chunk_parent_handle
				entry_idx:     s.chunk_entry_idx
				data:          decoded
				done:          !cmd.more
			}
			if !cmd.more {
				s.clear_chunk()
			}
			out.events << ev
		}
		.none {}
	}
}

// ============================================================
// Native embedder notification helpers (terminal -> client)
// ============================================================

pub fn (mut s KittyDndState) notify_drag_move(x i32, y i32, px i32, py i32, ops u32, mimes []string) KittyDndOutput {
	mut out := KittyDndOutput{}
	if !s.accepting_drops {
		return out
	}
	s.phase = .drag_over
	s.active_mimes = mimes.clone()
	send_mimes := mimes != s.last_sent_mimes
	if send_mimes {
		s.last_sent_mimes = mimes.clone()
	}
	payload := if send_mimes { mimes.join(' ') } else { '' }
	meta := with_client_id('t=m:x=${x}:y=${y}:X=${px}:Y=${py}:o=${ops}', s.drop_client_id)
	out.replies << osc.format_kitty_dnd_response(meta, payload, s.drop_terminator)
	return out
}

pub fn (mut s KittyDndState) notify_drag_leave() KittyDndOutput {
	mut out := KittyDndOutput{}
	if !s.accepting_drops {
		return out
	}
	s.clear_drop_session()
	meta := with_client_id('t=m:x=-1:y=-1:X=0:Y=0:o=0', s.drop_client_id)
	out.replies << osc.format_kitty_dnd_response(meta, '', s.drop_terminator)
	return out
}

pub fn (mut s KittyDndState) notify_drop(x i32, y i32, px i32, py i32, ops u32, mimes []string, same_window bool) KittyDndOutput {
	mut out := KittyDndOutput{}
	if !s.accepting_drops {
		return out
	}
	s.phase = .dropped
	s.active_mimes = mimes.clone()
	s.last_sent_mimes = []
	s.same_window_drop = same_window
	s.uri_list_requested = false
	s.pending_reads = 0
	s.active_dir_handles = []
	meta := with_client_id('t=M:x=${x}:y=${y}:X=${px}:Y=${py}:o=${ops}', s.drop_client_id)
	out.replies << osc.format_kitty_dnd_response(meta, mimes.join(' '), s.drop_terminator)
	return out
}

pub fn (mut s KittyDndState) notify_drag_offer_possible(x i32, y i32, px i32, py i32) KittyDndOutput {
	mut out := KittyDndOutput{}
	if !s.offering_drags {
		return out
	}
	s.clear_offer_session()
	s.phase = .offer_possible
	meta := with_client_id('t=o:x=${x}:y=${y}:X=${px}:Y=${py}', s.offer_client_id)
	out.replies << osc.format_kitty_dnd_response(meta, '', s.offer_terminator)
	return out
}

pub fn (mut s KittyDndState) notify_drag_accepted(mime_idx i32) KittyDndOutput {
	mut out := KittyDndOutput{}
	if s.phase != .offer_active {
		return out
	}
	meta := with_client_id('t=e:x=1:y=${mime_idx}', s.offer_client_id)
	out.replies << osc.format_kitty_dnd_response(meta, '', s.offer_terminator)
	return out
}

pub fn (mut s KittyDndState) notify_drag_action_changed(op u32) KittyDndOutput {
	mut out := KittyDndOutput{}
	if s.phase != .offer_active {
		return out
	}
	meta := with_client_id('t=e:x=2:o=${op}', s.offer_client_id)
	out.replies << osc.format_kitty_dnd_response(meta, '', s.offer_terminator)
	return out
}

pub fn (mut s KittyDndState) notify_drag_dropped_on_target() KittyDndOutput {
	mut out := KittyDndOutput{}
	if s.phase != .offer_active {
		return out
	}
	meta := with_client_id('t=e:x=3', s.offer_client_id)
	out.replies << osc.format_kitty_dnd_response(meta, '', s.offer_terminator)
	return out
}

pub fn (mut s KittyDndState) notify_drag_finished(cancelled bool) KittyDndOutput {
	mut out := KittyDndOutput{}
	if s.phase != .offer_active {
		return out
	}
	flag := if cancelled { 1 } else { 0 }
	meta := with_client_id('t=e:x=4:y=${flag}', s.offer_client_id)
	out.replies << osc.format_kitty_dnd_response(meta, '', s.offer_terminator)
	s.clear_offer_session()
	return out
}

pub fn (mut s KittyDndState) notify_drag_data_request(mime_idx i32) KittyDndOutput {
	mut out := KittyDndOutput{}
	if s.phase != .offer_active {
		return out
	}
	meta := with_client_id('t=e:x=5:y=${mime_idx}', s.offer_client_id)
	out.replies << osc.format_kitty_dnd_response(meta, '', s.offer_terminator)
	return out
}

// encode_drop_data_chunks encodes dropped data into spec-compliant <= 4096-byte
// base64 OSC 72 chunks, terminating with an empty m=0 frame.
pub fn (mut s KittyDndState) encode_drop_data_chunks(mime_idx i32, sub_idx i32, dir_handle i32, data []u8, remote_uri_list bool) []string {
	mut base_meta := 't=r'
	if dir_handle != 0 {
		base_meta += ':Y=${dir_handle}:x=${mime_idx}'
	} else {
		base_meta += ':x=${mime_idx}'
		if sub_idx > 0 {
			base_meta += ':y=${sub_idx}'
		}
	}
	if remote_uri_list {
		base_meta += ':X=1'
	}
	base_meta = with_client_id(base_meta, s.drop_client_id)
	encoded := base64.encode(data)
	mut frames := []string{}
	mut pos := 0
	for pos < encoded.len {
		end := if pos + dnd_chunk_max_bytes < encoded.len {
			pos + dnd_chunk_max_bytes
		} else {
			encoded.len
		}
		frames << osc.format_kitty_dnd_response('${base_meta}:m=1', encoded[pos..end],
			s.drop_terminator)
		pos = end
	}
	frames << osc.format_kitty_dnd_response('${base_meta}:m=0', '', s.drop_terminator)
	return frames
}

pub fn (s &KittyDndState) encode_drop_error(mime_idx ?i32, sub_idx ?i32, dir_handle ?i32, err KittyDndError, desc string) string {
	return format_read_error(mime_idx, sub_idx, dir_handle, err, desc, s.drop_client_id,
		s.drop_terminator)
}

// ============================================================
// Internal helpers
// ============================================================

fn split_mime_list(raw string, max_count int) []string {
	if raw.len == 0 {
		return []
	}
	mut out := []string{}
	for tok in raw.split(' ') {
		if tok.len == 0 {
			continue
		}
		out << tok
		if out.len >= max_count {
			break
		}
	}
	return out
}

fn clone_byte_slices(src [][]u8) [][]u8 {
	mut dst := [][]u8{cap: src.len}
	for item in src {
		dst << item.clone()
	}
	return dst
}

fn parse_error_payload(payload string) (KittyDndError, string) {
	colon := payload.index_u8(`:`)
	name := if colon >= 0 { payload[..colon] } else { payload }
	desc := if colon >= 0 { payload[colon + 1..] } else { '' }
	err := match name {
		'OK' { KittyDndError.ok }
		'EPERM' { KittyDndError.eperm }
		'EINVAL' { KittyDndError.einval }
		'ENOENT' { KittyDndError.enoent }
		'EFBIG' { KittyDndError.efbig }
		'EMFILE' { KittyDndError.emfile }
		'ENOMEM' { KittyDndError.enomem }
		'EIO' { KittyDndError.eio }
		else { KittyDndError.eunknown }
	}
	return err, desc
}

// decode_dnd_base64 decodes standard base64 with optional trailing padding.
fn decode_dnd_base64(input string) ?[]u8 {
	if input.len == 0 {
		return []u8{}
	}
	mut cleaned := input
	for ch in cleaned {
		valid := (ch >= `A` && ch <= `Z`) || (ch >= `a` && ch <= `z`) || (ch >= `0` && ch <= `9`)
			|| ch == `+` || ch == `/` || ch == `=`
		if !valid {
			return none
		}
	}
	rem := cleaned.len % 4
	if rem == 1 {
		return none
	}
	if rem == 2 {
		cleaned += '=='
	} else if rem == 3 {
		cleaned += '='
	}
	// Verify `=` padding only appears in the last 2 bytes.
	eq := cleaned.index_u8(`=`)
	if eq >= 0 {
		if eq < cleaned.len - 2 {
			return none
		}
		for i in eq .. cleaned.len {
			if cleaned[i] != `=` {
				return none
			}
		}
	}
	return base64.decode(cleaned)
}
