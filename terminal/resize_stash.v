module terminal

// DragResizeStash holds scrollback pages detached during an interactive drag
// resize so rapid 60-240 Hz resize events reflow only the active viewport.
// When the resize settle timer expires, the stashed history is reflowed once
// onto the final column width and spliced back ahead of the active pages.
pub struct DragResizeStash {
pub mut:
	active           bool
	delay_ms         u32 = 100
	last_resize_ns   i64
	target_cols      u16
	target_rows      u16
	stash_cols       u16
	stash_first      ?&PageNode
	stash_last       ?&PageNode
	stash_rows       uint
	stash_bytes      uint
	stash_hot_bytes  uint
	stash_cold_bytes uint
	stash_page_count uint
}

// is_ready_to_settle reports whether an active drag resize has been idle for
// at least delay_ms milliseconds.
pub fn (self &DragResizeStash) is_ready_to_settle(now_ns i64) bool {
	if !self.active {
		return false
	}
	if self.delay_ms == 0 {
		return true
	}
	return now_ns - self.last_resize_ns >= i64(self.delay_ms) * 1_000_000
}

// has_stashed_history reports whether history pages are currently detached.
pub fn (self &DragResizeStash) has_stashed_history() bool {
	return self.stash_first != none && self.stash_last != none
}

fn earlier_page_node(a &PageNode, b &PageNode) &PageNode {
	if unsafe { voidptr(a) == voidptr(b) } {
		return unsafe { a }
	}
	mut cur := a.prev
	for {
		node := cur or { break }
		if unsafe { voidptr(node) == voidptr(b) } {
			return unsafe { b }
		}
		cur = node.prev
	}
	return unsafe { a }
}

fn (mut self Screen) earliest_pinned_page() ?&PageNode {
	active_pin := self.pages.get_top_left(.active)
	mut earliest := active_pin.node
	if !isnil(self.pages.viewport_pin) && !isnil(self.pages.viewport_pin.node) {
		earliest = earlier_page_node(earliest, self.pages.viewport_pin.node)
	}
	if !isnil(self.cursor.page_pin) && !isnil(self.cursor.page_pin.node) {
		earliest = earlier_page_node(earliest, self.cursor.page_pin.node)
	}
	for p in self.pages.tracked_pins_storage {
		if !isnil(p) && !p.garbage && !isnil(p.node) {
			earliest = earlier_page_node(earliest, p.node)
		}
	}
	return earliest
}

// stash_history_for_drag detaches history pages strictly above all active and
// tracked pins so interactive drag resize only reflows the active viewport.
fn (mut self Screen) stash_history_for_drag() {
	if self.resize_stash.has_stashed_history() {
		return
	}
	first := self.pages.pages.first or { return }
	mut boundary := self.earliest_pinned_page() or { return }
	if unsafe { voidptr(boundary) == voidptr(first) } {
		return
	}
	mut last := boundary.prev or { return }

	mut rows := uint(0)
	mut hot := uint(0)
	mut cold := uint(0)
	mut count := uint(0)
	mut cur := ?&PageNode(first)
	for {
		node := cur or { break }
		rows += uint(node.data.size.rows)
		if node.is_cold() {
			cold += node.cold.blob_len
		} else {
			hot += uint(node.data.memory.len)
		}
		count++
		if unsafe { voidptr(node) == voidptr(last) } {
			break
		}
		cur = node.next
	}
	if count == 0 {
		return
	}

	// Detach [first .. last] from the front of self.pages.
	last.next = none
	boundary.prev = none
	self.pages.pages.first = boundary

	self.pages.total_rows -= rows
	self.pages.page_size -= hot + cold
	if self.pages.hot_bytes >= hot {
		self.pages.hot_bytes -= hot
	} else {
		self.pages.hot_bytes = 0
	}
	if self.pages.cold_bytes >= cold {
		self.pages.cold_bytes -= cold
	} else {
		self.pages.cold_bytes = 0
	}
	if self.pages.page_count >= count {
		self.pages.page_count -= count
	} else {
		self.pages.page_count = 0
	}
	self.pages.viewport_pin_row_offset = none
	self.pages.structure_epoch++
	self.pages.rebuild_index()

	self.resize_stash.stash_cols = self.pages.cols
	self.resize_stash.stash_first = first
	self.resize_stash.stash_last = last
	self.resize_stash.stash_rows = rows
	self.resize_stash.stash_bytes = hot + cold
	self.resize_stash.stash_hot_bytes = hot
	self.resize_stash.stash_cold_bytes = cold
	self.resize_stash.stash_page_count = count
}

// resize_interactive handles rapid drag-resize events by stashing scrollback
// pages above the active viewport and reflowing only visible rows live.
// Call settle_drag_resize(now_ns) or flush_drag_resize() once dragging stops.
pub fn (mut self Screen) resize_interactive(cols uint, rows uint, now_ns i64) ! {
	if self.resize_stash.delay_ms == 0 {
		self.resize(ScreenResize{
			cols:   cols
			rows:   rows
			reflow: true
		})!
		return
	}
	self.resize_stash.active = true
	self.resize_stash.last_resize_ns = now_ns
	self.resize_stash.target_cols = u16(cols)
	self.resize_stash.target_rows = u16(rows)
	self.stash_history_for_drag()
	self.resize(ScreenResize{
		cols:   cols
		rows:   rows
		reflow: true
	})!
}

// settle_drag_resize performs the single coalesced reflow of stashed history
// once delay_ms has elapsed since the last interactive resize event.
pub fn (mut self Screen) settle_drag_resize(now_ns i64) !bool {
	if !self.resize_stash.is_ready_to_settle(now_ns) {
		return false
	}
	self.flush_drag_resize()!
	return true
}

// flush_drag_resize immediately restores and reflows any stashed scrollback
// history onto the current active column width.
pub fn (mut self Screen) flush_drag_resize() ! {
	if !self.resize_stash.active && !self.resize_stash.has_stashed_history() {
		return
	}
	if !self.resize_stash.has_stashed_history() {
		self.resize_stash.active = false
		return
	}

	mut first := self.resize_stash.stash_first or {
		self.resize_stash.active = false
		return
	}
	mut last := self.resize_stash.stash_last or {
		self.resize_stash.active = false
		return
	}
	stash_cols := self.resize_stash.stash_cols
	mut rows := self.resize_stash.stash_rows
	mut hot := self.resize_stash.stash_hot_bytes
	mut cold := self.resize_stash.stash_cold_bytes
	mut count := self.resize_stash.stash_page_count

	// Clear stash pointers before reflow/splice so errors cannot double-splice.
	self.resize_stash.active = false
	self.resize_stash.stash_first = none
	self.resize_stash.stash_last = none
	self.resize_stash.stash_rows = 0
	self.resize_stash.stash_bytes = 0
	self.resize_stash.stash_hot_bytes = 0
	self.resize_stash.stash_cold_bytes = 0
	self.resize_stash.stash_page_count = 0

	final_cols := self.pages.cols
	if stash_cols != final_cols && stash_cols > 0 && final_cols > 0 {
		// Reflow the detached history pages using the shared MemoryPool so
		// every allocation stays owned by self.pages.pool.
		mut temp := PageList{
			pool:            self.pages.pool
			pool_page_size:  self.pages.pool_page_size
			compact_pages:   self.pages.compact_pages
			pages:           PageNodeList{
				first: first
				last:  last
			}
			page_serial:     self.pages.page_serial
			page_serial_min: self.pages.page_serial_min
			page_size:       hot + cold
			hot_bytes:       hot
			cold_bytes:      cold
			total_rows:      rows
			page_count:      count
			cols:            stash_cols
			rows:            u16(if rows > 0 && rows < 0xFFFF { rows } else { uint(1) })
		}
		temp.viewport_pin = &Pin{
			node: first
			x:    0
			y:    0
		}
		temp.resize(PageResizeOpts{
			cols:   final_cols
			rows:   temp.rows
			reflow: true
		}) or {
			self.pages.pool = temp.pool
			self.pages.page_serial = temp.page_serial
		}
		self.pages.pool = temp.pool
		self.pages.page_serial = temp.page_serial
		if tf := temp.pages.first {
			first = tf
		}
		if tl := temp.pages.last {
			last = tl
		}
		rows = temp.total_rows
		hot = temp.hot_bytes
		cold = temp.cold_bytes
		count = temp.page_count
	}

	if mut old_first := self.pages.pages.first {
		last.next = old_first
		old_first.prev = last
	} else {
		self.pages.pages.last = last
	}
	first.prev = none
	self.pages.pages.first = first
	self.pages.total_rows += rows
	self.pages.page_size += hot + cold
	self.pages.hot_bytes += hot
	self.pages.cold_bytes += cold
	self.pages.page_count += count
	self.pages.viewport_pin_row_offset = none
	self.pages.structure_epoch++
	self.pages.rebuild_index()
	self.assert_integrity()
}
