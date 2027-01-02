module tui_framework

import os

// ReadStream is a buffered byte reader over fixed memory or a streaming file
// descriptor (the terminal widget's PTY). Errors are `EndOfStream` when the
// input is exhausted and `ReadFailed` when the descriptor fails.
pub struct ReadStream {
mut:
	buffer   []u8
	position int
	end      int
	file     ?os.File
	file_pos u64
}

// ReadStream.init_memory reads the bytes of buffer.
pub fn ReadStream.init_memory(buffer []u8) ReadStream {
	return ReadStream{
		buffer: unsafe { buffer }
		end:    buffer.len
	}
}

// ReadStream.init_file_streaming reads file from its current position,
// buffering up to buffer.len bytes per read.
pub fn ReadStream.init_file_streaming(file os.File, mut buffer []u8) ReadStream {
	return ReadStream{
		buffer: unsafe { buffer }
		file:   file
	}
}

// buffered_len returns the number of bytes read ahead and not yet consumed.
pub fn (stream ReadStream) buffered_len() int {
	return stream.end - stream.position
}

// get_pos returns the number of bytes consumed.
pub fn (stream ReadStream) get_pos() u64 {
	if stream.file != none {
		return stream.file_pos - u64(stream.end - stream.position)
	}
	return u64(stream.position)
}

// fill_once refills an exhausted buffer with one read of the file.
fn (mut stream ReadStream) fill_once() ! {
	mut file := stream.file or { return error('EndOfStream') }
	stream.position = 0
	stream.end = 0
	count := file.read(mut stream.buffer) or {
		if err is os.Eof {
			return error('EndOfStream')
		}
		return error('ReadFailed')
	}
	if count <= 0 {
		return error('EndOfStream')
	}
	stream.file_pos += u64(count)
	stream.end = count
}

// take_byte consumes and returns the next byte.
pub fn (mut stream ReadStream) take_byte() !u8 {
	if stream.position == stream.end {
		stream.fill_once()!
	}
	byte := stream.buffer[stream.position]
	stream.position++
	return byte
}

// read_slice_short fills destination and returns the number of bytes copied,
// which is less than destination.len only when the input ends.
pub fn (mut stream ReadStream) read_slice_short(mut destination []u8) !uint {
	mut filled := 0
	for filled < destination.len {
		if stream.position == stream.end {
			stream.fill_once() or {
				if err.msg() == 'EndOfStream' {
					break
				}
				return err
			}
		}
		count := copy(mut destination[filled..], stream.buffer[stream.position..stream.end])
		stream.position += count
		filled += count
	}
	return uint(filled)
}

// discard_all consumes exactly count bytes.
pub fn (mut stream ReadStream) discard_all(count uint) ! {
	mut remaining := count
	for remaining > 0 {
		if stream.position == stream.end {
			stream.fill_once()!
		}
		available := uint(stream.end - stream.position)
		step := if remaining < available { remaining } else { available }
		stream.position += int(step)
		remaining -= step
	}
}

// WriteStream is a buffered byte writer. Over fixed memory it fails with
// `WriteFailed` once the buffer is full, keeping the prefix that fit. Over a
// file it drains the buffer to the file whenever it fills and on `flush`.
pub struct WriteStream {
mut:
	buffer   []u8
	position int
	file     ?os.File
	file_pos u64
}

// WriteStream.init_memory writes into buffer.
pub fn WriteStream.init_memory(mut buffer []u8) WriteStream {
	return WriteStream{
		buffer: unsafe { buffer }
	}
}

// WriteStream.init_file_streaming writes to file through buffer.
pub fn WriteStream.init_file_streaming(file os.File, mut buffer []u8) WriteStream {
	return WriteStream{
		buffer: unsafe { buffer }
		file:   file
	}
}

// buffered returns the bytes written and not yet drained.
pub fn (stream WriteStream) buffered() []u8 {
	return unsafe { stream.buffer[..stream.position] }
}

// get_pos returns the total number of bytes written.
pub fn (stream WriteStream) get_pos() u64 {
	return stream.file_pos + u64(stream.position)
}

// write_all writes every byte of bytes.
pub fn (mut stream WriteStream) write_all(bytes []u8) ! {
	if stream.buffer.len == 0 && bytes.len > 0 {
		// An unbuffered file writer writes straight through.
		mut file := stream.file or { return error('WriteFailed') }
		unsafe { file.write_full_buffer(bytes.data, uint(bytes.len)) } or {
			return error('WriteFailed')
		}
		stream.file_pos += u64(bytes.len)
		return
	}
	mut index := 0
	for index < bytes.len {
		if stream.position == stream.buffer.len {
			if stream.file == none {
				return error('WriteFailed')
			}
			stream.flush()!
		}
		count := copy(mut stream.buffer[stream.position..], bytes[index..])
		stream.position += count
		index += count
	}
}

// write_byte writes one byte.
pub fn (mut stream WriteStream) write_byte(byte u8) ! {
	stream.write_all([byte])!
}

// flush drains buffered bytes to the file. It does nothing for memory.
pub fn (mut stream WriteStream) flush() ! {
	mut file := stream.file or { return }
	for stream.position > 0 {
		count := file.write(stream.buffer[..stream.position]) or { return error('WriteFailed') }
		if count <= 0 {
			return error('WriteFailed')
		}
		stream.file_pos += u64(count)
		remaining := stream.position - count
		for i in 0 .. remaining {
			stream.buffer[i] = stream.buffer[count + i]
		}
		stream.position = remaining
	}
}
