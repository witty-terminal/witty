module lib_allocator

import buildcfg

// Zig 0.15.2 std.AutoHashMap pointer-key specialization used by
// PageList.Clone.TrackedPinsRemap. It retains the source's single allocation,
// packed fingerprints, linear probing, 80% load and fallible growth.
struct PointerMapHeader {
mut:
	values   voidptr
	keys     voidptr
	capacity u32
}

pub struct PointerHashMap[K, V] {
pub mut:
	allocator Allocator
mut:
	metadata  &u8 = unsafe { nil }
	size      u32
	available u32
}

pub fn PointerHashMap.init[K, V](allocator Allocator) PointerHashMap[K, V] {
	return PointerHashMap[K, V]{
		allocator: allocator
	}
}

@[inline]
fn (table &PointerHashMap[K, V]) header() &PointerMapHeader {
	return unsafe { &PointerMapHeader(uint(table.metadata) - sizeof(PointerMapHeader)) }
}

@[inline]
pub fn (table &PointerHashMap[K, V]) capacity() u32 {
	if isnil(table.metadata) { return 0 }
	return table.header().capacity
}

@[inline]
pub fn (table &PointerHashMap[K, V]) count() u32 {
	return table.size
}

@[inline]
fn pointer_map_hash[K](key K) u64 {
	mut x := u64(voidptr(key)) ^ u64(0x9e3779b97f4a7c15)
	x = (x ^ (x >> 30)) * u64(0xbf58476d1ce4e5b9)
	x = (x ^ (x >> 27)) * u64(0x94d049bb133111eb)
	return x ^ (x >> 31)
}

fn pointer_map_align(n uint, alignment uint) uint {
	return (n + alignment - 1) & ~(alignment - 1)
}

fn pointer_map_layout[K, V](capacity u32) (uint, uint, uint, u8) {
	key_align := uint(1) << alignment_log[K]()
	val_align := uint(1) << alignment_log[V]()
	mut alignment := alignment_log[PointerMapHeader]()
	if alignment < alignment_log[K]() { alignment = alignment_log[K]() }
	if alignment < alignment_log[V]() { alignment = alignment_log[V]() }
	keys_start := pointer_map_align(sizeof(PointerMapHeader) + uint(capacity), key_align)
	values_start := pointer_map_align(keys_start + uint(capacity) * sizeof(K), val_align)
	total := pointer_map_align(values_start + uint(capacity) * sizeof(V), uint(1) << alignment)
	return keys_start, values_start, total, alignment
}

fn (mut table PointerHashMap[K, V]) allocate(capacity u32) ! {
	keys_start, values_start, total, alignment := pointer_map_layout[K, V](capacity)
	raw := table.allocator.alloc_bytes(total, alignment, 0)
	if isnil(raw) { return error('OutOfMemory') }
	register_value_storage(raw, total)
	unsafe {
		*(&PointerMapHeader(raw)) = PointerMapHeader{
			keys:     voidptr(uint(raw) + keys_start)
			values:   voidptr(uint(raw) + values_start)
			capacity: capacity
		}
	}
	table.metadata = unsafe { &u8(uint(raw) + sizeof(PointerMapHeader)) }
}

fn (mut table PointerHashMap[K, V]) deallocate() {
	if isnil(table.metadata) { return }
	_, _, total, alignment := pointer_map_layout[K, V](table.capacity())
	ptr := table.header()
	unregister_value_storage(ptr, total)
	table.allocator.free_bytes(ptr, total, alignment, 0)
	table.metadata = unsafe { nil }
	table.available = 0
}

pub fn (mut table PointerHashMap[K, V]) deinit() {
	table.deallocate()
}

@[inline]
fn (table &PointerHashMap[K, V]) get_index(key K) ?uint {
	if table.size == 0 { return none }
	hash := pointer_map_hash(key)
	mask := uint(table.capacity() - 1)
	fingerprint := u8(hash >> 57)
	mut limit := table.capacity()
	mut index := uint(hash & u64(mask))
	keys := unsafe { &K(table.header().keys) }
	for unsafe { table.metadata[index] != 0 } && limit != 0 {
		meta := unsafe { table.metadata[index] }
		if meta & 0x80 != 0 && meta & 0x7f == fingerprint {
			if unsafe { voidptr(keys[index]) == voidptr(key) } { return index }
		}
		limit--
		index = (index + 1) & mask
	}
	return none
}

@[inline]
pub fn (table &PointerHashMap[K, V]) get(key K) ?V {
	index := table.get_index(key) or { return none }
	return unsafe { (&V(table.header().values))[index] }
}

@[inline]
fn (mut table PointerHashMap[K, V]) put_assume_capacity_no_clobber(key K, value V) {
	if buildcfg.runtime_safety { assert table.get_index(key) == none
	 }
	hash := pointer_map_hash(key)
	mask := uint(table.capacity() - 1)
	mut index := uint(hash & u64(mask))
	for unsafe { table.metadata[index] & 0x80 != 0 } {
		index = (index + 1) & mask
	}
	if buildcfg.runtime_safety { assert table.available > 0
	 }
	table.available--
	unsafe {
		table.metadata[index] = u8(hash >> 57) | 0x80
		(&K(table.header().keys))[index] = key
		(&V(table.header().values))[index] = value
	}
	table.size++
}

fn (mut table PointerHashMap[K, V]) grow(capacity u32) ! {
	new_capacity := if capacity < 8 { u32(8) } else { capacity }
	if buildcfg.runtime_safety { assert new_capacity > table.capacity()
	 }
	mut next := PointerHashMap[K, V]{allocator: table.allocator}
	next.allocate(new_capacity)!
	unsafe { C.witty_memfill(next.metadata, 0, uint(new_capacity)) }
	next.available = u32(u64(new_capacity) * 80 / 100)
	if table.size != 0 {
		keys := unsafe { &K(table.header().keys) }
		values := unsafe { &V(table.header().values) }
		for i in 0 .. table.capacity() {
			if unsafe { table.metadata[i] & 0x80 == 0 } { continue
			 }
			next.put_assume_capacity_no_clobber(unsafe { keys[i] }, unsafe { values[i] })
			if next.size == table.size { break
			 }
		}
	}
	table.deallocate()
	table.metadata = next.metadata
	table.size = next.size
	table.available = next.available
}

pub fn (mut table PointerHashMap[K, V]) put_no_clobber(key K, value V) ! {
	if table.available == 0 {
		if isnil(table.metadata) {
			table.grow(8)!
		} else {
			load := u32(u64(table.capacity()) * 80 / 100) - table.available
			minimum := u32((u64(load + 1) * 100) / 80 + 1)
			mut capacity := u32(1)
			for capacity < minimum {
				capacity *= 2
			}
			table.grow(capacity)!
		}
	}
	table.put_assume_capacity_no_clobber(key, value)
}
