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
pub:
	cells []CellData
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
	enabled              bool = true
	momentum_enabled     bool = true
	friction             f64  = smooth_scroll_default_friction
	viewport_offset_px   f64
	velocity_px_per_sec  f64
	cell_height_px       u32
	regions              []SmoothScrollRegion
	generation           u64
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
		self.regions.clear()
		self.generation++
		return
	}
	for i := 0; i < self.regions.len; i++ {
		mut r := &self.regions[i]
		cx, cy, cw, ch := clamp_smooth_scroll_region(r.x, r.y, r.width, r.height, cols, rows) or {
			continue
		}
		if cw != r.width || ch != r.height {
			r.retained_above.clear()
			r.retained_below.clear()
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
			r.retained_above.clear()
			r.retained_below.clear()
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
		self.regions.clear()
		self.generation++
		return true
	}
	idx := self.region_index(id) or { return false }
	self.regions.delete(idx)
	self.generation++
	return true
}

// push_retained_above records a row scrolled off the top edge of a region.
pub fn (mut r SmoothScrollRegion) push_retained_above(row []CellData) {
	if r.retained_above.len >= max_smooth_scroll_edge_rows {
		r.retained_above.delete(0)
	}
	r.retained_above << SmoothScrollRowSnapshot{
		cells: row.clone()
	}
}

// pop_retained_above restores the most recently retained row from the top edge.
pub fn (mut r SmoothScrollRegion) pop_retained_above() ?[]CellData {
	if r.retained_above.len == 0 {
		return none
	}
	last := r.retained_above[r.retained_above.len - 1]
	r.retained_above.delete(r.retained_above.len - 1)
	return last.cells
}

// push_retained_below records a row scrolled off the bottom edge of a region.
pub fn (mut r SmoothScrollRegion) push_retained_below(row []CellData) {
	if r.retained_below.len >= max_smooth_scroll_edge_rows {
		r.retained_below.delete(0)
	}
	r.retained_below << SmoothScrollRowSnapshot{
		cells: row.clone()
	}
}

// pop_retained_below restores the most recently retained row from the bottom edge.
pub fn (mut r SmoothScrollRegion) pop_retained_below() ?[]CellData {
	if r.retained_below.len == 0 {
		return none
	}
	last := r.retained_below[r.retained_below.len - 1]
	r.retained_below.delete(r.retained_below.len - 1)
	return last.cells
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

fn (mut self Terminal) snapshot_region_row(x u16, row_y u16, width u16) []CellData {
	mut out := []CellData{cap: int(width)}
	screen := self.screens.active
	pin := screen.pages.pin(Point.new(.active, Coordinate{
		x: 0
		y: u32(row_y)
	})) or { return []CellData{len: int(width)} }
	src := pin.cells(.all)
	for dx := u16(0); dx < width; dx++ {
		col := int(x + dx)
		if col < src.len {
			out << src[col]
		} else {
			out << CellData{}
		}
	}
	return out
}

fn (mut self Terminal) write_region_row(x u16, row_y u16, width u16, cells []CellData) {
	mut screen := self.screens.active
	mut pin := screen.pages.pin(Point.new(.active, Coordinate{
		x: 0
		y: u32(row_y)
	})) or { return }
	mut dst := pin.cells(.all)
	for dx := u16(0); dx < width && int(dx) < cells.len; dx++ {
		col := int(x + dx)
		if col < dst.len {
			dst[col] = cells[dx]
		}
	}
	pin.mark_dirty()
}

fn (mut self Terminal) shift_smooth_scroll_region(id u32, whole_rows int) {
	idx := self.smooth_scroll.region_index(id) or { return }
	x := self.smooth_scroll.regions[idx].x
	y := self.smooth_scroll.regions[idx].y
	width := self.smooth_scroll.regions[idx].width
	height := self.smooth_scroll.regions[idx].height
	if width == 0 || height == 0 || whole_rows == 0 {
		return
	}
	blank := []CellData{len: int(width)}
	if whole_rows > 0 {
		// Positive delta scrolls content UP by `steps` rows.
		steps := if whole_rows > int(height) { int(height) } else { whole_rows }
		for _ in 0 .. steps {
			top_row := self.snapshot_region_row(x, y, width)
			self.smooth_scroll.regions[idx].push_retained_above(top_row)
			for r := u16(0); r + 1 < height; r++ {
				next_row := self.snapshot_region_row(x, y + r + 1, width)
				self.write_region_row(x, y + r, width, next_row)
			}
			restored := self.smooth_scroll.regions[idx].pop_retained_below() or { blank }
			self.write_region_row(x, y + height - 1, width, restored)
		}
	} else {
		// Negative delta scrolls content DOWN by `steps` rows.
		steps := if -whole_rows > int(height) { int(height) } else { -whole_rows }
		for _ in 0 .. steps {
			bottom_row := self.snapshot_region_row(x, y + height - 1, width)
			self.smooth_scroll.regions[idx].push_retained_below(bottom_row)
			for r := int(height) - 1; r > 0; r-- {
				prev_row := self.snapshot_region_row(x, y + u16(r - 1), width)
				self.write_region_row(x, y + u16(r), width, prev_row)
			}
			restored := self.smooth_scroll.regions[idx].pop_retained_above() or { blank }
			self.write_region_row(x, y, width, restored)
		}
	}
}
