module internal_hash

import math.bits

// Zig 0.15.2's std.hash.Wyhash constants. This is the exact algorithm used by
// the Ghostty revision Witty translates; V's standard `hash` module currently
// exposes a different Wyhash revision and therefore produces different hashes.
const wyhash_secret = [u64(0xa0761d6478bd642f), 0xe7037ed1a0b428db, 0x8ebc6af09c88c6e3,
	0x589965cc75374cc3]

// wyhash returns Zig 0.15.2 std.hash.Wyhash.hash(seed, input).
@[noalloc]
pub fn wyhash(input []u8, seed u64) u64 {
	return wyhash_ptr(unsafe { &u8(input.data) }, input.len, seed)
}

// wyhash_ptr hashes len bytes starting at ptr without constructing a slice.
@[direct_array_access; noalloc]
pub fn wyhash_ptr(ptr &u8, len int, seed u64) u64 {
	mut state := [3]u64{}
	state[0] = seed ^ wyhash_mix(seed ^ wyhash_secret[0], wyhash_secret[1])
	state[1] = state[0]
	state[2] = state[0]

	mut a := u64(0)
	mut b := u64(0)
	if len <= 16 {
		if len >= 4 {
			end := len - 4
			quarter := (len / 8) * 4
			a = (wyhash_read_ptr(ptr, 0, 4) << 32) | wyhash_read_ptr(ptr, quarter, 4)
			b = (wyhash_read_ptr(ptr, end, 4) << 32) | wyhash_read_ptr(ptr, end - quarter, 4)
		} else if len > 0 {
			unsafe {
				a = (u64(ptr[0]) << 16) | (u64(ptr[len >> 1]) << 8) | u64(ptr[len - 1])
			}
		}
	} else {
		mut offset := 0
		if len >= 48 {
			for offset + 48 < len {
				for lane in 0 .. 3 {
					left := wyhash_read_ptr(ptr, offset + 16 * lane, 8)
					right := wyhash_read_ptr(ptr, offset + 16 * lane + 8, 8)
					state[lane] = wyhash_mix(left ^ wyhash_secret[lane + 1], right ^ state[lane])
				}
				offset = offset + 48
			}
			state[0] = state[0] ^ state[1] ^ state[2]
		}

		for offset + 16 < len {
			state[0] = wyhash_mix(wyhash_read_ptr(ptr, offset, 8) ^ wyhash_secret[1],
				wyhash_read_ptr(ptr, offset + 8, 8) ^ state[0])
			offset = offset + 16
		}
		a = wyhash_read_ptr(ptr, len - 16, 8)
		b = wyhash_read_ptr(ptr, len - 8, 8)
	}

	low, high := wyhash_mum(a ^ wyhash_secret[1], b ^ state[0])
	return wyhash_mix(low ^ wyhash_secret[0] ^ u64(len), high ^ wyhash_secret[1])
}

@[direct_array_access; inline; noalloc]
fn wyhash_read_ptr(ptr &u8, offset int, count int) u64 {
	mut result := u64(0)
	for index in 0 .. count {
		result = result | (u64(unsafe { ptr[offset + index] }) << u32(index * 8))
	}
	return result
}

@[inline; noalloc]
fn wyhash_mum(a u64, b u64) (u64, u64) {
	high, low := bits.mul_64(a, b)
	return low, high
}

@[inline; noalloc]
fn wyhash_mix(a u64, b u64) u64 {
	low, high := wyhash_mum(a, b)
	return low ^ high
}

// auto_hash_u64 is Zig 0.15.2's std.hash_map.AutoContext(u64).hash. u64 has
// a unique representation, so AutoContext hashes its eight little-endian
// bytes directly with Wyhash.
@[noalloc]
pub fn auto_hash_u64(value u64) u64 {
	state0 := wyhash_mix(wyhash_secret[0], wyhash_secret[1])
	lo32 := value & 0xffff_ffff
	hi32 := value >> 32
	a := (lo32 << 32) | hi32
	b := value
	low, high := wyhash_mum(a ^ wyhash_secret[1], b ^ state0)
	return wyhash_mix(low ^ wyhash_secret[0] ^ u64(8), high ^ wyhash_secret[1])
}

// auto_hash_u32 is Zig 0.15.2's std.hash_map.AutoContext(u32).hash. u32 has
// a unique representation, so AutoContext hashes its four little-endian bytes
// directly with Wyhash without heap allocation.
@[inline; noalloc]
pub fn auto_hash_u32(value u32) u64 {
	state0 := wyhash_mix(wyhash_secret[0], wyhash_secret[1])
	v64 := u64(value)
	ab := (v64 << 32) | v64
	low, high := wyhash_mum(ab ^ wyhash_secret[1], ab ^ state0)
	return wyhash_mix(low ^ wyhash_secret[0] ^ u64(4), high ^ wyhash_secret[1])
}
