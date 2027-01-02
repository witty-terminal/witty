module terminal_c

import memalloc
import terminal

// Tier 3 C11 ABI runtime implementations for include/witty/vt/{search,selection,
// grid_ref,kitty_graphics,render}.h. Uses explicit memalloc.Allocator storage
// throughout so every export remains safe under wasm32_emscripten -gc none.

// ============================================================
// Search (include/witty/vt/search.h)
// ============================================================

pub struct SearchOptionsC {
pub:
	size           uint
	case_sensitive bool
	use_regex      bool
	wrap           bool
	reserved       [5]u8
}

pub struct SearchMatchC {
pub mut:
	size      uint
	row       u32
	start_col u16
	end_col   u16
	valid     bool
	reserved  [7]u8
}

@[heap]
pub struct SearchHandle {
pub mut:
	term        &TerminalHandle = unsafe { nil }
	allocator   memalloc.Allocator
	allocated   bool
	matches     &SearchMatchC = unsafe { nil }
	match_count uint
	match_cap   uint
}

@[unsafe]
pub fn search_new_alloc(allocator ?&memalloc.Allocator, term &TerminalHandle) (Result, &SearchHandle) {
	if isnil(term) {
		return .invalid_value, unsafe { nil }
	}
	selected := memalloc.default(allocator)
	raw := selected.alloc_bytes(sizeof(SearchHandle), object_alignment, 0)
	if isnil(raw) {
		return .out_of_memory, unsafe { nil }
	}
	unsafe {
		vmemset(raw, 0, int(sizeof(SearchHandle)))
	}
	memalloc.register_value_storage(raw, sizeof(SearchHandle))
	mut handle := unsafe { &SearchHandle(raw) }
	unsafe {
		*handle = SearchHandle{
			term:      term
			allocator: selected
			allocated: true
		}
	}
	return .success, handle
}

pub fn search_free(mut handle SearchHandle) {
	alloc := handle.allocator
	allocated := handle.allocated
	ptr := voidptr(&handle)
	if !isnil(handle.matches) && handle.match_cap > 0 {
		alloc.free_bytes(voidptr(handle.matches), handle.match_cap * sizeof(SearchMatchC),
			object_alignment, 0)
	}
	handle.matches = unsafe { nil }
	handle.match_count = 0
	handle.match_cap = 0
	handle.term = unsafe { nil }
	handle.allocated = false
	if allocated {
		memalloc.unregister_value_storage(ptr, sizeof(SearchHandle))
		alloc.free_bytes(ptr, sizeof(SearchHandle), object_alignment, 0)
	}
}

fn (mut self SearchHandle) push_match(row u32, start_col u16, end_col u16) bool {
	if self.match_count >= self.match_cap {
		new_cap := if self.match_cap == 0 { uint(16) } else { self.match_cap * 2 }
		new_bytes := new_cap * sizeof(SearchMatchC)
		raw := self.allocator.alloc_bytes(new_bytes, object_alignment, 0)
		if isnil(raw) {
			return false
		}
		if !isnil(self.matches) && self.match_count > 0 {
			unsafe {
				vmemcpy(raw, voidptr(self.matches), int(self.match_count * sizeof(SearchMatchC)))
			}
		}
		if !isnil(self.matches) && self.match_cap > 0 {
			self.allocator.free_bytes(voidptr(self.matches), self.match_cap * sizeof(SearchMatchC),
				object_alignment, 0)
		}
		self.matches = unsafe { &SearchMatchC(raw) }
		self.match_cap = new_cap
	}
	unsafe {
		self.matches[self.match_count] = SearchMatchC{
			size:      sizeof(SearchMatchC)
			row:       row
			start_col: start_col
			end_col:   end_col
			valid:     true
		}
	}
	self.match_count++
	return true
}

@[inline]
fn fold_ascii_cp(cp u32) u32 {
	if cp >= u32(`A`) && cp <= u32(`Z`) {
		return cp + 32
	}
	return cp
}

// Decodes one UTF-8 scalar from data[idx..len], returning (codepoint, next_idx).
fn decode_utf8_at(data &u8, len uint, idx uint) (u32, uint) {
	b0 := unsafe { data[idx] }
	if b0 < 0x80 {
		return u32(b0), idx + 1
	}
	if b0 & 0xe0 == 0xc0 && idx + 1 < len {
		b1 := unsafe { data[idx + 1] }
		if b1 & 0xc0 == 0x80 {
			return (u32(b0 & 0x1f) << 6) | u32(b1 & 0x3f), idx + 2
		}
	} else if b0 & 0xf0 == 0xe0 && idx + 2 < len {
		b1 := unsafe { data[idx + 1] }
		b2 := unsafe { data[idx + 2] }
		if b1 & 0xc0 == 0x80 && b2 & 0xc0 == 0x80 {
			return (u32(b0 & 0x0f) << 12) | (u32(b1 & 0x3f) << 6) | u32(b2 & 0x3f), idx + 3
		}
	} else if b0 & 0xf8 == 0xf0 && idx + 3 < len {
		b1 := unsafe { data[idx + 1] }
		b2 := unsafe { data[idx + 2] }
		b3 := unsafe { data[idx + 3] }
		if b1 & 0xc0 == 0x80 && b2 & 0xc0 == 0x80 && b3 & 0xc0 == 0x80 {
			return (u32(b0 & 0x07) << 18) | (u32(b1 & 0x3f) << 12) | (u32(b2 & 0x3f) << 6) | u32(b3 & 0x3f), idx + 4
		}
	}
	return 0xfffd, idx + 1
}

// set_query scans all written rows in .screen coordinate space using literal
// matching. Regex mode is not linked in no_oniguruma libwitty-vt builds and
// returns invalid_value. Match columns are half-open [start_col, end_col).
pub fn (mut self SearchHandle) set_query(needle &u8, needle_len uint, opts ?&SearchOptionsC) Result {
	if isnil(self.term) {
		return .invalid_value
	}
	self.match_count = 0
	mut case_sensitive := true
	if o := opts {
		if o.size != 0 && o.size < sizeof(SearchOptionsC) {
			return .invalid_value
		}
		if o.use_regex {
			return .invalid_value
		}
		case_sensitive = o.case_sensitive
	}
	if needle_len == 0 {
		return .success
	}
	if isnil(needle) {
		return .invalid_value
	}

	needle_bytes := needle_len * sizeof(u32)
	needle_raw := self.allocator.alloc_bytes(needle_bytes, 2, 0)
	if isnil(needle_raw) {
		return .out_of_memory
	}
	defer {
		self.allocator.free_bytes(needle_raw, needle_bytes, 2, 0)
	}
	needle_cps := unsafe { &u32(needle_raw) }
	mut n_len := uint(0)
	mut byte_idx := uint(0)
	for byte_idx < needle_len {
		cp, next_idx := decode_utf8_at(needle, needle_len, byte_idx)
		unsafe {
			needle_cps[n_len] = if case_sensitive { cp } else { fold_ascii_cp(cp) }
		}
		n_len++
		byte_idx = next_idx
	}
	if n_len == 0 {
		return .success
	}

	s := self.term.term.screens.active
	cols := uint(s.pages.cols)
	if cols == 0 {
		return .success
	}
	row_cp_raw := self.allocator.alloc_bytes(cols * sizeof(u32), 2, 0)
	if isnil(row_cp_raw) {
		return .out_of_memory
	}
	defer {
		self.allocator.free_bytes(row_cp_raw, cols * sizeof(u32), 2, 0)
	}
	row_col_raw := self.allocator.alloc_bytes(cols * sizeof(u16), 1, 0)
	if isnil(row_col_raw) {
		return .out_of_memory
	}
	defer {
		self.allocator.free_bytes(row_col_raw, cols * sizeof(u16), 1, 0)
	}
	row_end_raw := self.allocator.alloc_bytes(cols * sizeof(u16), 1, 0)
	if isnil(row_end_raw) {
		return .out_of_memory
	}
	defer {
		self.allocator.free_bytes(row_end_raw, cols * sizeof(u16), 1, 0)
	}
	row_cps := unsafe { &u32(row_cp_raw) }
	row_cols := unsafe { &u16(row_col_raw) }
	row_ends := unsafe { &u16(row_end_raw) }

	mut row_idx := u32(0)
	mut row_it := s.pages.row_iterator(.right_down, terminal.Point.new(.screen, terminal.Coordinate{}),
		none)
	for {
		row_pin := row_it.next() or { break }
		rac := row_pin.row_and_cell()
		row_cells := rac.row.cells
		mut len := uint(0)
		mut col := u16(0)
		for int(col) < int(cols) && int(col) < int(row_pin.node.data.size.cols) {
			cell := unsafe { row_cells[int(col)] }
			if cell.wide == .spacer_tail {
				col++
				continue
			}
			raw_cp := cell.codepoint()
			cp := if raw_cp == 0 { u32(` `) } else { raw_cp }
			step := if cell.wide == .wide { u16(2) } else { u16(1) }
			unsafe {
				row_cps[len] = if case_sensitive { cp } else { fold_ascii_cp(cp) }
				row_cols[len] = col
				row_ends[len] = col + step
			}
			len++
			col++
		}
		if len >= n_len {
			limit := len - n_len + 1
			for start in 0 .. limit {
				mut matched := true
				for k in 0 .. n_len {
					if unsafe { row_cps[start + k] != needle_cps[k] } {
						matched = false
						break
					}
				}
				if matched {
					sc := unsafe { row_cols[start] }
					ec := unsafe { row_ends[start + n_len - 1] }
					if !self.push_match(row_idx, sc, ec) {
						return .out_of_memory
					}
				}
			}
		}
		row_idx++
	}
	return .success
}

pub fn (self &SearchHandle) match_count() uint {
	return self.match_count
}

pub fn (self &SearchHandle) get_match(index uint, out &SearchMatchC) bool {
	if isnil(out) || index >= self.match_count || isnil(self.matches) {
		return false
	}
	unsafe {
		if out.size != 0 && out.size < sizeof(SearchMatchC) {
			return false
		}
		*out = self.matches[index]
	}
	return true
}

// ============================================================
// Selection (include/witty/vt/selection.h)
// ============================================================

pub enum SelectionModeC as i32 {
	none_         = 0
	char_         = 1
	word          = 2
	line          = 3
	block         = 4
	prompt_output = 5
}

pub struct SelectionRangeC {
pub mut:
	size      uint
	start_row u32
	end_row   u32
	start_col u16
	end_col   u16
	mode      SelectionModeC
	active    bool
	reserved  [3]u8
}

pub fn (mut self TerminalHandle) selection_set(range &SelectionRangeC) Result {
	if isnil(range) {
		return .invalid_value
	}
	if range.size != 0 && range.size < sizeof(SelectionRangeC) {
		return .invalid_value
	}
	mut s := self.term.screens.active
	if !range.active || range.mode == .none_ {
		s.clear_selection()
		self.selection_mode = .none_
		return .success
	}
	start_pin := s.pages.pin(terminal.Point.new(.screen, terminal.Coordinate{
		x: range.start_col
		y: range.start_row
	})) or { return .invalid_value }
	end_pin := s.pages.pin(terminal.Point.new(.screen, terminal.Coordinate{
		x: range.end_col
		y: range.end_row
	})) or { return .invalid_value }
	sel := match range.mode {
		.none_ {
			s.clear_selection()
			self.selection_mode = .none_
			return .success
		}
		.char_ {
			terminal.Selection.init(start_pin, end_pin, false)
		}
		.block {
			terminal.Selection.init(start_pin, end_pin, true)
		}
		.word {
			// Default ASCII word boundaries when the C ABI caller selects a word without custom rules.
			boundaries := [u32(` `), u32(`\t`), u32(`,`), u32(`;`), u32(`:`), u32(`(`), u32(`)`),
				u32(`[`), u32(`]`), u32(`{`), u32(`}`), u32(`<`), u32(`>`), u32(`"`), u32(`'`),
				u32(`/`), u32(`\\`), u32(`|`)]
			s.select_word(start_pin, boundaries) or { terminal.Selection.init(start_pin, end_pin, false) }
		}
		.line {
			s.select_line(terminal.SelectLine{
				pin: start_pin
			}) or { terminal.Selection.init(start_pin, end_pin, false) }
		}
		.prompt_output {
			s.select_output(start_pin) or { return .invalid_value }
		}
	}
	s.select(sel) or { return .out_of_memory }
	self.selection_mode = range.mode
	return .success
}

pub fn (self &TerminalHandle) selection_get(out &SelectionRangeC) Result {
	if isnil(out) {
		return .invalid_value
	}
	if out.size != 0 && out.size < sizeof(SelectionRangeC) {
		return .invalid_value
	}
	s := self.term.screens.active
	sel := s.selection or {
		unsafe {
			*out = SelectionRangeC{
				size:   sizeof(SelectionRangeC)
				mode:   .none_
				active: false
			}
		}
		return .success
	}
	start_pt := s.pages.point_from_pin(.screen, sel.top_left(s)) or {
		unsafe {
			*out = SelectionRangeC{
				size:   sizeof(SelectionRangeC)
				mode:   .none_
				active: false
			}
		}
		return .success
	}
	end_pt := s.pages.point_from_pin(.screen, sel.bottom_right(s)) or {
		unsafe {
			*out = SelectionRangeC{
				size:   sizeof(SelectionRangeC)
				mode:   .none_
				active: false
			}
		}
		return .success
	}
	mode := if self.selection_mode != .none_ {
		self.selection_mode
	} else if sel.rectangle {
		SelectionModeC.block
	} else {
		SelectionModeC.char_
	}
	unsafe {
		*out = SelectionRangeC{
			size:      sizeof(SelectionRangeC)
			start_row: start_pt.coord().y
			end_row:   end_pt.coord().y
			start_col: start_pt.coord().x
			end_col:   end_pt.coord().x
			mode:      mode
			active:    true
		}
	}
	return .success
}

pub fn (mut self TerminalHandle) selection_clear() {
	self.term.screens.active.clear_selection()
	self.selection_mode = .none_
}

// ============================================================
// Tracked grid references (include/witty/vt/grid_ref.h)
// ============================================================

pub struct GridCoordC {
pub mut:
	size     uint
	row      u32
	col      u16
	valid    bool
	reserved u8
}

@[heap]
pub struct GridRefHandle {
pub mut:
	screen    &terminal.Screen = unsafe { nil }
	pin       &terminal.Pin    = unsafe { nil }
	allocator memalloc.Allocator
	allocated bool
}

@[unsafe]
pub fn grid_ref_track(mut term TerminalHandle, row u32, col u16) (Result, &GridRefHandle) {
	mut s := term.term.screens.active
	pin := s.pages.pin(terminal.Point.new(.screen, terminal.Coordinate{
		x: col
		y: row
	})) or { return .invalid_value, unsafe { nil } }
	tracked := s.pages.track_pin(pin) or { return .out_of_memory, unsafe { nil } }
	raw := term.allocator.alloc_bytes(sizeof(GridRefHandle), object_alignment, 0)
	if isnil(raw) {
		s.pages.untrack_pin(tracked)
		return .out_of_memory, unsafe { nil }
	}
	unsafe {
		vmemset(raw, 0, int(sizeof(GridRefHandle)))
	}
	memalloc.register_value_storage(raw, sizeof(GridRefHandle))
	mut handle := unsafe { &GridRefHandle(raw) }
	unsafe {
		*handle = GridRefHandle{
			screen:    s
			pin:       tracked
			allocator: term.allocator
			allocated: true
		}
	}
	return .success, handle
}

pub fn (self &GridRefHandle) resolve(out &GridCoordC) Result {
	if isnil(out) {
		return .invalid_value
	}
	if out.size != 0 && out.size < sizeof(GridCoordC) {
		return .invalid_value
	}
	if isnil(self.screen) || isnil(self.pin) || self.pin.garbage {
		unsafe {
			*out = GridCoordC{
				size:  sizeof(GridCoordC)
				valid: false
			}
		}
		return .success
	}
	pt := self.screen.pages.point_from_pin(.screen, *self.pin) or {
		unsafe {
			*out = GridCoordC{
				size:  sizeof(GridCoordC)
				valid: false
			}
		}
		return .success
	}
	unsafe {
		*out = GridCoordC{
			size:  sizeof(GridCoordC)
			row:   pt.coord().y
			col:   pt.coord().x
			valid: true
		}
	}
	return .success
}

pub fn grid_ref_untrack(mut handle GridRefHandle) {
	alloc := handle.allocator
	allocated := handle.allocated
	ptr := voidptr(&handle)
	if !isnil(handle.screen) && !isnil(handle.pin) {
		handle.screen.pages.untrack_pin(handle.pin)
	}
	handle.screen = unsafe { nil }
	handle.pin = unsafe { nil }
	handle.allocated = false
	if allocated {
		memalloc.unregister_value_storage(ptr, sizeof(GridRefHandle))
		alloc.free_bytes(ptr, sizeof(GridRefHandle), object_alignment, 0)
	}
}

// ============================================================
// Kitty graphics metadata (include/witty/vt/kitty_graphics.h)
// ============================================================

pub struct ImageInfoC {
pub mut:
	size           uint
	image_id       u32
	width          u32
	height         u32
	transmit_time  u64
	pixel_revision u64
	anonymous      bool
	reserved       [7]u8
}

pub struct ImagePlacementC {
pub mut:
	size          uint
	image_id      u32
	x             i32
	y             i32
	z             i32
	width         u32
	height        u32
	source_x      u32
	source_y      u32
	source_width  u32
	source_height u32
}

pub fn (self &TerminalHandle) kitty_image_count() uint {
	return uint(self.term.screens.active.kitty_images.images.len)
}

pub fn (self &TerminalHandle) kitty_image_get(image_id u32, out &ImageInfoC) Result {
	if isnil(out) {
		return .invalid_value
	}
	if out.size != 0 && out.size < sizeof(ImageInfoC) {
		return .invalid_value
	}
	img := self.term.screens.active.kitty_images.image_by_id(image_id) or { return .invalid_value }
	unsafe {
		*out = ImageInfoC{
			size:           sizeof(ImageInfoC)
			image_id:       img.id
			width:          img.width
			height:         img.height
			transmit_time:  img.transmit_time
			pixel_revision: img.pixel_revision
			anonymous:      img.implicit_id
		}
	}
	return .success
}

pub fn (self &TerminalHandle) kitty_next_placement(cursor &uint, out &ImagePlacementC) bool {
	if isnil(cursor) || isnil(out) {
		return false
	}
	unsafe {
		if out.size != 0 && out.size < sizeof(ImagePlacementC) {
			return false
		}
	}
	s := self.term.screens.active
	storage := &s.kitty_images
	mut idx := unsafe { *cursor }
	for idx < uint(storage.placements.len) {
		entry := storage.placements[int(idx)]
		idx++
		mut x := i32(0)
		mut y := i32(0)
		mut skip := false
		match entry.value.location {
			terminal.PlacementPin {
				if !isnil(entry.value.location.pin) && !entry.value.location.pin.garbage {
					if pt := s.pages.point_from_pin(.screen, *entry.value.location.pin) {
						x = i32(pt.coord().x)
						y = i32(pt.coord().y)
					} else {
						skip = true
					}
				} else {
					skip = true
				}
			}
			else {}
		}
		if skip {
			continue
		}
		mut w := entry.value.source_width
		mut h := entry.value.source_height
		mut sx := entry.value.source_x
		mut sy := entry.value.source_y
		mut sw := entry.value.source_width
		mut sh := entry.value.source_height
		if img := storage.image_by_id(entry.key.image_id) {
			src := entry.value.source_rect(img)
			sx = src.x
			sy = src.y
			sw = src.width
			sh = src.height
			cw, ch := entry.value.calculated_size(img, &self.term)
			w = cw
			h = ch
		}
		unsafe {
			*cursor = idx
			*out = ImagePlacementC{
				size:          sizeof(ImagePlacementC)
				image_id:      entry.key.image_id
				x:             x
				y:             y
				z:             entry.value.z
				width:         w
				height:        h
				source_x:      sx
				source_y:      sy
				source_width:  sw
				source_height: sh
			}
		}
		return true
	}
	unsafe {
		*cursor = idx
	}
	return false
}

// ============================================================
// RenderState lock-split update (include/witty/vt/render.h)
// ============================================================

pub fn (mut self RenderStateHandle) begin_update(mut term TerminalHandle) Result {
	if self.updating {
		return .invalid_value
	}
	self.state.update(mut term.term)
	self.updating = true
	return .success
}

pub fn (mut self RenderStateHandle) end_update() Result {
	if !self.updating {
		return .invalid_value
	}
	self.updating = false
	return .success
}

// Lightweight Kitty graphics APC handler for libwitty-vt. Handles uncompressed
// direct image metadata and placements without pulling wuffs or zstd into the
// minimal VT library (keeping native and wasm32 -gc none builds dependency-free).
fn apply_kitty_apc_light(mut owner TerminalHandle, cmd &terminal.Command) {
	mut s := owner.term.screens.active
	mut storage := &s.kitty_images
	mut assigned_id := u32(0)
	match cmd.control {
		terminal.ControlTransmit, terminal.TransmitAndDisplay {
			t := cmd.transmission() or { return }
			if t.medium != .direct || t.compression != .none_ {
				return
			}
			if t.format_ !in [.rgb, .rgba] {
				return
			}
			implicit := t.image_id == 0 && t.image_number == 0
			assigned_id = if t.image_id != 0 {
				t.image_id
			} else {
				id := storage.next_image_id
				storage.next_image_id--
				id
			}
			if existing := storage.images[assigned_id] {
				storage.total_bytes = if storage.total_bytes >= uint(existing.data.len) {
					storage.total_bytes - uint(existing.data.len)
				} else {
					0
				}
			}
			mut pixel_data := []u8{len: cmd.data.len}
			if cmd.data.len > 0 {
				unsafe {
					vmemcpy(pixel_data.data, cmd.data.data, cmd.data.len)
				}
			}
			storage.images[assigned_id] = terminal.Image{
				id:          assigned_id
				number:      t.image_number
				width:       t.width
				height:      t.height
				format:      t.format_
				compression: t.compression
				data:        pixel_data
				implicit_id: implicit
			}
			storage.total_bytes += uint(pixel_data.len)
			storage.dirty = true
		}
		else {}
	}
	if d := cmd.display() {
		img_id := if d.image_id != 0 {
			d.image_id
		} else {
			assigned_id
		}
		if img_id == 0 {
			return
		}
		if img_id !in storage.images {
			return
		}
		pin := s.pages.track_pin(s.cursor.page_pin) or { return }
		pid := if d.placement_id != 0 {
			terminal.PlacementId.init(.external, d.placement_id)
		} else {
			id := storage.next_internal_placement_id
			storage.next_internal_placement_id++
			terminal.PlacementId.init(.internal, id)
		}
		storage.placements << terminal.PlacementEntry{
			key:   terminal.PlacementKey{
				image_id:     img_id
				placement_id: pid
			}
			value: terminal.Placement{
				location:      terminal.PlacementPin{
					pin: pin
				}
				x_offset:      d.x_offset
				y_offset:      d.y_offset
				source_x:      d.x
				source_y:      d.y
				source_width:  d.width
				source_height: d.height
				columns:       d.columns
				rows:          d.rows
				z:             d.z
			}
		}
		storage.dirty = true
	}
}
