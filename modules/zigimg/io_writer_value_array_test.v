module zigimg

type ValueArrayByte = u8
type ValueByteArray = [3]ValueArrayByte
type ValueArrayElement = i16
type ValueArrayRow = [2]ValueArrayElement
type ValueArrayGrid = [2]ValueArrayRow

fn test_value_fixed_arrays_recurse_with_aliases_and_leaf_options() {
	mut bytes := []u8{len: 128}
	mut writer := WriteStream.init_memory(mut bytes)
	mut values := ValueArrayGrid{}
	values[0] = ValueArrayRow([ValueArrayElement(-12), 3]!)
	values[1] = ValueArrayRow([ValueArrayElement(0), -4]!)
	writer.print_value('any', FormatOptions{ width: uint(4), fill: `_` }, values, 2)!
	assert writer.buffered().bytestr() == '{ { _-12, __+3 }, { __+0, __-4 } }'
}

fn test_value_byte_arrays_use_byte_formats_even_at_depth_zero() {
	mut bytes := []u8{len: 128}
	mut writer := WriteStream.init_memory(mut bytes)
	value := ValueByteArray([ValueArrayByte(0), 127, 255]!)
	writer.print_value('s', FormatOptions{ width: uint(5), fill: `_`, precision: uint(0) },
		value, 0)!
	for format in ['x', 'X', 'b64'] {
		writer.write_byte(`|`)!
		writer.print_value(format, FormatOptions{}, value, 0)!
	}
	assert writer.buffered() == [u8(`_`), `_`, 0, 127, 255, `|`, `0`, `0`, `7`, `f`, `f`, `f`,
		`|`, `0`, `0`, `7`, `F`, `F`, `F`, `|`, `A`, `H`, `/`, `/`]
}

fn test_value_fixed_array_depth_and_mixed_dynamic_arrays() {
	mut bytes := []u8{len: 256}
	mut writer := WriteStream.init_memory(mut bytes)
	options := FormatOptions{
		width:     ~uint(0)
		precision: ~uint(0)
		alignment: .center
	}
	// Fixed-array literals are bound first: current V infers []T for a fixed-array
	// literal passed directly to a generic method parameter.
	nested_bools := [[true, false]!, [false, true]!]!
	floats := [f64(1.25), -2.5]!
	empty_rows := [2][]bool{}
	writer.print_value('any', options, nested_bools, 1)!
	writer.write_byte(`|`)!
	writer.print_value('any', options, floats, 0)!
	writer.write_byte(`|`)!
	writer.print_value('any', options, empty_rows, 3)!
	writer.write_byte(`|`)!
	writer.print_value('any', FormatOptions{ precision: uint(1) }, [
		[f32(1.25), -2.5]!,
		[f32(3), 4]!,
	], 2)!
	assert writer.buffered().bytestr() == '{ { ... }, { ... } }|{ ... }|{ {  }, {  } }|{ { 1.3, -2.5 }, { 3.0, 4.0 } }'
}

fn test_value_fixed_array_failures_retain_prefix_and_reject_invalid_formats() {
	expected := '{ { -12, 34 }, { 56, -78 } }'
	for capacity in 0 .. expected.len + 2 {
		mut bytes := []u8{len: capacity}
		mut writer := WriteStream.init_memory(mut bytes)
		mut status := 'ok'
		matrix := [[int(-12), 34]!, [int(56), -78]!]!
		writer.print_value('any', FormatOptions{}, matrix, 2) or { status = err.msg() }
		assert writer.buffered().bytestr() == expected[..if capacity < expected.len {
			capacity
		} else {
			expected.len
		}]
		assert status == if capacity < expected.len {
			'WriteFailed'
		} else {
			'ok'
		}
		before := writer.buffered().clone()
		pair := [int(1), 2]!
		for format in ['*', '', 'd', 's', 'x'] {
			writer.print_value(format, FormatOptions{}, pair, 3) or {
				assert err.msg() == 'unsupported print_value array format'
				continue
			}
			assert false
		}
		mut rejected := false
		byte_pair := [u8(1), 2]!
		writer.print_value('*', FormatOptions{}, byte_pair, 3) or {
			assert err.msg() == 'unsupported print_value byte-slice format'
			rejected = true
		}
		assert rejected
		assert writer.buffered() == before
	}
}
