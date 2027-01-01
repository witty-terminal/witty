module input

// Clean-room multi-key shortcut and key-table continuation hint model.
//
// Resolves continuation bindings directly from the active input.Set leader
// tree and key-table stack so displayed hints never drift from actual binding
// precedence. Zero allocations and zero timer wakeups occur when disabled
// (`delay_ns == 0`) or when no prefix/table is active.

pub const default_multi_key_hint_delay_ns = u64(500_000_000) // 500ms

// KeyHintEntry describes one valid continuation binding from the current
// prefix sequence or active key table.
pub struct KeyHintEntry {
pub:
	key            string
	label          string
	is_prefix      bool
	child_count    int
	is_table_entry bool
}

// KeyHintSnapshot is a lightweight, renderer-ready view of the hint popup.
pub struct KeyHintSnapshot {
pub:
	visible      bool
	prefix_label string
	table_name   string
	entries      []KeyHintEntry
}

// format_overlay_lines produces compact aligned text lines suitable for a
// translucent hint popup inside the active surface.
pub fn (s &KeyHintSnapshot) format_overlay_lines(max_entries int) []string {
	if !s.visible || s.entries.len == 0 {
		return []
	}
	limit := if max_entries > 0 && max_entries < s.entries.len {
		max_entries
	} else {
		s.entries.len
	}
	mut max_key_len := 0
	for i in 0 .. limit {
		if s.entries[i].key.len_utf8() > max_key_len {
			max_key_len = s.entries[i].key.len_utf8()
		}
	}
	mut lines := []string{cap: limit + 2}
	header := if s.table_name.len > 0 {
		if s.prefix_label.len > 0 {
			'[${s.table_name}] ${s.prefix_label}'
		} else {
			'[${s.table_name}]'
		}
	} else {
		s.prefix_label
	}
	if header.len > 0 {
		lines << header
	}
	for i in 0 .. limit {
		e := s.entries[i]
		pad := if max_key_len > e.key.len_utf8() { ' '.repeat(max_key_len - e.key.len_utf8()) } else { '' }
		lines << '${e.key}${pad}  ${e.label}'
	}
	if s.entries.len > limit {
		lines << '+${s.entries.len - limit} more'
	}
	return lines
}

// resolve_key_hints lists direct non-shadowed continuations for a leader set.
pub fn resolve_key_hints(set &Set) []KeyHintEntry {
	mut seen := []Trigger{}
	mut entries := []KeyHintEntry{}
	append_set_hints(set, false, mut seen, mut entries)
	sort_key_hints(mut entries)
	return entries
}

// resolve_key_table_hints lists active key-table continuations in exact
// lookup precedence (inner-most table first, optional non-shadowed root
// bindings afterwards). Shadowed triggers are omitted to prevent ambiguity.
pub fn resolve_key_table_hints(table_sets []&Set, root_set &Set, include_root bool) []KeyHintEntry {
	mut seen := []Trigger{}
	mut entries := []KeyHintEntry{}
	mut shadowed_by_catch_all := false
	for i := table_sets.len - 1; i >= 0; i-- {
		tbl := table_sets[i]
		if isnil(tbl) {
			continue
		}
		append_set_hints(tbl, true, mut seen, mut entries)
		if set_has_catch_all(tbl) {
			shadowed_by_catch_all = true
			break
		}
	}
	if include_root && !shadowed_by_catch_all && !isnil(root_set) {
		append_set_hints(root_set, false, mut seen, mut entries)
	}
	sort_key_hints(mut entries)
	return entries
}

fn set_has_catch_all(set &Set) bool {
	for entry in set.bindings {
		if entry.trigger.key is TriggerKeyCatchAll && entry.trigger.mods.empty() {
			return true
		}
	}
	return false
}

fn trigger_already_seen(seen []Trigger, candidate Trigger) bool {
	for t in seen {
		if t.folded_equal(candidate) {
			return true
		}
	}
	return false
}

fn append_set_hints(set &Set, is_table bool, mut seen []Trigger, mut out []KeyHintEntry) {
	if isnil(set) {
		return
	}
	// A modified catch-all masks the same modifiers in outer tables, but
	// explicit bindings in its own table still take priority.
	inner_count := seen.len
	for entry in set.bindings {
		if trigger_already_seen(seen, entry.trigger)
			|| seen[..inner_count].any(it.key is TriggerKeyCatchAll && it.mods == entry.trigger.mods) {
			continue
		}
		seen << entry.trigger
		label, is_prefix, child_count := format_set_value_hint(entry.value)
		out << KeyHintEntry{
			key:            entry.trigger.format()
			label:          label
			is_prefix:      is_prefix
			child_count:    child_count
			is_table_entry: is_table
		}
	}
}

fn format_set_value_hint(value SetValue) (string, bool, int) {
	return match value {
		Leader {
			count := if isnil(value.set) { 0 } else { count_leaf_bindings(value.set) }
			label := if count == 1 {
				'+1 binding'
			} else {
				'+${count} bindings'
			}
			label, true, count
		}
		Leaf {
			value.action.format(), false, 0
		}
		LeafChained {
			if value.actions.len == 0 {
				return 'noop', false, 0
			}
			mut parts := []string{cap: value.actions.len}
			for act in value.actions {
				parts << act.format()
			}
			parts.join(' + '), false, 0
		}
	}
}

fn count_leaf_bindings(set &Set) int {
	if isnil(set) {
		return 0
	}
	mut total := 0
	for entry in set.bindings {
		match entry.value {
			Leader {
				total += count_leaf_bindings(entry.value.set)
			}
			Leaf, LeafChained {
				total++
			}
		}
	}
	return total
}

fn sort_key_hints(mut entries []KeyHintEntry) {
	entries.sort_with_compare(fn (a &KeyHintEntry, b &KeyHintEntry) int {
		a_catch := a.key == 'catch_all'
		b_catch := b.key == 'catch_all'
		if a_catch != b_catch {
			return if a_catch { 1 } else { -1 }
		}
		if a.key < b.key {
			return -1
		}
		if a.key > b.key {
			return 1
		}
		return 0
	})
}

// KeyHintController manages delayed visibility and cancellation for multi-key
// shortcut and key-table continuation hints.
pub struct KeyHintController {
pub mut:
	delay_ns         u64 = default_multi_key_hint_delay_ns
	pending_since_ns i64
	active           bool
	visible          bool
	prefix_triggers  []string
	table_name       string
	entries          []KeyHintEntry
}

pub fn (c &KeyHintController) enabled() bool {
	return c.delay_ns > 0
}

pub fn (c &KeyHintController) is_active() bool {
	return c.active
}

pub fn (c &KeyHintController) is_visible() bool {
	return c.visible
}

// next_deadline_ns returns the monotonic timestamp when hints should become
// visible, or none when disabled, idle, or already visible (zero wakeups).
pub fn (c &KeyHintController) next_deadline_ns() ?i64 {
	if !c.enabled() || !c.active || c.visible {
		return none
	}
	if c.delay_ns > u64(max_i64) || c.pending_since_ns > max_i64 - i64(c.delay_ns) {
		return max_i64
	}
	return c.pending_since_ns + i64(c.delay_ns)
}

// begin_sequence arms (or advances) hints for a leader key sequence.
// Returns false with zero allocations when disabled.
pub fn (mut c KeyHintController) begin_sequence(now_ns i64, trigger Trigger, set &Set) bool {
	if !c.enabled() || isnil(set) {
		c.cancel()
		return false
	}
	resolved := resolve_key_hints(set)
	if resolved.len == 0 {
		c.cancel()
		return false
	}
	if !c.active {
		c.prefix_triggers = []
	}
	c.prefix_triggers << trigger.format()
	c.entries = resolved
	c.pending_since_ns = now_ns
	c.active = true
	c.visible = false
	return true
}

// begin_table arms hints for the active key-table stack.
// Returns false with zero allocations when disabled.
pub fn (mut c KeyHintController) begin_table(now_ns i64, name string, table_sets []&Set, root_set &Set, include_root bool) bool {
	if !c.enabled() || table_sets.len == 0 {
		c.cancel()
		return false
	}
	resolved := resolve_key_table_hints(table_sets, root_set, include_root)
	if resolved.len == 0 {
		c.cancel()
		return false
	}
	c.table_name = name
	c.prefix_triggers = []
	c.entries = resolved
	c.pending_since_ns = now_ns
	c.active = true
	c.visible = false
	return true
}

// tick checks whether the configured delay has elapsed. Returns true only on
// the transition from hidden to visible.
pub fn (mut c KeyHintController) tick(now_ns i64) bool {
	if !c.enabled() || !c.active || c.visible {
		return false
	}
	if now_ns < c.pending_since_ns {
		return false
	}
	elapsed := u64(now_ns - c.pending_since_ns)
	if elapsed >= c.delay_ns {
		c.visible = true
		return true
	}
	return false
}

// cancel clears any pending or visible hint state immediately.
// Returns true if state was previously active or visible.
pub fn (mut c KeyHintController) cancel() bool {
	was := c.active || c.visible || c.entries.len > 0 || c.prefix_triggers.len > 0
		|| c.table_name.len > 0
	if !was { return false }
	c.pending_since_ns = 0
	c.active = false
	c.visible = false
	c.prefix_triggers = []
	c.table_name = ''
	c.entries = []
	return was
}

// snapshot returns an immutable overlay snapshot, or none when not visible.
pub fn (c &KeyHintController) snapshot() ?KeyHintSnapshot {
	if !c.visible || c.entries.len == 0 {
		return none
	}
	prefix_label := if c.prefix_triggers.len > 0 {
		'${c.prefix_triggers.join('>')}>'
	} else {
		''
	}
	return KeyHintSnapshot{
		visible:      true
		prefix_label: prefix_label
		table_name:   c.table_name
		entries:      c.entries.clone()
	}
}
