module lib_allocator

// Source values are inline. V sum types contain GC pointers, so allocator-
// owned containers must register their backing ranges with V's collector.
@[inline]
pub fn register_value_storage(ptr voidptr, bytes uint) {
	if isnil(ptr) || bytes == 0 {
		return
	}
	$if gcboehm ? { C.GC_add_roots(ptr, unsafe { &u8(ptr) + bytes }) }
}

@[inline]
pub fn unregister_value_storage(ptr voidptr, bytes uint) {
	if isnil(ptr) || bytes == 0 {
		return
	}
	$if gcboehm ? { C.GC_remove_roots(ptr, unsafe { &u8(ptr) + bytes }) }
}

fn is_pointer_free_scalar[T]() bool {
	$if T is $int || T is $float || T is $bool || T is $enum {
		return true
	}
	return false
}

// AlignProbe places a T after one byte, so the offset of `value` is T's alignment.
struct AlignProbe[T] {
	pad   u8
	value T
}

pub fn alignment_log[T]() u8 {
	bytes := uint(__offsetof(AlignProbe[T], value))
	mut result := u8(0)
	for (uint(1) << result) < bytes {
		result++
	}
	return result
}

// ArrayList translates std.ArrayListUnmanaged's allocator-facing growth.
// Its arrays are borrowed views of allocator-owned memory, never V allocations.
pub struct ArrayList[T] {
pub mut:
	items    []T
	capacity uint
}

pub fn (mut self ArrayList[T]) ensure_total_capacity(allocator Allocator, minimum uint) ! {
	if self.capacity >= minimum { return }
	mut capacity := self.capacity
	mut initial := uint(1)
	if sizeof(T) < 64 { initial = 64 / sizeof(T) }
	for capacity < minimum {
		increment := capacity / 2 + initial
		capacity = if capacity > ~uint(0) - increment { ~uint(0) } else { capacity + increment }
	}
	if capacity > ~uint(0) / sizeof(T) { return error('OutOfMemory') }
	old := self.items.data
	mut raw := unsafe { nil }
	if self.capacity > 0 {
		raw = allocator.remap_bytes(old, self.capacity * sizeof(T), alignment_log[T](),
			capacity * sizeof(T), 0)
	}
	scanned := !is_pointer_free_scalar[T]()
	if isnil(raw) {
		raw = allocator.alloc_bytes(capacity * sizeof(T), alignment_log[T](), 0)
		if isnil(raw) { return error('OutOfMemory') }
		if scanned { register_value_storage(raw, capacity * sizeof(T)) }
		if self.items.len > 0 { unsafe { C.witty_memcpy(raw, old, uint(self.items.len) * uint(sizeof(T))) } }
		if self.capacity > 0 {
			if scanned { unregister_value_storage(old, self.capacity * sizeof(T)) }
			allocator.free_bytes(old, self.capacity * sizeof(T), alignment_log[T](), 0)
		}
	} else if scanned {
		unregister_value_storage(old, self.capacity * sizeof(T))
		register_value_storage(raw, capacity * sizeof(T))
	}
	self.items = borrowed_array[T](raw, self.items.len, int(capacity))
	self.capacity = capacity
}

pub fn (mut self ArrayList[T]) append(allocator Allocator, value T) ! {
	self.ensure_total_capacity(allocator, uint(self.items.len) + 1)!
	length := self.items.len
	self.items = borrowed_array[T](self.items.data, length + 1, int(self.capacity))
	self.items[length] = value
}

@[inline]
pub fn borrowed_array[T](data voidptr, len int, capacity int) []T {
	return unsafe {
		array{
			element_size: int(sizeof(T))
			data:         data
			len:          len
			cap:          capacity
			flags:        .nofree | .nogrow
		}
	}
}

pub fn (mut self ArrayList[T]) deinit(allocator Allocator) {
	if self.capacity > 0 {
		if !is_pointer_free_scalar[T]() {
			unregister_value_storage(self.items.data, self.capacity * sizeof(T))
		}
		allocator.free_bytes(self.items.data, self.capacity * sizeof(T), alignment_log[T](), 0)
	}
	self.items = []T{}
	self.capacity = 0
}
