module collections

// SegmentedPool provides stable pointers to reusable values and grows when
// requested. Values must be returned in the same order they were acquired.
// Translated from Ghostty's datastruct/segmented_pool.zig.
//
// Ghostty uses std.SegmentedList for pointer stability. V arrays may relocate,
// so the direct equivalent is an array of individually stable heap pointers.
// This is not thread safe.
pub struct SegmentedPoolStats {
pub:
	total_items     uint
	available_items uint
	in_use_items    uint
	slab_count      uint
}

pub struct SegmentedPool[T] {
mut:
	i         uint
	available uint
	values    []&T
	slabs     [][]T
}

pub fn SegmentedPool.init[T](prealloc uint) SegmentedPool[T] {
	if prealloc == 0 {
		return SegmentedPool[T]{}
	}
	mut values := []&T{cap: int(prealloc)}
	mut slab := []T{len: int(prealloc)}
	for i in 0 .. int(prealloc) {
		values << unsafe { &slab[i] }
	}
	return SegmentedPool[T]{
		available: prealloc
		values:    values
		slabs:     [slab]
	}
}

pub fn (mut self SegmentedPool[T]) deinit() {
	self.values = []&T{}
	self.slabs = [][]T{}
	self.i = 0
	self.available = 0
}

// get returns the next available value without growing the pool.
pub fn (mut self SegmentedPool[T]) get() !&T {
	if self.available == 0 {
		return error('OutOfValues')
	}
	idx := self.i % uint(self.values.len)
	self.i = if self.i == ~uint(0) { uint(0) } else { self.i + uint(1) }
	self.available--
	return self.values[int(idx)]
}

// get_grow returns the next value, doubling the pool first if necessary.
pub fn (mut self SegmentedPool[T]) get_grow() !&T {
	if self.available == 0 {
		self.grow()
	}
	return self.get()
}

fn (mut self SegmentedPool[T]) grow() {
	old_len := self.values.len
	if old_len == 0 {
		return
	}
	mut slab := []T{len: old_len}
	for i in 0 .. old_len {
		self.values << unsafe { &slab[i] }
	}
	self.slabs << slab
	self.i = uint(old_len)
	self.available = uint(old_len)
}

// put returns the oldest outstanding value to the available pool. Callers
// must return values in acquisition order, as in Ghostty's implementation.
pub fn (mut self SegmentedPool[T]) put() {
	self.available++
	assert self.available <= uint(self.values.len)
}

pub fn (self &SegmentedPool[T]) stats() SegmentedPoolStats {
	total := uint(self.values.len)
	in_use := if total >= self.available { total - self.available } else { uint(0) }
	return SegmentedPoolStats{
		total_items:     total
		available_items: self.available
		in_use_items:    in_use
		slab_count:      uint(self.slabs.len)
	}
}
