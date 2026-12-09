module zigimg

// Type parameters represent Zig's comptime Endian argument.
pub struct BigEndian {}

pub struct LittleEndian {}

fn bit_check_endian[E]() {
	// Real aliases of the two marker types preserve the Source choices;
	// endian_is_big rejects every other type, including pointers to them.
	_ = endian_is_big[E]()
}

// endian_is_big selects the byte order at runtime. V 0.5.2 master misresolves
// `$if E.unaliased_typ is ...` when E comes from a generic struct (BitReader[E],
// LzwDecoder[E]), but resolves it correctly in a free generic function.
fn endian_is_big[E]() bool {
	$if E.indirections >= 0 && (E.unaliased_typ is BigEndian) {
		return true
	} $else $if E.indirections >= 0 && (E.unaliased_typ is LittleEndian) {
		return false
	} $else {
		$compile_error('Bit streams require BigEndian or LittleEndian')
	}
	return false
}

pub struct BitReader[E] {
pub mut:
	reader &ReadStream @[required]
	bits   u8
	count  u8
}

pub fn (mut stream BitReader[E]) read_bits_no_eof[E, T](num u16) !T {
	value, count := stream.read_bits_tuple[E, T](num)!
	if count < num { return error('EndOfStream') }
	return value
}

pub fn (mut stream BitReader[E]) read_bits[E, T](num u16, out_bits &u16) !T {
	value, count := stream.read_bits_tuple[E, T](num)!
	unsafe {
		*out_bits = count
	}
	return value
}

pub fn (mut stream BitReader[E]) read_bits_tuple[E, T](num u16) !(T, u16) {
	bit_check_endian[E]()
	if num <= stream.count { return bit_value_from_bits[T](stream.remove_bits(u8(num))), num }
	mut out_count := u16(stream.count)
	mut out := u64(stream.remove_bits(stream.count))
	full_bytes_left := (num - out_count) / 8
	for _ in 0 .. full_bytes_left {
		byte := stream.reader.take_byte() or {
			if err.msg() == 'EndOfStream' { return bit_value_from_bits[T](out), out_count }
			return err
		}
		if endian_is_big[E]() {
			if sizeof(T) == 1 {
				out = 0
			} else {
				out <<= 8
			}
			out |= byte
		} else {
			bit_check_shift[T](out_count)
			out |= u64(byte) << out_count
		}
		out = bit_working_value[T](out)
		out_count += 8
	}
	bits_left := num - out_count
	keep := u8(8 - bits_left)
	if bits_left == 0 { return bit_value_from_bits[T](out), out_count }
	final_byte := stream.reader.take_byte() or {
		if err.msg() == 'EndOfStream' { return bit_value_from_bits[T](out), out_count }
		return err
	}
	if endian_is_big[E]() {
		bit_check_shift[T](bits_left)
		out <<= bits_left
		out |= final_byte >> keep
		stream.bits = final_byte & bit_mask(keep)
	} else {
		bit_check_shift[T](out_count)
		out |= u64(final_byte & bit_mask(u8(bits_left))) << out_count
		stream.bits = final_byte >> bits_left
	}
	stream.count = keep
	return bit_value_from_bits[T](bit_working_value[T](out)), num
}

fn (mut stream BitReader[E]) remove_bits[E](num u8) u8 {
	if num > stream.count { panic('integer overflow') }
	if num == 8 {
		stream.count = 0
		return stream.bits
	}
	keep := stream.count - num
	mut bits := u8(0)
	if endian_is_big[E]() {
		if keep >= 8 { panic('integer does not fit in destination type') }
		bits = stream.bits >> keep
		stream.bits &= bit_mask(keep)
	} else {
		bits = stream.bits & bit_mask(num)
		if num >= 8 { panic('integer does not fit in destination type') }
		stream.bits >>= num
	}
	stream.count = keep
	return bits
}

pub fn (mut stream BitReader[E]) align_to_byte[E]() {
	bit_check_endian[E]()
	stream.bits = 0
	stream.count = 0
}

pub struct BitWriter[E] {
pub mut:
	writer &WriteStream @[required]
	bits   u8
	count  u8
}

pub fn (mut stream BitWriter[E]) write_bits[E, T](value T, num u16) ! {
	bit_check_endian[E]()
	mut input := bit_value_to_bits[T](value)
	if sizeof(T) < 8 { input &= (u64(1) << (sizeof(T) * 8)) - 1 }
	mut in_count := num
	if stream.count > 0 {
		if stream.count > 8 { panic('integer overflow') }
		bits_free := u8(8 - stream.count)
		if num < bits_free {
			stream.add_bits(u8(input), u8(num))
			return
		}
		if num == bits_free {
			stream.add_bits(u8(input), u8(num))
			return stream.flush_bits()
		}
		if endian_is_big[E]() {
			bit_check_shift[T](in_count - bits_free)
			stream.add_bits(u8(input >> (in_count - bits_free)), bits_free)
		} else {
			stream.add_bits(u8(input), bits_free)
			bit_check_shift[T](u16(bits_free))
			input >>= bits_free
		}
		in_count -= bits_free
		stream.flush_bits()!
	}
	full_bytes_left := in_count / 8
	for _ in 0 .. full_bytes_left {
		if endian_is_big[E]() {
			bit_check_shift[T](in_count - 8)
			stream.writer.write_byte(u8(input >> (in_count - 8)))!
		} else {
			stream.writer.write_byte(u8(input))!
			if sizeof(T) == 1 {
				input = 0
			} else {
				input >>= 8
			}
		}
		in_count -= 8
	}
	stream.add_bits(u8(input), u8(in_count))
}

fn (mut stream BitWriter[E]) add_bits[E](bits u8, num u8) {
	if num == 8 {
		stream.bits = bits
	} else {
		if endian_is_big[E]() {
			if num >= 8 { panic('integer does not fit in destination type') }
			stream.bits <<= num
			stream.bits |= bits & bit_mask(num)
		} else {
			// The source deliberately does not mask the provided value here.
			if stream.count >= 8 { panic('integer does not fit in destination type') }
			stream.bits |= u8(bits << stream.count)
		}
	}
	if u16(stream.count) + num >= 16 { panic('integer overflow') }
	stream.count += num
}

pub fn (mut stream BitWriter[E]) flush_bits[E]() ! {
	bit_check_endian[E]()
	if stream.count == 0 { return }
	if endian_is_big[E]() {
		if stream.count > 8 { panic('integer overflow') }
		stream.bits <<= 8 - stream.count
	}
	stream.writer.write_byte(stream.bits)!
	stream.bits = 0
	stream.count = 0
}

fn bit_mask(count u8) u8 {
	if count > 8 { panic('index out of bounds: index ${count}, len 9') }
	return u8((u16(1) << count) - 1)
}

// Source uses u15 for its two 555 packed records, with a u4 shift argument.
// A shift of 15 fits that argument but still exceeds the working type's width.
fn bit_check_shift[T](amount u16) {
	$if T.unaliased_typ is Rgb555 || T.unaliased_typ is Bgr555 {
		if amount > 15 { panic('integer does not fit in destination type') }
		if amount == 15 { panic('shift amount is greater than the type size') }
	} $else {
		if amount >= sizeof(T) * 8 { panic('integer does not fit in destination type') }
	}
}

fn bit_working_value[T](value u64) u64 {
	$if T.unaliased_typ is Rgb555 || T.unaliased_typ is Bgr555 {
		return value & 0x7fff
	} $else {
		return value
	}
}

// Zig's bit APIs reinterpret the result/input, including floating point types.
fn bit_value_from_bits[T](value u64) T {
	$if T.indirections >= 0 && (T.unaliased_typ is Rgb332) {
		return T(Rgb332{
			raw: u8(value)
		})
	} $else $if T.indirections >= 0 && (T.unaliased_typ is Rgb555) {
		return T(Rgb555{
			raw: u16(value)
		})
	} $else $if T.indirections >= 0 && (T.unaliased_typ is Rgb565) {
		return T(Rgb565{
			raw: u16(value)
		})
	} $else $if T.indirections >= 0 && (T.unaliased_typ is Bgr555) {
		return T(Bgr555{
			raw: u16(value)
		})
	} $else $if T.indirections >= 0 && (T.unaliased_typ is bool) {
		// Source computes sub-byte results in u8, then checks the cast to u1.
		// Keep that check after the reader's byte and buffered-bit mutations.
		if value > 1 { panic('integer does not fit in destination type') }
		return T(value != 0)
	} $else $if T.indirections >= 0 && (T.unaliased_typ is f32) {
		word := u32(value)
		return T(unsafe { *(&f32(&word)) })
	} $else $if T.indirections >= 0 && (T.unaliased_typ is f64) {
		return T(unsafe { *(&f64(&value)) })
	} $else $if T.indirections >= 0 && (T.unaliased_typ is $int) {
		return T(value)
	} $else {
		$compile_error('Bit streams currently support packed RGB colors, bool, native integer and float scalars')
	}
}

fn bit_value_to_bits[T](value T) u64 {
	$if T.indirections >= 0 && (T.unaliased_typ is Rgb332 || T.unaliased_typ is Rgb565) {
		return u64(value.raw)
	} $else $if T.indirections >= 0 && (T.unaliased_typ is Rgb555 || T.unaliased_typ is Bgr555) {
		return u64(value.raw & 0x7fff)
	} $else $if T.indirections >= 0 && (T.unaliased_typ is bool) {
		return if value { u64(1) } else { u64(0) }
	} $else $if T.indirections >= 0 && (T.unaliased_typ is f32) {
		return unsafe { *(&u32(&value)) }
	} $else $if T.indirections >= 0 && (T.unaliased_typ is f64) {
		return unsafe { *(&u64(&value)) }
	} $else $if T.indirections >= 0 && (T.unaliased_typ is $int) {
		return u64(value)
	} $else {
		$compile_error('Bit streams currently support packed RGB colors, bool, native integer and float scalars')
	}
}
