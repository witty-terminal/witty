module terminal

import compress.zlib
import os

// Tests for Kitty graphics protocol image loading.

// Directory holding the binary test fixtures shared with the Ghostty
// test suite (copied from ghostty's src/terminal/kitty/testdata).
const testdata_dir = os.join_path(os.dir(@FILE), 'kitty_testdata')

fn testdata_path(name string) string {
	return os.join_path(testdata_dir, name)
}

fn test_image_without_data_preserves_metadata() {
	image := Image{
		id:            1
		number:        2
		width:         3
		height:        4
		format:        .rgba
		compression:   .zlib_deflate
		data:          [u8(5), 6]
		transmit_time: 7
		implicit_id:   true
	}
	copy := image.without_data()
	assert copy.id == image.id
	assert copy.number == image.number
	assert copy.width == image.width
	assert copy.height == image.height
	assert copy.format == image.format
	assert copy.compression == image.compression
	assert copy.data.len == 0
	assert copy.transmit_time == image.transmit_time
	assert copy.implicit_id == image.implicit_id
}

// This specifically tests we ALLOW invalid RGB data because Kitty
// documents that this should work.
fn test_image_load_with_invalid_rgb_data() {
	// <ESC>_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA<ESC>\
	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:  .rgb
				width:    1
				height:   1
				image_id: 31
			}
		})
		data:    'AAAA'.bytes()
	}
	mut loading := LoadingImage.init_from_cmd(&cmd) or {
		assert false, 'expected init to succeed: ${err}'
		return
	}
	loading.destroy()
}

fn test_image_load_with_image_too_wide() {
	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:  .rgb
				width:    u32(max_dimension + 1)
				height:   1
				image_id: 31
			}
		})
		data:    'AAAA'.bytes()
	}
	mut loading := LoadingImage.init_from_cmd(&cmd) or {
		assert false, 'expected init to succeed: ${err}'
		return
	}
	defer {
		loading.destroy()
	}
	loading.complete() or {
		// Expected: dimensions too large
		return
	}
	assert false, 'expected error for too wide image'
}

fn test_image_load_with_image_too_tall() {
	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:  .rgb
				height:   u32(max_dimension + 1)
				width:    1
				image_id: 31
			}
		})
		data:    'AAAA'.bytes()
	}
	mut loading := LoadingImage.init_from_cmd(&cmd) or {
		assert false, 'expected init to succeed: ${err}'
		return
	}
	defer {
		loading.destroy()
	}
	loading.complete() or {
		// Expected: dimensions too large
		return
	}
	assert false, 'expected error for too tall image'
}

fn test_image_load_rgb_zlib_compressed_direct() {
	data := os.read_bytes(testdata_path('image-rgb-zlib_deflate-128x96-2147483647-raw.data')) or {
		assert false, 'failed to read testdata: ${err}'
		return
	}
	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:     .rgb
				medium:      .direct
				compression: .zlib_deflate
				height:      96
				width:       128
				image_id:    31
			}
		})
		data:    data
	}
	mut loading := LoadingImage.init_from_cmd(&cmd) or {
		assert false, 'expected init to succeed: ${err}'
		return
	}
	defer {
		loading.destroy()
	}
	mut img := loading.complete() or {
		assert false, 'expected complete to succeed: ${err}'
		return
	}
	defer {
		img.deinit()
	}
	// should be decompressed
	assert img.compression == .none_
	assert img.transmit_time > 0
}

fn test_image_load_rgb_not_compressed_direct() {
	data := os.read_bytes(testdata_path('image-rgb-none-20x15-2147483647-raw.data')) or {
		assert false, 'failed to read testdata: ${err}'
		return
	}
	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:     .rgb
				medium:      .direct
				compression: .none_
				width:       20
				height:      15
				image_id:    31
			}
		})
		data:    data
	}
	mut loading := LoadingImage.init_from_cmd(&cmd) or {
		assert false, 'expected init to succeed: ${err}'
		return
	}
	defer {
		loading.destroy()
	}
	mut img := loading.complete() or {
		assert false, 'expected complete to succeed: ${err}'
		return
	}
	defer {
		img.deinit()
	}
	// should be decompressed
	assert img.compression == .none_
}

fn test_image_load_rgb_zlib_compressed_direct_chunked() {
	data := os.read_bytes(testdata_path('image-rgb-zlib_deflate-128x96-2147483647-raw.data')) or {
		assert false, 'failed to read testdata: ${err}'
		return
	}

	// Setup our initial chunk
	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:     .rgb
				medium:      .direct
				compression: .zlib_deflate
				height:      96
				width:       128
				image_id:    31
				more_chunks: true
			}
		})
		data:    data[0..1024].clone()
	}
	mut loading := LoadingImage.init_from_cmd(&cmd) or {
		assert false, 'expected init to succeed: ${err}'
		return
	}
	defer {
		loading.destroy()
	}

	// Read our remaining chunks in 1024-byte pieces.
	mut i := 1024
	for i < data.len {
		end := if i + 1024 < data.len { i + 1024 } else { data.len }
		loading.add_data(data[i..end]) or {
			assert false, 'expected add_data to succeed: ${err}'
			return
		}
		i = end
	}

	// Complete
	mut img := loading.complete() or {
		assert false, 'expected complete to succeed: ${err}'
		return
	}
	defer {
		img.deinit()
	}
	assert img.compression == .none_
}

fn test_image_load_rgb_zlib_compressed_direct_chunked_zero_initial() {
	data := os.read_bytes(testdata_path('image-rgb-zlib_deflate-128x96-2147483647-raw.data')) or {
		assert false, 'failed to read testdata: ${err}'
		return
	}

	// Setup our initial chunk with no data.
	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:     .rgb
				medium:      .direct
				compression: .zlib_deflate
				height:      96
				width:       128
				image_id:    31
				more_chunks: true
			}
		})
	}
	mut loading := LoadingImage.init_from_cmd(&cmd) or {
		assert false, 'expected init to succeed: ${err}'
		return
	}
	defer {
		loading.destroy()
	}

	// Read all chunks in 1024-byte pieces.
	mut i := 0
	for i < data.len {
		end := if i + 1024 < data.len { i + 1024 } else { data.len }
		loading.add_data(data[i..end]) or {
			assert false, 'expected add_data to succeed: ${err}'
			return
		}
		i = end
	}

	// Complete
	mut img := loading.complete() or {
		assert false, 'expected complete to succeed: ${err}'
		return
	}
	defer {
		img.deinit()
	}
	assert img.compression == .none_
}

fn test_image_load_temporary_file_without_correct_path() {
	data := os.read_bytes(testdata_path('image-rgb-none-20x15-2147483647-raw.data')) or {
		assert false, 'failed to read testdata: ${err}'
		return
	}

	// Write to a temp file whose name does NOT contain the required
	// "tty-graphics-protocol" marker.
	tmp := os.join_path(os.temp_dir(), 'image-witty-test-${os.getpid()}.data')
	os.write_file(tmp, data.bytestr()) or {
		assert false, 'failed to write temp file: ${err}'
		return
	}
	path := tmp
	defer {
		os.rm(path) or {}
	}

	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:     .rgb
				medium:      .temporary_file
				compression: .none_
				width:       20
				height:      15
				image_id:    31
			}
		})
		data:    path.bytes()
	}
	LoadingImage.init_from_cmd(&cmd) or {
		// Expected: temporary file not named correctly.
		// Temporary file should still be there.
		assert os.exists(path)
		return
	}
	assert false, 'expected error for temp file with incorrect name'
}

fn test_image_load_rgb_not_compressed_temporary_file() {
	data := os.read_bytes(testdata_path('image-rgb-none-20x15-2147483647-raw.data')) or {
		assert false, 'failed to read testdata: ${err}'
		return
	}

	// Write to a temp file whose name contains "tty-graphics-protocol".
	tmp := os.join_path(os.getenv_opt('TMPDIR') or { os.getenv_opt('TMP') or { '/tmp' } },
		'tty-graphics-protocol-witty-${os.getpid()}.data')
	os.write_file(tmp, data.bytestr()) or {
		assert false, 'failed to write temp file: ${err}'
		return
	}
	path := tmp

	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:     .rgb
				medium:      .temporary_file
				compression: .none_
				width:       20
				height:      15
				image_id:    31
			}
		})
		data:    path.bytes()
	}
	mut loading := LoadingImage.init_from_cmd(&cmd) or {
		os.rm(path) or {}
		assert false, 'expected init to succeed: ${err}'
		return
	}
	defer {
		loading.destroy()
	}
	mut img := loading.complete() or {
		assert false, 'expected complete to succeed: ${err}'
		return
	}
	defer {
		img.deinit()
	}
	assert img.compression == .none_

	// Temporary file should be gone (deleted after read).
	assert !os.exists(path)
}

fn test_image_load_rgb_not_compressed_regular_file() {
	data := os.read_bytes(testdata_path('image-rgb-none-20x15-2147483647-raw.data')) or {
		assert false, 'failed to read testdata: ${err}'
		return
	}

	tmp := os.join_path(os.temp_dir(), 'image-witty-regular-${os.getpid()}.data')
	os.write_file(tmp, data.bytestr()) or {
		assert false, 'failed to write temp file: ${err}'
		return
	}
	path := tmp
	defer {
		os.rm(path) or {}
	}

	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:     .rgb
				medium:      .file
				compression: .none_
				width:       20
				height:      15
				image_id:    31
			}
		})
		data:    path.bytes()
	}
	mut loading := LoadingImage.init_from_cmd(&cmd) or {
		assert false, 'expected init to succeed: ${err}'
		return
	}
	defer {
		loading.destroy()
	}
	mut img := loading.complete() or {
		assert false, 'expected complete to succeed: ${err}'
		return
	}
	defer {
		img.deinit()
	}
	assert img.compression == .none_
	// Regular file (medium .file) is not deleted after read.
	assert os.exists(path)
}

fn test_image_load_png_not_compressed_regular_file() {
	data := os.read_bytes(testdata_path('image-png-none-50x76-2147483647-raw.data')) or {
		assert false, 'failed to read testdata: ${err}'
		return
	}

	tmp := os.join_path(os.temp_dir(), 'tty-graphics-protocol-witty-png-${os.getpid()}.data')
	os.write_file(tmp, data.bytestr()) or {
		assert false, 'failed to write temp file: ${err}'
		return
	}
	path := tmp
	defer {
		os.rm(path) or {}
	}

	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:     .png
				medium:      .file
				compression: .none_
				width:       0
				height:      0
				image_id:    31
			}
		})
		data:    path.bytes()
	}
	mut loading := LoadingImage.init_from_cmd(&cmd) or {
		assert false, 'expected init to succeed: ${err}'
		return
	}
	defer {
		loading.destroy()
	}
	mut img := loading.complete() or {
		assert false, 'expected complete to succeed: ${err}'
		return
	}
	defer {
		img.deinit()
	}
	assert img.compression == .none_
	assert img.format == .rgba
	assert os.exists(path)
}

// Zig Reader.appendRemaining(.limited(n)) rejects a reached limit, not
// merely streams larger than it. These fixtures reproduce the audit probe.
fn test_kitty_file_read_preserves_reader_limit_and_offset_contract() ! {
	path := os.join_path(os.temp_dir(), 'witty-kitty-reader-${os.getpid()}')
	os.write_file(path, '1234')!
	defer { os.rm(path) or {} }
	for size in [u32(1), 3, 4] {
		mut loading := LoadingImage{}
		loading.read_file(.file, Transmission{size: size}, path) or {
			assert err.msg().starts_with('InvalidData')
			assert loading.data.len == 0
			continue
		}
		assert false, 'a reached source reader limit must fail'
	}
	mut loading := LoadingImage{}
	loading.read_file(.file, Transmission{size: 5}, path)!
	assert loading.data == '1234'.bytes()
	for size in [u32(0x80000000), 0xffffffff] {
		mut huge := LoadingImage{}
		huge.read_file(.file, Transmission{size: size}, path)!
		assert huge.data == '1234'.bytes()
	}
	mut offset := LoadingImage{}
	offset.read_file(.file, Transmission{offset: 1, size: 4}, path)!
	assert offset.data == '234'.bytes()
	mut beyond := LoadingImage{}
	beyond.read_file(.file, Transmission{offset: 99, size: 4}, path)!
	assert beyond.data.len == 0
}

fn test_kitty_temp_dir_uses_source_selection_and_realpath() ! {
	original_tmpdir := os.getenv_opt('TMPDIR')
	original_tmp := os.getenv_opt('TMP')
	defer {
		if value := original_tmpdir { os.setenv('TMPDIR', value, true) } else { os.unsetenv('TMPDIR') }
		if value := original_tmp { os.setenv('TMP', value, true) } else { os.unsetenv('TMP') }
	}
	os.unsetenv('TMPDIR')
	os.setenv('TMP', '/witty-selected-temp', true)
	assert is_path_in_temp_dir('/witty-selected-temp/tty-graphics-protocol')
	assert !is_path_in_temp_dir('/var/tmp/tty-graphics-protocol')
	assert is_path_in_temp_dir('/tmp/tty-graphics-protocol')
	assert is_path_in_temp_dir('/dev/shm/tty-graphics-protocol')
	$if windows {
		// Windows selects only TMP, as the source does.
		os.setenv('TMPDIR', '/witty-preferred-temp', true)
		assert !is_path_in_temp_dir('/witty-preferred-temp/tty-graphics-protocol')
		return
	}
	os.setenv('TMPDIR', '/witty-preferred-temp', true)
	assert is_path_in_temp_dir('/witty-preferred-temp/tty-graphics-protocol')
	assert !is_path_in_temp_dir('/witty-selected-temp/tty-graphics-protocol')
	assert is_path_in_temp_dir('/tmp/tty-graphics-protocol')
	assert is_path_in_temp_dir('/dev/shm/tty-graphics-protocol')
	os.setenv('TMPDIR', '', true)
	// The source tests presence, so a present empty directory matches every prefix.
	assert is_path_in_temp_dir('/arbitrary/tty-graphics-protocol')
	os.setenv('TMPDIR', '/tmp', true)
	assert is_path_in_temp_dir(os.real_path('/tmp') + '/tty-graphics-protocol')
}

fn test_decode_zlib_bounded_inflates_up_to_the_limit() {
	payload := []u8{len: 1000, init: u8(index % 7)}
	compressed := zlib.compress(payload)!
	assert decode_zlib_bounded(compressed, payload.len)! == payload
	decode_zlib_bounded(compressed, payload.len - 1) or {
		assert err.msg() == 'StreamTooLong'
		return
	}
	assert false, 'output beyond the limit must fail'
}

fn test_decode_zlib_bounded_rejects_corrupt_streams() {
	mut compressed := zlib.compress('kitty graphics'.bytes())!
	compressed[compressed.len - 1] ^= 0xff
	if _ := decode_zlib_bounded(compressed, 1024) {
		assert false, 'a bad checksum must fail'
	}
}

fn test_windows_kitty_path_guards() {
	unsafe_paths := [
		'',
		r'\\server\share\img.png',
		r'//server/share/img.png',
		r'\/server/share/img.png',
		r'/\server/share/img.png',
		r'\\.\pipe\witty',
		r'\\?\C:\tmp\img.png',
		r'\\?\UNC\server\share\img.png',
		r'\??\C:\tmp\img.png',
		r'/??/C:/tmp/img.png',
		'CON',
		'con.png',
		r'C:\tmp\PRN',
		r'C:\tmp\aux.txt',
		r'C:\tmp\NUL:stream',
		r'C:\tmp\nul .png',
		r'C:\tmp\COM1',
		r'C:\tmp\com9.data',
		r'C:\tmp\LPT1',
		r'C:\tmp\lpt9.png',
		r'C:\COM3\img.png',
	]
	for p in unsafe_paths {
		assert is_unsafe_windows_kitty_path(p), 'expected unsafe path: ${p}'
		assert !is_drive_absolute_windows_path(p), 'expected non-drive-absolute/unsafe: ${p}'
	}

	safe_paths := [
		r'C:\Users\alice\Pictures\cat.png',
		r'D:\tmp\tty-graphics-protocol-1234.data',
		r'c:\tmp\console.png',
		r'C:\tmp\auxiliary.png',
		r'C:\tmp\null.png',
		r'C:\tmp\COM10.png',
		r'C:\tmp\LPT0.png',
	]
	for p in safe_paths {
		assert !is_unsafe_windows_kitty_path(p), 'expected safe path: ${p}'
		assert is_drive_absolute_windows_path(p), 'expected drive-absolute path: ${p}'
	}

	// Relative and POSIX-style paths are not drive-absolute Windows paths.
	assert !is_drive_absolute_windows_path(r'relative\cat.png')
	assert !is_drive_absolute_windows_path(r'C:relative.png')
	assert !is_drive_absolute_windows_path(r'\rooted\cat.png')
}
