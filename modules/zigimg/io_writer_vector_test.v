module zigimg

// Fixed-array literal arguments are bound to locals first: current V infers
// []T for a fixed-array literal passed directly to a generic method.

type VectorByte = u8
type VectorWords = [3]VectorByte

fn test_vector_forwards_numeric_formats_and_leaf_options() {
	mut buffer := []u8{len: 256}
	mut writer := WriteStream.init_memory(mut buffer)
	fixed_arg_1 := VectorWords([VectorByte(1), 127, 255]!)
	writer.print_vector('X', FormatOptions{ width: uint(4), fill: `_` }, fixed_arg_1, 1)!
	writer.write_byte(`|`)!
	fixed_arg_2 := [i16(-7), 0, 9]!
	writer.print_vector('b', FormatOptions{}, fixed_arg_2, 2)!
	assert writer.buffered().bytestr() == '{ ___1, __7F, __FF }|{ -111, 0, 1001 }'
}

fn test_vector_bytes_are_lanes_and_do_not_change_array_formatting() {
	mut buffer := []u8{len: 128}
	mut writer := WriteStream.init_memory(mut buffer)
	fixed_arg_3 := [u8(1), 255]!
	writer.print_vector('x', FormatOptions{}, fixed_arg_3, 1)!
	writer.write_byte(`|`)!
	writer.print_value('x', FormatOptions{}, [u8(1), 255]!, 1)!
	assert writer.buffered().bytestr() == '{ 1, ff }|01ff'
}

fn test_vector_depth_cutoff_ignores_format_and_options_at_runtime() {
	mut buffer := []u8{len: 128}
	mut writer := WriteStream.init_memory(mut buffer)
	fixed_arg_4 := [true, false]!
	writer.print_vector('unsupported', FormatOptions{ width: ~uint(0), precision: ~uint(0) }, fixed_arg_4, 0)!
	assert writer.buffered().bytestr() == '{ ... }'
	// A visited invalid leaf rejects after the opening write.
	fixed_arg_5 := [true, false]!
	writer.print_vector('d', FormatOptions{}, fixed_arg_5, 1) or {
		assert err.msg() == 'unsupported print_value boolean format'
		assert writer.buffered().bytestr() == '{ ... }{ '
		return
	}
	assert false
}

fn test_vector_boolean_float_and_direct_character_formats() {
	mut buffer := []u8{len: 256}
	mut writer := WriteStream.init_memory(mut buffer)
	fixed_arg_6 := [true, false]!
	writer.print_vector('any', FormatOptions{ width: uint(6), fill: `_` }, fixed_arg_6, 1)!
	writer.write_byte(`|`)!
	fixed_arg_7 := [f32(1.25), -2.5]!
	writer.print_vector('d', FormatOptions{ precision: uint(1) }, fixed_arg_7, 1)!
	writer.write_byte(`|`)!
	fixed_arg_8 := [f64(1.5), -2.5]!
	writer.print_vector('X', FormatOptions{}, fixed_arg_8, 1)!
	writer.write_byte(`|`)!
	fixed_arg_9 := [u8(`A`), `Z`]!
	writer.print_vector('c', FormatOptions{}, fixed_arg_9, 1)!
	assert writer.buffered().bytestr() == '{ __true, _false }|{ 1.3, -2.5 }|{ 0x1.8p0, -0x1.4p1 }|{ A, Z }'
}

fn test_vector_partial_output_keeps_each_leaf_separator_and_closing_write() {
	expected := '{ -17, 0, 42 }'
	for capacity in 0 .. expected.len + 2 {
		mut buffer := []u8{len: capacity, init: 0xa5}
		mut writer := WriteStream.init_memory(mut buffer)
		mut status := 'ok'
		fixed_arg_10 := [int(-17), 0, 42]!
		writer.print_vector('d', FormatOptions{}, fixed_arg_10, 1) or { status = err.msg() }
		assert status == if capacity < expected.len { 'WriteFailed' } else { 'ok' }
		assert writer.buffered().bytestr() == expected[..if capacity < expected.len {
			capacity
		} else {
			expected.len
		}]
	}
}
