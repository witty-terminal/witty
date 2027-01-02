module tui_framework

import os

fn test_file_streams_drain_and_refill_through_small_buffers() {
	path := os.join_path(os.temp_dir(), 'witty-vaxis-stream-${os.getpid()}')
	defer { os.rm(path) or {} }
	mut out := os.create(path)!
	mut write_buf := []u8{len: 3}
	mut writer := WriteStream.init_file_streaming(out, mut write_buf)
	writer.write_all('hello, '.bytes())!
	writer.write_byte(`w`)!
	writer.write_all('orld'.bytes())!
	assert writer.get_pos() == 12
	writer.flush()!
	assert writer.buffered().len == 0
	out.close()

	mut input := os.open(path)!
	defer { input.close() }
	mut read_buf := []u8{len: 4}
	mut reader := ReadStream.init_file_streaming(input, mut read_buf)
	assert reader.take_byte()! == `h`
	assert reader.buffered_len() == 3
	reader.discard_all(5)!
	mut word := []u8{len: 5}
	assert reader.read_slice_short(mut word)! == 5
	assert word.bytestr() == ' worl'
	assert reader.get_pos() == 11
	mut rest := []u8{len: 4}
	assert reader.read_slice_short(mut rest)! == 1
	assert rest[0] == `d`
	reader.take_byte() or {
		assert err.msg() == 'EndOfStream'
		return
	}
	assert false, 'reading past the end must fail'
}

fn test_memory_streams_stop_at_their_bounds() {
	mut reader := ReadStream.init_memory('ab'.bytes())
	reader.discard_all(3) or { assert err.msg() == 'EndOfStream' }
	mut storage := []u8{len: 2}
	mut writer := WriteStream.init_memory(mut storage)
	writer.write_all('xyz'.bytes()) or { assert err.msg() == 'WriteFailed' }
	assert writer.buffered() == 'xy'.bytes()
	writer.flush()!
	assert writer.get_pos() == 2
}
