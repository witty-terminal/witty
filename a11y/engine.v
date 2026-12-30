module a11y

pub const default_emit_interval_ns = i64(50_000_000) // 50 ms
pub const wcag_aa_min_contrast = f64(4.5)
pub const wcag_aaa_min_contrast = f64(7.0)

pub struct Preferences {
pub mut:
	reduced_motion bool
	high_contrast  bool
	aaa_contrast   bool
}

pub struct UpdateEvents {
pub:
	text_delta        ?TextDelta
	caret_moved       bool
	caret_offset      int
	selection_changed bool
	revision          u64
}

// AccessibilityEngine gates all snapshot generation and diffing behind
// `active` so assistive-technology work costs zero CPU and zero allocations
// when no screen reader is attached. Updates are throttled to protect screen
// readers during high-rate PTY output floods.
pub struct AccessibilityEngine {
pub mut:
	active               bool
	min_emit_interval_ns i64 = default_emit_interval_ns
	last_emit_ns         i64
	pending_dirty        bool
	current              TextSnapshot
	prefs                Preferences
}

pub fn AccessibilityEngine.init(min_emit_interval_ns i64) AccessibilityEngine {
	return AccessibilityEngine{
		min_emit_interval_ns: if min_emit_interval_ns >= 0 {
			min_emit_interval_ns
		} else {
			default_emit_interval_ns
		}
	}
}

pub fn (mut e AccessibilityEngine) set_active(active bool) {
	e.active = active
	if !active {
		e.pending_dirty = false
		e.last_emit_ns = 0
		e.current = TextSnapshot{}
	}
}

pub fn (e &AccessibilityEngine) is_active() bool {
	return e.active
}

pub fn (mut e AccessibilityEngine) set_preferences(reduced_motion bool, high_contrast bool, aaa_contrast bool) {
	e.prefs.reduced_motion = reduced_motion
	e.prefs.high_contrast = high_contrast
	e.prefs.aaa_contrast = aaa_contrast
}

pub fn (e &AccessibilityEngine) should_animate(configured bool) bool {
	return configured && !e.prefs.reduced_motion
}

pub fn (e &AccessibilityEngine) effective_min_contrast(configured f64) f64 {
	if !e.prefs.high_contrast {
		return configured
	}
	target := if e.prefs.aaa_contrast { wcag_aaa_min_contrast } else { wcag_aa_min_contrast }
	return if configured > target { configured } else { target }
}

fn (e &AccessibilityEngine) can_emit(now_ns i64) bool {
	if e.last_emit_ns == 0 || e.min_emit_interval_ns == 0 {
		return true
	}
	return (now_ns - e.last_emit_ns) >= e.min_emit_interval_ns
}

// update builds and diffs a snapshot only when a screen reader is active and
// the throttle window has elapsed.
pub fn (mut e AccessibilityEngine) update(now_ns i64, build_snapshot fn () TextSnapshot) ?UpdateEvents {
	if !e.active {
		return none
	}
	if !e.can_emit(now_ns) {
		e.pending_dirty = true
		return none
	}
	return e.emit_now(now_ns, build_snapshot)
}

// flush delivers a throttled pending update once the throttle window expires.
pub fn (mut e AccessibilityEngine) flush(now_ns i64, build_snapshot fn () TextSnapshot) ?UpdateEvents {
	if !e.active || !e.pending_dirty || !e.can_emit(now_ns) {
		return none
	}
	return e.emit_now(now_ns, build_snapshot)
}

fn (mut e AccessibilityEngine) emit_now(now_ns i64, build_snapshot fn () TextSnapshot) ?UpdateEvents {
	next := build_snapshot()
	delta := diff_snapshots(&e.current, &next)
	caret_moved := e.current.caret_char != next.caret_char
	sel_changed := e.current.selection != next.selection
	e.current = next
	e.last_emit_ns = now_ns
	e.pending_dirty = false
	if delta == none && !caret_moved && !sel_changed {
		return none
	}
	return UpdateEvents{
		text_delta:        delta
		caret_moved:       caret_moved
		caret_offset:      next.caret_char
		selection_changed: sel_changed
		revision:          next.revision
	}
}
