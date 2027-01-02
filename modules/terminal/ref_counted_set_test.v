module terminal

// Tests for RefCountedSet.
//
// Source: ref_counted_set.zig tests (implicit via main.zig test block)
//
// These tests verify the basic operations of the reference-counted set:
// add, lookup, use, release, and ref counting behavior.

// Test creating a layout with zero capacity.
fn test_rcs_layout_zero() {
	l := RefCountedSetLayout.init(0)
	assert l.cap == 0
	assert l.table_cap == 0
	assert l.total_size == 0
}

fn test_rcs_zero_capacity_add_reports_out_of_memory() {
	mut set := RefCountedSet.init(RefCountedSetLayout.init(0))
	assert set.lookup(CellStyle{}) == none
	set.add(CellStyle{}) or {
		assert err.msg() == 'out of memory'
		return
	}
	assert false, 'zero-capacity add unexpectedly succeeded'
}

// Test creating a layout with a small capacity.
fn test_rcs_layout_small() {
	l := RefCountedSetLayout.init(8)
	// table_cap should be rounded up to next power of 2 (8)
	assert l.table_cap == 8
	// items cap should be load_factor * table_cap
	assert l.cap > 0
	assert l.total_size > 0
}

fn test_rcs_layout_matches_ghostty_style_set_item_layout() {
	l := RefCountedSetLayout.init(16)
	assert l.table_cap == 16
	assert l.cap == 13
	assert l.items_start == 32
	assert l.total_size == 500
}

// Test creating an empty set.
fn test_rcs_init_empty() {
	l := RefCountedSetLayout.init(16)
	s := RefCountedSet.init(l)
	assert s.count() == 0
	assert s.next_id == 1
}

// Test adding an item to the set.
fn test_rcs_add() {
	l := RefCountedSetLayout.init(32)
	mut s := RefCountedSet.init(l)

	style := CellStyle{}
	id := s.add(style) or {
		assert false, 'add failed: ${err}'
		return
	}
	assert id > 0
	assert s.count() == 1
	assert s.ref_count(id) == 1
}

// Test that adding the same item returns the same ID with incremented ref count.
fn test_rcs_add_duplicate() {
	l := RefCountedSetLayout.init(32)
	mut s := RefCountedSet.init(l)

	style := CellStyle{}
	id1 := s.add(style) or {
		assert false, 'add failed'
		return
	}
	id2 := s.add(style) or {
		assert false, 'add failed'
		return
	}
	assert id1 == id2
	assert s.ref_count(id1) == 2
	assert s.count() == 1
}

// Test adding different items gets different IDs.
fn test_rcs_add_different() {
	l := RefCountedSetLayout.init(32)
	mut s := RefCountedSet.init(l)

	style1 := CellStyle{}
	style2 := CellStyle{
		flags: StyleFlags.init(true, false, false, false, false, false, false, false, .none)
	}

	id1 := s.add(style1) or {
		assert false, 'add failed'
		return
	}
	id2 := s.add(style2) or {
		assert false, 'add failed'
		return
	}
	assert id1 != id2
	assert s.count() == 2
}

// Test lookup finds existing items.
fn test_rcs_lookup() {
	l := RefCountedSetLayout.init(32)
	mut s := RefCountedSet.init(l)

	style := CellStyle{
		flags: StyleFlags.init(false, true, false, false, false, false, false, false, .none)
	}
	id := s.add(style) or {
		assert false, 'add failed'
		return
	}

	found := s.lookup(style) or {
		assert false, 'lookup should find the item'
		return
	}
	assert found == id
}

// Test lookup returns none for missing items.
fn test_rcs_lookup_missing() {
	l := RefCountedSetLayout.init(32)
	mut s := RefCountedSet.init(l)

	style := CellStyle{}
	result := s.lookup(style)
	assert result == none
}

// Test use_item increments the ref count.
fn test_rcs_use() {
	l := RefCountedSetLayout.init(32)
	mut s := RefCountedSet.init(l)

	style := CellStyle{}
	id := s.add(style) or {
		assert false, 'add failed'
		return
	}
	assert s.ref_count(id) == 1

	s.use_item(id)
	assert s.ref_count(id) == 2
}

// Test release decrements the ref count.
fn test_rcs_release() {
	l := RefCountedSetLayout.init(32)
	mut s := RefCountedSet.init(l)

	style := CellStyle{}
	id := s.add(style) or {
		assert false, 'add failed'
		return
	}
	assert s.ref_count(id) == 1
	assert s.count() == 1

	s.release(id)
	assert s.ref_count(id) == 0
	assert s.count() == 0
}

// Test get returns the stored value.
fn test_rcs_get() {
	l := RefCountedSetLayout.init(32)
	mut s := RefCountedSet.init(l)

	style := CellStyle{
		flags: StyleFlags.init(true, false, false, false, false, false, false, false, .single)
	}
	id := s.add(style) or {
		assert false, 'add failed'
		return
	}

	got := s.get(id)
	assert got.flags.bold() == true
	assert got.flags.underline() == .single
}

// Test capacity_for_count calculation.
fn test_rcs_capacity_for_count() {
	assert rcs_capacity_for_count(0) == 0
	// For n items we need at least (n+1)/load_factor capacity
	c := rcs_capacity_for_count(10)
	assert c >= 11 // at least n+1
}

// Test ceil_power_of_two helper.
fn test_rcs_ceil_power_of_two() {
	assert rcs_ceil_power_of_two(1) == 1
	assert rcs_ceil_power_of_two(2) == 2
	assert rcs_ceil_power_of_two(3) == 4
	assert rcs_ceil_power_of_two(5) == 8
	assert rcs_ceil_power_of_two(8) == 8
	assert rcs_ceil_power_of_two(9) == 16
}

// Test use_multiple increments by n.
fn test_rcs_use_multiple() {
	l := RefCountedSetLayout.init(32)
	mut s := RefCountedSet.init(l)

	style := CellStyle{}
	id := s.add(style) or {
		assert false, 'add failed'
		return
	}
	s.use_multiple(id, 5)
	assert s.ref_count(id) == 6 // 1 from add + 5 from use_multiple
}

// Test release_multiple decrements by n.
fn test_rcs_release_multiple() {
	l := RefCountedSetLayout.init(32)
	mut s := RefCountedSet.init(l)

	style := CellStyle{}
	id := s.add(style) or {
		assert false, 'add failed'
		return
	}
	s.use_multiple(id, 4) // ref = 5
	s.release_multiple(id, 3) // ref = 2
	assert s.ref_count(id) == 2
	assert s.count() == 1

	s.release_multiple(id, 2) // ref = 0
	assert s.ref_count(id) == 0
	assert s.count() == 0
}

fn test_rcs_add_with_id_reuses_dead_slot() {
	l := RefCountedSetLayout.init(32)
	mut set := RefCountedSet.init(l)
	first := set.add(CellStyle{})!
	set.release(first)

	replacement := CellStyle{
		flags: StyleFlags.init(true, false, false, false, false, false, false, false, .none)
	}
	result := set.add_with_id(replacement, first)!
	assert result.used_requested
	assert result.id == first
	assert set.lookup(replacement) or { panic('replacement missing') } == first
	assert set.ref_count(first) == 1
	assert set.count() == 1
}

// Ghostty permits a u16-backed set to use a 65,536-bucket table. Keep the
// table capacity full-width when deciding whether a dead item's bucket is
// valid; narrowing 65,536 to u16 turns it into zero and leaves a stale table
// entry behind when the ID is reused.
fn test_rcs_maximum_table_capacity_reuses_dead_slot() {
	l := RefCountedSetLayout.init(65536)
	assert l.table_cap == 65536
	mut set := RefCountedSet.init(l)
	first := set.add(CellStyle{})!
	set.release(first)

	replacement := CellStyle{
		flags: StyleFlags.init(true, false, false, false, false, false, false, false, .none)
	}
	result := set.add_with_id(replacement, first)!
	assert result.used_requested
	assert result.id == first
	mut references := 0
	for id in set.hash_table {
		if id == first {
			references++
		}
	}
	assert references == 1
	assert set.lookup(CellStyle{}) == none
	assert set.lookup(replacement) or { panic('replacement missing') } == first
}

fn test_rcs_add_with_id_reuses_matching_live_slot() {
	l := RefCountedSetLayout.init(32)
	mut set := RefCountedSet.init(l)
	style := CellStyle{
		flags: StyleFlags.init(false, true, false, false, false, false, false, false, .none)
	}
	id := set.add(style)!

	result := set.add_with_id(style, id)!
	assert result.used_requested
	assert result.id == id
	assert set.ref_count(id) == 2
	assert set.count() == 1
}

fn test_rcs_add_with_id_falls_back_when_requested_slot_is_live() {
	l := RefCountedSetLayout.init(32)
	mut set := RefCountedSet.init(l)
	first := set.add(CellStyle{})!
	second_style := CellStyle{
		flags: StyleFlags.init(false, false, false, false, false, false, false, false, .single)
	}

	result := set.add_with_id(second_style, first)!
	assert !result.used_requested
	second := result.id
	assert second != first
	assert set.lookup(second_style) or { panic('second style missing') } == second
	assert set.count() == 2
}

// Ghostty carries the displaced item itself while Robin Hood probing, so its
// PSL is incremented in-place before it is stored in the next bucket. Exercise
// the equivalent path with two values sharing a bucket and one value beginning
// in the following bucket.
fn test_rcs_robin_hood_displacement_updates_stored_psl() {
	l := RefCountedSetLayout.init(16)
	mut styles_by_bucket := [][]CellStyle{len: int(l.table_cap)}
	for palette_index in 0 .. 256 {
		style := CellStyle{
			fg_color: StyleColorPalette{ index: u8(palette_index) }
		}
		bucket := int(style.hash() & u64(l.table_mask))
		styles_by_bucket[bucket] << style
	}

	mut start_bucket := -1
	for bucket in 0 .. int(l.table_cap) {
		next_bucket := (bucket + 1) & int(l.table_mask)
		if styles_by_bucket[bucket].len >= 2 && styles_by_bucket[next_bucket].len >= 1 {
			start_bucket = bucket
			break
		}
	}
	assert start_bucket >= 0

	next_bucket := (start_bucket + 1) & int(l.table_mask)
	first := styles_by_bucket[start_bucket][0]
	displaced := styles_by_bucket[next_bucket][0]
	colliding := styles_by_bucket[start_bucket][1]

	mut set := RefCountedSet.init(l)
	first_id := set.add(first)!
	displaced_id := set.add(displaced)!
	colliding_id := set.add(colliding)!

	assert set.lookup(first) or { panic('first style missing') } == first_id
	assert set.lookup(colliding) or { panic('colliding style missing') } == colliding_id
	assert set.items[displaced_id].meta.psl == 1
	assert set.lookup(displaced) or { panic('displaced style missing') } == displaced_id
}

fn test_rcs_reclaims_dead_ids_in_place_without_needs_rehash() {
	l := RefCountedSetLayout.init(16)
	mut set := RefCountedSet.init(l)
	mut ids := []u16{}
	max_items := int(l.cap) - 1
	for i in 0 .. max_items {
		s := CellStyle{
			fg_color: StyleColorPalette{ index: u8(i + 1) }
		}
		ids << set.add(s)!
	}

	// Release >10% of slots at low indices so next_id stays at cap.
	set.release(ids[0])
	set.release(ids[1])
	extra := CellStyle{
		fg_color: StyleColorRgb{ rgb: RGB{ r: 250, g: 100, b: 50 } }
	}
	reused := set.add(extra)!
	assert reused == ids[0]
	assert set.lookup(extra) or { panic('reused style missing') } == reused
	assert set.ref_count(reused) == 1
}
