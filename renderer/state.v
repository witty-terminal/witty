module renderer

import sync
import terminal
import time
import input

// ImagePlacementSnapshot holds a generation-versioned copy of Kitty/Sixel image
// placements captured under RenderState.mutex so renderers skip redundant
// PageList scans when image state and viewport bounds have not changed.
pub struct ImagePlacementSnapshot {
pub mut:
	generation  u64
	top_y       u32
	bot_y       u32
	cell_size   CellSize
	has_virtual bool
	placements  []KittyStoredPlacement
	virtuals    []terminal.VirtualPlacement
}

$if linux {
	#include <sys/syscall.h>
}

const state_atomic_relaxed = 0
const state_atomic_acquire = 2
const state_atomic_release = 3

fn C.__atomic_load(ptr voidptr, ret voidptr, order int)
fn C.__atomic_fetch_add(ptr voidptr, val u64, order int) u64
fn C.__atomic_fetch_sub(ptr voidptr, val u64, order int) u64

$if macos || ios {
	@[c_extern]
	fn C.__ulock_wait2(operation u32, addr voidptr, value u64, timeout_ns u64, value2 u64) int
	@[c_extern]
	fn C.__ulock_wake(operation u32, addr voidptr, wake_value u64) int
}

struct StateFutexTimespec {
	tv_sec  i64
	tv_nsec i64
}

pub type InspectorOverlayFeaturesFn = fn (voidptr) []OverlayFeature

pub type InspectorRecordPtyReadFn = fn (voidptr, &terminal.Terminal, []u8) !

// InspectorOverlayBridge is the renderer-visible prefix of Inspector. Keeping
// it as Inspector's first field lets RenderState retain Ghostty's opaque
// inspector pointer without creating a V module import cycle.
pub struct InspectorOverlayBridge {
pub:
	overlay_features_fn InspectorOverlayFeaturesFn = unsafe { nil }
	record_pty_read_fn  InspectorRecordPtyReadFn = unsafe { nil }
}

// record_inspector_pty_read records a pty read with the inspector before the
// terminal parser mutates state: Ghostty's `insp.recordPtyRead` call.
pub fn (self &RenderState) record_inspector_pty_read(data []u8) ! {
	if isnil(self.inspector) {
		return
	}
	bridge := unsafe { &InspectorOverlayBridge(self.inspector) }
	if bridge.record_pty_read_fn != unsafe { nil } {
		bridge.record_pty_read_fn(self.inspector, self.terminal_, data)!
	}
}

fn (self &RenderState) inspector_overlay_features() []OverlayFeature {
	if isnil(self.inspector) {
		return []OverlayFeature{}
	}
	bridge := unsafe { &InspectorOverlayBridge(self.inspector) }
	if bridge.overlay_features_fn == unsafe { nil } {
		return []OverlayFeature{}
	}
	return bridge.overlay_features_fn(self.inspector)
}

// This is the render state that is given to a renderer.
// It holds thread-safe shared state between the terminal and renderer.
pub struct RenderState {
pub mut:
	keyboard_overlay KeyboardOverlay
	// The mutex that must be held while reading any of the data in the
	// members of this state.
	mutex &sync.Mutex = unsafe { nil }

	// The terminal data.
	terminal_ &terminal.Terminal = unsafe { nil }

	// The terminal inspector, if any. This will be null while the inspector
	// is not active and will be set when it is active.
	inspector voidptr = unsafe { nil }

	// Dead key state. This will render the current dead key preedit text
	// over the cursor.
	preedit ?RenderPreedit

	// Input arms or cancels under mutex. The renderer publishes an immutable
	// snapshot when the one-shot timer expires.
	hint_controller input.KeyHintController
	key_hints ?input.KeyHintSnapshot

	// Mouse state. This only contains state relevant to what renderers
	// need about the mouse.
	mouse RenderMouse

	// Generation-versioned snapshot of image placements collected under mutex.
	image_snapshot ImagePlacementSnapshot

mut:
	// Demand-handoff atomics prevent PTY/IO bursts from starving the renderer
	// on unfair OS mutexes. `demand_raw` counts waiting render updates and
	// `handoff_gen_raw` advances on unlock_demand() to wake yielding IO batches.
	demand_raw      u32
	handoff_gen_raw u32
}

pub fn (self &RenderState) has_demand() bool {
	mut d := u32(0)
	C.__atomic_load(&self.demand_raw, &d, state_atomic_relaxed)
	return d != 0
}

// image_snapshot_generation returns the monotonic generation counter for the
// latest image placement snapshot captured in RenderState.
pub fn (self &RenderState) image_snapshot_generation() u64 {
	return self.image_snapshot.generation
}

// invalidate_images forces the next snapshot_image_placements call to rebuild
// the snapshot even if terminal storage is not marked dirty.
pub fn (mut self RenderState) invalidate_images() {
	self.image_snapshot.generation++
	self.image_snapshot.has_virtual = true
}

// snapshot_image_placements captures active image placements into RenderState
// behind a monotonic generation counter. Caller must hold self.mutex.
// Returns true when the snapshot changed and a new generation was published.
pub fn (mut self RenderState) snapshot_image_placements(cell_size CellSize) bool {
	if isnil(self.terminal_) {
		return false
	}
	t := self.terminal_
	storage := &t.screens.active.kitty_images
	if !storage.dirty && !self.image_snapshot.has_virtual && storage.placement_count() == 0
		&& self.image_snapshot.placements.len == 0 {
		return false
	}

	top := t.screens.active.pages.get_top_left(.viewport)
	bot := t.screens.active.pages.get_bottom_right(.viewport) or { return false }
	top_y := (t.screens.active.pages.point_from_pin(.screen, top) or { return false }).coord().y
	bot_y := (t.screens.active.pages.point_from_pin(.screen, bot) or { return false }).coord().y

	if !storage.dirty && !self.image_snapshot.has_virtual && self.image_snapshot.generation > 0
		&& self.image_snapshot.top_y == top_y && self.image_snapshot.bot_y == bot_y
		&& self.image_snapshot.cell_size == cell_size {
		return false
	}

	mut placements := []KittyStoredPlacement{}
	mut has_virtual := false
	for entry in storage.placements {
		match entry.value.location {
			terminal.PlacementPin, terminal.PlacementRelative {
				image := storage.image_by_id(entry.key.image_id) or { continue }
				placements << KittyStoredPlacement{
					image:     image
					placement: entry.value
				}
			}
			terminal.PlacementVirtual {
				has_virtual = true
			}
		}
	}

	mut virtuals := []terminal.VirtualPlacement{}
	if storage.placement_count() > 0 {
		mut it := terminal.placement_iterator(top, bot)
		for {
			placement := it.next() or { break }
			virtuals << placement
		}
		if virtuals.len > 0 {
			has_virtual = true
		}
	}

	self.image_snapshot.generation++
	self.image_snapshot.top_y = top_y
	self.image_snapshot.bot_y = bot_y
	self.image_snapshot.cell_size = cell_size
	self.image_snapshot.has_virtual = has_virtual
	self.image_snapshot.placements = placements
	self.image_snapshot.virtuals = virtuals
	return true
}

// lock_demand registers renderer demand before acquiring state.mutex so a busy
// PTY reader yields between batches instead of re-acquiring ahead of the frame.
pub fn (mut self RenderState) lock_demand() {
	C.__atomic_fetch_add(&self.demand_raw, u64(1), state_atomic_relaxed)
	if self.mutex != unsafe { nil } {
		self.mutex.lock()
	}
}

// unlock_demand clears demand, advances handoff_gen, releases state.mutex, and
// wakes any IO thread waiting in yield_to_demand().
pub fn (mut self RenderState) unlock_demand() {
	C.__atomic_fetch_sub(&self.demand_raw, u64(1), state_atomic_relaxed)
	C.__atomic_fetch_add(&self.handoff_gen_raw, u64(1), state_atomic_release)
	if self.mutex != unsafe { nil } {
		self.mutex.unlock()
	}
	state_futex_wake_all(&self.handoff_gen_raw)
}

// yield_to_demand lets the IO parser pause briefly (<= 1ms) after unlocking
// state.mutex when the renderer is waiting on lock_demand(). Fast path is a
// single relaxed atomic load when uncontended.
pub fn (mut self RenderState) yield_to_demand() {
	mut d := u32(0)
	C.__atomic_load(&self.demand_raw, &d, state_atomic_relaxed)
	if d == 0 {
		return
	}
	mut gen := u32(0)
	C.__atomic_load(&self.handoff_gen_raw, &gen, state_atomic_acquire)
	state_futex_wait_1ms(&self.handoff_gen_raw, gen, &self.demand_raw)
}

fn state_futex_wait_1ms(gen_ptr &u32, expect u32, demand_ptr &u32) {
	$if linux {
		ts := StateFutexTimespec{
			tv_sec:  0
			tv_nsec: 1_000_000
		}
		unsafe {
			_ = C.syscall(C.SYS_futex, voidptr(gen_ptr), voidptr(uint(0 | 128)),
				voidptr(uint(expect)), voidptr(&ts))
		}
	} $else $if macos || ios {
		// UL_COMPARE_AND_WAIT (1) | ULF_NO_ERRNO (0x01000000)
		_ = C.__ulock_wait2(u32(1 | 0x01000000), voidptr(gen_ptr), u64(expect), 1_000_000, 0)
	} $else {
		for _ in 0 .. 20 {
			mut d := u32(0)
			mut cur := u32(0)
			C.__atomic_load(demand_ptr, &d, state_atomic_relaxed)
			C.__atomic_load(gen_ptr, &cur, state_atomic_acquire)
			if d == 0 || cur != expect {
				return
			}
			time.sleep(50 * time.microsecond)
		}
	}
}

fn state_futex_wake_all(gen_ptr &u32) {
	$if linux {
		unsafe {
			_ = C.syscall(C.SYS_futex, voidptr(gen_ptr), voidptr(uint(1 | 128)),
				voidptr(uint(max_i32)))
		}
	} $else $if macos || ios {
		// UL_COMPARE_AND_WAIT (1) | ULF_WAKE_ALL (0x100) | ULF_NO_ERRNO (0x01000000)
		_ = C.__ulock_wake(u32(1 | 0x100 | 0x01000000), voidptr(gen_ptr), 0)
	} $else {
		_ = gen_ptr
	}
}

// Mouse state relevant to rendering.
pub struct RenderMouse {
pub mut:
	// The point on the viewport where the mouse currently is.
	point ?terminal.Coordinate
	// The mods that are currently active for the last mouse event.
	mods input.Mods
}

// The pre-edit state for dead key composition.
pub struct RenderPreedit {
pub mut:
	// The codepoints to render as preedit text.
	codepoints []RenderPreeditCodepoint
}

// A single codepoint to render as preedit text.
pub struct RenderPreeditCodepoint {
pub:
	codepoint u32
	wide      bool
}

// Deinit this preedit.
pub fn (self &RenderPreedit) deinit() {
	// codepoints will be GC'd in V
}

// Allocate a copy of this preedit.
pub fn (self &RenderPreedit) clone() RenderPreedit {
	return RenderPreedit{
		codepoints: self.codepoints.clone()
	}
}

// The width in cells of all codepoints in the preedit.
pub fn (self &RenderPreedit) width() uint {
	mut result := uint(0)
	for cp in self.codepoints {
		result += if cp.wide { uint(2) } else { uint(1) }
	}
	return result
}

// Range returns the inclusive start and end x positions of the preedit text
// along with any codepoint offset necessary to fit the preedit
// into the available space.
pub fn (self &RenderPreedit) range(start u16, max u16) (u16, u16, uint) {
	// If our width is greater than the number of cells we have
	// then we need to adjust our codepoint start to a point where
	// our width would be less than the number of cells we have.

	// max is inclusive, so we need to add 1 to it.
	max_width := u32(max) - u32(start) + 1

	// Rebuild our width in reverse order.
	mut w := u32(0)
	mut cp_offset := uint(0)
	for i := self.codepoints.len - 1; i >= 0; i-- {
		cp := self.codepoints[i]
		w += if cp.wide { u32(2) } else { u32(1) }
		if w > max_width {
			cp_offset = uint(i)
			break
		}
	}

	// If our preedit goes off the end of the screen, we adjust it so
	// that it shifts left.
	end := u32(start) + if w > 0 { w - 1 } else { u32(0) }
	start_offset := if end > max { end - max } else { u32(0) }
	result_start := if start > start_offset { u16(start - start_offset) } else { u16(0) }
	return result_start, u16(end - start_offset), cp_offset
}

pub fn (self &RenderState) key_hint_deadline_ns() ?i64 {
	if !isnil(self.mutex) { self.mutex.lock() }
	defer { if !isnil(self.mutex) { self.mutex.unlock() } }
	return self.hint_controller.next_deadline_ns()
}

// Recheck the current controller under the same lock as cancellation. A late
// callback for a previous prefix must never publish its snapshot.
pub fn (mut self RenderState) tick_key_hints(now_ns i64) bool {
	self.lock_demand()
	defer { self.unlock_demand() }
	if !self.hint_controller.tick(now_ns) {
		return false
	}
	self.key_hints = self.hint_controller.snapshot()
	return true
}
