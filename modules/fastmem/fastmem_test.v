module fastmem

struct Item {
	value u64
}

fn test_copy_is_generic() {
	source := [Item{ value: 1 }, Item{ value: 2 }]
	mut dest := []Item{len: 2}
	copy(mut dest, source)
	assert dest == source
}

fn test_move_overlapping() {
	mut items := [0, 1, 2, 3]
	mut dest := unsafe { items[..3] }
	source := unsafe { items[1..] }
	move(mut dest, source)
	assert items == [1, 2, 3, 3]
}

fn test_rotate_once() {
	mut items := [0, 1, 2, 3]
	rotate_once(mut items)
	assert items == [1, 2, 3, 0]
	rotate_once_r(mut items)
	assert items == [0, 1, 2, 3]
}

fn test_rotate_in() {
	mut items := [0, 1, 2, 3]
	assert rotate_in(mut items, 4) == 0
	assert items == [1, 2, 3, 4]
	assert rotate_in_r(mut items, 0) == 4
	assert items == [0, 1, 2, 3]
}

fn test_zero_and_fill_raw() {
	mut items := [Item{ value: 42 }, Item{ value: 99 }]
	zero(mut items)
	assert items == [Item{ value: 0 }, Item{ value: 0 }]

	mut buf := []u8{len: 8}
	fill_raw(buf.data, 0xa5, 8)
	for b in buf {
		assert b == 0xa5
	}
	zero_raw(buf.data, 4)
	assert buf[0..4] == [u8(0), 0, 0, 0]
	assert buf[4..8] == [u8(0xa5), 0xa5, 0xa5, 0xa5]

	mut dst := []u8{len: 4}
	copy_raw(dst.data, unsafe { &u8(buf.data) + 4 }, 4)
	assert dst == [u8(0xa5), 0xa5, 0xa5, 0xa5]
}
