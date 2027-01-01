module terminal

import encoding.base64
import os


fn make_graphics_terminal() !Terminal {
	mut t := Terminal.init(Options{
		rows: 5
		cols: 5
	})!
	t.width_px = 50
	t.height_px = 100
	return t
}

fn add_graphics_scroll_placement(mut t Terminal, id u32, row u32, col u32, rows u32) ! {
	t.screens.active.cursor_absolute(col, row)
	cmd := CommandParser.parse_string('a=T,f=24,i=${id},s=1,v=4,c=2,r=${rows},C=1;////////////////')!
	response := kitty_graphics_execute(mut t, &cmd) or { return error('expected placement response') }
	assert response.ok()
}

fn graphics_placement_row(t &Terminal, id u32) !u32 {
	screen := t.screens.active
	for entry in screen.kitty_images.placements {
		if entry.key.image_id == id {
			location := entry.value.location as PlacementPin
			point := screen.pages.point_from_pin(.active, *location.pin) or {
				return error('placement is outside the active screen')
			}
			return point.coord().y
		}
	}
	return error('placement was removed')
}

fn test_graphics_cursor_ends_at_the_last_image_row_and_wraps_at_the_edge() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	mut screen := t.screens.active

	t.set_cursor_pos(2, 2)
	tall := CommandParser.parse_string('a=T,f=24,i=1,s=1,v=1,c=2,r=2;////')!
	reply := kitty_graphics_execute(mut t, &tall) or { return error('expected transmit response') }
	assert reply.ok()
	assert screen.cursor.x == 3 && screen.cursor.y == 2

	t.set_cursor_pos(2, 4)
	edge := CommandParser.parse_string('a=p,i=1,c=2,r=1')!
	edge_reply := kitty_graphics_execute(mut t, &edge) or { return error('expected display response') }
	assert edge_reply.ok()
	assert screen.cursor.x == 0 && screen.cursor.y == 2
	assert !screen.cursor.pending_wrap

	t.set_cursor_pos(5, 2)
	bottom_reply := kitty_graphics_execute(mut t, &edge) or { return error('expected display response') }
	assert bottom_reply.ok()
	assert screen.cursor.x == 3 && screen.cursor.y == 4
	assert screen.pages.total_rows == 5
}

fn test_graphics_cursor_uses_absolute_columns_with_origin_mode() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	t.set_top_and_bottom_margin(2, 4)
	t.modes.set(.enable_left_and_right_margin, true)
	t.set_left_and_right_margin(2, 4)
	t.modes.set(.origin, true)
	t.set_cursor_pos(1, 1)

	move := CommandParser.parse_string('a=T,f=24,i=1,s=1,v=1,c=1,r=2;////')!
	reply := kitty_graphics_execute(mut t, &move) or { return error('expected transmit response') }
	assert reply.ok()
	screen := t.screens.active
	assert screen.cursor.x == 2 && screen.cursor.y == 2

	stay := CommandParser.parse_string('a=p,i=1,c=2,r=2,C=1')!
	stay_reply := kitty_graphics_execute(mut t, &stay) or { return error('expected display response') }
	assert stay_reply.ok()
	assert screen.cursor.x == 2 && screen.cursor.y == 2
}

fn test_graphics_cursor_limits_scrolling_for_tall_placements() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	t.set_cursor_pos(5, 3)
	tall := CommandParser.parse_string('a=T,f=24,i=1,s=1,v=1,c=1,r=30;////')!
	reply := kitty_graphics_execute(mut t, &tall) or { return error('expected transmit response') }
	assert reply.ok()
	screen := t.screens.active
	assert screen.cursor.x == 3 && screen.cursor.y == 4
	assert screen.pages.total_rows == 10
}

fn test_graphics_scroll_respects_rectangular_margins() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	t.set_top_and_bottom_margin(2, 4)
	t.modes.set(.enable_left_and_right_margin, true)
	t.set_left_and_right_margin(2, 4)
	add_graphics_scroll_placement(mut t, 1, 2, 1, 1)!
	add_graphics_scroll_placement(mut t, 2, 2, 0, 1)!
	add_graphics_scroll_placement(mut t, 3, 2, 3, 1)!

	t.scroll_up(1)!
	assert graphics_placement_row(&t, 1)! == 1
	assert graphics_placement_row(&t, 2)! == 2
	assert graphics_placement_row(&t, 3)! == 2

	t.set_cursor_pos(2, 2)
	t.reverse_index()
	assert graphics_placement_row(&t, 1)! == 2
	assert graphics_placement_row(&t, 2)! == 2
	assert graphics_placement_row(&t, 3)! == 2
}

fn test_graphics_scroll_clips_the_source_and_keeps_the_image() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	t.set_top_and_bottom_margin(2, 4)
	add_graphics_scroll_placement(mut t, 1, 1, 0, 2)!
	add_graphics_scroll_placement(mut t, 2, 2, 3, 2)!

	t.set_cursor_pos(4, 1)
	t.index()!
	assert graphics_placement_row(&t, 1)! == 1
	assert graphics_placement_row(&t, 2)! == 1
	storage := &t.screens.active.kitty_images
	first := storage.placements[0].value
	assert first.rows == 1
	assert first.source_y == 2
	assert first.source_height == 2

	t.scroll_down(2)
	assert graphics_placement_row(&t, 1)! == 3
	assert graphics_placement_row(&t, 2)! == 3
	second := storage.placements[1].value
	assert second.rows == 1
	assert second.source_y == 0
	assert second.source_height == 2

	t.scroll_down(1)
	assert storage.placement_count() == 0
	assert storage.image_count() == 2
}

fn test_graphics_scroll_into_history_preserves_placements_below_margin() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	t.set_top_and_bottom_margin(1, 4)
	add_graphics_scroll_placement(mut t, 1, 2, 1, 1)!
	add_graphics_scroll_placement(mut t, 2, 4, 1, 1)!

	t.scroll_up(2)!
	assert graphics_placement_row(&t, 1)! == 0
	assert graphics_placement_row(&t, 2)! == 4
}

fn test_graphics_placement_overwrite_releases_the_old_anchor() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	tracked := t.screens.active.pages.count_tracked_pins()
	storage := &t.screens.active.kitty_images

	transmit := CommandParser.parse_string('a=T,f=24,i=1,p=4,s=1,v=1,c=1,r=1,C=1;////')!
	first := kitty_graphics_execute(mut t, &transmit) or { return error('expected response') }
	assert first.ok()

	move := CommandParser.parse_string('a=p,i=1,p=4,c=2,r=2,C=1')!
	for row in u32(2) .. u32(5) {
		t.set_cursor_pos(row, 2)
		response := kitty_graphics_execute(mut t, &move) or { return error('expected response') }
		assert response.ok()
		assert storage.placement_count() == 1
		assert t.screens.active.pages.count_tracked_pins() == tracked + 1
		assert graphics_placement_row(&t, 1)! == row - 1
		assert storage.placements[0].value.rows == 2
	}

	virtual := CommandParser.parse_string('a=p,i=1,p=4,c=2,r=2,U=1')!
	response := kitty_graphics_execute(mut t, &virtual) or { return error('expected response') }
	assert response.ok()
	assert storage.placement_count() == 1
	assert storage.placements[0].value.location is PlacementVirtual
	assert t.screens.active.pages.count_tracked_pins() == tracked
}

fn test_graphics_relative_placement_follows_parent_and_cascades_removal() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	storage := &t.screens.active.kitty_images
	tracked := t.screens.active.pages.count_tracked_pins()
	root := CommandParser.parse_string('a=T,f=24,i=1,p=1,s=1,v=1,c=1,r=1,C=1;////')!
	assert (t.kitty_graphics(&root) or { panic('expected root response') }).ok()
	t.set_cursor_pos(3, 4)
	child := CommandParser.parse_string('a=T,f=24,i=2,p=1,P=1,Q=1,H=-2,V=1,s=1,v=1,c=1,r=1;////')!
	grandchild := CommandParser.parse_string('a=T,f=24,i=3,p=1,P=2,H=3,V=-2,s=1,v=1,c=1,r=1;////')!
	for command in [child, grandchild] {
		assert (t.kitty_graphics(&command) or { panic('expected relative placement response') }).ok()
	}
	assert t.screens.active.cursor.x == 3
	assert t.screens.active.cursor.y == 2
	assert t.screens.active.pages.count_tracked_pins() == tracked + 1

	move := CommandParser.parse_string('a=p,i=1,p=1,c=1,r=1,C=1')!
	assert (t.kitty_graphics(&move) or { panic('expected move response') }).ok()
	assert storage.placement_count() == 3
	location := storage.placements[2].value.location as PlacementRelative
	chain := storage.resolve_relative_chain(location) or { panic('expected relative chain') }
	pin := (chain.root.value.location as PlacementPin).pin
	assert chain.root.key.image_id == 1
	assert pin.x == 3
	assert graphics_placement_row(&t, 1)! == 2
	assert chain.column_offset == 1
	assert chain.row_offset == -1

	remove := CommandParser.parse_string('a=d,d=i,i=1,p=1')!
	assert t.kitty_graphics(&remove) == none
	assert storage.placement_count() == 0
	assert storage.image_count() == 3
	assert t.screens.active.pages.count_tracked_pins() == tracked

	assert (t.kitty_graphics(&move) or { panic('expected replacement response') }).ok()
	assert storage.placement_count() == 1
	for command in ['a=p,i=2,p=1,P=1', 'a=p,i=3,p=1,P=2'] {
		cmd := CommandParser.parse_string(command)!
		assert (t.kitty_graphics(&cmd) or { panic('expected relative placement response') }).ok()
	}
	free := CommandParser.parse_string('a=d,d=I,i=1,p=1')!
	assert t.kitty_graphics(&free) == none
	assert storage.placement_count() == 0
	assert storage.image_count() == 0
}

fn test_graphics_relative_placement_validates_parent_links() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	root := CommandParser.parse_string('a=T,f=24,i=1,p=1,s=1,v=1,c=1,r=1,C=1;////')!
	assert (t.kitty_graphics(&root) or { panic('expected root response') }).ok()
	for id in 2 .. 10 {
		cmd := CommandParser.parse_string('a=p,i=1,p=${id},P=1,Q=${id - 1}')!
		assert (t.kitty_graphics(&cmd) or { panic('expected relative placement response') }).ok()
	}
	for request, expected in {
		'a=p,i=1,p=11,P=2': 'ENOPARENT: parent image not found'
		'a=p,i=1,p=11,P=1,Q=22': 'ENOPARENT: parent placement not found'
		'a=p,i=1,p=2,P=1,Q=2': 'EINVAL: placement cannot be its own parent'
		'a=p,i=1,p=1,P=1,Q=2': 'ECYCLE: parent chain creates a cycle'
		'a=p,i=1,p=10,P=1,Q=9': 'ETOODEEP: parent chain too deep'
	} {
		cmd := CommandParser.parse_string(request)!
		response := t.kitty_graphics(&cmd) or { panic('expected relative placement error') }
		assert response.message == expected
	}
	assert t.screens.active.kitty_images.placement_count() == 9
}

fn test_graphics_erase_scrollback_removes_history_anchors() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	tracked := t.screens.active.pages.count_tracked_pins()
	mut storage := &t.screens.active.kitty_images
	add_graphics_scroll_placement(mut t, 1, 0, 1, 1)!
	add_graphics_scroll_placement(mut t, 2, 3, 1, 1)!
	virtual := CommandParser.parse_string('a=p,i=1,p=7,c=1,r=1,U=1')!
	response := kitty_graphics_execute(mut t, &virtual) or { return error('expected response') }
	assert response.ok()
	t.set_cursor_pos(5, 1)
	t.index()!

	assert storage.placement_count() == 3
	assert t.screens.active.pages.total_rows == 6
	t.erase_display(.scrollback, false)
	assert storage.placement_count() == 2
	assert storage.image_count() == 2
	assert t.screens.active.pages.total_rows == 5
	assert t.screens.active.pages.count_tracked_pins() == tracked + 1
	assert graphics_placement_row(&t, 2)! == 2
	assert storage.get_placement(PlacementKey{
		image_id:     1
		placement_id: PlacementId.init(.external, 7)
	}) != none

	// Clearing history can expose an active placement when the viewport
	// is scrolled up, even if no placement is removed this time.
	t.index()!
	t.screens.active.scroll(ScrollTop{})
	assert !t.screens.active.viewport_is_bottom()
	storage.dirty = false
	t.erase_display(.scrollback, false)
	assert t.screens.active.viewport_is_bottom()
	assert storage.dirty
	assert storage.placement_count() == 2
}

fn test_graphics_resize_without_scrollback_removes_dropped_anchors() ! {
	mut t := Terminal.init(Options{ rows: 3, cols: 10, max_scrollback: 0 })!
	defer { t.deinit() }
	t.width_px = 100
	t.height_px = 60
	t.print_string('one\ntwo\nthree')!
	add_graphics_scroll_placement(mut t, 1, 0, 1, 1)!
	add_graphics_scroll_placement(mut t, 2, 2, 1, 1)!

	t.resize(10, 2)!
	storage := &t.screens.active.kitty_images
	assert t.screens.active.pages.total_rows == 2
	assert storage.placement_count() == 1
	assert storage.image_count() == 2
	assert graphics_placement_row(&t, 2)! == 1
}

fn test_graphics_execute_persists_transmitted_image() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	cmd := CommandParser.parse_string('a=t,f=24,t=d,i=1,s=1,v=1;////')!
	response := kitty_graphics_execute(mut t, &cmd) or { panic('expected transmit response') }
	assert response.ok()
	assert response.id == 1

	storage := &t.screens.active.kitty_images
	assert storage.image_count() == 1
	image := storage.image_by_id(1) or { panic('expected transmitted image') }
	assert image.data == [u8(255), 255, 255]
}

fn test_graphics_retransmit_removes_placements_on_the_first_chunk() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	tracked := t.screens.active.pages.count_tracked_pins()
	storage := &t.screens.active.kitty_images

	for command in [
		'a=T,f=24,i=1,p=1,s=1,v=1,c=1,r=1,C=1;////',
		'a=p,i=1,p=2,c=1,r=1,C=1',
		'a=p,i=1,p=3,c=1,r=1,U=1',
		'a=T,f=24,i=2,p=1,s=1,v=1,c=1,r=1,C=1;/wAA',
	] {
		cmd := CommandParser.parse_string(command)!
		response := kitty_graphics_execute(mut t, &cmd) or { return error('expected response') }
		assert response.ok()
	}
	assert storage.placement_count() == 4
	assert t.screens.active.pages.count_tracked_pins() == tracked + 3

	first := CommandParser.parse_string('a=t,f=24,i=1,s=1,v=2,m=1;AP8A')!
	assert kitty_graphics_execute(mut t, &first) == none
	assert storage.placement_count() == 1
	assert storage.image_by_id(1) == none
	assert t.screens.active.pages.count_tracked_pins() == tracked + 1
	last := CommandParser.parse_string('m=0;AP8A')!
	reply := kitty_graphics_execute(mut t, &last) or { return error('expected transmit response') }
	assert reply.ok()
	assert storage.placement_count() == 1
	assert storage.placements[0].key.image_id == 2
	assert t.screens.active.pages.count_tracked_pins() == tracked + 1
	assert (storage.image_by_id(1) or { return error('expected replacement') }).data == [
		u8(0), 255, 0, 0, 255, 0,
	]

	t.set_cursor_pos(3, 3)
	place := CommandParser.parse_string('a=p,i=1,p=1,c=1,r=2,C=1')!
	placed := kitty_graphics_execute(mut t, &place) or { return error('expected display response') }
	assert placed.ok()
	assert graphics_placement_row(&t, 1)! == 2
}

fn test_graphics_delete_aborts_chunked_upload_and_allows_retry() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	storage := &t.screens.active.kitty_images
	first := CommandParser.parse_string('a=T,f=24,i=1,p=9,s=1,v=2,c=1,r=2,C=1,m=1;AP8A')!
	last := CommandParser.parse_string('m=0;AP8A')!
	assert t.kitty_graphics(&first) == none
	assert storage.loading != none

	delete := CommandParser.parse_string('a=d,d=i,i=99')!
	assert t.kitty_graphics(&delete) == none
	assert storage.loading == none
	assert t.kitty_graphics(&last) == none
	assert storage.image_count() == 0
	assert storage.placement_count() == 0

	assert t.kitty_graphics(&first) == none
	reply := t.kitty_graphics(&last) or { panic('expected transmit response') }
	assert reply.ok()
	assert reply.id == 1
	assert reply.placement_id == 9
	assert storage.loading == none
	assert storage.image_count() == 1
	assert storage.placement_count() == 1
}

fn test_graphics_chunked_upload_replies_keep_first_chunk_identifiers() ! {
	mut t := make_graphics_terminal()!
	defer { t.deinit() }
	first := CommandParser.parse_string('a=t,f=24,I=73,p=2,s=1,v=2,m=1;AP8A')!
	last := CommandParser.parse_string('m=0;AP8A')!
	assert t.kitty_graphics(&first) == none
	reply := t.kitty_graphics(&last) or { panic('expected transmit response') }
	assert reply.ok()
	assert reply.id > 0
	assert reply.image_number == 73
	assert reply.placement_id == 2

	longer := CommandParser.parse_string('a=t,f=24,i=128,p=3,s=1,v=3,m=1;AP8A')!
	assert t.kitty_graphics(&longer) == none
	failure := t.kitty_graphics(&last) or { panic('expected transmit error') }
	assert !failure.ok()
	assert failure.id == 128
	assert failure.placement_id == 3
	assert t.screens.active.kitty_images.loading == none
}

fn test_graphics_execute_reports_invalid_image_length_as_invalid_data() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	cmd := CommandParser.parse_string('a=t,f=24,t=d,i=1,s=2,v=2;////')!
	response := kitty_graphics_execute(mut t, &cmd) or { panic('expected transmit error') }
	assert !response.ok()
	assert response.message == 'EINVAL: invalid data'
}

fn test_graphics_execute_chunked_quiet_inheritance() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	// The first chunk suppresses successful responses with q=1.
	first := CommandParser.parse_string('a=t,f=24,t=d,i=1,s=1,v=2,m=1,q=1;////')!
	assert kitty_graphics_execute(mut t, &first) == none
	storage_loading := &t.screens.active.kitty_images
	assert storage_loading.loading != none

	// With q omitted, the final chunk inherits q=1 from the first chunk.
	last := CommandParser.parse_string('m=0;////')!
	assert kitty_graphics_execute(mut t, &last) == none
	storage := &t.screens.active.kitty_images
	assert storage.loading == none
	image := storage.image_by_id(1) or { panic('expected completed image') }
	assert image.data.len == 6
}

fn test_graphics_execute_chunked_q0_responds_on_final_chunk() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	first := CommandParser.parse_string('a=t,f=24,t=d,s=1,v=2,c=10,r=1,m=1,i=1,q=0;////')!
	assert kitty_graphics_execute(mut t, &first) == none

	last := CommandParser.parse_string('m=0;////')!
	response := kitty_graphics_execute(mut t, &last) or { panic('expected final response') }
	assert response.ok()
}

fn test_graphics_execute_chunk_can_increase_quiet_level() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	first := CommandParser.parse_string('a=t,f=24,t=d,s=1,v=2,c=10,r=1,m=1,i=1,q=0;////')!
	assert kitty_graphics_execute(mut t, &first) == none

	last := CommandParser.parse_string('m=0,q=1;////')!
	assert kitty_graphics_execute(mut t, &last) == none
}

fn test_graphics_execute_defaults_to_rgba() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	cmd := CommandParser.parse_string('a=t,t=d,i=1,s=1,v=2,c=10,r=1;///////////')!
	response := kitty_graphics_execute(mut t, &cmd) or { panic('expected transmit response') }
	assert response.ok()
	storage := &t.screens.active.kitty_images
	image := storage.image_by_id(1) or { panic('expected transmitted image') }
	assert image.format == .rgba
}

fn test_graphics_execute_accepts_extreme_protocol_integers() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	max_id := CommandParser.parse_string('a=p,i=4294967295')!
	max_id_response := kitty_graphics_execute(mut t, &max_id) or { panic('expected display error') }
	assert !max_id_response.ok()
	assert max_id_response.message == 'ENOENT: image not found'

	min_z := CommandParser.parse_string('a=p,i=1,z=-2147483648')!
	min_z_response := kitty_graphics_execute(mut t, &min_z) or { panic('expected display error') }
	assert !min_z_response.ok()
	assert min_z_response.message == 'ENOENT: image not found'
}

fn test_graphics_execute_implicit_transmits_do_not_respond() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	transmit := CommandParser.parse_string('a=t,f=24,t=d,s=1,v=2,c=10,r=1,i=0,I=0;////////')!
	assert kitty_graphics_execute(mut t, &transmit) == none

	transmit_display := CommandParser.parse_string('a=T,f=24,t=d,s=1,v=2,c=10,r=1,i=0,I=0;////////')!
	assert kitty_graphics_execute(mut t, &transmit_display) == none
}

fn test_graphics_quiet_inheritance_only_applies_to_transmissions() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	base := CommandParser.parse_string('a=t,f=24,t=d,i=1,s=1,v=1;////')!
	assert (kitty_graphics_execute(mut t, &base) or { panic('expected base response') }).ok()
	first_chunk := CommandParser.parse_string('a=t,f=24,t=d,i=2,s=1,v=2,m=1,q=1;////')!
	assert kitty_graphics_execute(mut t, &first_chunk) == none

	// A display issued while another image is loading uses its own q=0; it
	// must not inherit the in-progress transmission's q=1.
	display := CommandParser.parse_string('a=p,i=1,p=3,c=1,r=1,C=1')!
	response := kitty_graphics_execute(mut t, &display) or { panic('expected display response') }
	assert response.ok()
	assert response.id == 1
}

fn test_graphics_execute_display_and_delete_use_persistent_storage() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	transmit := CommandParser.parse_string('a=t,f=24,t=d,i=7,s=1,v=1;////')!
	assert (kitty_graphics_execute(mut t, &transmit) or { panic('expected transmit response') }).ok()

	unmatched := CommandParser.parse_string('a=d,d=I,i=7,p=9')!
	assert t.kitty_graphics(&unmatched) == none

	display := CommandParser.parse_string('a=p,i=7,p=9,c=1,r=1,C=1')!
	display_response := kitty_graphics_execute(mut t, &display) or { panic('expected display response') }
	assert display_response.ok()
	assert display_response.id == 7
	storage_after_display := &t.screens.active.kitty_images
	assert storage_after_display.placement_count() == 1

	delete_cmd := CommandParser.parse_string('a=d,d=I,i=7')!
	assert kitty_graphics_execute(mut t, &delete_cmd) == none
	storage_after_delete := &t.screens.active.kitty_images
	assert storage_after_delete.placement_count() == 0
	assert storage_after_delete.image_count() == 0
}

fn test_graphics_execute_respects_disabled_storage() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}
	t.screens.active.kitty_images.set_limit(mut t.screens.active, 0)

	query := CommandParser.parse_string('a=q,f=24,t=d,i=1,s=1,v=1;////')!
	assert kitty_graphics_execute(mut t, &query) == none
	storage := &t.screens.active.kitty_images
	assert !storage.enabled()
	assert storage.image_count() == 0
}

fn test_graphics_storage_follows_screen_reset_and_switch_lifecycle() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	transmit := CommandParser.parse_string('a=t,f=24,t=d,i=1,s=1,v=1;////')!
	assert (kitty_graphics_execute(mut t, &transmit) or { panic('expected transmit response') }).ok()
	mut primary_storage := &t.screens.active.kitty_images
	assert primary_storage.image_count() == 1

	// DEC RIS replaces the storage with a fresh one (so the limit returns
	// to its default) and leaves the renderer-facing dirty bit set.
	t.screens.active.reset()
	primary_storage = &t.screens.active.kitty_images
	assert primary_storage.image_count() == 0
	assert primary_storage.total_limit == ImageStorage{}.total_limit
	assert primary_storage.dirty

	primary_storage.dirty = false
	t.switch_screen(.alternate)!
	t.switch_screen(.primary)!
	primary_storage = &t.screens.active.kitty_images
	assert primary_storage.dirty
}

fn test_graphics_delete_visible_preserves_scrollback_and_unplaced_data() ! {
	for selector in ['a', 'A'] {
		mut t := make_graphics_terminal()!
		defer { t.deinit() }
		add_graphics_scroll_placement(mut t, 1, 0, 0, 1)!
		add_graphics_scroll_placement(mut t, 2, 0, 2, 2)!
		t.set_cursor_pos(5, 1)
		t.index()!
		add_graphics_scroll_placement(mut t, 3, 2, 0, 1)!
		transmit := CommandParser.parse_string('a=t,f=24,i=4,s=1,v=1;////')!
		assert (t.kitty_graphics(&transmit) or { panic('expected transmit response') }).ok()
		storage := &t.screens.active.kitty_images

		delete_visible := CommandParser.parse_string('a=d,d=${selector}')!
		assert t.kitty_graphics(&delete_visible) == none
		assert storage.placement_count() == 1
		assert storage.placements[0].key.image_id == 1
		assert storage.image_by_id(1) != none
		assert storage.image_by_id(4) != none
		assert storage.image_count() == if selector == 'A' { 2 } else { 4 }

		add_graphics_scroll_placement(mut t, 5, 2, 0, 1)!
		t.erase_display(.complete, false)
		assert storage.placement_count() == 1
		assert storage.placements[0].key.image_id == 1
		assert storage.image_count() == 1
	}
}

fn test_graphics_storage_follows_terminal_clear_and_scroll_lifecycle() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	transmit := CommandParser.parse_string('a=t,f=24,t=d,i=1,s=1,v=1;////')!
	assert (kitty_graphics_execute(mut t, &transmit) or { panic('expected transmit response') }).ok()
	display := CommandParser.parse_string('a=p,i=1,p=1,c=1,r=1,C=1')!
	assert (kitty_graphics_execute(mut t, &display) or { panic('expected display response') }).ok()
	mut storage := &t.screens.active.kitty_images
	assert storage.image_count() == 1
	assert storage.placement_count() == 1

	storage.dirty = false
	t.screens.active.scroll(ScrollTop{})
	assert storage.dirty

	t.erase_display(.complete, false)
	storage = &t.screens.active.kitty_images
	assert storage.placement_count() == 0
	assert storage.image_count() == 0
	assert storage.dirty
}

fn test_graphics_execute_rejects_non_direct_mediums_by_default() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	// Ensure a matching temporary file on disk is neither read nor unlinked.
	tmp := os.join_path(os.temp_dir(), 'tty-graphics-protocol-witty-sec-${os.getpid()}.data')
	os.write_file(tmp, 'AAA')!
	defer {
		os.rm(tmp) or {}
	}
	encoded_path := base64.encode_str(tmp)

	for medium in ['f', 't', 's'] {
		for action in ['t', 'T', 'q'] {
			cmd := CommandParser.parse_string('a=${action},f=24,t=${medium},i=9,s=1,v=1;${encoded_path}')!
			resp := kitty_graphics_execute(mut t, &cmd) or {
				return error('expected error response for t=${medium} a=${action}')
			}
			assert !resp.ok()
			assert resp.message == 'EINVAL: unsupported medium'
		}
	}

	// Animation frame upload must also reject non-direct mediums.
	base := CommandParser.parse_string('a=t,f=24,t=d,i=10,s=1,v=1;AAAA')!
	assert (kitty_graphics_execute(mut t, &base) or { panic('expected base response') }).ok()
	anim := CommandParser.parse_string('a=f,f=24,t=t,i=10,s=1,v=1;${encoded_path}')!
	anim_resp := kitty_graphics_execute(mut t, &anim) or {
		return error('expected error response for animation t=t')
	}
	assert !anim_resp.ok()
	assert anim_resp.message == 'EINVAL: unsupported medium'

	assert os.exists(tmp)
	assert t.screens.active.kitty_images.image_count() == 1
}

fn test_graphics_execute_rejects_oversized_dimensions_and_decoded_bytes() ! {
	mut t := make_graphics_terminal()!
	defer {
		t.deinit()
	}

	too_wide := CommandParser.parse_string('a=t,f=24,t=d,i=11,s=10001,v=1;AAAA')!
	wide_resp := kitty_graphics_execute(mut t, &too_wide) or { panic('expected response') }
	assert !wide_resp.ok()
	assert wide_resp.message == 'EINVAL: dimensions too large'

	too_tall := CommandParser.parse_string('a=q,f=24,t=d,i=12,s=1,v=10001;AAAA')!
	tall_resp := kitty_graphics_execute(mut t, &too_tall) or { panic('expected response') }
	assert !tall_resp.ok()
	assert tall_resp.message == 'EINVAL: dimensions too large'

	// 10000x10000 RGBA = 400 MiB exceeds the default 64 MiB security byte cap.
	too_many_bytes := CommandParser.parse_string('a=t,f=32,t=d,i=13,s=10000,v=10000;AAAA')!
	bytes_resp := kitty_graphics_execute(mut t, &too_many_bytes) or { panic('expected response') }
	assert !bytes_resp.ok()
	assert bytes_resp.message == 'EINVAL: image too large'
}

fn test_graphics_execute_harden_graphics_protocol_returns_eperm() ! {
	mut t := make_graphics_terminal()!
	t.harden_graphics_protocol = true
	defer {
		t.deinit()
	}

	tmp := os.join_path(os.temp_dir(), 'tty-graphics-protocol-witty-harden-${os.getpid()}.data')
	os.write_file(tmp, 'AAA')!
	defer {
		os.rm(tmp) or {}
	}
	encoded_path := base64.encode_str(tmp)

	for medium in ['f', 't', 's'] {
		for action in ['t', 'T', 'q'] {
			cmd := CommandParser.parse_string('a=${action},f=24,t=${medium},i=21,s=1,v=1;${encoded_path}')!
			resp := kitty_graphics_execute(mut t, &cmd) or {
				return error('expected EPERM response for t=${medium} a=${action}')
			}
			assert !resp.ok()
			assert resp.message == 'EPERM: operation not permitted'
		}
	}

	// Non-existent path must return the exact same EPERM response (no oracle).
	missing_path := base64.encode_str('/tmp/tty-graphics-protocol-definitely-missing-${os.getpid()}')
	missing_cmd := CommandParser.parse_string('a=q,f=24,t=f,i=22,s=1,v=1;${missing_path}')!
	missing_resp := kitty_graphics_execute(mut t, &missing_cmd) or {
		return error('expected EPERM response for missing path')
	}
	assert missing_resp.message == 'EPERM: operation not permitted'

	// Animation frames must also reject unverified mediums with EPERM.
	base := CommandParser.parse_string('a=t,f=24,t=d,i=23,s=1,v=1;AAAA')!
	assert (kitty_graphics_execute(mut t, &base) or { panic('expected base response') }).ok()
	anim := CommandParser.parse_string('a=f,f=24,t=t,i=23,s=1,v=1;${encoded_path}')!
	anim_resp := kitty_graphics_execute(mut t, &anim) or {
		return error('expected EPERM response for animation frame')
	}
	assert anim_resp.message == 'EPERM: operation not permitted'

	assert os.exists(tmp)
}

fn test_graphics_execute_verified_media_generic_error_without_unlink() ! {
	mut t := make_graphics_terminal()!
	t.harden_graphics_protocol = true
	defer {
		t.deinit()
	}

	tmp := os.join_path(os.temp_dir(), 'verified-exec-mismatch-${os.getpid()}.data')
	mut raw := []u8{len: 64}
	magic := 'tty-graphics-protocol'.bytes()
	for i in 0 .. magic.len {
		raw[i] = magic[i]
	}
	for i in 0 .. 16 {
		raw[48 + i] = u8(i + 1)
	}
	raw << [u8(1), 2, 3]
	os.write_bytes(tmp, raw)!
	defer {
		os.rm(tmp) or {}
	}

	wrong_token := '00000000000000000000000000000000'
	bad_temp_payload := base64.encode_str('${wrong_token}:${tmp}')
	bad_temp_cmd := CommandParser.parse_string('a=t,f=24,t=T,i=30,s=1,v=1;${bad_temp_payload}')!
	bad_temp_resp := kitty_graphics_execute(mut t, &bad_temp_cmd) or {
		return error('expected response for mismatched t=T')
	}
	assert !bad_temp_resp.ok()
	assert bad_temp_resp.message == 'EINVAL: invalid data'
	assert os.exists(tmp)

	missing_temp_payload := base64.encode_str('${wrong_token}:${tmp}.missing')
	missing_temp_cmd := CommandParser.parse_string('a=t,f=24,t=T,i=31,s=1,v=1;${missing_temp_payload}')!
	missing_temp_resp := kitty_graphics_execute(mut t, &missing_temp_cmd) or {
		return error('expected response for missing t=T')
	}
	assert missing_temp_resp.message == bad_temp_resp.message

	bad_file_payload := base64.encode_str('1,2,3,4:wrong-system-id:${tmp}')
	bad_file_cmd := CommandParser.parse_string('a=q,f=24,t=F,i=32,s=1,v=1;${bad_file_payload}')!
	bad_file_resp := kitty_graphics_execute(mut t, &bad_file_cmd) or {
		return error('expected response for mismatched t=F')
	}
	assert bad_file_resp.message == 'EINVAL: invalid data'
}
