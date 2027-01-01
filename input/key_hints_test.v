module input

fn make_trigger(spec string) Trigger {
	return Trigger.parse(spec) or { panic('failed to parse trigger ${spec}: ${err}') }
}

fn make_binding_set(specs []string) Set {
	mut s := Set{}
	for spec in specs {
		s.parse_and_put(spec) or { panic('failed to parse binding ${spec}: ${err}') }
	}
	return s
}

fn test_resolve_key_hints_nested_and_chained_actions() {
	s := make_binding_set([
		'ctrl+a>n=new_window',
		'ctrl+a>s=new_split:right',
		'ctrl+a>w>h=goto_split:left',
		'ctrl+a>w>l=goto_split:right',
		'ctrl+a>c=copy_to_clipboard',
		'chain=clear_screen',
	])

	root_entry := s.get(make_trigger('ctrl+a')) or { panic('expected ctrl+a leader') }
	assert root_entry.value is Leader
	leader := root_entry.value as Leader

	hints := resolve_key_hints(leader.set)
	assert hints.len == 4
	assert hints[0].key == 'c'
	assert hints[0].label == 'copy_to_clipboard:mixed + clear_screen'
	assert !hints[0].is_prefix
	assert hints[1].key == 'n'
	assert hints[1].label == 'new_window'
	assert hints[2].key == 's'
	assert hints[2].label == 'new_split:right'
	assert hints[3].key == 'w'
	assert hints[3].is_prefix
	assert hints[3].child_count == 2
	assert hints[3].label == '+2 bindings'
}

fn test_resolve_key_table_hints_precedence_and_shadowing() {
	root := make_binding_set([
		'h=text:root_h',
		'x=new_window',
	])
	outer := make_binding_set([
		'h=resize_split:left,10',
		'l=resize_split:right,10',
	])
	inner := make_binding_set([
		'h=goto_split:left',
	])

	hints := resolve_key_table_hints([&outer, &inner], &root, true)
	assert hints.len == 3
	// Inner table wins for `h`.
	assert hints[0].key == 'h'
	assert hints[0].label == 'goto_split:left'
	assert hints[0].is_table_entry
	// Outer table contributes non-shadowed `l`.
	assert hints[1].key == 'l'
	assert hints[1].label == 'resize_split:right,10'
	assert hints[1].is_table_entry
	// Root contributes non-shadowed `x`.
	assert hints[2].key == 'x'
	assert hints[2].label == 'new_window'
	assert !hints[2].is_table_entry

	// Catch-all in inner table shadows outer/root entries.
	inner_catch := make_binding_set([
		'h=goto_split:left',
		'catch_all=ignore',
	])
	shadowed := resolve_key_table_hints([&outer, &inner_catch], &root, true)
	assert shadowed.len == 2
	assert shadowed[0].key == 'h'
	assert shadowed[1].key == 'catch_all'
}

fn test_resolve_key_hints_deduplicates_folded_triggers() {
	mut s := Set{}
	s.bindings << SetEntry{
		trigger: make_trigger('a')
		value:   Leaf{ action: ActionNewWindow{} }
	}
	// Duplicate entry appended later is shadowed by the first match in Set.get().
	s.bindings << SetEntry{
		trigger: make_trigger('a')
		value:   Leaf{ action: ActionClearScreen{} }
	}
	hints := resolve_key_hints(&s)
	assert hints.len == 1
	assert hints[0].label == 'new_window'
}

fn test_key_hint_controller_delay_cancel_and_overlay_lines() {
	s := make_binding_set([
		'ctrl+w>h=goto_split:left',
		'ctrl+w>j=goto_split:down',
		'ctrl+w>k=goto_split:up',
		'ctrl+w>l=goto_split:right',
	])
	leader := (s.get(make_trigger('ctrl+w')) or { panic('missing leader') }).value as Leader

	mut ctrl := KeyHintController{
		delay_ns: 200_000_000 // 200ms
	}
	assert ctrl.enabled()
	assert ctrl.next_deadline_ns() == none
	assert ctrl.snapshot() == none

	assert ctrl.begin_sequence(1_000_000_000, make_trigger('ctrl+w'), leader.set)
	assert ctrl.is_active()
	assert !ctrl.is_visible()
	assert (ctrl.next_deadline_ns() or { 0 }) == 1_200_000_000

	// Before delay elapses: still hidden.
	assert !ctrl.tick(1_150_000_000)
	assert !ctrl.is_visible()
	assert ctrl.snapshot() == none

	// At delay: transitions to visible and clears next deadline.
	assert ctrl.tick(1_200_000_000)
	assert ctrl.is_visible()
	assert ctrl.next_deadline_ns() == none
	// Subsequent ticks do not re-trigger transition.
	assert !ctrl.tick(1_500_000_000)

	snap := ctrl.snapshot() or { panic('expected visible snapshot') }
	assert snap.prefix_label == 'ctrl+w>'
	lines := snap.format_overlay_lines(2)
	assert lines.len == 4
	assert lines[0] == 'ctrl+w>'
	assert lines[1].starts_with('h  goto_split:left')
	assert lines[2].starts_with('j  goto_split:down')
	assert lines[3] == '+2 more'

	// Cancel immediately clears state.
	assert ctrl.cancel()
	assert !ctrl.is_active()
	assert !ctrl.is_visible()
	assert ctrl.snapshot() == none
	assert ctrl.next_deadline_ns() == none
	assert !ctrl.cancel()
}

fn test_key_hint_controller_disabled_zero_work() {
	s := make_binding_set([
		'ctrl+w>h=goto_split:left',
	])
	leader := (s.get(make_trigger('ctrl+w')) or { panic('missing leader') }).value as Leader

	mut ctrl := KeyHintController{
		delay_ns: 0
	}
	assert !ctrl.enabled()
	assert !ctrl.begin_sequence(100, make_trigger('ctrl+w'), leader.set)
	assert !ctrl.is_active()
	assert !ctrl.is_visible()
	assert ctrl.next_deadline_ns() == none
	assert !ctrl.tick(1_000_000_000)
	assert ctrl.snapshot() == none
}

fn test_key_hint_controller_table_transitions() {
	root := make_binding_set(['ctrl+x=new_window'])
	resize := make_binding_set([
		'h=resize_split:left,10',
		'escape=deactivate_key_table',
	])
	mut ctrl := KeyHintController{
		delay_ns: 100_000_000
	}
	assert ctrl.begin_table(500, 'resize', [&resize], &root, false)
	assert ctrl.tick(100_000_500)
	snap := ctrl.snapshot() or { panic('expected table snapshot') }
	assert snap.table_name == 'resize'
	lines := snap.format_overlay_lines(10)
	assert lines[0] == '[resize]'
	assert lines.len == 3
}

fn test_modified_catch_all_only_shadows_matching_outer_modifiers() {
	outer := make_binding_set(['ctrl+x=new_window', 'x=clear_screen'])
	inner := make_binding_set(['ctrl+catch_all=ignore', 'ctrl+n=new_tab'])
	hints := resolve_key_table_hints([&outer, &inner], &outer, false)
	assert hints.len == 3
	assert hints.any(it.key == 'x')
	assert hints.any(it.key == 'ctrl+n')
	assert !hints.any(it.key == 'ctrl+x')
}

fn test_hint_deadline_saturates_instead_of_wrapping() {
	c := KeyHintController{active: true, pending_since_ns: 42, delay_ns: max_u64}
	assert c.next_deadline_ns()? == max_i64
}
