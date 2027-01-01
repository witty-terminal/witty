module ui_runtime

import a11y

const a11y_poll_interval_ns = i64(2_000_000_000) // 2 seconds

$if linux && !vinix ? {
	struct A11yRuntimeState {
	mut:
		engine       a11y.AccessibilityEngine
		last_poll_ns i64
		initialized  bool
		revision     u64
		bridge       a11y.AtspiBridge
	}
} $else $if windows {
	struct A11yRuntimeState {
	mut:
		engine       a11y.AccessibilityEngine
		last_poll_ns i64
		initialized  bool
		revision     u64
		bridge       a11y.UiaBridge
	}
} $else {
	struct A11yRuntimeState {
	mut:
		engine       a11y.AccessibilityEngine
		last_poll_ns i64
		initialized  bool
		revision     u64
	}
}

fn (mut s A11yRuntimeState) init() {
	s.engine = a11y.AccessibilityEngine.init(a11y.default_emit_interval_ns)
	prefs := a11y.detect_platform_preferences()
	s.engine.set_preferences(prefs.reduced_motion, prefs.high_contrast, false)
	$if linux && !vinix ? {
		s.bridge = a11y.AtspiBridge.init()
		s.engine.set_active(s.bridge.is_active())
	} $else $if windows {
		s.bridge = a11y.UiaBridge.init()
		s.engine.set_active(s.bridge.is_active())
	}
	s.initialized = true
}

fn (mut s A11yRuntimeState) deinit() {
	if !s.initialized {
		return
	}
	s.engine.set_active(false)
	$if (linux && !vinix ?) || windows {
		s.bridge.deinit()
	}
	s.initialized = false
}

// sync_pane polls assistive-technology status at most every 2s and performs
// zero snapshot allocations when no screen reader is attached.
fn (mut s A11yRuntimeState) sync_pane(pane &Pane, now_ns i64) {
	if !s.initialized {
		return
	}
	if s.last_poll_ns == 0 || (now_ns - s.last_poll_ns) >= a11y_poll_interval_ns {
		s.last_poll_ns = now_ns
		$if linux && !vinix ? {
			active := s.bridge.poll_enabled() && s.bridge.is_active()
			s.engine.set_active(active)
		} $else $if windows {
			s.engine.set_active(s.bridge.poll_enabled())
		}
	}
	if !s.engine.is_active() {
		return
	}
	s.revision++
	rev := s.revision
	ev := s.engine.update(now_ns, fn [pane, rev] () a11y.TextSnapshot {
		return build_pane_a11y_snapshot(pane, rev)
	}) or { return }
	$if (linux && !vinix ?) || windows {
		s.bridge.publish_update(&ev)
	}
}

fn build_pane_a11y_snapshot(pane &Pane, revision u64) a11y.TextSnapshot {
	if pane == unsafe { nil } || pane.surface == unsafe { nil } {
		return a11y.TextSnapshot.from_lines([], a11y.TextPosition{}, none, none, revision)
	}
	if pane.surface.renderer_state.terminal_ == unsafe { nil } {
		return a11y.TextSnapshot.from_lines([], a11y.TextPosition{}, none, none, revision)
	}
	term := pane.surface.renderer_state.terminal_
	screen := term.screens.active
	text := screen.dump_string_alloc(.viewport) or { '' }
	lines := if text.len == 0 { []string{} } else { text.split('\n') }
	caret := a11y.TextPosition{
		row: int(screen.cursor.y)
		col: int(screen.cursor.x)
	}
	return a11y.TextSnapshot.from_lines(lines, caret, none, none, revision)
}
