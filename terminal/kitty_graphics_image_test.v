module terminal

import compress.zlib
import os

$if !wasm32 && !ghostty_wasm_module ? {
	import compress.zstd
}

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

fn filter_zstd_planar_for_test(pixels []u8, width u32, height u32, channels int) []u8 {
	w := int(width)
	h := int(height)
	plane_size := w * h
	mut planes := []u8{len: plane_size * channels}
	// Step 1: Split into planes and subtract green (mod 256) from R and B.
	for i in 0 .. plane_size {
		oi := i * channels
		r := pixels[oi]
		g := pixels[oi + 1]
		b := pixels[oi + 2]
		planes[i] = u8(r - g)
		planes[plane_size + i] = g
		planes[2 * plane_size + i] = u8(b - g)
		if channels == 4 {
			planes[3 * plane_size + i] = pixels[oi + 3]
		}
	}
	// Step 2: Apply vertical delta per plane (mod 256) from bottom row up.
	for c in 0 .. channels {
		base := c * plane_size
		for y := h - 1; y >= 1; y-- {
			row := base + y * w
			prev_row := row - w
			for x in 0 .. w {
				planes[row + x] = u8(planes[row + x] - planes[prev_row + x])
			}
		}
	}
	return planes
}

fn make_verified_temp_payload(token [16]u8, body []u8) ([]u8, string) {
	mut full := []u8{cap: verified_header_len + body.len}
	header := build_verified_header(token)
	full << header[..]
	full << body
	mut hex := ''
	for b in token {
		hex += '${b:02x}'
	}
	return full, hex
}

fn test_verified_file_load_and_rejections() ! {
	tmp := os.join_path(os.temp_dir(), 'witty-verified-file-${os.getpid()}.data')
	pixels := [u8(10), 20, 30, 40, 50, 60]
	os.write_bytes(tmp, pixels)!
	defer {
		os.rm(tmp) or {}
	}
	st := os.stat(tmp)!
	meta := '${st.size},${st.mtime},${st.ctime},${st.inode}'
	sys_id := local_system_id() or {
		// If host lacks machine/boot id, t=F must be refused.
		cmd := Command{
			control: Control(ControlTransmit{
				transmission: Transmission{
					format_:  .rgb
					medium:   .verified_file
					width:    2
					height:   1
					image_id: 1
				}
			})
			data:    '${meta}:any-id:${tmp}'.bytes()
		}
		if _ := LoadingImage.init_from_cmd(&cmd) {
			assert false, 'expected t=F refusal when local system id unavailable'
		}
		return
	}

	// Valid t=F succeeds.
	ok_cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:  .rgb
				medium:   .verified_file
				width:    2
				height:   1
				image_id: 1
			}
		})
		data:    '${meta}:${sys_id}:${tmp}'.bytes()
	}
	mut loading := LoadingImage.init_from_cmd(&ok_cmd)!
	img := loading.complete()!
	assert img.data == pixels

	// Wrong system id fails generically.
	mut bad_sys := LoadingImage{
		image: Image{
			format: .rgb
			width:  2
			height: 1
		}
	}
	bad_sys.read_verified_file(Transmission{}, '${meta}:wrong-id:${tmp}'.bytes(), sys_id) or {
		assert err.msg() == generic_verification_error
	}
	assert bad_sys.data.len == 0

	// Missing local system id is always refused.
	if _ := bad_sys.read_verified_file(Transmission{}, '${meta}:${sys_id}:${tmp}'.bytes(), '') {
		assert false, 'empty expected system id must fail'
	}

	// Mismatched metadata (size/mtime/ctime/inode) fails generically.
	for bad_meta in [
		'${st.size + 1},${st.mtime},${st.ctime},${st.inode}',
		'${st.size},${st.mtime + 1},${st.ctime},${st.inode}',
		'${st.size},${st.mtime},${st.ctime + 1},${st.inode}',
		'${st.size},${st.mtime},${st.ctime},${st.inode + 1}',
		'1,2,3',
		'abc,2,3,4',
	] {
		if _ := bad_sys.read_verified_file(Transmission{}, '${bad_meta}:${sys_id}:${tmp}'.bytes(), sys_id) {
			assert false, 'expected mismatch failure for meta=${bad_meta}'
		}
	}

	// Missing file returns the exact same generic error message.
	bad_sys.read_verified_file(Transmission{}, '${meta}:${sys_id}:${tmp}.missing'.bytes(), sys_id) or {
		assert err.msg() == generic_verification_error
		return
	}
	assert false, 'missing file must fail'
}

fn test_verified_temp_file_token_header_offset_and_unlink_rules() ! {
	token := [u8(0x01), 0x23, 0x45, 0x67, 0x89, 0xab, 0xcd, 0xef, 0x10, 0x32, 0x54, 0x76, 0x98,
		0xba, 0xdc, 0xfe]!
	body := [u8(0xaa), 0xbb, 11, 22, 33, 44, 55, 66]
	full, hex := make_verified_temp_payload(token, body)

	tmp := os.join_path(os.temp_dir(), 'witty-verified-tmp-${os.getpid()}.data')
	os.write_bytes(tmp, full)!
	defer {
		os.rm(tmp) or {}
	}

	// Wrong token must fail and must NOT unlink the file.
	bad_token := [16]u8{init: 0xff}
	_, bad_hex := make_verified_temp_payload(bad_token, [])
	bad_cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:  .rgb
				medium:   .verified_temporary_file
				width:    2
				height:   1
				image_id: 2
				offset:   2
			}
		})
		data:    '${bad_hex}:${tmp}'.bytes()
	}
	if _ := LoadingImage.init_from_cmd(&bad_cmd) {
		assert false, 'wrong token must fail'
	}
	assert os.exists(tmp)

	// Uppercase hex token must be rejected without unlinking.
	upper_cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:  .rgb
				medium:   .verified_temporary_file
				width:    2
				height:   1
				image_id: 2
			}
		})
		data:    '${hex.to_upper()}:${tmp}'.bytes()
	}
	if _ := LoadingImage.init_from_cmd(&upper_cmd) {
		assert false, 'uppercase hex token must fail'
	}
	assert os.exists(tmp)

	// Valid token succeeds, respects offset O after 64-byte header, and unlinks.
	ok_cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:  .rgb
				medium:   .verified_temporary_file
				width:    2
				height:   1
				image_id: 2
				offset:   2
				size:     6
			}
		})
		data:    '${hex}:${tmp}'.bytes()
	}
	mut loading := LoadingImage.init_from_cmd(&ok_cmd)!
	img := loading.complete()!
	assert img.data == [u8(11), 22, 33, 44, 55, 66]
	assert !os.exists(tmp)

	// Non-zero padding byte in header must fail and NOT unlink.
	mut bad_pad := full.clone()
	bad_pad[30] = 1
	tmp2 := os.join_path(os.temp_dir(), 'witty-verified-badpad-${os.getpid()}.data')
	os.write_bytes(tmp2, bad_pad)!
	defer {
		os.rm(tmp2) or {}
	}
	bad_pad_cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				format_:  .rgb
				medium:   .verified_temporary_file
				width:    2
				height:   1
				image_id: 3
			}
		})
		data:    '${hex}:${tmp2}'.bytes()
	}
	if _ := LoadingImage.init_from_cmd(&bad_pad_cmd) {
		assert false, 'nonzero header padding must fail'
	}
	assert os.exists(tmp2)
}

fn test_verified_shared_memory_header_and_unlink_rules() ! {
	$if windows {
		return
	} $else {
		name := '/witty-vshm-${os.getpid()}'
		pathz := &char(name.str)
		token := [u8(0xde), 0xad, 0xbe, 0xef, 0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
			0x88, 0x99, 0xaa, 0xbb]!
		body := [u8(9), 8, 1, 2, 3, 4, 5, 6]
		full, hex := make_verified_temp_payload(token, body)

		// Create SHM object directly via POSIX shm_open + write + close.
		fd := C.shm_open(pathz, C.O_CREAT | C.O_RDWR | C.O_TRUNC, 0o600)
		if fd < 0 {
			// Skip if environment disallows POSIX shm.
			return
		}
		defer {
			C.shm_unlink(pathz)
		}
		C.close(fd)
		os.write_bytes('/dev/shm${name}', full) or {
			// /dev/shm not directly writable; skip safely.
			return
		}

		// Wrong token must fail and must NOT unlink the SHM object.
		wrong_hex := 'ffffffffffffffffffffffffffffffff'
		bad_cmd := Command{
			control: Control(ControlTransmit{
				transmission: Transmission{
					format_:  .rgb
					medium:   .verified_shared_memory
					width:    2
					height:   1
					image_id: 4
					offset:   2
				}
			})
			data:    '${wrong_hex}:${name}'.bytes()
		}
		if _ := LoadingImage.init_from_cmd(&bad_cmd) {
			assert false, 'wrong shm token must fail'
		}
		assert os.exists('/dev/shm${name}')

		// Valid token reads bytes starting at header_len + offset and unlinks.
		ok_cmd := Command{
			control: Control(ControlTransmit{
				transmission: Transmission{
					format_:  .rgb
					medium:   .verified_shared_memory
					width:    2
					height:   1
					image_id: 4
					offset:   2
					size:     6
				}
			})
			data:    '${hex}:${name}'.bytes()
		}
		mut loading := LoadingImage.init_from_cmd(&ok_cmd)!
		img := loading.complete()!
		assert img.data == [u8(1), 2, 3, 4, 5, 6]
		assert !os.exists('/dev/shm${name}')
	}
}

fn test_zstd_raw_and_planar_roundtrip_and_bounds() ! {
	$if wasm32 || ghostty_wasm_module ? {
		return
	} $else {
		// f=24 (RGB) 4x3 with wraparound byte values.
		rgb_pixels := [
			u8(0), 255, 1, 10, 20, 30, 255, 0, 128, 42, 42, 42,
			u8(5), 250, 255, 200, 10, 250, 0, 0, 0, 128, 129, 130,
			u8(254), 3, 2, 1, 2, 3, 100, 150, 200, 19, 251, 7,
		]
		rgb_zstd := zstd.compress(rgb_pixels)!
		mut rgb_loading := LoadingImage.init_from_cmd(&Command{
			control: Control(ControlTransmit{
				transmission: Transmission{
					format_:     .rgb
					medium:      .direct
					compression: .zstd
					width:       4
					height:      3
					image_id:    50
				}
			})
			data:    rgb_zstd
		})!
		rgb_img := rgb_loading.complete()!
		assert rgb_img.compression == .none_
		assert rgb_img.data == rgb_pixels

		// o=p planar RGB round-trip.
		rgb_planar := filter_zstd_planar_for_test(rgb_pixels, 4, 3, 3)
		rgb_planar_zstd := zstd.compress(rgb_planar)!
		mut rgb_p_loading := LoadingImage.init_from_cmd(&Command{
			control: Control(ControlTransmit{
				transmission: Transmission{
					format_:     .rgb
					medium:      .direct
					compression: .zstd_planar
					width:       4
					height:      3
					image_id:    51
				}
			})
			data:    rgb_planar_zstd
		})!
		rgb_p_img := rgb_p_loading.complete()!
		assert rgb_p_img.data == rgb_pixels

		// o=p planar RGBA round-trip.
		mut rgba_pixels := []u8{cap: 4 * 3 * 4}
		for i in 0 .. 12 {
			rgba_pixels << rgb_pixels[i * 3]
			rgba_pixels << rgb_pixels[i * 3 + 1]
			rgba_pixels << rgb_pixels[i * 3 + 2]
			rgba_pixels << u8((i * 37) % 256)
		}
		rgba_planar := filter_zstd_planar_for_test(rgba_pixels, 4, 3, 4)
		rgba_planar_zstd := zstd.compress(rgba_planar)!
		mut rgba_p_loading := LoadingImage.init_from_cmd(&Command{
			control: Control(ControlTransmit{
				transmission: Transmission{
					format_:     .rgba
					medium:      .direct
					compression: .zstd_planar
					width:       4
					height:      3
					image_id:    52
				}
			})
			data:    rgba_planar_zstd
		})!
		rgba_p_img := rgba_p_loading.complete()!
		assert rgba_p_img.data == rgba_pixels

		// Size mismatch (output exceeds declared dimensions) must fail.
		if _ := decode_zstd_bounded(rgb_zstd, rgb_pixels.len - 1) {
			assert false, 'expected StreamTooLong when zstd output exceeds limit'
		}

		// Corrupt stream must fail.
		mut corrupt := rgb_zstd.clone()
		corrupt[corrupt.len - 1] ^= 0xff
		if _ := decode_zstd_bounded(corrupt, rgb_pixels.len) {
			assert false, 'expected corrupt zstd stream to fail'
		}

		// Truncated frame must fail.
		if _ := decode_zstd_bounded(rgb_zstd[..rgb_zstd.len / 2], rgb_pixels.len) {
			assert false, 'expected truncated zstd stream to fail'
		}

		// Window size > 8 MiB (window_log = 24 = 16 MiB) must be rejected.
		large := []u8{len: 9 * 1024 * 1024, init: 0}
		mut cctx := zstd.new_cctx(compression_level: 1)!
		defer {
			cctx.free_cctx()
		}
		cctx.set(.window_log, 24)!
		mut out_buf := []u8{len: large.len + 1024}
		mut in_b := zstd.InBuffer{
			src:  large.data
			size: uint(large.len)
		}
		mut out_b := zstd.OutBuffer{
			dst:  out_buf.data
			size: uint(out_buf.len)
		}
		cctx.compress_stream2(&out_b, &in_b, .end)!
		large_frame := out_buf[..int(out_b.pos)].clone()
		if _ := decode_zstd_bounded(large_frame, large.len) {
			assert false, 'expected zstd frame with > 8 MiB window to be rejected'
		}
	}
}
