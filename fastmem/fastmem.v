module fastmem

// move is the same as memmove and prefers the linked libc implementation.
@[noalloc]
pub fn move[T](mut dest []T, source []T) {
	if source.len <= 0 {
		return
	}
	unsafe {
		C.memmove(dest.data, source.data, uint(source.len) * uint(sizeof(T)))
	}
}

// copy is the same as memcpy and prefers the linked libc implementation.
@[noalloc]
pub fn copy[T](mut dest []T, source []T) {
	if source.len <= 0 {
		return
	}
	unsafe {
		C.memcpy(dest.data, source.data, uint(source.len) * uint(sizeof(T)))
	}
}

// rotate_once moves the first item to the end.
@[noalloc]
pub fn rotate_once[T](mut items []T) {
	if items.len <= 1 {
		return
	}
	temporary := items[0]
	unsafe {
		C.memmove(items.data, &u8(items.data) + sizeof(T), uint(items.len - 1) * uint(sizeof(T)))
	}
	items[items.len - 1] = temporary
}

// rotate_once_r moves the last item to the start.
@[noalloc]
pub fn rotate_once_r[T](mut items []T) {
	if items.len <= 1 {
		return
	}
	temporary := items[items.len - 1]
	unsafe {
		C.memmove(&u8(items.data) + sizeof(T), items.data, uint(items.len - 1) * uint(sizeof(T)))
	}
	items[0] = temporary
}

// rotate_in rotates item into the end and returns the removed first item.
@[noalloc]
pub fn rotate_in[T](mut items []T, item T) T {
	removed := items[0]
	if items.len > 1 {
		unsafe {
			C.memmove(items.data, &u8(items.data) + sizeof(T), uint(items.len - 1) * uint(sizeof(T)))
		}
	}
	items[items.len - 1] = item
	return removed
}

// rotate_in_r rotates item into the start and returns the removed last item.
@[noalloc]
pub fn rotate_in_r[T](mut items []T, item T) T {
	removed := items[items.len - 1]
	if items.len > 1 {
		unsafe {
			C.memmove(&u8(items.data) + sizeof(T), items.data, uint(items.len - 1) * uint(sizeof(T)))
		}
	}
	items[0] = item
	return removed
}

@[noalloc]
fn C.memmove(dest voidptr, source voidptr, length uint) voidptr

@[noalloc]
fn C.memcpy(dest voidptr, source voidptr, length uint) voidptr
