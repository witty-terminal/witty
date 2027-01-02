module terminal_c

import memalloc
import strings
import terminal

pub const vt_abi_version_major = u32(1)
pub const vt_abi_version_minor = u32(0)
pub const vt_abi_version_patch = u32(0)
pub const vt_abi_version = (vt_abi_version_major << 16) | (vt_abi_version_minor << 8) | vt_abi_version_patch
pub const vt_version_str = '0.1.0'

pub const default_max_scrollback_bytes = uint(10 * 1024 * 1024)
pub const max_terminal_cols = u16(4096)
pub const max_terminal_rows = u16(4096)
pub const max_terminal_cells = u64(1_000_000)

fn valid_terminal_size(cols u16, rows u16) bool {
	if cols == 0 || rows == 0 {
		return false
	}
	if cols > max_terminal_cols || rows > max_terminal_rows {
		return false
	}
	return u64(cols) * u64(rows) <= max_terminal_cells
}

pub const terminal_opt_has_fg_rgb = u32(1 << 0)
pub const terminal_opt_has_bg_rgb = u32(1 << 1)
pub const terminal_opt_has_cursor_rgb = u32(1 << 2)
pub const terminal_opt_no_scrollback = u32(1 << 3)

pub const cell_flag_bold = u16(1 << 0)
pub const cell_flag_italic = u16(1 << 1)
pub const cell_flag_faint = u16(1 << 2)
pub const cell_flag_blink = u16(1 << 3)
pub const cell_flag_inverse = u16(1 << 4)
pub const cell_flag_invisible = u16(1 << 5)
pub const cell_flag_strikethrough = u16(1 << 6)
pub const cell_flag_overline = u16(1 << 7)
pub const cell_flag_has_grapheme = u16(1 << 8)
pub const cell_flag_has_hyperlink = u16(1 << 9)
pub const cell_flag_protected = u16(1 << 10)
pub const cell_flag_selected = u16(1 << 11)

pub const write_boundary_none = u32(0)
pub const write_boundary_ground = u32(1 << 0)
pub const write_boundary_osc_start = u32(1 << 1)
pub const write_boundary_osc_end = u32(1 << 2)
pub const write_boundary_apc_start = u32(1 << 3)
pub const write_boundary_apc_end = u32(1 << 4)
pub const write_boundary_dcs_start = u32(1 << 5)
pub const write_boundary_dcs_end = u32(1 << 6)
pub const write_boundary_bell = u32(1 << 7)
pub const write_boundary_lf = u32(1 << 8)

pub const snapshot_magic = u32(0x53545657)
pub const snapshot_format_version = u16(1)
pub const snapshot_flag_include_scrollback = u32(1 << 0)
pub const snapshot_flag_include_palette = u32(1 << 1)
pub const snapshot_chunk_header = u8(1)
pub const snapshot_chunk_palette = u8(2)
pub const snapshot_chunk_row = u8(3)
pub const snapshot_chunk_end = u8(255)
pub const snapshot_row_scrollback = u8(0)
pub const snapshot_row_viewport = u8(1)

pub enum ScreenKeyC as i32 {
	primary   = 0
	alternate = 1
}

pub enum CursorStyleC as i32 {
	bar          = 0
	block        = 1
	underline    = 2
	block_hollow = 3
}

pub enum MouseEventsC as i32 {
	none_  = 0
	x10    = 1
	normal = 2
	button = 3
	any    = 4
}

pub enum MouseFormatC as i32 {
	x10        = 0
	utf8       = 1
	sgr        = 2
	urxvt      = 3
	sgr_pixels = 4
}

pub enum ColorKindC as u8 {
	none    = 0
	palette = 1
	rgb     = 2
}

pub enum RenderDirtyC as i32 {
	none    = 0
	partial = 1
	full    = 2
}

pub enum FormatKindC as i32 {
	plain = 0
	vt    = 1
	html  = 2
}

pub struct TerminalOptionsC {
pub mut:
	cols                 u16
	rows                 u16
	flags                u32
	max_scrollback_bytes uint
	max_scrollback_lines uint
	fg_rgb               RGB
	bg_rgb               RGB
	cursor_rgb           RGB
	reserved             [7]u8
}

pub struct TerminalCursorC {
pub mut:
	x              u16
	y              u16
	style          CursorStyleC
	visible        bool
	blinking       bool
	wide_tail      bool
	password_input bool
	in_viewport    bool
	reserved       [3]u8
}

pub struct TerminalModesC {
pub mut:
	cursor_keys                bool
	keypad_keys                bool
	ignore_keypad_with_numlock bool
	alt_esc_prefix             bool
	modify_other_keys_2        bool
	bracketed_paste            bool
	alt_screen                 bool
	focus_event                bool
	synchronized_output        bool
	wraparound                 bool
	origin                     bool
	insert_mode                bool
	reverse_colors             bool
	cursor_visible             bool
	cursor_blinking            bool
	grapheme_cluster           bool
	mouse_event                MouseEventsC
	mouse_format               MouseFormatC
}

pub struct CellC {
pub mut:
	codepoint         u32
	fg                RGB
	fg_kind           ColorKindC
	bg                RGB
	bg_kind           ColorKindC
	underline_rgb     RGB
	underline_kind    ColorKindC
	fg_palette        u8
	bg_palette        u8
	underline_palette u8
	wide              u8
	underline_style   u8
	semantic_content  u8
	style_flags       u16
}

pub struct RenderInfoC {
pub mut:
	cols           u16
	rows           u16
	dirty          RenderDirtyC
	dirty_row_min  u16
	dirty_row_max  u16
	screen         ScreenKeyC
	cursor         TerminalCursorC
	fg_rgb         RGB
	has_dirty_rows bool
	bg_rgb         RGB
	has_cursor_rgb bool
	cursor_rgb     RGB
	reserved       u8
}

pub struct RenderRowInfoC {
pub mut:
	cell_count        u16
	selection_start   u16
	selection_end     u16
	dirty             bool
	wrap              bool
	wrap_continuation bool
	has_selection     bool
	semantic_prompt   u8
	reserved          u8
}

pub struct FormatterOptionsC {
pub mut:
	format                FormatKindC
	unwrap                bool
	trim                  bool
	emit_palette          bool
	emit_modes            bool
	emit_scrolling_region bool
	emit_tabstops         bool
	emit_pwd              bool
	emit_keyboard         bool
	emit_cursor           bool
	emit_style            bool
	emit_hyperlink        bool
	reserved              u8
}

pub struct WriteResultC {
pub mut:
	size           uint
	bytes_consumed uint
	boundary       u32
	stopped        bool
	reserved       [3]u8
}

pub struct MemoryUsageC {
pub mut:
	size                     uint
	total_bytes              u64
	primary_bytes            u64
	primary_grid_bytes       u64
	primary_scrollback_bytes u64
	primary_cold_bytes       u64
	alternate_bytes          u64
	placement_bytes          u64
	page_count               u64
	cold_page_count          u64
	scrollback_rows          u64
	kitty_image_count        u32
	kitty_placement_count    u32
}

pub struct SnapshotOptionsC {
pub mut:
	size                uint
	flags               u32
	max_scrollback_rows u32
}

pub type SnapshotWriteFn = fn (ctx voidptr, data &u8, len uint) bool

pub type TerminalReplyFn = fn (ctx voidptr, data &u8, len uint)

pub const max_terminal_reply_bytes = uint(1024 * 1024)

pub struct CHandler {
pub mut:
	readonly   terminal.ReadonlyHandler
	owner      &TerminalHandle = unsafe { nil }
	apc_state  u8 // 0=inactive, 1=identify, 2=kitty, 3=ignore
	apc_parser terminal.CommandParser
}

pub fn CHandler.init(mut owner TerminalHandle) CHandler {
	return CHandler{
		readonly: terminal.ReadonlyHandler.init(mut owner.term)
		owner:    unsafe { &owner }
	}
}

pub fn (mut self CHandler) deinit() {
	self.apc_parser.deinit()
	self.apc_state = 0
	self.readonly.deinit()
}

pub fn (mut self CHandler) vt_apc_start() {
	if !isnil(self.owner) && self.owner.stop_mask != 0 {
		unsafe {
			self.owner.hit_boundary |= write_boundary_apc_start
		}
	}
	self.apc_parser.deinit()
	self.apc_state = 1
}

pub fn (mut self CHandler) vt_apc_put(byte_val u8) {
	if self.apc_state == 1 {
		if byte_val == `G` {
			self.apc_parser = terminal.CommandParser.init()
			self.apc_state = 2
		} else {
			self.apc_state = 3
		}
		return
	}
	if self.apc_state == 2 {
		self.apc_parser.feed(byte_val) or {
			self.apc_parser.deinit()
			self.apc_state = 3
		}
	}
}

pub fn (mut self CHandler) vt_apc_put_slice(bytes []u8) {
	for b in bytes {
		self.vt_apc_put(b)
		if self.apc_state == 3 {
			return
		}
	}
}

pub fn (mut self CHandler) vt_apc_end() ! {
	if !isnil(self.owner) && self.owner.stop_mask != 0 {
		unsafe {
			self.owner.hit_boundary |= write_boundary_apc_end
		}
	}
	defer {
		self.apc_parser.deinit()
		self.apc_state = 0
	}
	if self.apc_state != 2 {
		return
	}
	mut cmd := self.apc_parser.complete() or { return }
	defer {
		cmd.deinit()
	}
	if !isnil(self.owner) {
		mut owner := unsafe { self.owner }
		apply_kitty_apc_light(mut owner, &cmd)
	}
}

@[inline]
pub fn (mut self CHandler) vt_print(value terminal.ActionPrint) ! {
	self.readonly.vt_print(value)!
}

@[inline]
pub fn (mut self CHandler) vt_print_run(run []u32) ! {
	self.readonly.vt_print_run(run)!
}

@[inline]
pub fn (mut self CHandler) vt_set_attribute(attr terminal.SgrAttribute) ! {
	self.readonly.vt_set_attribute(attr)!
}

pub fn (mut self CHandler) vt(action terminal.ActionKey, value terminal.ActionValue) ! {
	match action {
		.window_title {
			if value is terminal.ActionWindowTitle {
				if !isnil(self.owner) {
					unsafe {
						self.owner.set_title(value.title)
					}
				}
			}
			return
		}
		.report_pwd {
			if value is terminal.ActionReportPwd {
				if !isnil(self.owner) {
					unsafe {
						self.owner.set_pwd(value.url)
					}
				}
			}
			return
		}
		.bell {
			if !isnil(self.owner) {
				unsafe {
					self.owner.bell_count++
					if (self.owner.stop_mask & write_boundary_bell) != 0 {
						self.owner.hit_boundary |= write_boundary_bell
					}
				}
			}
			return
		}
		.apc_start {
			if !isnil(self.owner) && self.owner.stop_mask != 0 {
				unsafe {
					self.owner.hit_boundary |= write_boundary_apc_start
				}
			}
		}
		.apc_end {
			if !isnil(self.owner) && self.owner.stop_mask != 0 {
				unsafe {
					self.owner.hit_boundary |= write_boundary_apc_end
				}
			}
		}
		.dcs_hook {
			if !isnil(self.owner) && self.owner.stop_mask != 0 {
				unsafe {
					self.owner.hit_boundary |= write_boundary_dcs_start
				}
			}
		}
		.dcs_unhook {
			if !isnil(self.owner) && self.owner.stop_mask != 0 {
				unsafe {
					self.owner.hit_boundary |= write_boundary_dcs_end
				}
			}
		}
		.linefeed, .next_line, .index {
			if !isnil(self.owner) && self.owner.stop_mask != 0 {
				unsafe {
					self.owner.hit_boundary |= write_boundary_lf
				}
			}
		}
		.device_attributes {
			if !isnil(self.owner) && value is terminal.DeviceAttributeReq {
				mut owner := self.owner
				match value {
					.primary { owner.emit_reply('\x1b[?62;22c') }
					.secondary { owner.emit_reply('\x1b[>1;10;0c') }
					else {}
				}
			}
			return
		}
		.device_status {
			if !isnil(self.owner) && value is terminal.ActionDeviceStatus {
				mut owner := self.owner
				match value.request {
					.operating_status {
						owner.emit_reply('\x1b[0n')
					}
					.cursor_position {
						mut pos_x := int(owner.term.screens.active.cursor.x)
						mut pos_y := int(owner.term.screens.active.cursor.y)
						if owner.term.modes.get(.origin) {
							pos_x -= int(owner.term.scrolling_region.left)
							pos_y -= int(owner.term.scrolling_region.top)
							if pos_x < 0 { pos_x = 0 }
							if pos_y < 0 { pos_y = 0 }
						}
						resp := '\x1b[${pos_y + 1};${pos_x + 1}R'
						owner.emit_reply(resp)
						unsafe { resp.free() }
					}
					else {}
				}
			}
			return
		}
		.request_mode {
			if !isnil(self.owner) && value is terminal.ActionMode {
				mut owner := self.owner
				code := if owner.term.modes.get(value.mode) { 1 } else { 2 }
				prefix := if terminal.mode_is_ansi(value.mode) { '' } else { '?' }
				resp := '\x1b[${prefix}${terminal.mode_value(value.mode)};${code}\$y'
				owner.emit_reply(resp)
				unsafe { resp.free() }
			}
			return
		}
		.request_mode_unknown {
			if !isnil(self.owner) && value is terminal.ActionRawMode {
				mut owner := self.owner
				prefix := if value.ansi { '' } else { '?' }
				resp := '\x1b[${prefix}${value.mode};0\$y'
				owner.emit_reply(resp)
				unsafe { resp.free() }
			}
			return
		}
		.xtversion {
			if !isnil(self.owner) {
				mut owner := self.owner
				resp := '\x1bP>|witty ${vt_version_str}\x1b\\'
				owner.emit_reply(resp)
				unsafe { resp.free() }
			}
			return
		}
		.kitty_keyboard_query {
			if !isnil(self.owner) {
				mut owner := self.owner
				flags := owner.term.screens.active.kitty_keyboard.current()
				resp := '\x1b[?${flags.int()}u'
				owner.emit_reply(resp)
				unsafe { resp.free() }
			}
			return
		}
		.size_report {
			if !isnil(self.owner) && value is terminal.SizeReportStyle {
				mut owner := self.owner
				match value {
					.csi_14_t {
						resp := '\x1b[4;${owner.term.height_px};${owner.term.width_px}t'
						owner.emit_reply(resp)
						unsafe { resp.free() }
					}
					.csi_16_t {
						ch := if owner.term.rows > 0 {
							owner.term.height_px / u32(owner.term.rows)
						} else {
							u32(0)
						}
						cw := if owner.term.cols > 0 {
							owner.term.width_px / u32(owner.term.cols)
						} else {
							u32(0)
						}
						resp := '\x1b[6;${ch};${cw}t'
						owner.emit_reply(resp)
						unsafe { resp.free() }
					}
					.csi_18_t {
						resp := '\x1b[8;${owner.term.rows};${owner.term.cols}t'
						owner.emit_reply(resp)
						unsafe { resp.free() }
					}
					.csi_21_t {
						title := if !isnil(owner.title_ptr) && owner.title_len > 0 {
							unsafe { tos(owner.title_ptr, int(owner.title_len)) }
						} else {
							''
						}
						resp := '\x1b]l${title}\x1b\\'
						owner.emit_reply(resp)
						unsafe { resp.free() }
					}
				}
			}
			return
		}
		else {}
	}
	self.readonly.vt(action, value)!
}

pub type TerminalStreamC = terminal.Stream[CHandler]

@[heap]
pub struct TerminalHandle {
pub mut:
	term         terminal.Terminal
	stream       TerminalStreamC
	allocator    memalloc.Allocator
	allocated    bool
	init_opts    terminal.Options
	title_ptr    &u8 = unsafe { nil }
	title_len    uint
	title_cap    uint
	cwd_ptr      &u8 = unsafe { nil }
	cwd_len      uint
	cwd_cap      uint
	bell_count   u64
	stop_mask    u32
	hit_boundary u32
	reply_cb     TerminalReplyFn = unsafe { nil }
	reply_ctx    voidptr         = unsafe { nil }
	reply_ptr      &u8             = unsafe { nil }
	reply_len      uint
	reply_cap      uint
	selection_mode SelectionModeC
}

fn (mut self TerminalHandle) copy_owned_cstr(value string, mut ptr &&u8, mut len &uint, mut cap &uint) {
	need := uint(value.len) + 1
	unsafe {
		if need > *cap || isnil(*ptr) {
			if !isnil(*ptr) && *cap > 0 {
				self.allocator.free_bytes(*ptr, *cap, 0, 0)
			}
			next_ptr := self.allocator.alloc_bytes(need, 0, 0)
			if isnil(next_ptr) {
				*ptr = &u8(nil)
				*len = 0
				*cap = 0
				return
			}
			*ptr = &u8(next_ptr)
			*cap = need
		}
		if value.len > 0 {
			vmemcpy(*ptr, value.str, value.len)
		}
		(*ptr)[value.len] = 0
		*len = uint(value.len)
	}
}

pub fn (mut self TerminalHandle) set_title(title string) {
	self.copy_owned_cstr(title, mut &self.title_ptr, mut &self.title_len, mut &self.title_cap)
}

pub fn (mut self TerminalHandle) set_pwd(pwd string) {
	self.copy_owned_cstr(pwd, mut &self.cwd_ptr, mut &self.cwd_len, mut &self.cwd_cap)
	// Store a view backed by self.cwd_ptr so Terminal.pwd never points at freed temp memory.
	if !isnil(self.cwd_ptr) && self.cwd_len > 0 {
		self.term.pwd = unsafe { tos(self.cwd_ptr, int(self.cwd_len)) }
	} else {
		self.term.pwd = ''
	}
}

fn build_terminal_options(opts ?&TerminalOptionsC) terminal.Options {
	mut cols := u16(80)
	mut rows := u16(24)
	mut max_scrollback := default_max_scrollback_bytes
	mut max_lines := uint(0)
	mut colors := terminal.Colors{
		background: terminal.DynamicRGB.init(terminal.RGB{ r: 0x1d, g: 0x1f, b: 0x21 })
		foreground: terminal.DynamicRGB.init(terminal.RGB{ r: 0xc5, g: 0xc8, b: 0xc6 })
		cursor:     terminal.dynamic_rgb_unset
		palette:    terminal.dynamic_palette_default_val
	}
	if o := opts {
		if o.cols > 0 {
			cols = o.cols
		}
		if o.rows > 0 {
			rows = o.rows
		}
		if (o.flags & terminal_opt_no_scrollback) != 0 {
			max_scrollback = 0
		} else if o.max_scrollback_bytes > 0 {
			max_scrollback = o.max_scrollback_bytes
		}
		max_lines = o.max_scrollback_lines
		if (o.flags & terminal_opt_has_fg_rgb) != 0 {
			colors.foreground = terminal.DynamicRGB.init(terminal.RGB{
				r: o.fg_rgb.r
				g: o.fg_rgb.g
				b: o.fg_rgb.b
			})
		}
		if (o.flags & terminal_opt_has_bg_rgb) != 0 {
			colors.background = terminal.DynamicRGB.init(terminal.RGB{
				r: o.bg_rgb.r
				g: o.bg_rgb.g
				b: o.bg_rgb.b
			})
		}
		if (o.flags & terminal_opt_has_cursor_rgb) != 0 {
			colors.cursor = terminal.DynamicRGB.init(terminal.RGB{
				r: o.cursor_rgb.r
				g: o.cursor_rgb.g
				b: o.cursor_rgb.b
			})
		}
	}
	return terminal.Options{
		cols:                 cols
		rows:                 rows
		max_scrollback:       max_scrollback
		max_scrollback_lines: max_lines
		colors:               colors
	}
}

@[unsafe]
pub fn terminal_new_alloc(allocator ?&memalloc.Allocator, opts ?&TerminalOptionsC) (Result, &TerminalHandle) {
	if o := opts {
		if (o.cols == 0 && o.rows != 0) || (o.cols != 0 && o.rows == 0) {
			return .invalid_value, unsafe { nil }
		}
		if o.cols > 0 && !valid_terminal_size(o.cols, o.rows) {
			return .invalid_value, unsafe { nil }
		}
	}
	selected := memalloc.default(allocator)
	t_opts := build_terminal_options(opts)
	if !valid_terminal_size(t_opts.cols, t_opts.rows) {
		return .invalid_value, unsafe { nil }
	}
	term := terminal.Terminal.init(t_opts) or {
		return .out_of_memory, unsafe { nil }
	}
	raw := selected.alloc_bytes(sizeof(TerminalHandle), object_alignment, 0)
	if isnil(raw) {
		mut t := term
		t.deinit()
		return .out_of_memory, unsafe { nil }
	}
	mut handle := unsafe { &TerminalHandle(raw) }
	unsafe {
		vmemset(raw, 0, int(sizeof(TerminalHandle)))
	}
	memalloc.register_value_storage(raw, sizeof(TerminalHandle))
	unsafe {
		*handle = TerminalHandle{
			term:      term
			allocator: selected
			allocated: true
			init_opts: t_opts
		}
		handle.stream = terminal.Stream.init_alloc[CHandler](voidptr(&handle.allocator), CHandler.init(mut handle))
	}
	return .success, handle
}

pub fn terminal_free(mut handle TerminalHandle) {
	allocator := handle.allocator
	allocated := handle.allocated
	ptr := voidptr(&handle)
	handle.stream.deinit()
	handle.term.pwd = ''
	handle.term.deinit()
	if !isnil(handle.title_ptr) && handle.title_cap > 0 {
		allocator.free_bytes(handle.title_ptr, handle.title_cap, 0, 0)
	}
	if !isnil(handle.cwd_ptr) && handle.cwd_cap > 0 {
		allocator.free_bytes(handle.cwd_ptr, handle.cwd_cap, 0, 0)
	}
	if !isnil(handle.reply_ptr) && handle.reply_cap > 0 {
		allocator.free_bytes(handle.reply_ptr, handle.reply_cap, 0, 0)
	}
	handle.title_ptr = unsafe { nil }
	handle.title_len = 0
	handle.title_cap = 0
	handle.cwd_ptr = unsafe { nil }
	handle.cwd_len = 0
	handle.cwd_cap = 0
	handle.reply_ptr = unsafe { nil }
	handle.reply_len = 0
	handle.reply_cap = 0
	handle.reply_cb = unsafe { nil }
	handle.reply_ctx = unsafe { nil }
	handle.allocated = false
	if allocated {
		memalloc.unregister_value_storage(ptr, sizeof(TerminalHandle))
		allocator.free_bytes(ptr, sizeof(TerminalHandle), object_alignment, 0)
	}
}

pub fn (mut self TerminalHandle) reset() {
	self.stream.deinit()
	self.term.pwd = ''
	self.term.full_reset()
	if !isnil(self.title_ptr) && self.title_cap > 0 {
		self.allocator.free_bytes(self.title_ptr, self.title_cap, 0, 0)
	}
	if !isnil(self.cwd_ptr) && self.cwd_cap > 0 {
		self.allocator.free_bytes(self.cwd_ptr, self.cwd_cap, 0, 0)
	}
	self.title_ptr = unsafe { nil }
	self.title_len = 0
	self.title_cap = 0
	self.cwd_ptr = unsafe { nil }
	self.cwd_len = 0
	self.cwd_cap = 0
	self.reply_len = 0
	self.bell_count = 0
	self.selection_mode = .none_
	self.stream = terminal.Stream.init_alloc[CHandler](voidptr(&self.allocator), CHandler.init(mut self))
}

pub fn (mut self TerminalHandle) set_reply_callback(cb TerminalReplyFn, ctx voidptr) {
	self.reply_cb = cb
	self.reply_ctx = ctx
}

pub fn (mut self TerminalHandle) emit_reply(data string) {
	if data.len == 0 {
		return
	}
	if !isnil(voidptr(self.reply_cb)) {
		self.reply_cb(self.reply_ctx, data.str, uint(data.len))
		return
	}
	if self.reply_len >= max_terminal_reply_bytes || uint(data.len) > max_terminal_reply_bytes - self.reply_len {
		return
	}
	need := self.reply_len + uint(data.len)
	unsafe {
		if need > self.reply_cap || isnil(self.reply_ptr) {
			mut new_cap := if self.reply_cap == 0 { uint(256) } else { self.reply_cap * 2 }
			for new_cap < need {
				new_cap *= 2
			}
			if new_cap > max_terminal_reply_bytes {
				new_cap = max_terminal_reply_bytes
			}
			next_ptr := self.allocator.alloc_bytes(new_cap, 0, 0)
			if isnil(next_ptr) {
				return
			}
			if !isnil(self.reply_ptr) && self.reply_len > 0 {
				vmemcpy(next_ptr, self.reply_ptr, int(self.reply_len))
			}
			if !isnil(self.reply_ptr) && self.reply_cap > 0 {
				self.allocator.free_bytes(self.reply_ptr, self.reply_cap, 0, 0)
			}
			self.reply_ptr = &u8(next_ptr)
			self.reply_cap = new_cap
		}
		vmemcpy(&self.reply_ptr[self.reply_len], data.str, data.len)
		self.reply_len = need
	}
}

pub fn (mut self TerminalHandle) drain_replies(out_buf &u8, out_buf_size uint, out_len &uint) Result {
	pending := self.reply_len
	if !isnil(out_len) {
		unsafe {
			*out_len = pending
		}
	}
	if pending == 0 {
		return .success
	}
	if isnil(out_buf) || out_buf_size < pending {
		return .out_of_memory
	}
	unsafe {
		vmemcpy(out_buf, self.reply_ptr, int(pending))
	}
	self.reply_len = 0
	return .success
}

pub fn (self &TerminalHandle) dirty_rows(out_flags &bool, len uint) Result {
	if isnil(out_flags) {
		return .invalid_value
	}
	rows := uint(self.term.rows)
	if len < rows {
		return .out_of_memory
	}
	s := self.term.screens.active
	term_dirty := self.term.flags.dirty()
	full_dirty := term_dirty.clear() || term_dirty.palette() || term_dirty.reverse_colors()
		|| s.dirty.selection()
	mut y := uint(0)
	mut row_it := s.pages.row_iterator(.right_down, terminal.Point.new(.viewport, terminal.Coordinate{}),
		none)
	for y < rows {
		row_pin := row_it.next() or { break }
		p := &row_pin.node.data
		rac := row_pin.row_and_cell()
		unsafe {
			out_flags[y] = full_dirty || p.dirty || rac.row.header.dirty
		}
		y++
	}
	for y < rows {
		unsafe {
			out_flags[y] = full_dirty
		}
		y++
	}
	return .success
}

pub fn (mut self TerminalHandle) clear_dirty() {
	mut s := self.term.screens.active
	mut last_page := &terminal.Page(unsafe { nil })
	mut row_it := s.pages.row_iterator(.right_down, terminal.Point.new(.viewport, terminal.Coordinate{}),
		none)
	for {
		row_pin := row_it.next() or { break }
		mut p := &row_pin.node.data
		if voidptr(p) != voidptr(last_page) {
			if !isnil(last_page) {
				last_page.dirty = false
			}
			last_page = p
		}
		mut rac := row_pin.row_and_cell()
		mut row := rac.row
		row.header.dirty = false
	}
	if !isnil(last_page) {
		last_page.dirty = false
	}
	self.term.flags.set_dirty(terminal.Dirty{})
	s.dirty = terminal.ScreenDirty{}
}

pub fn (mut self TerminalHandle) feed(bytes &u8, len uint) Result {
	if len == 0 {
		return .success
	}
	if isnil(bytes) {
		return .invalid_value
	}
	slice := memalloc.borrowed_array[u8](voidptr(bytes), int(len), int(len))
	self.stream.next_slice(slice) or {
		return .out_of_memory
	}
	return .success
}

pub fn (mut self TerminalHandle) write_until(bytes &u8, len uint, boundary_mask u32, out &WriteResultC) Result {
	if isnil(out) {
		return .invalid_value
	}
	if len > 0 && isnil(bytes) {
		return .invalid_value
	}
	unsafe {
		if out.size != 0 && out.size != sizeof(WriteResultC) {
			return .invalid_value
		}
		*out = WriteResultC{
			size: sizeof(WriteResultC)
		}
	}
	if len == 0 {
		return .success
	}
	if boundary_mask == write_boundary_none {
		slice := memalloc.borrowed_array[u8](voidptr(bytes), int(len), int(len))
		self.stream.next_slice(slice) or {
			return .out_of_memory
		}
		unsafe {
			out.bytes_consumed = len
		}
		return .success
	}

	self.stop_mask = boundary_mask
	self.hit_boundary = 0
	defer {
		self.stop_mask = 0
		self.hit_boundary = 0
	}

	watch_ctrl := (boundary_mask & (write_boundary_bell | write_boundary_lf)) != 0
	mut i := uint(0)
	for i < len {
		if !watch_ctrl && self.stream.parser.state == .ground {
			mut j := i
			for j < len {
				ch := unsafe { bytes[j] }
				if ch < 0x20 || ch > 0x7e {
					break
				}
				j++
			}
			if j > i {
				chunk := memalloc.borrowed_array[u8](unsafe { voidptr(&bytes[i]) }, int(j - i),
					int(j - i))
				self.stream.next_slice(chunk) or {
					unsafe {
						out.bytes_consumed = i
					}
					return .out_of_memory
				}
				i = j
				if i >= len {
					break
				}
			}
		}

		prev_state := self.stream.parser.state
		self.hit_boundary = 0
		b := unsafe { bytes[i] }
		self.stream.next(b) or {
			unsafe {
				out.bytes_consumed = i
			}
			return .out_of_memory
		}
		i++
		new_state := self.stream.parser.state

		mut triggered := u32(0)
		if (boundary_mask & write_boundary_ground) != 0 && prev_state != .ground
			&& new_state == .ground {
			triggered |= write_boundary_ground
		}
		if (boundary_mask & write_boundary_osc_start) != 0 && prev_state != .osc_string
			&& new_state == .osc_string {
			triggered |= write_boundary_osc_start
		}
		if (boundary_mask & write_boundary_osc_end) != 0 && prev_state == .osc_string
			&& new_state != .osc_string {
			triggered |= write_boundary_osc_end
		}
		if (boundary_mask & write_boundary_apc_start) != 0
			&& ((prev_state != .sos_pm_apc_string && new_state == .sos_pm_apc_string)
			|| (self.hit_boundary & write_boundary_apc_start) != 0) {
			triggered |= write_boundary_apc_start
		}
		if (boundary_mask & write_boundary_apc_end) != 0
			&& ((prev_state == .sos_pm_apc_string && new_state != .sos_pm_apc_string)
			|| (self.hit_boundary & write_boundary_apc_end) != 0) {
			triggered |= write_boundary_apc_end
		}
		if (boundary_mask & write_boundary_dcs_start) != 0
			&& ((prev_state != .dcs_passthrough && new_state == .dcs_passthrough)
			|| (self.hit_boundary & write_boundary_dcs_start) != 0) {
			triggered |= write_boundary_dcs_start
		}
		if (boundary_mask & write_boundary_dcs_end) != 0
			&& ((prev_state == .dcs_passthrough && new_state != .dcs_passthrough)
			|| (self.hit_boundary & write_boundary_dcs_end) != 0) {
			triggered |= write_boundary_dcs_end
		}
		triggered |= (self.hit_boundary & boundary_mask & (write_boundary_bell | write_boundary_lf))
		if triggered != 0 {
			unsafe {
				out.bytes_consumed = i
				out.boundary = triggered
				out.stopped = true
			}
			return .success
		}
	}

	unsafe {
		out.bytes_consumed = len
	}
	return .success
}

pub fn (self &TerminalHandle) memory_usage(out &MemoryUsageC) Result {
	if isnil(out) {
		return .invalid_value
	}
	unsafe {
		if out.size != 0 && out.size != sizeof(MemoryUsageC) {
			return .invalid_value
		}
	}

	mut usage := MemoryUsageC{
		size: sizeof(MemoryUsageC)
	}

	if primary := self.term.screens.get(.primary) {
		sb_rows := if primary.pages.total_rows > uint(primary.pages.rows) {
			primary.pages.total_rows - uint(primary.pages.rows)
		} else {
			uint(0)
		}
		usage.scrollback_rows = u64(sb_rows)

		mut cum_rows := uint(0)
		mut cur := primary.pages.pages.first
		for {
			node := cur or { break }
			cur = node.next
			usage.page_count++
			node_rows := uint(node.data.size.rows)
			is_cold := !isnil(node.cold) && node.data.rows.len == 0
			if is_cold {
				usage.cold_page_count++
			}
			if !isnil(node.cold) {
				usage.primary_cold_bytes += u64(node.cold.blob_len)
			}
			node_bytes := if is_cold {
				u64(node.cold.blob_len)
			} else {
				u64(node.data.memory.len)
			}
			if cum_rows + node_rows <= sb_rows {
				usage.primary_scrollback_bytes += node_bytes
			} else {
				usage.primary_grid_bytes += node_bytes
			}
			cum_rows += node_rows
		}
		usage.primary_bytes = usage.primary_grid_bytes + usage.primary_scrollback_bytes

		img_storage := &primary.kitty_images
		usage.kitty_image_count += u32(img_storage.images.len)
		usage.kitty_placement_count += u32(img_storage.placements.len)
		usage.placement_bytes += u64(img_storage.total_bytes)
		usage.placement_bytes += u64(img_storage.placements.len) * u64(sizeof(terminal.PlacementEntry))
		if loading := img_storage.loading {
			usage.placement_bytes += u64(loading.data.len)
		}
	}

	if alt := self.term.screens.get(.alternate) {
		mut cur := alt.pages.pages.first
		for {
			node := cur or { break }
			cur = node.next
			usage.page_count++
			is_cold := !isnil(node.cold) && node.data.rows.len == 0
			if is_cold {
				usage.cold_page_count++
			}
			node_bytes := if is_cold {
				u64(node.cold.blob_len)
			} else {
				u64(node.data.memory.len)
			}
			usage.alternate_bytes += node_bytes
		}

		img_storage := &alt.kitty_images
		usage.kitty_image_count += u32(img_storage.images.len)
		usage.kitty_placement_count += u32(img_storage.placements.len)
		usage.placement_bytes += u64(img_storage.total_bytes)
		usage.placement_bytes += u64(img_storage.placements.len) * u64(sizeof(terminal.PlacementEntry))
		if loading := img_storage.loading {
			usage.placement_bytes += u64(loading.data.len)
		}
	}

	usage.total_bytes = usage.primary_bytes + usage.alternate_bytes + usage.placement_bytes
	unsafe {
		*out = usage
	}
	return .success
}

pub fn (mut self TerminalHandle) resize(cols u16, rows u16) Result {
	if !valid_terminal_size(cols, rows) {
		return .invalid_value
	}
	self.term.resize(cols, rows) or {
		return .out_of_memory
	}
	return .success
}

pub fn (self &TerminalHandle) active_screen() ScreenKeyC {
	return if self.term.screens.active_key == .alternate {
		ScreenKeyC.alternate
	} else {
		ScreenKeyC.primary
	}
}

pub fn (self &TerminalHandle) get_cursor() TerminalCursorC {
	s := self.term.screens.active
	wide_tail := if s.cursor.x > 0 {
		s.cursor_cell_left(1).wide == .wide
	} else {
		false
	}
	return TerminalCursorC{
		x:              u16(s.cursor.x)
		y:              u16(s.cursor.y)
		style:          unsafe { CursorStyleC(u8(s.cursor.cursor_style)) }
		visible:        self.term.modes.get(.cursor_visible)
		blinking:       self.term.modes.get(.cursor_blinking)
		wide_tail:      wide_tail
		password_input: self.term.flags.password_input()
		in_viewport:    true
	}
}

pub fn (self &TerminalHandle) get_modes() TerminalModesC {
	return TerminalModesC{
		cursor_keys:                self.term.modes.get(.cursor_keys)
		keypad_keys:                self.term.modes.get(.keypad_keys)
		ignore_keypad_with_numlock: self.term.modes.get(.ignore_keypad_with_numlock)
		alt_esc_prefix:             self.term.modes.get(.alt_esc_prefix)
		modify_other_keys_2:        self.term.flags.modify_other_keys_2()
		bracketed_paste:            self.term.modes.get(.bracketed_paste)
		alt_screen:                 self.term.screens.active_key == .alternate
		focus_event:                self.term.modes.get(.focus_event)
		synchronized_output:        self.term.modes.get(.synchronized_output)
		wraparound:                 self.term.modes.get(.wraparound)
		origin:                     self.term.modes.get(.origin)
		insert_mode:                self.term.modes.get(.insert)
		reverse_colors:             self.term.modes.get(.reverse_colors)
		cursor_visible:             self.term.modes.get(.cursor_visible)
		cursor_blinking:            self.term.modes.get(.cursor_blinking)
		grapheme_cluster:           self.term.modes.get(.grapheme_cluster)
		mouse_event:                unsafe { MouseEventsC(u8(self.term.flags.mouse_event())) }
		mouse_format:               unsafe { MouseFormatC(u8(self.term.flags.mouse_format())) }
	}
}

pub fn (self &TerminalHandle) get_mode(mode_num u16, ansi bool, out_enabled &bool) bool {
	if isnil(out_enabled) {
		return false
	}
	mode := terminal.mode_from_int(mode_num, ansi) or { return false }
	unsafe {
		*out_enabled = self.term.modes.get(mode)
	}
	return true
}

pub fn (self &TerminalHandle) scrollback_rows() uint {
	total := self.term.screens.active.pages.total_rows
	rows := uint(self.term.rows)
	return if total > rows { total - rows } else { 0 }
}

pub fn (self &TerminalHandle) total_rows() uint {
	return self.term.screens.active.pages.total_rows
}

pub fn (mut self TerminalHandle) scroll_viewport(delta int) Result {
	self.term.scroll_viewport(terminal.ScrollViewport.from_delta(delta)) or {
		return .invalid_value
	}
	return .success
}

pub fn (mut self TerminalHandle) scroll_to_top() Result {
	self.term.scroll_viewport(terminal.scroll_viewport_top) or {
		return .invalid_value
	}
	return .success
}

pub fn (mut self TerminalHandle) scroll_to_bottom() Result {
	self.term.scroll_viewport(terminal.scroll_viewport_bottom) or {
		return .invalid_value
	}
	return .success
}

pub fn (self &TerminalHandle) sync_key_encoder(mut encoder KeyEncoder) {
	encoder.opts.cursor_key_application = self.term.modes.get(.cursor_keys)
	encoder.opts.keypad_key_application = self.term.modes.get(.keypad_keys)
	encoder.opts.ignore_keypad_with_numlock = self.term.modes.get(.ignore_keypad_with_numlock)
	encoder.opts.alt_esc_prefix = self.term.modes.get(.alt_esc_prefix)
	encoder.opts.modify_other_keys_state_2 = self.term.flags.modify_other_keys_2()
	encoder.opts.kitty_flags = self.term.screens.active.kitty_keyboard.current()
}

fn fill_cell_c(raw terminal.CellData, style terminal.CellStyle, selected bool, fg_default terminal.RGB, bg_default terminal.RGB, palette &[256]terminal.RGB) CellC {
	mut cell := CellC{
		codepoint:        raw.codepoint()
		wide:             u8(raw.wide)
		semantic_content: u8(raw.semantic_content)
	}
	mut flags := u16(0)
	if raw.has_grapheme() {
		flags |= cell_flag_has_grapheme
	}
	if raw.has_hyperlink {
		flags |= cell_flag_has_hyperlink
	}
	if raw.is_protected {
		flags |= cell_flag_protected
	}
	if selected {
		flags |= cell_flag_selected
	}

	if !style.default() {
		sf := style.flags
		if sf.bold() {
			flags |= cell_flag_bold
		}
		if sf.italic() {
			flags |= cell_flag_italic
		}
		if sf.faint() {
			flags |= cell_flag_faint
		}
		if sf.blink() {
			flags |= cell_flag_blink
		}
		if sf.inverse() {
			flags |= cell_flag_inverse
		}
		if sf.invisible() {
			flags |= cell_flag_invisible
		}
		if sf.strikethrough() {
			flags |= cell_flag_strikethrough
		}
		if sf.overline() {
			flags |= cell_flag_overline
		}
		cell.underline_style = u8(sf.underline())

		match style.fg_color {
			terminal.StyleColorNone {
				cell.fg_kind = .none
				cell.fg = RGB{ r: fg_default.r, g: fg_default.g, b: fg_default.b }
			}
			terminal.StyleColorPalette {
				cell.fg_kind = .palette
				cell.fg_palette = style.fg_color.index
				c := unsafe { palette[int(style.fg_color.index)] }
				cell.fg = RGB{ r: c.r, g: c.g, b: c.b }
			}
			terminal.StyleColorRgb {
				cell.fg_kind = .rgb
				cell.fg = RGB{
					r: style.fg_color.rgb.r
					g: style.fg_color.rgb.g
					b: style.fg_color.rgb.b
				}
			}
		}

		match style.underline_color {
			terminal.StyleColorNone {
				cell.underline_kind = .none
			}
			terminal.StyleColorPalette {
				cell.underline_kind = .palette
				cell.underline_palette = style.underline_color.index
				c := unsafe { palette[int(style.underline_color.index)] }
				cell.underline_rgb = RGB{ r: c.r, g: c.g, b: c.b }
			}
			terminal.StyleColorRgb {
				cell.underline_kind = .rgb
				cell.underline_rgb = RGB{
					r: style.underline_color.rgb.r
					g: style.underline_color.rgb.g
					b: style.underline_color.rgb.b
				}
			}
		}
	} else {
		cell.fg_kind = .none
		cell.fg = RGB{ r: fg_default.r, g: fg_default.g, b: fg_default.b }
		cell.underline_kind = .none
	}

	match raw.content_tag {
		.bg_color_palette {
			idx := raw.color_palette()
			cell.bg_kind = .palette
			cell.bg_palette = idx
			c := unsafe { palette[int(idx)] }
			cell.bg = RGB{ r: c.r, g: c.g, b: c.b }
		}
		.bg_color_rgb {
			cell.bg_kind = .rgb
			cell.bg = RGB{
				r: raw.color_rgb_r()
				g: raw.color_rgb_g()
				b: raw.color_rgb_b()
			}
		}
		else {
			match style.bg_color {
				terminal.StyleColorNone {
					cell.bg_kind = .none
					cell.bg = RGB{ r: bg_default.r, g: bg_default.g, b: bg_default.b }
				}
				terminal.StyleColorPalette {
					cell.bg_kind = .palette
					cell.bg_palette = style.bg_color.index
					c := unsafe { palette[int(style.bg_color.index)] }
					cell.bg = RGB{ r: c.r, g: c.g, b: c.b }
				}
				terminal.StyleColorRgb {
					cell.bg_kind = .rgb
					cell.bg = RGB{
						r: style.bg_color.rgb.r
						g: style.bg_color.rgb.g
						b: style.bg_color.rgb.b
					}
				}
			}
		}
	}

	cell.style_flags = flags
	return cell
}

pub fn (self &TerminalHandle) scrollback_line(row_index uint, out_cells &CellC, max_cells uint, out_len &uint) Result {
	s := self.term.screens.active
	if row_index >= s.pages.total_rows {
		return .invalid_value
	}
	pin := s.pages.pin(terminal.Point.new(.screen, terminal.Coordinate{ x: 0, y: u32(row_index) })) or {
		return .invalid_value
	}
	p := &pin.node.data
	rac := pin.row_and_cell()
	page_cells := p.get_cells(rac.row)
	if !isnil(out_len) {
		unsafe {
			*out_len = uint(page_cells.len)
		}
	}
	if isnil(out_cells) || max_cells < uint(page_cells.len) {
		return .out_of_memory
	}
	fg_def := self.term.colors.foreground.get() or { terminal.RGB{ r: 0xc5, g: 0xc8, b: 0xc6 } }
	bg_def := self.term.colors.background.get() or { terminal.RGB{ r: 0x1d, g: 0x1f, b: 0x21 } }
	styled := rac.row.header.styled
	for x, raw in page_cells {
		style := if styled && raw.style_id > 0 {
			p.styles.get(raw.style_id)
		} else {
			terminal.CellStyle{}
		}
		unsafe {
			out_cells[x] = fill_cell_c(raw, style, false, fg_def, bg_def, &self.term.colors.palette.current)
		}
	}
	return .success
}

pub fn (self &TerminalHandle) scrollback_text(row_index uint, out_buf &u8, out_buf_size uint, out_len &uint) Result {
	s := self.term.screens.active
	if row_index >= s.pages.total_rows {
		return .invalid_value
	}
	pin := s.pages.pin(terminal.Point.new(.screen, terminal.Coordinate{ x: 0, y: u32(row_index) })) or {
		return .invalid_value
	}
	p := &pin.node.data
	rac := pin.row_and_cell()
	page_cells := p.get_cells(rac.row)
	mut end_idx := page_cells.len
	for end_idx > 0 {
		if page_cells[end_idx - 1].has_text() {
			break
		}
		end_idx--
	}
	mut sb := strings.new_builder(end_idx + 16)
	for x in 0 .. end_idx {
		raw := page_cells[x]
		if raw.wide == .spacer_tail || raw.wide == .spacer_head {
			continue
		}
		cp := raw.codepoint()
		if cp == 0 {
			sb.write_u8(` `)
			continue
		}
		sb.write_rune(rune(cp))
		if raw.has_grapheme() {
			if cps := p.lookup_grapheme(&raw) {
				for gcp in cps {
					sb.write_rune(rune(gcp))
				}
			}
		}
	}
	text := unsafe { sb.str_and_free() }
	defer {
		unsafe { text.free() }
	}
	if !isnil(out_len) {
		unsafe {
			*out_len = uint(text.len)
		}
	}
	if isnil(out_buf) || out_buf_size < uint(text.len) {
		return .out_of_memory
	}
	if text.len > 0 {
		unsafe {
			vmemcpy(out_buf, text.str, text.len)
		}
	}
	return .success
}

// ============================================================
// RenderState handle
// ============================================================

@[heap]
pub struct RenderStateHandle {
pub mut:
	state     terminal.RenderState = terminal.RenderState.empty()
	allocator memalloc.Allocator
	allocated bool
	updating  bool
}

@[unsafe]
pub fn render_state_new_alloc(allocator ?&memalloc.Allocator) (Result, &RenderStateHandle) {
	selected := memalloc.default(allocator)
	raw := selected.alloc_bytes(sizeof(RenderStateHandle), object_alignment, 0)
	if isnil(raw) {
		return .out_of_memory, unsafe { nil }
	}
	mut handle := unsafe { &RenderStateHandle(raw) }
	unsafe {
		vmemset(raw, 0, int(sizeof(RenderStateHandle)))
	}
	memalloc.register_value_storage(raw, sizeof(RenderStateHandle))
	unsafe {
		*handle = RenderStateHandle{
			state:     terminal.RenderState.empty()
			allocator: selected
			allocated: true
		}
	}
	return .success, handle
}

pub fn render_state_free(mut handle RenderStateHandle) {
	allocator := handle.allocator
	allocated := handle.allocated
	ptr := voidptr(&handle)
	unsafe {
		for mut row in handle.state.row_data {
			for mut cell in row.cells {
				cell.grapheme.free()
			}
			row.cells.free()
			row.highlights.free()
			if !isnil(row.raw.header) {
				free(row.raw.header)
			}
		}
		handle.state.row_data.free()
	}
	handle.state.deinit()
	handle.allocated = false
	if allocated {
		memalloc.unregister_value_storage(ptr, sizeof(RenderStateHandle))
		allocator.free_bytes(ptr, sizeof(RenderStateHandle), object_alignment, 0)
	}
}

pub fn (mut self RenderStateHandle) update(mut term TerminalHandle) {
	self.state.update(mut term.term)
}

pub fn (self &RenderStateHandle) get_info() RenderInfoC {
	dirty := match self.state.dirty {
		.false_ { RenderDirtyC.none }
		.partial { RenderDirtyC.partial }
		.full { RenderDirtyC.full }
	}
	screen := if self.state.screen == .alternate {
		ScreenKeyC.alternate
	} else {
		ScreenKeyC.primary
	}
	mut cx := self.state.cursor.active.x
	mut cy := u16(self.state.cursor.active.y)
	mut wide_tail := false
	mut in_vp := false
	if vp := self.state.cursor.viewport {
		cx = vp.x
		cy = vp.y
		wide_tail = vp.wide_tail
		in_vp = true
	}
	has_cursor_rgb := self.state.colors.cursor != none
	cursor_rgb := if c := self.state.colors.cursor {
		RGB{ r: c.r, g: c.g, b: c.b }
	} else {
		RGB{}
	}
	return RenderInfoC{
		cols:           self.state.cols
		rows:           self.state.rows
		dirty:          dirty
		dirty_row_min:  self.state.dirty_row_min
		dirty_row_max:  self.state.dirty_row_max
		screen:         screen
		cursor:         TerminalCursorC{
			x:              cx
			y:              cy
			style:          unsafe { CursorStyleC(u8(self.state.cursor.visual_style)) }
			visible:        self.state.cursor.visible
			blinking:       self.state.cursor.blinking
			wide_tail:      wide_tail
			password_input: self.state.cursor.password_input
			in_viewport:    in_vp
		}
		fg_rgb:         RGB{
			r: self.state.colors.foreground.r
			g: self.state.colors.foreground.g
			b: self.state.colors.foreground.b
		}
		has_dirty_rows: self.state.has_dirty_rows
		bg_rgb:         RGB{
			r: self.state.colors.background.r
			g: self.state.colors.background.g
			b: self.state.colors.background.b
		}
		has_cursor_rgb: has_cursor_rgb
		cursor_rgb:     cursor_rgb
	}
}

pub fn (self &RenderStateHandle) get_dirty_rows(out_flags &bool, len uint) Result {
	if isnil(out_flags) {
		return .invalid_value
	}
	rows := uint(self.state.row_data.len)
	if len < rows {
		return .out_of_memory
	}
	for y in 0 .. int(rows) {
		unsafe {
			out_flags[y] = self.state.row_data[y].dirty
		}
	}
	return .success
}

pub fn (mut self RenderStateHandle) clear_dirty() {
	self.state.dirty = .false_
	self.state.has_dirty_rows = false
	self.state.dirty_row_min = 0
	self.state.dirty_row_max = 0
	for mut row in self.state.row_data {
		row.dirty = false
	}
}

pub fn (self &RenderStateHandle) next_dirty_row(cursor &uint, out_y &u16, out_info &RenderRowInfoC) bool {
	if isnil(cursor) {
		return false
	}
	rows := uint(self.state.row_data.len)
	mut idx := unsafe { *cursor }
	for idx < rows {
		if self.state.row_data[int(idx)].dirty {
			unsafe {
				*cursor = idx + 1
				if !isnil(out_y) {
					*out_y = u16(idx)
				}
			}
			if !isnil(out_info) {
				if self.get_row(u16(idx), out_info) != .success {
					return false
				}
			}
			return true
		}
		idx++
	}
	unsafe {
		*cursor = rows
	}
	return false
}

pub fn (self &RenderStateHandle) get_row(y u16, out &RenderRowInfoC) Result {
	if isnil(out) || int(y) >= self.state.row_data.len {
		return .invalid_value
	}
	row := &self.state.row_data[int(y)]
	mut sel_start := u16(0)
	mut sel_end := u16(0)
	mut has_sel := false
	if sel := row.selection {
		sel_start = sel[0]
		sel_end = sel[1]
		has_sel = true
	}
	wrap := if !isnil(row.raw.header) { row.raw.header.wrap } else { false }
	wrap_cont := if !isnil(row.raw.header) { row.raw.header.wrap_continuation } else { false }
	sem := if !isnil(row.raw.header) { u8(row.raw.header.semantic_prompt) } else { u8(0) }
	unsafe {
		*out = RenderRowInfoC{
			cell_count:        u16(row.cells.len)
			selection_start:   sel_start
			selection_end:     sel_end
			dirty:             row.dirty
			wrap:              wrap
			wrap_continuation: wrap_cont
			has_selection:     has_sel
			semantic_prompt:   sem
		}
	}
	return .success
}

pub fn (self &RenderStateHandle) get_row_cells(y u16, out_cells &CellC, max_cells uint, out_count &uint) Result {
	if int(y) >= self.state.row_data.len {
		return .invalid_value
	}
	row := &self.state.row_data[int(y)]
	if !isnil(out_count) {
		unsafe {
			*out_count = uint(row.cells.len)
		}
	}
	if isnil(out_cells) || max_cells < uint(row.cells.len) {
		return .out_of_memory
	}
	mut sel_start := u16(0)
	mut sel_end := u16(0)
	mut has_sel := false
	if sel := row.selection {
		sel_start = sel[0]
		sel_end = sel[1]
		has_sel = true
	}
	for x, rcell in row.cells {
		selected := has_sel && u16(x) >= sel_start && u16(x) <= sel_end
		unsafe {
			out_cells[x] = fill_cell_c(rcell.raw, rcell.style, selected, self.state.colors.foreground,
				self.state.colors.background, &self.state.colors.palette)
		}
	}
	return .success
}

pub fn (self &RenderStateHandle) get_cell_grapheme(x u16, y u16, out_cps &u32, max_cps uint, out_count &uint) Result {
	if int(y) >= self.state.row_data.len {
		return .invalid_value
	}
	row := &self.state.row_data[int(y)]
	if int(x) >= row.cells.len {
		return .invalid_value
	}
	cell := &row.cells[int(x)]
	total := if cell.raw.codepoint() == 0 {
		uint(0)
	} else {
		uint(1 + cell.grapheme.len)
	}
	if !isnil(out_count) {
		unsafe {
			*out_count = total
		}
	}
	if total == 0 {
		return .success
	}
	if isnil(out_cps) || max_cps < total {
		return .out_of_memory
	}
	unsafe {
		out_cps[0] = cell.raw.codepoint()
		for i, cp in cell.grapheme {
			out_cps[1 + i] = cp
		}
	}
	return .success
}

pub fn (self &RenderStateHandle) get_palette(out_256 &RGB) Result {
	if isnil(out_256) {
		return .invalid_value
	}
	for i in 0 .. 256 {
		c := self.state.colors.palette[i]
		unsafe {
			out_256[i] = RGB{ r: c.r, g: c.g, b: c.b }
		}
	}
	return .success
}

// ============================================================
// Formatter handle
// ============================================================

@[heap]
pub struct FormatterHandle {
pub mut:
	term      &TerminalHandle = unsafe { nil }
	opts      FormatterOptionsC
	allocator memalloc.Allocator
	allocated bool
}

@[unsafe]
pub fn formatter_new_alloc(allocator ?&memalloc.Allocator, term &TerminalHandle, opts ?&FormatterOptionsC) (Result, &FormatterHandle) {
	if isnil(term) {
		return .invalid_value, unsafe { nil }
	}
	selected := memalloc.default(allocator)
	raw := selected.alloc_bytes(sizeof(FormatterHandle), object_alignment, 0)
	if isnil(raw) {
		return .out_of_memory, unsafe { nil }
	}
	mut f_opts := FormatterOptionsC{
		format:       .plain
		trim:         true
		emit_palette: true
		emit_cursor:  true
		emit_style:   true
	}
	if o := opts {
		f_opts = *o
	}
	mut handle := unsafe { &FormatterHandle(raw) }
	unsafe {
		vmemset(raw, 0, int(sizeof(FormatterHandle)))
	}
	memalloc.register_value_storage(raw, sizeof(FormatterHandle))
	unsafe {
		*handle = FormatterHandle{
			term:      term
			opts:      f_opts
			allocator: selected
			allocated: true
		}
	}
	return .success, handle
}

pub fn formatter_free(mut handle FormatterHandle) {
	allocator := handle.allocator
	allocated := handle.allocated
	ptr := voidptr(&handle)
	handle.term = unsafe { nil }
	handle.allocated = false
	if allocated {
		memalloc.unregister_value_storage(ptr, sizeof(FormatterHandle))
		allocator.free_bytes(ptr, sizeof(FormatterHandle), object_alignment, 0)
	}
}

fn (self &FormatterHandle) render_string() string {
	emit := match self.opts.format {
		.plain { terminal.Format.plain }
		.vt { terminal.Format.vt }
		.html { terminal.Format.html }
	}
	mut fmt := terminal.TerminalFormatter.init(&self.term.term, terminal.FormatOptions{
		emit:   emit
		unwrap: self.opts.unwrap
		trim:   self.opts.trim
	})
	mut extra := terminal.TerminalExtra{}
	extra.set_palette(self.opts.emit_palette)
	extra.set_modes(self.opts.emit_modes)
	extra.set_scrolling_region(self.opts.emit_scrolling_region)
	extra.set_tabstops(self.opts.emit_tabstops)
	extra.set_pwd(self.opts.emit_pwd)
	extra.set_keyboard(self.opts.emit_keyboard)
	mut screen_extra := terminal.ScreenExtra{}
	screen_extra.set_cursor(self.opts.emit_cursor)
	screen_extra.set_style(self.opts.emit_style)
	screen_extra.set_hyperlink(self.opts.emit_hyperlink)
	extra.set_screen(screen_extra)
	fmt.extra = extra
	return fmt.format()
}

pub fn (self &FormatterHandle) format_buf(out_buf &u8, out_buf_size uint, out_len &uint) Result {
	if isnil(self.term) {
		return .invalid_value
	}
	text := self.render_string()
	defer {
		unsafe { text.free() }
	}
	if !isnil(out_len) {
		unsafe {
			*out_len = uint(text.len)
		}
	}
	if isnil(out_buf) || out_buf_size < uint(text.len) {
		return .out_of_memory
	}
	if text.len > 0 {
		unsafe {
			vmemcpy(out_buf, text.str, text.len)
		}
	}
	return .success
}

@[unsafe]
pub fn (self &FormatterHandle) format_alloc(allocator ?&memalloc.Allocator, out_buf &&u8, out_len &uint) Result {
	if isnil(self.term) || isnil(out_buf) || isnil(out_len) {
		return .invalid_value
	}
	text := self.render_string()
	defer {
		unsafe { text.free() }
	}
	selected := memalloc.default(allocator)
	raw := selected.alloc_bytes(uint(text.len) + 1, 0, 0)
	if isnil(raw) {
		return .out_of_memory
	}
	if text.len > 0 {
		unsafe {
			vmemcpy(raw, text.str, text.len)
		}
	}
	unsafe {
		(&u8(raw))[text.len] = 0
		*out_buf = &u8(raw)
		*out_len = uint(text.len)
	}
	return .success
}

@[unsafe]
pub fn string_free(allocator ?&memalloc.Allocator, ptr &u8, len uint) {
	if isnil(ptr) {
		return
	}
	selected := memalloc.default(allocator)
	selected.free_bytes(voidptr(ptr), len + 1, 0, 0)
}

// ============================================================
// Streaming binary snapshot export
// ============================================================

fn snap_push_u16_le(mut buf []u8, v u16) {
	buf << u8(v & 0xff)
	buf << u8((v >> 8) & 0xff)
}

fn snap_push_u32_le(mut buf []u8, v u32) {
	buf << u8(v & 0xff)
	buf << u8((v >> 8) & 0xff)
	buf << u8((v >> 16) & 0xff)
	buf << u8((v >> 24) & 0xff)
}

fn snap_push_u64_le(mut buf []u8, v u64) {
	snap_push_u32_le(mut buf, u32(v & 0xffff_ffff))
	snap_push_u32_le(mut buf, u32(v >> 32))
}

fn snap_modes_mask(modes TerminalModesC) u32 {
	mut m := u32(0)
	if modes.cursor_keys { m |= u32(1) << 0 }
	if modes.keypad_keys { m |= u32(1) << 1 }
	if modes.ignore_keypad_with_numlock { m |= u32(1) << 2 }
	if modes.alt_esc_prefix { m |= u32(1) << 3 }
	if modes.modify_other_keys_2 { m |= u32(1) << 4 }
	if modes.bracketed_paste { m |= u32(1) << 5 }
	if modes.alt_screen { m |= u32(1) << 6 }
	if modes.focus_event { m |= u32(1) << 7 }
	if modes.synchronized_output { m |= u32(1) << 8 }
	if modes.wraparound { m |= u32(1) << 9 }
	if modes.origin { m |= u32(1) << 10 }
	if modes.insert_mode { m |= u32(1) << 11 }
	if modes.reverse_colors { m |= u32(1) << 12 }
	if modes.cursor_visible { m |= u32(1) << 13 }
	if modes.cursor_blinking { m |= u32(1) << 14 }
	if modes.grapheme_cluster { m |= u32(1) << 15 }
	return m
}

fn snap_fnv1a_update(hash u32, data []u8) u32 {
	mut h := hash
	for b in data {
		h ^= u32(b)
		h *= u32(0x01000193)
	}
	return h
}

fn snap_emit_raw(write_fn SnapshotWriteFn, ctx voidptr, data []u8, mut fnv1a &u32, hash_it bool) bool {
	if data.len == 0 {
		return true
	}
	if hash_it {
		unsafe {
			*fnv1a = snap_fnv1a_update(*fnv1a, data)
		}
	}
	return write_fn(ctx, unsafe { &u8(&data[0]) }, uint(data.len))
}

fn snap_emit_chunk(write_fn SnapshotWriteFn, ctx voidptr, kind u8, payload []u8, mut hdr_buf []u8, mut fnv1a &u32, hash_it bool) bool {
	hdr_buf.clear()
	hdr_buf << kind
	snap_push_u32_le(mut hdr_buf, u32(payload.len))
	if !snap_emit_raw(write_fn, ctx, hdr_buf, mut fnv1a, hash_it) {
		return false
	}
	return snap_emit_raw(write_fn, ctx, payload, mut fnv1a, hash_it)
}

pub fn (self &TerminalHandle) snapshot_stream(opts ?&SnapshotOptionsC, write_fn SnapshotWriteFn, ctx voidptr) Result {
	if isnil(voidptr(write_fn)) {
		return .invalid_value
	}
	mut flags := u32(0)
	mut max_sb := u32(0)
	if o := opts {
		if o.size != 0 && o.size != sizeof(SnapshotOptionsC) {
			return .invalid_value
		}
		flags = o.flags
		max_sb = o.max_scrollback_rows
	}

	mut fnv1a := u32(0x811c9dc5)
	mut scratch := []u8{cap: 4096}
	mut hdr_buf := []u8{cap: 8}
	defer {
		unsafe {
			scratch.free()
			hdr_buf.free()
		}
	}

	// 1. Stream file header (12 bytes)
	snap_push_u32_le(mut scratch, snapshot_magic)
	snap_push_u16_le(mut scratch, snapshot_format_version)
	snap_push_u16_le(mut scratch, 0)
	snap_push_u32_le(mut scratch, vt_abi_version)
	if !snap_emit_raw(write_fn, ctx, scratch, mut &fnv1a, true) {
		return .out_of_memory
	}

	// 2. HEADER chunk
	scratch.clear()
	cursor := self.get_cursor()
	modes := self.get_modes()
	sb_rows := self.scrollback_rows()
	snap_push_u16_le(mut scratch, self.term.cols)
	snap_push_u16_le(mut scratch, self.term.rows)
	scratch << u8(self.active_screen())
	scratch << if cursor.visible { u8(1) } else { u8(0) }
	scratch << u8(cursor.style)
	scratch << u8(0)
	snap_push_u16_le(mut scratch, cursor.x)
	snap_push_u16_le(mut scratch, cursor.y)
	snap_push_u32_le(mut scratch, snap_modes_mask(modes))
	snap_push_u64_le(mut scratch, u64(sb_rows))
	snap_push_u32_le(mut scratch, u32(self.title_len))
	snap_push_u32_le(mut scratch, u32(self.cwd_len))
	for i in 0 .. int(self.title_len) {
		scratch << unsafe { self.title_ptr[i] }
	}
	for i in 0 .. int(self.cwd_len) {
		scratch << unsafe { self.cwd_ptr[i] }
	}
	if !snap_emit_chunk(write_fn, ctx, snapshot_chunk_header, scratch, mut hdr_buf, mut &fnv1a, true) {
		return .out_of_memory
	}

	// 3. Optional PALETTE chunk
	if (flags & snapshot_flag_include_palette) != 0 {
		scratch.clear()
		for i in 0 .. 256 {
			c := self.term.colors.palette.current[i]
			scratch << c.r
			scratch << c.g
			scratch << c.b
		}
		if !snap_emit_chunk(write_fn, ctx, snapshot_chunk_palette, scratch, mut hdr_buf, mut &fnv1a, true) {
			return .out_of_memory
		}
	}

	// 4. Stream scrollback (optional) + viewport ROW chunks
	fg_def := self.term.colors.foreground.get() or { terminal.RGB{ r: 0xc5, g: 0xc8, b: 0xc6 } }
	bg_def := self.term.colors.background.get() or { terminal.RGB{ r: 0x1d, g: 0x1f, b: 0x21 } }
	s := self.term.screens.active
	mut emitted_rows := u64(0)

	if (flags & snapshot_flag_include_scrollback) != 0 && sb_rows > 0 {
		sb_start := if max_sb > 0 && sb_rows > uint(max_sb) {
			sb_rows - uint(max_sb)
		} else {
			uint(0)
		}
		for r in sb_start .. sb_rows {
			pin := s.pages.pin(terminal.Point.new(.screen, terminal.Coordinate{
				x: 0
				y: u32(r)
			})) or { return .invalid_value }
			p := &pin.node.data
			rac := pin.row_and_cell()
			page_cells := p.get_cells(rac.row)
			scratch.clear()
			scratch << snapshot_row_scrollback
			mut row_flags := u8(0)
			if rac.row.header.wrap {
				row_flags |= 1 << 0
			}
			if rac.row.header.wrap_continuation {
				row_flags |= 1 << 1
			}
			scratch << row_flags
			snap_push_u16_le(mut scratch, 0)
			snap_push_u32_le(mut scratch, u32(r))
			snap_push_u32_le(mut scratch, u32(page_cells.len))
			styled := rac.row.header.styled
			for raw in page_cells {
				style := if styled && raw.style_id > 0 {
					p.styles.get(raw.style_id)
				} else {
					terminal.CellStyle{}
				}
				c := fill_cell_c(raw, style, false, fg_def, bg_def, &self.term.colors.palette.current)
				snap_push_u32_le(mut scratch, c.codepoint)
				scratch << c.fg.r
				scratch << c.fg.g
				scratch << c.fg.b
				scratch << u8(c.fg_kind)
				scratch << c.bg.r
				scratch << c.bg.g
				scratch << c.bg.b
				scratch << u8(c.bg_kind)
				scratch << c.underline_rgb.r
				scratch << c.underline_rgb.g
				scratch << c.underline_rgb.b
				scratch << u8(c.underline_kind)
				scratch << c.fg_palette
				scratch << c.bg_palette
				scratch << c.underline_palette
				scratch << c.wide
				scratch << c.underline_style
				scratch << c.semantic_content
				snap_push_u16_le(mut scratch, c.style_flags)
			}
			if !snap_emit_chunk(write_fn, ctx, snapshot_chunk_row, scratch, mut hdr_buf, mut &fnv1a, true) {
				return .out_of_memory
			}
			emitted_rows++
		}
	}

	vp_rows := uint(self.term.rows)
	for r in 0 .. vp_rows {
		pin := s.pages.pin(terminal.Point.new(.active, terminal.Coordinate{
			x: 0
			y: u32(r)
		})) or { return .invalid_value }
		p := &pin.node.data
		rac := pin.row_and_cell()
		page_cells := p.get_cells(rac.row)
		scratch.clear()
		scratch << snapshot_row_viewport
		mut row_flags := u8(0)
		if rac.row.header.wrap {
			row_flags |= 1 << 0
		}
		if rac.row.header.wrap_continuation {
			row_flags |= 1 << 1
		}
		scratch << row_flags
		snap_push_u16_le(mut scratch, 0)
		snap_push_u32_le(mut scratch, u32(r))
		snap_push_u32_le(mut scratch, u32(page_cells.len))
		styled := rac.row.header.styled
		for raw in page_cells {
			style := if styled && raw.style_id > 0 {
				p.styles.get(raw.style_id)
			} else {
				terminal.CellStyle{}
			}
			c := fill_cell_c(raw, style, false, fg_def, bg_def, &self.term.colors.palette.current)
			snap_push_u32_le(mut scratch, c.codepoint)
			scratch << c.fg.r
			scratch << c.fg.g
			scratch << c.fg.b
			scratch << u8(c.fg_kind)
			scratch << c.bg.r
			scratch << c.bg.g
			scratch << c.bg.b
			scratch << u8(c.bg_kind)
			scratch << c.underline_rgb.r
			scratch << c.underline_rgb.g
			scratch << c.underline_rgb.b
			scratch << u8(c.underline_kind)
			scratch << c.fg_palette
			scratch << c.bg_palette
			scratch << c.underline_palette
			scratch << c.wide
			scratch << c.underline_style
			scratch << c.semantic_content
			snap_push_u16_le(mut scratch, c.style_flags)
		}
		if !snap_emit_chunk(write_fn, ctx, snapshot_chunk_row, scratch, mut hdr_buf, mut &fnv1a, true) {
			return .out_of_memory
		}
		emitted_rows++
	}

	// 5. END chunk (hash covers everything before END)
	scratch.clear()
	snap_push_u64_le(mut scratch, emitted_rows)
	snap_push_u32_le(mut scratch, fnv1a)
	if !snap_emit_chunk(write_fn, ctx, snapshot_chunk_end, scratch, mut hdr_buf, mut &fnv1a, false) {
		return .out_of_memory
	}
	return .success
}

struct SnapshotAllocSink {
mut:
	buf []u8
}

fn snapshot_alloc_sink_write(ctx voidptr, data &u8, len uint) bool {
	if isnil(ctx) || (len > 0 && isnil(data)) {
		return false
	}
	mut sink := unsafe { &SnapshotAllocSink(ctx) }
	for i in 0 .. int(len) {
		sink.buf << unsafe { data[i] }
	}
	return true
}

@[unsafe]
pub fn (self &TerminalHandle) snapshot_alloc(opts ?&SnapshotOptionsC, allocator ?&memalloc.Allocator, out_buf &&u8, out_len &uint) Result {
	if isnil(out_buf) || isnil(out_len) {
		return .invalid_value
	}
	mut sink := SnapshotAllocSink{
		buf: []u8{cap: 4096}
	}
	defer {
		unsafe { sink.buf.free() }
	}
	status := self.snapshot_stream(opts, snapshot_alloc_sink_write, voidptr(&sink))
	if status != .success {
		return status
	}
	selected := memalloc.default(allocator)
	n := uint(sink.buf.len)
	alloc_size := if n == 0 { uint(1) } else { n }
	raw := selected.alloc_bytes(alloc_size, 0, 0)
	if isnil(raw) {
		return .out_of_memory
	}
	if n > 0 {
		unsafe {
			vmemcpy(raw, &sink.buf[0], int(n))
		}
	}
	unsafe {
		*out_buf = &u8(raw)
		*out_len = n
	}
	return .success
}

@[unsafe]
pub fn snapshot_free(allocator ?&memalloc.Allocator, ptr &u8, len uint) {
	if isnil(ptr) {
		return
	}
	selected := memalloc.default(allocator)
	free_size := if len == 0 { uint(1) } else { len }
	selected.free_bytes(voidptr(ptr), free_size, 0, 0)
}
