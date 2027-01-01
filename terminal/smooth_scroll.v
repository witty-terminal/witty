module terminal

import math
import osc

pub const max_smooth_scroll_regions = 64
pub const max_smooth_scroll_edge_rows = 64
pub const smooth_scroll_default_friction = f64(8.0)
pub const smooth_scroll_max_velocity_px_per_sec = f64(20_000.0)
pub const smooth_scroll_stop_velocity_px_per_sec = f64(8.0)

// SmoothScrollRowSnapshot holds a retained off-edge row for fractional clipping
// and restoration when scrolling back in the opposite direction.
pub struct SmoothScrollRowSnapshot {
mut:
	page Page
}

// SmoothScrollRegion tracks one OSC 2254 rectangular smooth-scroll region.
pub struct SmoothScrollRegion {
pub mut:
	id              u32
	x               u16
	y               u16
	width           u16
	height          u16
	offset_px       f64
	total_scroll_px i64
	pending_sync    bool
	retained_above  []SmoothScrollRowSnapshot
	retained_below  []SmoothScrollRowSnapshot
}

// SmoothScrollState stores both OSC 2254 regions and viewport fractional pixel
// scrollback state (plus optional kinetic momentum physics).
pub struct SmoothScrollState {
pub mut:
	enabled             bool = true
	momentum_enabled    bool = true
	friction            f64  = smooth_scroll_default_friction
	viewport_offset_px  f64
	velocity_px_per_sec f64
	cell_height_px      u32
	regions             []SmoothScrollRegion
	generation          u64
}

// clamp_smooth_scroll_region clamps an OSC 2254 region definition to screen bounds.
// Returns none when the screen has zero columns or rows.
pub fn clamp_smooth_scroll_region(x u16, y u16, width u16, height u16, cols u16, rows u16) ?(u16, u16, u16, u16) {
	if cols == 0 || rows == 0 {
		return none
	}
	cx := if x >= cols { cols - 1 } else { x }
	cy := if y >= rows { rows - 1 } else { y }
	max_w := cols - cx
	max_h := rows - cy
	cw := if width == 0 || width > max_w { max_w } else { width }
	ch := if height == 0 || height > max_h { max_h } else { height }
	if cw == 0 || ch == 0 {
		return none
	}
	return cx, cy, cw, ch
}

// clear removes all regions and resets fractional viewport scrollback and momentum.
pub fn (mut self SmoothScrollState) clear() {
	for mut region in self.regions { region.release_edges() }
	self.regions.clear()
	self.viewport_offset_px = 0.0
	self.velocity_px_per_sec = 0.0
	self.generation++
}

// reset_viewport_offset clears sub-row scrollback offset and fling velocity.
pub fn (mut self SmoothScrollState) reset_viewport_offset() {
	if self.viewport_offset_px != 0.0 || self.velocity_px_per_sec != 0.0 {
		self.viewport_offset_px = 0.0
		self.velocity_px_per_sec = 0.0
		self.generation++
	}
}

// reset_for_screen_switch clears screen-local regions and fractional viewport offset.
pub fn (mut self SmoothScrollState) reset_for_screen_switch() {
	for mut region in self.regions { region.release_edges() }
	self.regions.clear()
	self.viewport_offset_px = 0.0
	self.velocity_px_per_sec = 0.0
	self.generation++
}

// on_resize re-clamps active regions against the new grid dimensions and drops
// retained edge snapshots whose row width no longer matches.
pub fn (mut self SmoothScrollState) on_resize(cols u16, rows u16) {
	self.viewport_offset_px = 0.0
	self.velocity_px_per_sec = 0.0
	if cols == 0 || rows == 0 {
		for mut region in self.regions { region.release_edges() }
		self.regions.clear()
		self.generation++
		return
	}
	for i := 0; i < self.regions.len; i++ {
		mut r := &self.regions[i]
		cx, cy, cw, ch := clamp_smooth_scroll_region(r.x, r.y, r.width, r.height, cols, rows) or {
			continue
		}
		if cw != r.width || ch != r.height || cx != r.x || cy != r.y || (r.retained_above.len > 0 && r.retained_above.last().page.size.cols != cols) || (r.retained_below.len > 0 && r.retained_below.last().page.size.cols != cols) {
			r.release_edges()
			r.offset_px = 0.0
		}
		r.x = cx
		r.y = cy
		r.width = cw
		r.height = ch
	}
	self.generation++
}

// set_enabled enables or disables fractional smooth scrolling. Disabling clears
// any active sub-row offset and momentum so rendering snaps to integer rows.
pub fn (mut self SmoothScrollState) set_enabled(enabled bool) {
	self.enabled = enabled
	if !enabled {
		self.viewport_offset_px = 0.0
		self.velocity_px_per_sec = 0.0
		for mut r in self.regions {
			r.offset_px = 0.0
		}
		self.generation++
	}
}

// render_offset_px returns the fractional viewport Y pixel offset for rendering.
// Returns 0.0 when smooth scrolling is disabled.
pub fn (self &SmoothScrollState) render_offset_px() f32 {
	if !self.enabled {
		return 0.0
	}
	return f32(self.viewport_offset_px)
}

// region_index looks up a region by id.
pub fn (self &SmoothScrollState) region_index(id u32) ?int {
	for i, r in self.regions {
		if r.id == id {
			return i
		}
	}
	return none
}

// get_region returns a copy of the region with the given id, if present.
pub fn (self &SmoothScrollState) get_region(id u32) ?SmoothScrollRegion {
	idx := self.region_index(id)?
	return self.regions[idx]
}

// define_region creates or updates a clamped OSC 2254 smooth-scroll region.
// Returns false if the region cannot be defined (invalid id, zero grid, or at capacity).
pub fn (mut self SmoothScrollState) define_region(id u32, x u16, y u16, width u16, height u16, cols u16, rows u16) bool {
	if id == 0 {
		return false
	}
	cx, cy, cw, ch := clamp_smooth_scroll_region(x, y, width, height, cols, rows) or {
		return false
	}
	if idx := self.region_index(id) {
		mut r := &self.regions[idx]
		if r.x != cx || r.y != cy || r.width != cw || r.height != ch {
			r.release_edges()
			r.offset_px = 0.0
			r.total_scroll_px = 0
		}
		r.x = cx
		r.y = cy
		r.width = cw
		r.height = ch
		self.generation++
		return true
	}
	if self.regions.len >= max_smooth_scroll_regions {
		return false
	}
	self.regions << SmoothScrollRegion{
		id:     id
		x:      cx
		y:      cy
		width:  cw
		height: ch
	}
	self.generation++
	return true
}

// remove_region removes the region with id, or clears all regions when id == 0.
pub fn (mut self SmoothScrollState) remove_region(id u32) bool {
	if id == 0 {
		if self.regions.len == 0 {
			return false
		}
		for mut region in self.regions { region.release_edges() }
		self.regions.clear()
		self.generation++
		return true
	}
	idx := self.region_index(id) or { return false }
	self.regions[idx].release_edges()
	self.regions.delete(idx)
	self.generation++
	return true
}

fn (mut r SmoothScrollRegion) release_edges() {
	for mut row in r.retained_above { row.page.deinit() }
	for mut row in r.retained_below { row.page.deinit() }
	r.retained_above.clear()
	r.retained_below.clear()
}

fn retain_edge(mut stack []SmoothScrollRowSnapshot, row SmoothScrollRowSnapshot) {
	if stack.len >= max_smooth_scroll_edge_rows {
		stack[0].page.deinit()
		stack.delete(0)
	}
	stack << row
}

// apply_region_delta accumulates a signed pixel delta on region `id`, returning
// the integer row shift to apply (positive = content moves up, negative = down).
// The sub-row remainder is retained in `offset_px` strictly within (-cell_h, cell_h).
pub fn (mut self SmoothScrollState) apply_region_delta(id u32, delta_px i32, cell_height_px u32, sync_active bool) ?int {
	idx := self.region_index(id)?
	mut r := &self.regions[idx]
	r.total_scroll_px += i64(delta_px)
	r.pending_sync = sync_active
	if !self.enabled || cell_height_px == 0 {
		// Integer-row fallback when smooth scrolling is disabled.
		r.offset_px = 0.0
		if cell_height_px == 0 {
			self.generation++
			return 0
		}
		whole := delta_px / i32(cell_height_px)
		self.generation++
		return int(whole)
	}
	cell_h := f64(cell_height_px)
	combined := r.offset_px + f64(delta_px)
	whole := int(combined / cell_h)
	r.offset_px = combined - f64(whole) * cell_h
	self.generation++
	return whole
}

// accumulate_scrollback_pixels adds a signed pixel delta to the viewport
// scrollback offset. Returns the integer row delta to scroll (positive scrolls
// toward newer lines / bottom; negative scrolls toward older lines / top).
// Residual offset is zeroed when hitting scrollback bounds or when disabled.
pub fn (mut self SmoothScrollState) accumulate_scrollback_pixels(delta_px f64, cell_height_px f64, at_top bool, at_bottom bool) int {
	if cell_height_px <= 0.0 || math.is_nan(delta_px) || math.is_inf(delta_px, 0) {
		return 0
	}
	if !self.enabled {
		self.viewport_offset_px = 0.0
		self.velocity_px_per_sec = 0.0
		return int(delta_px / cell_height_px)
	}
	combined := self.viewport_offset_px + delta_px
	if at_top && combined < 0.0 {
		self.viewport_offset_px = 0.0
		self.velocity_px_per_sec = 0.0
		self.generation++
		return 0
	}
	if at_bottom && combined > 0.0 {
		self.viewport_offset_px = 0.0
		self.velocity_px_per_sec = 0.0
		self.generation++
		return 0
	}
	whole := int(combined / cell_height_px)
	self.viewport_offset_px = combined - f64(whole) * cell_height_px
	if (at_top && whole < 0) || (at_bottom && whole > 0) {
		self.viewport_offset_px = 0.0
		self.velocity_px_per_sec = 0.0
	}
	self.generation++
	return whole
}

// apply_momentum_impulse sets a kinetic scrolling impulse (in pixels/second).
pub fn (mut self SmoothScrollState) apply_momentum_impulse(velocity_px_per_sec f64) {
	if !self.enabled || !self.momentum_enabled || math.is_nan(velocity_px_per_sec)
		|| math.is_inf(velocity_px_per_sec, 0) {
		self.velocity_px_per_sec = 0.0
		return
	}
	mut v := velocity_px_per_sec
	if v > smooth_scroll_max_velocity_px_per_sec {
		v = smooth_scroll_max_velocity_px_per_sec
	} else if v < -smooth_scroll_max_velocity_px_per_sec {
		v = -smooth_scroll_max_velocity_px_per_sec
	}
	self.velocity_px_per_sec = v
}

// step_momentum advances kinetic scrollback deceleration by `dt_sec` seconds.
// Returns (whole_rows_delta, still_active).
pub fn (mut self SmoothScrollState) step_momentum(dt_sec f64, cell_height_px f64, at_top bool, at_bottom bool) (int, bool) {
	if !self.enabled || !self.momentum_enabled || dt_sec <= 0.0 || cell_height_px <= 0.0 {
		self.velocity_px_per_sec = 0.0
		return 0, false
	}
	if math.abs(self.velocity_px_per_sec) < smooth_scroll_stop_velocity_px_per_sec {
		self.velocity_px_per_sec = 0.0
		return 0, false
	}
	friction := if self.friction > 0.0 { self.friction } else { smooth_scroll_default_friction }
	delta_px := self.velocity_px_per_sec * dt_sec
	rows := self.accumulate_scrollback_pixels(delta_px, cell_height_px, at_top, at_bottom)
	self.velocity_px_per_sec *= math.exp(-friction * dt_sec)
	if math.abs(self.velocity_px_per_sec) < smooth_scroll_stop_velocity_px_per_sec {
		self.velocity_px_per_sec = 0.0
		return rows, false
	}
	return rows, true
}

// compute_scroll_region_offset_px returns the effective fractional Y pixel
// offset for a given row inside active OSC 2254 regions, or 0.0 if none match.
pub fn (self &SmoothScrollState) region_offset_for_row(col u16, row u16) f32 {
	if !self.enabled {
		return 0.0
	}
	for r in self.regions {
		if col >= r.x && col < r.x + r.width && row >= r.y && row < r.y + r.height {
			return f32(r.offset_px)
		}
	}
	return 0.0
}

// handle_smooth_scroll processes a parsed OSC 2254 command on this terminal.
// For `a=q`, returns the encoded PTY response string.
// For `a=s`, shifts the region's rows by any whole-row step while retaining
// off-edge scrolled rows so scrolling back in the opposite direction restores them.
pub fn (mut self Terminal) handle_smooth_scroll(cmd osc.SmoothScrollCommand) ?string {
	match cmd.action {
		.query {
			return cmd.format_query_reply(true)
		}
		.define {
			self.flags.set_dirty_clear(true)
			_ = self.smooth_scroll.define_region(cmd.id, cmd.x, cmd.y, cmd.width, cmd.height,
				self.cols, self.rows)
			return none
		}
		.remove {
			_ = self.smooth_scroll.remove_region(cmd.id)
			self.flags.set_dirty_clear(true)
			return none
		}
		.scroll {
			cell_h := if self.smooth_scroll.cell_height_px > 0 {
				self.smooth_scroll.cell_height_px
			} else if self.rows > 0 && self.height_px > 0 {
				self.height_px / u32(self.rows)
			} else {
				u32(0)
			}
			sync_active := self.modes.get(.synchronized_output)
			whole := self.smooth_scroll.apply_region_delta(cmd.id, cmd.delta_px, cell_h,
				sync_active) or { return none }
			if whole != 0 {
				self.shift_smooth_scroll_region(cmd.id, whole)
			}
			self.flags.set_dirty_clear(true)
			return none
		}
		.invalid {
			return none
		}
	}
}

fn (s &Screen) smooth_pin(y int) Pin {
	return s.pages.pin(Point.new(.active, Coordinate{ y: u32(y) })) or { panic('invalid smooth scroll row') }
}

// The retained page owns all resources independently of the screen page.
// Keep the original x coordinates for partial-row cloning on restoration.
fn (s &Screen) retain_smooth_row(y int, left uint, end uint) !SmoothScrollRowSnapshot {
	pin := s.smooth_pin(y)
	src := &pin.node.data
	mut page := Page.init(src.exact_row_capacity(pin.y, uint(pin.y) + 1))!
	page.clone_partial_row_from(src, 0, pin.y, left, end) or {
		page.deinit()
		return err
	}
	return SmoothScrollRowSnapshot{ page: page }
}

// Reacquire both pins after growth, which may replace even the source node.
fn (mut s Screen) move_smooth_row(y int, from_y int, edge &Page, left uint, end uint) ! {
	for {
		mut dst := s.smooth_pin(y)
		mut page := &dst.node.data
		dst.mark_dirty()
		if from_y < 0 && isnil(edge) {
			page.clear_cells(dst.y, left, end)
			if left == 0 && end == page.size.cols {
				mut header := page.rows[dst.y].header
				header.wrap = false
				header.wrap_continuation = false
				header.semantic_prompt = .unknown
			}
			return
		}
		src := if from_y >= 0 { s.smooth_pin(from_y) } else { Pin{} }
		source := if from_y >= 0 { &src.node.data } else { edge }
		// Moving within a page transfers ownership directly. Cloning here
		// would temporarily duplicate graphemes and hyperlink mappings.
		if voidptr(page) == voidptr(source) {
			page.move_cells(src.y, left, dst.y, left, end - left)
			// move_cells transfers cell-owned resources. Line attributes only
			// travel with a complete row, preserving the cursor's cell address.
			if left == 0 && end == page.size.cols {
				from := page.rows[src.y].header
				mut header := page.rows[dst.y].header
				header.wrap = from.wrap
				header.wrap_continuation = from.wrap_continuation
				header.semantic_prompt = from.semantic_prompt
			}
		} else if failure := page.try_clone_partial_row_from(source, dst.y, src.y, left, end) {
			s.increase_capacity(dst.node, clone_error_capacity(failure))!
			continue
		}
		dst.mark_dirty()
		return
	}
}

fn (mut self Terminal) shift_smooth_scroll_region(id u32, whole_rows int) {
	idx := self.smooth_scroll.region_index(id) or { return }
	mut region := &self.smooth_scroll.regions[idx]
	mut screen := self.screens.active
	left := uint(region.x)
	end := left + region.width
	height := int(region.height)
	// Use the same wide-cell boundary handling as insert/delete lines.
	previous := self.scrolling_region
	self.scrolling_region.left = region.x
	self.scrolling_region.right = u16(end - 1)
	for dy in 0 .. int(region.height) {
		mut pin := screen.smooth_pin(int(region.y) + dy)
		mut page := &pin.node.data
		mut row := &page.rows[pin.y]
		self.row_will_be_shifted(mut page, mut row)
	}
	self.scrolling_region = previous
	up := whole_rows > 0
	step := if up { 1 } else { -1 }
	first := if up { int(region.y) } else { int(region.y) + height - 1 }
	for _ in 0 .. int(math.min(math.abs(i64(whole_rows)), i64(height))) {
		saved := screen.retain_smooth_row(first, left, end) or { return }
		mut incoming := &Page(unsafe { nil })
		if up {
			retain_edge(mut region.retained_above, saved)
			if region.retained_below.len > 0 {
				incoming = &region.retained_below[region.retained_below.len - 1].page
			}
		} else {
			retain_edge(mut region.retained_below, saved)
			if region.retained_above.len > 0 {
				incoming = &region.retained_above[region.retained_above.len - 1].page
			}
		}
		mut y := first
		for _ in 1 .. height {
			screen.move_smooth_row(y, y + step, unsafe { nil }, left, end) or { return }
			y += step
		}
		screen.move_smooth_row(y, -1, incoming, left, end) or { return }
		if !isnil(incoming) {
			incoming.deinit()
			if up {
				region.retained_below.delete_last()
			} else {
				region.retained_above.delete_last()
			}
		}
	}
}
