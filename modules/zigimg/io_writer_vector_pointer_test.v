module zigimg

// Fixed-array literal arguments are bound to locals first: current V infers
// []T for a fixed-array literal passed directly to a generic method.

type PointerVectorBase = int
type PointerVectorAlias = &PointerVectorBase
type PointerVectorArray = [3]PointerVectorAlias

fn test_vector_pointer_options_aliases_and_opaque_lanes() {
	mut buffer := []u8{len: 256}
	mut writer := WriteStream.init_memory(mut buffer)
	pointer := unsafe { &u8(uint(0x12)) }
	fixed_arg_1 := [pointer, pointer]!
	writer.print_vector('any', FormatOptions{ width: uint(4), precision: ~uint(0), fill: `_` }, fixed_arg_1, 1)!
	writer.write_byte(`|`)!
	alias_pointer := PointerVectorAlias(unsafe { &PointerVectorBase(voidptr(uint(0x34))) })
	fixed_arg_2 := PointerVectorArray([alias_pointer, alias_pointer, alias_pointer]!)
	writer.print_vector('', FormatOptions{}, fixed_arg_2, ~uint(0))!
	writer.write_byte(`|`)!
	fixed_arg_3 := [voidptr(uint(0)), voidptr(uint(0x56))]!
	writer.print_vector('any', FormatOptions{}, fixed_arg_3, 1)!
	assert writer.buffered().bytestr() == '{ u8@__12, u8@__12 }|{ i32@34, i32@34, i32@34 }|{ anyopaque@0, anyopaque@56 }'
}

fn test_vector_optional_pointers_preserve_presence_and_address_format() {
	mut buffer := []u8{len: 256}
	mut writer := WriteStream.init_memory(mut buffer)
	present := ?&u8(unsafe { &u8(uint(0x10)) })
	absent := ?&u8(none)
	lanes := [present, absent, present]!
	writer.print_vector('any', FormatOptions{ width: uint(6), fill: `_` }, lanes, 1)!
	writer.write_byte(`|`)!
	writer.print_vector('*', FormatOptions{ width: ~uint(0), precision: ~uint(0) }, lanes, 1)!
	writer.write_byte(`|`)!
	writer.print_vector('?*', FormatOptions{}, lanes, 1)!
	assert writer.buffered().bytestr() == '{ u8@____10, __null, u8@____10 }|{ *u8@10, *u8@0, *u8@10 }|{ u8@10, null, u8@10 }'
}

fn test_vector_pointer_alias_and_optional_same_base_compile_together() {
	mut buffer := []u8{len: 128}
	mut writer := WriteStream.init_memory(mut buffer)
	alias_pointer := PointerVectorAlias(unsafe { &PointerVectorBase(voidptr(uint(0x20))) })
	present := ?&int(unsafe { &int(uint(0x30)) })
	absent := ?&int(none)
	fixed_arg_4 := [alias_pointer, alias_pointer]!
	writer.print_vector('any', FormatOptions{}, fixed_arg_4, 1)!
	fixed_arg_5 := [present, absent]!
	writer.print_vector('any', FormatOptions{}, fixed_arg_5, 1)!
	assert writer.buffered().bytestr() == '{ i32@20, i32@20 }{ i32@30, null }'
}

fn test_vector_pointer_partial_writes_include_leaf_and_separator_boundaries() {
	expected := '{ u8@__12, u8@__12 }'
	for capacity in 0 .. expected.len + 2 {
		mut buffer := []u8{len: capacity, init: 0xa5}
		mut writer := WriteStream.init_memory(mut buffer)
		pointer := unsafe { &u8(uint(0x12)) }
		mut status := 'ok'
		fixed_arg_6 := [pointer, pointer]!
		writer.print_vector('any', FormatOptions{ width: uint(4), fill: `_` }, fixed_arg_6, 1) or { status = err.msg() }
		assert status == if capacity < expected.len { 'WriteFailed' } else { 'ok' }
		assert writer.buffered().bytestr() == expected[..if capacity < expected.len {
			capacity
		} else {
			expected.len
		}]
	}
}

fn test_vector_pointer_depth_and_invalid_leaf_keep_source_order() {
	mut buffer := []u8{len: 128}
	mut writer := WriteStream.init_memory(mut buffer)
	pointer := unsafe { &u8(uint(0)) }
	fixed_arg_7 := [pointer, pointer]!
	writer.print_vector('invalid', FormatOptions{ width: ~uint(0) }, fixed_arg_7, 0)!
	fixed_arg_8 := [pointer, pointer]!
	writer.print_vector('d', FormatOptions{}, fixed_arg_8, 1) or {
		assert err.msg() == 'unsupported print_value pointer format'
		assert writer.buffered().bytestr() == '{ ... }{ '
		return
	}
	assert false
}
