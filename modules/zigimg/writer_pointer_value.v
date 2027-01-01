module zigimg

// Default pointer formatting keeps the type/@ vectors separate from the digits.
fn io_value_pointer_bits(mut stream WriteStream, options FormatOptions, name string, address uint) ! {
	mut vectors := [name.bytes(), '@'.bytes()]
	stream.write_vec_all(mut vectors)!
	return stream.print_int[uint](address, 16, .lower, options)
}

// A slice pointee names its descriptor type; only a zero witness is inspected.
fn io_value_pointer_address_name[T]() !string {
	$if T.unaliased_typ is $array {
		witness := T{}
		return io_value_array_address_name(witness)
	} $else $if T is $pointer {
		witness := $zero(T)
		return io_value_array_address_name(witness)
	} $else {
		return io_address_type_name[T]()
	}
}

fn io_value_pointer[T](mut stream WriteStream, format string, options FormatOptions, value &T, max_depth uint) ! {
	$if T.unaliased_typ is $array_fixed && T !is $pointer {
		if format == '*' {
			witness := T{}
			name := io_value_array_address_name(witness)!
			stream.write_all((name + '@').bytes())!
			return io_address_integer(mut stream, unsafe { uint(voidptr(value)) })
		}
		// A zero witness binds the element generic without reading or copying the pointee.
		zero := T{}
		view := io_value_array_view(zero[0], voidptr(value), value.len)
		return io_value_array(mut stream, format, options, view, max_depth)
	} $else $if T.unaliased_typ is $struct || T.unaliased_typ is $enum || T.unaliased_typ is $sumtype {
		if format != '' && format != 'any' {
			return error('unsupported print_value aggregate-pointer format')
		}
		$if T.unaliased_typ is $sumtype {
			return io_value_pointed_union(mut stream, format, options, value, max_depth)
		} $else {
			payload := *value
			return stream.print_value(format, options, payload, max_depth)
		}
	} $else {
		if format == '*' {
			name := io_value_pointer_address_name[T]()!
			stream.write_all((name + '@').bytes())!
			return io_address_integer(mut stream, unsafe { uint(voidptr(value)) })
		}
		if format != '' && format != 'any' {
			return error('unsupported print_value pointer format')
		}
		name := io_value_pointer_address_name[T]()!
		return io_value_pointer_bits(mut stream, options, name, unsafe { uint(voidptr(value)) })
	}
}

// Bind through concrete witnesses: V can reuse element-type metadata across generics.
fn io_value_array_address_name[A](value A) !string {
	$if A is $option {
		return io_value_optional_address_name(value)
	} $else $if A.unaliased_typ is $array_fixed && A !is $pointer {
		zero := A{}
		element := io_value_array_address_name(zero[0])!
		return '[${zero.len}]' + element
	} $else $if A.unaliased_typ is $array && A !is $pointer {
		return io_value_slice_address_name(value)
	} $else $if A.unaliased_typ is voidptr {
		return '*anyopaque'
	} $else $if A is $pointer {
		return io_value_array_pointer_address_name(value)
	} $else $if A.unaliased_typ is string {
		return '[]const u8'
	} $else $if A.unaliased_typ is u8 || A.unaliased_typ is u16 || A.unaliased_typ is u32 || A.unaliased_typ is u64 || A.unaliased_typ is uint || A.unaliased_typ is i8 || A.unaliased_typ is i16 || A.unaliased_typ is int || A.unaliased_typ is i64 || A.unaliased_typ is int || A.unaliased_typ is f32 || A.unaliased_typ is f64 || A.unaliased_typ is bool {
		return io_address_type_name[A]()
	} $else {
		return error('unsupported print_value array-pointer address element')
	}
}

// Bind the element type through an empty witness; never index the caller's slice.
fn io_value_slice_address_name[E](_ []E) !string {
	zero := $zero(E)
	name := io_value_array_address_name(zero)!
	return '[]' + name
}

// Bind the pointee through a local zero witness so aliases name their native
// pointee type. Current V keeps pointer aliases through `$zero(P.unaliased_typ)`.
fn io_value_array_direct_pointer_address_name[T](_ &T) !string {
	mut pointee := $zero(T)
	return io_value_pointee_witness_address_name(&pointee)
}

fn io_value_array_pointer_address_name[P](value P) !string {
	$if P is $pointer {
		$if P !is $alias {
			return io_value_array_direct_pointer_address_name(value)
		} $else {
			mut pointee := $zero(P.pointee_type)
			return io_value_pointee_witness_address_name(&pointee)
		}
	}
	return error('unsupported print_value array-pointer address element')
}

fn io_value_pointee_witness_address_name[T](witness &T) !string {
	$if T.unaliased_typ is $array_fixed && T !is $pointer {
		name := io_value_fixed_array_pointee_address_name(witness)!
		return '*' + name
	} $else $if T is $pointer && T.unaliased_typ !is voidptr {
		name := io_value_array_pointer_address_name(*witness)!
		return '*' + name
	} $else {
		name := io_value_pointer_pointee_address_name(*witness)!
		return '*' + name
	}
}

// The pointer references a local zero witness, never caller-owned storage.
fn io_value_fixed_array_pointee_address_name[T](witness &T) !string {
	$if T.unaliased_typ is $array_fixed {
		element := io_value_array_address_name(unsafe { (*witness)[0] })!
		return '[${witness.len}]' + element
	} $else {
		return error('unsupported print_value array-pointer address element')
	}
}

fn io_value_pointer_pointee_address_name[T](_ T) !string {
	$if T is $option || T is $pointer {
		return error('unsupported print_value array-pointer address element')
	} $else $if T.unaliased_typ is $array || T.unaliased_typ is u8 || T.unaliased_typ is u16 || T.unaliased_typ is u32 || T.unaliased_typ is u64 || T.unaliased_typ is uint || T.unaliased_typ is i8 || T.unaliased_typ is i16 || T.unaliased_typ is int || T.unaliased_typ is i64 || T.unaliased_typ is int || T.unaliased_typ is f32 || T.unaliased_typ is f64 || T.unaliased_typ is bool || T.unaliased_typ is string {
		return io_value_pointer_address_name[T]()
	} $else {
		return error('unsupported print_value array-pointer address element')
	}
}

// Name the optional payload type without unwrapping its value or inspecting its layout.
fn io_value_optional_address_name[T](_ ?T) !string {
	$if T is $option {
		return error('unsupported print_value array-pointer address element')
	} $else $if T.unaliased_typ is voidptr {
		return '?*anyopaque'
	} $else $if T is $pointer {
		zero := $zero(T)
		name := io_value_array_pointer_address_name(zero)!
		return '?' + name
	} $else $if T.unaliased_typ is string {
		return '?[]const u8'
	} $else $if T.unaliased_typ is $array_fixed || T.unaliased_typ is $array {
		zero := T{}
		name := io_value_array_address_name(zero)!
		return '?' + name
	} $else $if T.unaliased_typ is u8 || T.unaliased_typ is u16 || T.unaliased_typ is u32 || T.unaliased_typ is u64 || T.unaliased_typ is uint || T.unaliased_typ is i8 || T.unaliased_typ is i16 || T.unaliased_typ is int || T.unaliased_typ is i64 || T.unaliased_typ is int || T.unaliased_typ is f32 || T.unaliased_typ is f64 || T.unaliased_typ is bool {
		return '?' + io_address_type_name[T]()
	} $else {
		return error('unsupported print_value array-pointer address element')
	}
}

// The array header borrows caller storage only for the synchronous formatter call.
fn io_value_array_view[E](_ E, address voidptr, len int) []E {
	return unsafe { array{ data: address, len: len, cap: len, flags: .nofree, element_size: int(sizeof(E)) } }
}

// Re-wrap a rebuilt native pointer so aliases share optional formatter dispatch.
fn io_value_optional_native_pointer[T](mut stream WriteStream, format string, options FormatOptions, value &T, max_depth uint) ! {
	return io_value_optional_pointer[T](mut stream, format, options, ?&T(value), max_depth)
}

fn io_value_optional_pointer[T](mut stream WriteStream, format string, options FormatOptions, value ?&T, max_depth uint) ! {
	// Extract before pointee reflection: V cannot parse this unwrap inside that branch.
	address := unsafe { uint(voidptr(value or { nil })) }
	$if T is IoValueFormatter {
		if format == 'f' {
			pointer := unsafe { &T(voidptr(address)) }
			return pointer.format(mut stream)
		}
	}
	$if T.unaliased_typ is $array_fixed {
		return error('unsupported print_value optional array-pointer carrier')
	} $else $if T.unaliased_typ is $struct || T.unaliased_typ is $enum || T.unaliased_typ is $sumtype {
		if format != '' && format != 'any' {
			return error('unsupported print_value aggregate-pointer format')
		}
		pointer := unsafe { &T(voidptr(address)) }
		$if T.unaliased_typ is $sumtype {
			return io_value_pointed_union(mut stream, format, options, pointer, max_depth)
		} $else {
			payload := *pointer
			return stream.print_value(format, options, payload, max_depth)
		}
	} $else {
		if format == '*' {
			name := io_value_pointer_address_name[T]()!
			stream.write_all((name + '@').bytes())!
			return io_address_integer(mut stream, address)
		}
		if format != '' && format != 'any' {
			return error('unsupported print_value pointer format')
		}
		name := io_value_pointer_address_name[T]()!
		return io_value_pointer_bits(mut stream, options, name, address)
	}
}

fn io_value_pointed_union[T](mut stream WriteStream, format string, options FormatOptions, value &T, max_depth uint) ! {
	// Passing a dereferenced generic sum to print_value makes V rebox its first variant.
	$if T.unaliased_typ is $sumtype {
		if format == '' {
			$for method in T.methods {
				if method.name == 'format' { return error('ambiguous print_value union format') }
			}
		}
		if max_depth == 0 { return stream.write_all('.{ ... }'.bytes()) }
		$for variant in T.variants {
			if value is variant {
				stream.write_all('.{ .'.bytes())!
				stream.write_all(typeof(variant.typ).name.bytes())!
				stream.write_all(' = '.bytes())!
				payload := value
				io_value_field(mut stream, options, payload, max_depth - 1)!
				return stream.write_all(' }'.bytes())
			}
		}
		panic('invalid sum type')
	} $else {
		return error('unsupported print_value union carrier')
	}
}

fn io_value_normalized_optional_address[T](mut stream WriteStream, value &T) ! {
	$if T.unaliased_typ is $array_fixed {
		return error('unsupported print_value array-pointer address')
	} $else $if T.unaliased_typ is $struct || T.unaliased_typ is $enum || T.unaliased_typ is $sumtype {
		return error('unsupported print_value aggregate-pointer format')
	} $else {
		name := io_value_pointer_address_name[T]()!
		stream.write_all(('*' + name + '@').bytes())!
		return io_address_integer(mut stream, unsafe { uint(voidptr(value)) })
	}
}

fn io_value_optional_direct_address[T](mut stream WriteStream, value ?&T) ! {
	$if T.unaliased_typ is $array_fixed {
		return error('unsupported print_value array-pointer address')
	} $else $if T.unaliased_typ is $struct || T.unaliased_typ is $enum || T.unaliased_typ is $sumtype {
		return error('unsupported print_value aggregate-pointer format')
	} $else {
		return stream.print_address(value)
	}
}

fn io_value_optional_address_dispatch[P](mut stream WriteStream, value ?P) ! {
	$if P !is $pointer {
		return error('unsupported print_value pointer carrier')
	} $else {
		return io_value_optional_pointer_address_dispatch(mut stream, value)
	}
}

fn io_value_optional_pointer_address_dispatch[P](mut stream WriteStream, value ?P) ! {
	$if P.pointee_type is $array_fixed {
		return error('unsupported print_value array-pointer address')
	}
	// Keep optional unwrapping outside reflected branches in V's generic parser.
	payload := value or { $zero(P) }
	$if P !is $alias {
		return io_value_optional_direct_address(mut stream, value)
	} $else {
		// Rebuild the native pointer from its pointee: current V keeps pointer
		// aliases through `$zero(P.unaliased_typ)`.
		// `$zero(P)` is not a null pointer for pointer aliases, so null is explicit.
		mut pointee := $zero(P.pointee_type)
		mut normalized := &pointee
		if value == none {
			normalized = unsafe { nil }
		} else {
			unsafe { vmemcpy(&normalized, &payload, int(sizeof(P))) }
		}
		return io_value_normalized_optional_address(mut stream, normalized)
	}
}
