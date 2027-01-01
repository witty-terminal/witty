module terminal

// --- Original Ghostty Comments Start: src/terminal/kitty/graphics_image.zig
//
// Source: /Users/alexander/code/3rd/ghostty/src/terminal/kitty/graphics_image.zig
//
// Maximum width or height of an image. Taken directly from Kitty.
// Maximum size in bytes, taken from Kitty.
// An image that is still being loaded. The image should be initialized
// using init on the first chunk and then addData for each subsequent
// chunk. Once all chunks have been added, complete should be called
// to finalize the image.
// The in-progress image. The first chunk must have all the metadata
// so this comes from that initially.
// The data that is being built up.
// This is non-null when a transmit and display command is given
// so that we display the image after it is fully loaded.
// Quiet is the quiet settings for the initial load command. This is
// used if q isn't set on subsequent chunks.
// Initialize a chunked immage from the first image transmission.
// If this is a multi-chunk image, this should only be the FIRST
// chunk.
// Build our initial image from the properties sent via the control.
// These can be overwritten by the data loading process. For example,
// PNG loading sets the width/height from the data.
// Special case for the direct medium, we just add the chunk directly.
// Otherwise, the payload data is guaranteed to be a path.
// posix.realpath *asserts* that the path does not have
// internal nulls instead of erroring.
// Depending on the medium, load the data from the path.
// Reads the data from a shared memory segment.
// windows is currently unsupported, does it support shm?
// libc is required for shm_open
// Since we're only supporting posix then max_path_bytes should
// be enough to stack allocate the path.
// The size from stat on may be larger than our expected size because
// shared memory has to be a multiple of the page size.
// Png we decode the full data size because later decoding will
// get the proper dimensions and assert validity.
// For these formats we have a size we must have.
// Our stat size must be at least the expected size otherwise
// the shared memory data is invalid.
// Our end size always uses the expected size so we cut off the
// padding for mmap alignment.
// Reads the data from a temporary file and returns it. This allocates
// and does not free any of the data, so the caller must free it.
//
// This will also delete the temporary file if it is in a safe location.
// Verify file seems "safe". This is logic copied directly from Kitty,
// mostly. This is really rough but it will catch obvious bad actors.
// Temporary file logic
// File must be a regular file
// Read the file
// Set our data
// Returns true if path appears to be in a temporary directory.
// Copies logic from Kitty.
// The temporary dir is sometimes a symlink. On macOS for
// example /tmp is /private/var/...
// Adds a chunk of data to the image. Use this if the image
// is coming in chunks (the "m" parameter in the protocol).
// If no data, skip
// If our data would get too big, return an error
// Ensure we have enough room to add the data
// to the end of the ArrayList before doing so.
// Complete the chunked image, returning a completed image.
// Decompress the data if it is compressed.
// Decode the png if we have to
// Validate our dimensions.
// Data length must be what we expect
// Set our time
// Everything looks good, copy the image data over.
// Debug function to write the data to a file. This is useful for
// capturing some test data for unit tests.
// Decompress the data in-place.
// Open our zlib stream
// Write it to an array list
// Empty our current data list, take ownership over managed array list
// Make sure we note that our image is no longer compressed
// Decode the data as PNG. This will also updated the image dimensions.
// Replace our data
// Store updated image dimensions
// Image represents a single fully loaded image.
// Set this to true if this image was loaded by a command that
// doesn't specify an ID or number, since such commands should
// not be responded to, even though we do currently give them
// IDs in the public range (which is bad!).
// Mostly for logging
// The rect taken up by some image placement, in grid cells. This will
// be rounded up to the nearest grid cell since we can't place images
// in partial grid cells.
// This specifically tests we ALLOW invalid RGB data because Kitty
// documents that this should work.
// <ESC>_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA<ESC>\
// should be decompressed
// should be decompressed
// Setup our initial chunk
// Read our remaining chunks
// Complete
// Setup our initial chunk
// Read our remaining chunks
// Complete
// Temporary file should still be there
// Temporary file should be gone
//
// --- Original Ghostty Comments End: src/terminal/kitty/graphics_image.zig

// Kitty graphics protocol image types.
//
// Source: kitty/graphics_image.zig, kitty/graphics_render.zig
//
// Defines the Image (fully loaded image data), LoadingImage (in-progress
// image loading), Rect (placement rectangle in grid cells), and
// RenderPlacement (placement rendering information) types.
import os
import time
import compress.zlib
import log
import security
import wuffs.png as wuffs_png

$if !wasm32 && !ghostty_wasm_module ? {
	import compress.zstd
}

// POSIX shared-memory / mmap bindings, required for the shared_memory
// medium (t=s). shm_open needs libc; these map directly to the Zig
// std.c.shm_open / posix.fstat / posix.mmap calls.
$if !windows {
	#include <sys/mman.h>
	#include <sys/stat.h>
	#include <fcntl.h>
	#include <unistd.h>
} $else {
	#include "@VMODROOT/modules/terminal/kitty_graphics_win32.h"
}

fn C.witty_kitty_is_canonical_drive_absolute_fd(fd int) int

fn C.shm_open(name &char, oflag int, mode u32) int

fn C.shm_unlink(name &char) int

fn C.close(fd int) int

fn C.fstat(fd int, buf &C.stat) int

fn C.mmap(addr voidptr, length uint, prot int, flags int, fd int, offset i64) voidptr

fn C.munmap(addr voidptr, length uint) int

fn C.memcpy(dest voidptr, src voidptr, n uint) voidptr

// mmap protection / flag constants from <sys/mman.h> and <fcntl.h>.
// These are C macros; we reference them directly (C.PROT_READ etc.).
// C.O_RDONLY is already provided by the standard headers.

// C.stat is already declared by the `os` module (imported above), so we
// reuse its declaration here for fstat().

$if macos {
	#include <sys/sysctl.h>

	fn C.sysctlbyname(name &char, oldp voidptr, oldlenp &uint, newp voidptr, newlen uint) int
}

// Maximum width or height of an image. Taken directly from Kitty.
pub const max_dimension = 10000

// Maximum size in bytes, taken from Kitty.
pub const max_image_size = 400 * 1024 * 1024 // 400MB

// Maximum RFC 8878 Zstandard decoder window exponent (1 << 23 = 8 MiB).
pub const max_zstd_window_log = 23

// Verified transfer header layout for t=T and t=S:
//   bytes 0..20  = ASCII "tty-graphics-protocol"
//   bytes 21..47 = NUL padding
//   bytes 48..63 = 16-byte CSPRNG token
pub const verified_header_len = 64
pub const verified_header_magic = 'tty-graphics-protocol'
pub const verified_token_hex_len = 32
const generic_verification_error = 'invalid data: verification failed'

// ============================================================
// Image
// ============================================================

// Image represents a single fully loaded image that can be placed
// in the terminal grid.
pub struct Image {
mut:
	animation KittyAnimation
pub mut:
	// Image identifier.
	id u32
	// Image number (for image number-based addressing).
	number u32
	// Image width in pixels.
	width u32
	// Image height in pixels.
	height u32
	// The pixel format of the image data.
	format TransmissionFormat = .rgb
	// Compression used on the data.
	compression TransmissionCompression = .none_
	// The raw pixel data.
	data []u8
	// Timestamp when image was transmitted. Set in complete(), matching
	// ghostty (which leaves it undefined until then).
	transmit_time u64
	// Changes when animation changes the displayed pixels.
	pixel_revision u64
	// True if image was loaded by a command that doesn't specify
	// an ID or number.
	implicit_id bool
}

// Free the image data.
pub fn (mut self Image) deinit() {
	self.data = []
	self.animation = KittyAnimation{}
}

// Mostly for logging.
pub fn (self &Image) without_data() Image {
	return Image{
		id:            self.id
		number:        self.number
		width:         self.width
		height:        self.height
		format:        self.format
		compression:   self.compression
		transmit_time: self.transmit_time
		implicit_id:   self.implicit_id
	}
}

// ============================================================
// LoadingImage
// ============================================================

// LoadingImage represents an image that is still being loaded in
// chunks. Once all chunks are received, it is completed into an Image.
pub struct LoadingImage {
mut:
	animation_frame ?PendingKittyFrame
pub mut:
	// The in-progress image with metadata from the first chunk.
	image Image
	// The raw data being built up from chunks.
	data []u8
	// Non-null when transmit and display command is given to display
	// the image after loading.
	display ?Display
	// Quiet settings for the initial load command (used if q isn't
	// set on subsequent chunks).
	quiet Quiet = .no
	// Identifiers from the first chunk, used when replying to later chunks.
	response Response
	// Active storage total limit used to reject oversized images before decode.
	storage_limit uint = max_image_size
}

// validate_predecode_limits rejects Kitty payloads whose declared dimensions
// or raw bytes exceed the active storage limit before allocation or decoding.
pub fn validate_predecode_limits(width u32, height u32, format TransmissionFormat, payload_len uint, storage_limit uint) ! {
	if storage_limit == 0 {
		return error('ENOSPC: kitty storage disabled')
	}
	if payload_len > storage_limit {
		return error('ENOSPC: payload exceeds storage limit')
	}
	if format != .png && width > 0 && height > 0 {
		bpp := u64(format.bpp())
		if bpp > 0 && u64(width) * u64(height) > u64(storage_limit) / bpp {
			return error('ENOSPC: declared image exceeds storage limit')
		}
	}
}

fn (self &LoadingImage) effective_byte_limit() int {
	limit := if self.storage_limit > 0 && self.storage_limit < uint(max_image_size) {
		self.storage_limit
	} else if self.storage_limit == 0 {
		uint(0)
	} else {
		uint(max_image_size)
	}
	return int(limit)
}

// Free the loading image data.
pub fn (mut self LoadingImage) deinit() {
	self.data = []
	self.image.deinit()
}

pub fn (mut self LoadingImage) destroy() {
	self.deinit()
}

// Initialize a chunked image from the first image transmission.
// If this is a multi-chunk image, this should only be the FIRST chunk.
pub fn LoadingImage.init_from_cmd(cmd &Command) !LoadingImage {
	return LoadingImage.init_from_cmd_with_limit(cmd, uint(max_image_size))
}

// init_from_cmd_with_limit initializes a LoadingImage while enforcing storage_limit
// before accepting payload bytes, inflating zlib, or decoding PNG data.
pub fn LoadingImage.init_from_cmd_with_limit(cmd &Command, storage_limit uint) !LoadingImage {
	t := cmd.transmission() or { return error('no transmission in command') }
	validate_predecode_limits(t.width, t.height, t.format_, uint(cmd.data.len), storage_limit)!
	mut result := LoadingImage{
		image:         Image{
			id:          t.image_id
			number:      t.image_number
			width:       t.width
			height:      t.height
			compression: t.compression
			format:      t.format_
		}
		display:       cmd.display()
		quiet:         cmd.quiet
		response:      t.response()
		storage_limit: storage_limit
	}

	// Special case for the direct medium, we just add the chunk directly.
	if t.medium == .direct {
		result.add_data(cmd.data)!
		return result
	}

	// Otherwise, the payload data is guaranteed to be a path.

	// posix.realpath *asserts* that the path does not have internal nulls
	// instead of erroring, so we reject those up-front.
	if cmd.data.contains(u8(0)) {
		return error('invalid data: path contains null byte')
	}

	// Handle verified transfer mediums before resolving raw paths so payload
	// format, system_id, and header/token checks happen safely.
	match t.medium {
		.verified_file {
			sys_id := local_system_id() or { return error(generic_verification_error) }
			result.read_verified_file(t, cmd.data, sys_id)!
			return result
		}
		.verified_temporary_file {
			result.read_verified_temporary_file(t, cmd.data)!
			return result
		}
		.verified_shared_memory {
			result.read_verified_shared_memory(t, cmd.data)!
			return result
		}
		else {}
	}

	// For file / temporary_file we resolve to the absolute (real) path.
	// On Windows reject UNC / device / NT object / reserved DOS names before
	// calling real_path so SMB authentication is never triggered.
	// For shared_memory we use the raw path as-is (it names a shm object,
	// not a filesystem path).
	raw_path := cmd.data.bytestr()
	$if windows {
		if t.medium == .file || t.medium == .temporary_file {
			if is_unsafe_windows_kitty_path(raw_path) {
				return error('invalid data: unsafe file path ${raw_path}')
			}
		}
	}
	path := match t.medium {
		.direct, .verified_file, .verified_temporary_file, .verified_shared_memory {
			return error('invalid data: unreachable')
		}
		.file, .temporary_file {
			os.real_path(raw_path)
		}
		.shared_memory {
			raw_path
		}
	}

	if path.len == 0 {
		return error('invalid data: empty file path')
	}

	// Depending on the medium, load the data from the path.
	match t.medium {
		.direct, .verified_file, .verified_temporary_file, .verified_shared_memory {
			return error('invalid data: unreachable')
		}
		.file {
			result.read_file(.file, t, path)!
		}
		.temporary_file {
			result.read_file(.temporary_file, t, path)!
		}
		.shared_memory {
			result.read_shared_memory(t, path)!
		}
	}

	return result
}

// Reads the data from a shared memory segment.
fn (mut self LoadingImage) read_shared_memory(t Transmission, path string) ! {
	// POSIX shared memory (shm_open/mmap) is unavailable on Windows.
	$if windows {
		return error('unsupported medium')
	} $else {
		// shm_open requires a NUL-terminated path. Since we only support posix
		// here, a stack C string is sufficient.
		pathz := &char(path.str)

		fd := C.shm_open(pathz, C.O_RDONLY, 0)
		if fd < 0 {
			return error('invalid data: unable to open shared memory ${path}')
		}
		// Always close and unlink the shm object when we're done, matching
		// the Zig `defer` cleanup order (close then unlink).
		defer {
			C.close(fd)
			C.shm_unlink(pathz)
		}

		// The size from stat may be larger than our expected size because
		// shared memory has to be a multiple of the page size.
		st := C.stat{}
		if C.fstat(fd, &st) != 0 {
			return error('invalid data: unable to fstat shared memory ${path}')
		}
		if st.st_size <= 0 {
			return error('invalid data: shared memory empty')
		}
		stat_size := uint(st.st_size)

		expected_size := match self.image.format {
			// Png we decode the full data size because later decoding will
			// get the proper dimensions and assert validity.
			.png {
				stat_size
			}
			// For these formats we have a size we must have.
			.gray, .gray_alpha, .rgb, .rgba {
				bpp := uint(self.image.format.bpp())
				uint(self.image.width) * uint(self.image.height) * bpp
			}
		}

		// Our stat size must be at least the expected size otherwise
		// the shared memory data is invalid.
		if stat_size < expected_size {
			return error('invalid data: shared memory size too small expected=${expected_size} actual=${stat_size}')
		}

		// mmap always uses the stat size.
		map_ptr := C.mmap(unsafe { nil }, stat_size, C.PROT_READ, C.MAP_SHARED, fd, 0)
		if map_ptr == voidptr(C.MAP_FAILED) || map_ptr == unsafe { nil } {
			return error('invalid data: unable to mmap shared memory ${path}')
		}
		defer {
			C.munmap(map_ptr, stat_size)
		}

		// Our end size always uses the expected size so we cut off the
		// padding for mmap alignment.
		start := uint(t.offset)
		end := if t.size > 0 {
			e := uint(t.offset) + uint(t.size)
			if e < expected_size {
				e
			} else {
				expected_size
			}
		} else {
			expected_size
		}
		if start > end || end > stat_size {
			return error('invalid data: shared memory offset out of bounds')
		}

		// Copy the mapped region into our data buffer (the mapping is freed
		// by the deferred munmap above).
		n := int(end - start)
		if n > 0 {
			mut buf := []u8{len: n}
			unsafe {
				C.memcpy(buf.data, voidptr(uint(map_ptr) + start), uint(n))
			}
			self.data << buf
		}
	}
}

// is_windows_path_sep reports whether b is a Windows path separator.
fn is_windows_path_sep(b u8) bool {
	return b == `\\` || b == `/`
}

// is_windows_drive_letter reports whether b is an ASCII drive letter.
fn is_windows_drive_letter(b u8) bool {
	return (b >= `A` && b <= `Z`) || (b >= `a` && b <= `z`)
}

// is_reserved_dos_device_name reports whether a single path component names a
// reserved DOS device (CON, PRN, AUX, NUL, COM1..COM9, LPT1..LPT9), ignoring
// extensions, alternate data streams, and trailing dots/spaces.
fn is_reserved_dos_device_name(component string) bool {
	if component.len == 0 {
		return false
	}
	mut end := component.len
	for i, b in component {
		if b == `.` || b == `:` {
			end = i
			break
		}
	}
	for end > 0 && (component[end - 1] == ` ` || component[end - 1] == `.`) {
		end--
	}
	base := component[..end].to_upper()
	if base == 'CON' || base == 'PRN' || base == 'AUX' || base == 'NUL' {
		return true
	}
	if base.len == 4 && (base.starts_with('COM') || base.starts_with('LPT')) {
		digit := base[3]
		return digit >= `1` && digit <= `9`
	}
	return false
}

// is_unsafe_windows_kitty_path rejects UNC paths, Win32 device namespaces,
// NT object paths, and reserved DOS device names. Pure helper for cross-platform
// unit testing.
fn is_unsafe_windows_kitty_path(path string) bool {
	if path.len == 0 {
		return true
	}
	// Block UNC (\\server\share, //server/share), Win32 device (\\.\, \\?\).
	if path.len >= 2 && is_windows_path_sep(path[0]) && is_windows_path_sep(path[1]) {
		return true
	}
	// Block NT object namespace (\??\ or /??/).
	if path.len >= 3 && is_windows_path_sep(path[0]) && path[1] == `?` && path[2] == `?`
		&& (path.len == 3 || is_windows_path_sep(path[3])) {
		return true
	}
	mut start := 0
	for i := 0; i <= path.len; i++ {
		if i == path.len || is_windows_path_sep(path[i]) {
			if i > start {
				if is_reserved_dos_device_name(path[start..i]) {
					return true
				}
			}
			start = i + 1
		}
	}
	return false
}

// is_drive_absolute_windows_path reports whether path is a safe local
// drive-absolute Windows path (X:\...).
fn is_drive_absolute_windows_path(path string) bool {
	if is_unsafe_windows_kitty_path(path) {
		return false
	}
	return path.len >= 3 && is_windows_drive_letter(path[0]) && path[1] == `:`
		&& path[2] == `\\`
}

// Reads the data from a regular / temporary file and appends it to the
// loading image. This applies Kitty's "safe file" checks and, for
// temporary files, deletes the file after reading (regardless of success).
fn (mut self LoadingImage) read_file(medium TransmissionMedium, t Transmission, path string) ! {
	// Verify file seems "safe". This is logic copied directly from Kitty,
	// mostly. This is really rough but it will catch obvious bad actors.
	if path.starts_with('/proc/') || path.starts_with('/sys/')
		|| (path.starts_with('/dev/') && !path.starts_with('/dev/shm/')) {
		return error('invalid data: unsafe file path ${path}')
	}
	$if windows {
		if !is_drive_absolute_windows_path(path) {
			return error('invalid data: unsafe file path ${path}')
		}
	}

	// Temporary file logic
	if medium == .temporary_file {
		if !is_path_in_temp_dir(path) {
			return error('temporary file not in temp dir')
		}
		if !path.contains('tty-graphics-protocol') {
			return error('temporary file not named correctly')
		}
	}
	// Delete the temporary file when we're done, regardless of outcome.
	defer {
		if medium == .temporary_file {
			os.rm(path) or {}
		}
	}

	// File must be a regular file.
	st := os.stat(path) or { return error('invalid data: failed to stat file ${path}') }
	if st.get_filetype() != .regular {
		return error('invalid data: not a regular file ${path}')
	}

	// Mirror the source file.reader buffer and appendRemaining(.limited(size)).
	// Reaching the limit is StreamTooLong even when it coincides with EOF.
	size := if t.size > 0 {
		if uint(t.size) < uint(max_image_size) { int(t.size) } else { max_image_size }
	} else {
		max_image_size
	}
	mut f := os.open(path) or { return error('InvalidData: failed to open file ${path}') }
	defer { f.close() }
	$if windows {
		if C.witty_kitty_is_canonical_drive_absolute_fd(f.fd) == 0 {
			return error('invalid data: unsafe file path ${path}')
		}
	}
	if t.offset > 0 {
		f.seek(i64(t.offset), .start) or { return error('InvalidData: failed to seek file') }
	}
	mut data := []u8{}
	mut buffer := []u8{len: 4096}
	for {
		remaining := size - data.len
		if remaining == 0 {
			return error('InvalidData: stream too long')
		}
		count := f.read(mut buffer[..if remaining < buffer.len { remaining } else { buffer.len }]) or {
			if err is os.Eof { break }
			return error('InvalidData: failed to read file')
		}
		data << buffer[..count]
	}
	assert self.data.len == 0
	self.data = data
}

// Adds a chunk of data to the image. Use this if the image
// is coming in chunks (the "m" parameter in the protocol).
pub fn (mut self LoadingImage) add_data(data []u8) ! {
	// If no data, skip
	if data.len == 0 {
		return
	}
	// If our data would get too big, return an error
	limit := self.effective_byte_limit()
	if uint(self.data.len) + uint(data.len) > uint(limit) {
		return error('ENOSPC: image data exceeds storage limit max_size=${limit}')
	}
	// Append the data
	self.data << data
}

// Complete the chunked image, returning a completed image.
pub fn (mut self LoadingImage) complete() !Image {
	// Decompress the data if it is compressed.
	self.decompress()!

	// Decode the PNG if we have to. PNG decoding produces raw pixel data
	// and sets the width/height/format from the PNG header.
	if self.image.format == .png {
		self.decode_png()!
	}

	// Validate our dimensions.
	if self.image.width == 0 || self.image.height == 0 {
		return error('dimensions required')
	}
	if self.image.width > max_dimension || self.image.height > max_dimension {
		return error('dimensions too large')
	}

	// Data length must be what we expect
	bpp := int(self.image.format.bpp())
	expected_len := int(self.image.width) * int(self.image.height) * bpp
	actual_len := self.data.len
	if actual_len != expected_len {
		return error('InvalidData: unexpected length image id=${self.image.id} expected=${expected_len} actual=${actual_len}')
	}

	// Set our time.
	self.image.transmit_time = time.sys_mono_now()

	// Everything looks good, copy the image data over.
	mut result := self.image
	result.data = self.data.clone()
	self.image = Image{}
	self.data = []
	return result
}

// Debug function to write the data to a file. This is useful for
// capturing test data for unit tests.
pub fn (self LoadingImage) debug_dump() ! {
	compression := if self.image.compression == .none_ {
		'none'
	} else {
		self.image.compression.str()
	}
	filename := 'image-${self.image.format.str()}-${compression}-${self.image.width}x${self.image.height}-${self.image.id}.data'
	mut file := os.create(filename)!
	defer {
		file.close()
	}
	file.write(self.data)!
}

// Decompress the data in-place.
fn (mut self LoadingImage) decompress() ! {
	match self.image.compression {
		.none_ {}
		.zlib_deflate { self.decompress_zlib()! }
		.zstd { self.decompress_zstd(false)! }
		.zstd_planar { self.decompress_zstd(true)! }
	}
}

fn (mut self LoadingImage) decompress_zlib() ! {
	limit := self.effective_byte_limit()
	if limit <= 0 {
		return error('ENOSPC: kitty storage disabled')
	}
	decompressed := decode_zlib_bounded(self.data, limit) or {
		if err.msg().contains('StreamTooLong') && self.storage_limit < uint(max_image_size) {
			return error('ENOSPC: decompressed image exceeds storage limit')
		}
		log.warn('failed to read decompressed data: ${err}')
		return error('DecompressionFailed')
	}
	self.data = decompressed
	self.image.compression = .none_
}

fn (mut self LoadingImage) decompress_zstd(planar bool) ! {
	if self.image.format == .png {
		return error('InvalidData: zstd compression is not supported for PNG format')
	}
	if planar && self.image.format != .rgb && self.image.format != .rgba {
		return error('InvalidData: planar zstd requires f=24 or f=32')
	}
	if self.image.width == 0 || self.image.height == 0 {
		return error('dimensions required')
	}
	if self.image.width > max_dimension || self.image.height > max_dimension {
		return error('dimensions too large')
	}
	bpp := u64(self.image.format.bpp())
	if bpp == 0 {
		return error('InvalidData: unsupported format for zstd decompression')
	}
	expected_u64 := u64(self.image.width) * u64(self.image.height) * bpp
	if expected_u64 > u64(max_image_size) {
		return error('InvalidData: image payload too large')
	}
	expected_len := int(expected_u64)
	mut decompressed := decode_zstd_bounded(self.data, expected_len) or {
		log.warn('failed to decompress zstd data: ${err}')
		return error('DecompressionFailed')
	}
	if decompressed.len != expected_len {
		return error('InvalidData: unexpected length image id=${self.image.id} expected=${expected_len} actual=${decompressed.len}')
	}
	if planar {
		decompressed = unfilter_zstd_planar(mut decompressed, self.image.width, self.image.height, int(bpp))!
	}
	self.data = decompressed
	self.image.compression = .none_
}

// decode_zstd_bounded decodes an RFC 8878 Zstandard payload using streaming
// mode with an 8 MiB maximum decoder window (window_log_max = 23) and fails
// if the output exceeds limit bytes or ends mid-frame.
fn decode_zstd_bounded(data []u8, limit int) ![]u8 {
	$if wasm32 || ghostty_wasm_module ? {
		return error('zstd decompression unavailable on wasm')
	} $else {
		if data.len == 0 {
			return error('empty zstd payload')
		}
		if limit < 0 || limit > max_image_size {
			return error('invalid output limit')
		}
		mut dctx := zstd.new_dctx(window_log_max: max_zstd_window_log)!
		defer {
			dctx.free_dctx()
		}
		mut out := []u8{}
		mut chunk_size := 64 * 1024
		if limit > 0 && limit < chunk_size {
			chunk_size = limit
		}
		if chunk_size == 0 {
			chunk_size = 1
		}
		mut out_chunk := []u8{len: chunk_size}
		mut in_buf := zstd.InBuffer{
			src:  data.data
			size: uint(data.len)
			pos:  0
		}
		for {
			mut out_buf := zstd.OutBuffer{
				dst:  out_chunk.data
				size: uint(out_chunk.len)
				pos:  0
			}
			prev_in := in_buf.pos
			prev_out := out_buf.pos
			res := dctx.decompress_stream(&out_buf, &in_buf)!
			produced := int(out_buf.pos)
			if produced > 0 {
				if produced > limit - out.len {
					return error('StreamTooLong')
				}
				out << out_chunk[..produced]
			}
			if res == 0 && in_buf.pos == in_buf.size {
				break
			}
			if in_buf.pos == in_buf.size && res != 0 && produced == 0 {
				return error('truncated zstd frame')
			}
			if in_buf.pos == prev_in && out_buf.pos == prev_out {
				return error('stalled zstd stream')
			}
		}
		return out
	}
}

// unfilter_zstd_planar reverses per-plane vertical delta encoding (mod 256),
// re-interleaves contiguous R/G/B(/A) planes, and adds the green channel
// back to red and blue (mod 256).
fn unfilter_zstd_planar(mut planar []u8, width u32, height u32, channels int) ![]u8 {
	if channels != 3 && channels != 4 {
		return error('InvalidData: planar zstd requires 3 or 4 channels')
	}
	plane_size_u64 := u64(width) * u64(height)
	expected_u64 := plane_size_u64 * u64(channels)
	if u64(planar.len) != expected_u64 || expected_u64 > u64(max_image_size) {
		return error('InvalidData: planar zstd buffer size mismatch')
	}
	w := int(width)
	h := int(height)
	plane_size := int(plane_size_u64)

	// Step 1: Reverse vertical delta in-place for each channel plane (mod 256).
	for c in 0 .. channels {
		base := c * plane_size
		for y in 1 .. h {
			row := base + y * w
			prev_row := row - w
			for x in 0 .. w {
				planar[row + x] = u8(planar[row + x] + planar[prev_row + x])
			}
		}
	}

	// Step 2 & 3: Re-interleave planes and add green (mod 256) back to R and B.
	mut out := []u8{len: planar.len}
	for i in 0 .. plane_size {
		r := planar[i]
		g := planar[plane_size + i]
		b := planar[2 * plane_size + i]
		oi := i * channels
		out[oi] = u8(r + g)
		out[oi + 1] = g
		out[oi + 2] = u8(b + g)
		if channels == 4 {
			out[oi + 3] = planar[3 * plane_size + i]
		}
	}
	return out
}

struct VerifiedFileMetadata {
	size  u64
	mtime i64
	ctime i64
	inode u64
}

fn (m VerifiedFileMetadata) encode_bytes() [32]u8 {
	mut out := [32]u8{}
	vals := [m.size, u64(m.mtime), u64(m.ctime), m.inode]
	for i, v in vals {
		off := i * 8
		out[off + 0] = u8(v)
		out[off + 1] = u8(v >> 8)
		out[off + 2] = u8(v >> 16)
		out[off + 3] = u8(v >> 24)
		out[off + 4] = u8(v >> 32)
		out[off + 5] = u8(v >> 40)
		out[off + 6] = u8(v >> 48)
		out[off + 7] = u8(v >> 56)
	}
	return out
}

fn parse_verified_u64(s string) !u64 {
	if s.len == 0 {
		return error('empty integer')
	}
	mut val := u64(0)
	for b in s.bytes() {
		if b < `0` || b > `9` {
			return error('invalid digit')
		}
		d := u64(b - `0`)
		if val > (max_u64 - d) / 10 {
			return error('overflow')
		}
		val = val * 10 + d
	}
	return val
}

fn parse_verified_i64(s string) !i64 {
	if s.len == 0 {
		return error('empty integer')
	}
	if s[0] == `-` {
		mag := parse_verified_u64(s[1..])!
		if mag > u64(max_i64) + 1 {
			return error('overflow')
		}
		if mag == u64(max_i64) + 1 {
			return min_i64
		}
		return -i64(mag)
	}
	mag := parse_verified_u64(s)!
	if mag > u64(max_i64) {
		return error('overflow')
	}
	return i64(mag)
}

fn parse_verified_file_payload(payload []u8) !(VerifiedFileMetadata, string, string) {
	if payload.len == 0 || payload.contains(u8(0)) {
		return error(generic_verification_error)
	}
	text := payload.bytestr()
	first_colon := text.index_u8(`:`)
	if first_colon <= 0 || first_colon + 1 >= text.len {
		return error(generic_verification_error)
	}
	meta_str := text[..first_colon]
	rest := text[first_colon + 1..]
	second_colon := rest.index_u8(`:`)
	if second_colon <= 0 || second_colon + 1 >= rest.len {
		return error(generic_verification_error)
	}
	sys_id := rest[..second_colon]
	path := rest[second_colon + 1..]
	if path.len == 0 {
		return error(generic_verification_error)
	}
	parts := meta_str.split(',')
	if parts.len != 4 {
		return error(generic_verification_error)
	}
	meta := VerifiedFileMetadata{
		size:  parse_verified_u64(parts[0]) or { return error(generic_verification_error) }
		mtime: parse_verified_i64(parts[1]) or { return error(generic_verification_error) }
		ctime: parse_verified_i64(parts[2]) or { return error(generic_verification_error) }
		inode: parse_verified_u64(parts[3]) or { return error(generic_verification_error) }
	}
	return meta, sys_id, path
}

fn local_system_id() !string {
	$if linux {
		for candidate in ['/etc/machine-id', '/proc/sys/kernel/random/boot_id'] {
			raw := os.read_file(candidate) or { continue }
			trimmed := raw.trim_space()
			if trimmed.len > 0 {
				return trimmed
			}
		}
		return error('no local system id')
	} $else $if macos {
		mut size := uint(0)
		if C.sysctlbyname(&char('kern.bootsessionuuid'.str), unsafe { nil }, &size, unsafe { nil }, 0) != 0 || size == 0 {
			return error('no local system id')
		}
		mut buf := []u8{len: int(size)}
		if C.sysctlbyname(&char('kern.bootsessionuuid'.str), buf.data, &size, unsafe { nil }, 0) != 0 || size == 0 {
			return error('no local system id')
		}
		trimmed := buf[..int(size)].bytestr().trim_right('\x00').trim_space()
		if trimmed.len == 0 {
			return error('no local system id')
		}
		return trimmed
	} $else {
		return error('no local system id')
	}
}

fn decode_lower_hex_nibble(b u8) !u8 {
	if b >= `0` && b <= `9` {
		return b - `0`
	}
	if b >= `a` && b <= `f` {
		return b - `a` + 10
	}
	return error('invalid lowercase hex digit')
}

fn parse_verified_token_payload(payload []u8) !([16]u8, string) {
	if payload.len <= verified_token_hex_len + 1 || payload.contains(u8(0)) {
		return error(generic_verification_error)
	}
	if payload[verified_token_hex_len] != u8(`:`) {
		return error(generic_verification_error)
	}
	mut token := [16]u8{}
	for i in 0 .. 16 {
		hi := decode_lower_hex_nibble(payload[i * 2]) or { return error(generic_verification_error) }
		lo := decode_lower_hex_nibble(payload[i * 2 + 1]) or {
			return error(generic_verification_error)
		}
		token[i] = (hi << 4) | lo
	}
	name := payload[verified_token_hex_len + 1..].bytestr()
	if name.len == 0 {
		return error(generic_verification_error)
	}
	return token, name
}

fn build_verified_header(token [16]u8) [verified_header_len]u8 {
	mut header := [verified_header_len]u8{}
	magic_bytes := verified_header_magic.bytes()
	for i in 0 .. magic_bytes.len {
		header[i] = magic_bytes[i]
	}
	for i in 0 .. 16 {
		header[48 + i] = token[i]
	}
	return header
}

fn is_unsafe_file_path(path string) bool {
	return path.starts_with('/proc/') || path.starts_with('/sys/')
		|| (path.starts_with('/dev/') && !path.starts_with('/dev/shm/'))
}

fn read_bounded_from_file(mut f os.File, offset i64, size int, exact_cap bool) ![]u8 {
	if offset < 0 {
		return error(generic_verification_error)
	}
	if offset > 0 {
		f.seek(offset, .start) or { return error('InvalidData: failed to seek file') }
	}
	mut data := []u8{}
	mut buffer := []u8{len: 4096}
	for {
		remaining := size - data.len
		if remaining == 0 {
			if exact_cap {
				break
			}
			return error('InvalidData: stream too long')
		}
		count := f.read(mut buffer[..if remaining < buffer.len { remaining } else { buffer.len }]) or {
			if err is os.Eof {
				break
			}
			return error('InvalidData: failed to read file')
		}
		if count == 0 {
			break
		}
		data << buffer[..count]
	}
	return data
}

fn (mut self LoadingImage) read_verified_file(t Transmission, payload []u8, expected_system_id string) ! {
	expected_meta, provided_sys_id, raw_path := parse_verified_file_payload(payload)!
	if expected_system_id.len == 0
		|| !security.constant_time_equal(provided_sys_id.bytes(), expected_system_id.bytes()) {
		return error(generic_verification_error)
	}
	$if windows {
		if is_unsafe_windows_kitty_path(raw_path) {
			return error(generic_verification_error)
		}
	}
	path := os.real_path(raw_path)
	if path.len == 0 || is_unsafe_file_path(path) {
		return error(generic_verification_error)
	}
	$if windows {
		if !is_drive_absolute_windows_path(path) {
			return error(generic_verification_error)
		}
	}
	mut f := os.open(path) or { return error(generic_verification_error) }
	defer {
		f.close()
	}
	$if windows {
		if C.witty_kitty_is_canonical_drive_absolute_fd(f.fd) == 0 {
			return error(generic_verification_error)
		}
	}

	actual_meta := stat_open_file(f, path) or { return error(generic_verification_error) }
	expected_bytes := expected_meta.encode_bytes()
	actual_bytes := actual_meta.encode_bytes()
	if !security.constant_time_equal(expected_bytes[..], actual_bytes[..]) {
		return error(generic_verification_error)
	}

	exact_cap := t.size > 0 && uint(t.size) <= uint(max_image_size)
	size := if exact_cap { int(t.size) } else { max_image_size }
	self.data = read_bounded_from_file(mut f, i64(t.offset), size, exact_cap)!
}

fn stat_open_file(f os.File, path string) !VerifiedFileMetadata {
	$if windows {
		st := os.stat(path) or { return error(generic_verification_error) }
		if st.get_filetype() != .regular {
			return error(generic_verification_error)
		}
		return VerifiedFileMetadata{
			size:  st.size
			mtime: st.mtime
			ctime: st.ctime
			inode: st.inode
		}
	} $else {
		st := C.stat{}
		if C.fstat(f.fd, &st) != 0 {
			return error(generic_verification_error)
		}
		if (st.st_mode & u32(C.S_IFMT)) != u32(C.S_IFREG) {
			return error(generic_verification_error)
		}
		return VerifiedFileMetadata{
			size:  u64(st.st_size)
			mtime: i64(st.st_mtime)
			ctime: i64(st.st_ctime)
			inode: u64(st.st_ino)
		}
	}
}

fn (mut self LoadingImage) read_verified_temporary_file(t Transmission, payload []u8) ! {
	token, raw_path := parse_verified_token_payload(payload)!
	$if windows {
		if is_unsafe_windows_kitty_path(raw_path) {
			return error(generic_verification_error)
		}
	}
	path := os.real_path(raw_path)
	if path.len == 0 || is_unsafe_file_path(path) || !is_path_in_temp_dir(path) {
		return error(generic_verification_error)
	}
	$if windows {
		if !is_drive_absolute_windows_path(path) {
			return error(generic_verification_error)
		}
	}
	mut f := os.open(path) or { return error(generic_verification_error) }
	mut verified := false
	defer {
		f.close()
		if verified {
			os.rm(path) or {}
		}
	}
	$if windows {
		if C.witty_kitty_is_canonical_drive_absolute_fd(f.fd) == 0 {
			return error(generic_verification_error)
		}
	}
	_ = stat_open_file(f, path) or { return error(generic_verification_error) }

	mut header := [verified_header_len]u8{}
	mut read_total := 0
	for read_total < verified_header_len {
		n := f.read(mut header[read_total..]) or { return error(generic_verification_error) }
		if n == 0 {
			return error(generic_verification_error)
		}
		read_total += n
	}
	expected_header := build_verified_header(token)
	if !security.constant_time_equal(header[..], expected_header[..]) {
		return error(generic_verification_error)
	}
	verified = true

	exact_cap := t.size > 0 && uint(t.size) <= uint(max_image_size)
	size := if exact_cap { int(t.size) } else { max_image_size }
	data_offset := i64(verified_header_len) + i64(t.offset)
	self.data = read_bounded_from_file(mut f, data_offset, size, exact_cap)!
}

fn (mut self LoadingImage) read_verified_shared_memory(t Transmission, payload []u8) ! {
	token, name := parse_verified_token_payload(payload)!
	$if windows {
		return error('unsupported medium')
	} $else {
		pathz := &char(name.str)
		fd := C.shm_open(pathz, C.O_RDONLY, 0)
		if fd < 0 {
			return error(generic_verification_error)
		}
		mut verified := false
		defer {
			C.close(fd)
			if verified {
				C.shm_unlink(pathz)
			}
		}
		st := C.stat{}
		if C.fstat(fd, &st) != 0 || i64(st.st_size) < i64(verified_header_len) {
			return error(generic_verification_error)
		}
		stat_size := uint(st.st_size)
		map_ptr := C.mmap(unsafe { nil }, stat_size, C.PROT_READ, C.MAP_SHARED, fd, 0)
		if map_ptr == voidptr(C.MAP_FAILED) || map_ptr == unsafe { nil } {
			return error(generic_verification_error)
		}
		defer {
			C.munmap(map_ptr, stat_size)
		}

		mut header := [verified_header_len]u8{}
		unsafe {
			C.memcpy(&header[0], map_ptr, uint(verified_header_len))
		}
		expected_header := build_verified_header(token)
		if !security.constant_time_equal(header[..], expected_header[..]) {
			return error(generic_verification_error)
		}
		verified = true

		payload_available := stat_size - uint(verified_header_len)
		if uint(t.offset) > payload_available {
			return error('invalid data: shared memory offset out of bounds')
		}
		available_from_offset := payload_available - uint(t.offset)
		copy_len := match self.image.format {
			.png {
				if t.size > 0 && uint(t.size) < available_from_offset {
					uint(t.size)
				} else {
					available_from_offset
				}
			}
			.gray, .gray_alpha, .rgb, .rgba {
				bpp := u64(self.image.format.bpp())
				sz := u64(self.image.width) * u64(self.image.height) * bpp
				if t.size > 0 {
					if uint(t.size) > available_from_offset {
						return error('invalid data: shared memory offset out of bounds')
					}
					uint(t.size)
				} else {
					if sz > u64(available_from_offset) {
						return error(generic_verification_error)
					}
					uint(sz)
				}
			}
		}
		start := uint(verified_header_len) + uint(t.offset)
		end := start + copy_len
		if start > end || end > stat_size {
			return error('invalid data: shared memory offset out of bounds')
		}
		n := int(end - start)
		if n > 0 {
			mut buf := []u8{len: n}
			unsafe {
				C.memcpy(buf.data, voidptr(uint(map_ptr) + start), uint(n))
			}
			self.data << buf
		}
	}
}

struct BoundedInflate {
mut:
	out       []u8
	limit     int
	too_large bool
}

fn bounded_inflate_chunk(chunk []u8, userdata voidptr) int {
	mut state := unsafe { &BoundedInflate(userdata) }
	if chunk.len > state.limit - state.out.len {
		state.too_large = true
		return 0
	}
	state.out << chunk
	return chunk.len
}

// decode_zlib_bounded inflates a zlib stream, failing once the output would
// exceed limit bytes instead of allocating the whole expansion first.
fn decode_zlib_bounded(data []u8, limit int) ![]u8 {
	mut state := &BoundedInflate{
		limit: limit
	}
	zlib.decompress_with_callback(data, bounded_inflate_chunk, state)!
	if state.too_large {
		return error('StreamTooLong')
	}
	return state.out
}

// Decode the data as PNG. This will also update the image dimensions.
//
fn (mut self LoadingImage) decode_png() ! {
	assert self.image.format == .png
	if self.data.len == 0 {
		return error('invalid data: empty png')
	}

	result := wuffs_png.decode(self.data) or { return error('InvalidData') }
	limit := self.effective_byte_limit()
	if uint(result.data.len) > uint(limit) {
		if self.storage_limit < uint(max_image_size) {
			return error('ENOSPC: decoded png exceeds storage limit')
		}
		log.warn('png image too large size=${result.data.len} max_size=${max_image_size}')
		return error('InvalidData')
	}

	self.data = result.data.clone()

	// Store updated image dimensions.
	self.image.width = result.width
	self.image.height = result.height
	self.image.format = .rgba
}

// Returns true if path appears to be in a temporary directory.
// Copies the upstream checks and the selected OS temporary directory.
fn is_path_in_temp_dir(path string) bool {
	if path.starts_with('/tmp') {
		return true
	}
	$if macos {
		if path == '/private/tmp' || path.starts_with('/private/tmp/') {
			return true
		}
	}
	if path.starts_with('/dev/shm') {
		return true
	}

	// src/os/file.zig chooses TMPDIR, then TMP, then /tmp on POSIX.
	// Only that selected directory has its realpath checked.
	mut selected := ?string(none)
	$if windows {
		selected = os.getenv_opt('TMP')
	} $else {
		selected = os.getenv_opt('TMPDIR')
		if selected == none { selected = os.getenv_opt('TMP') }
		if selected == none { selected = '/tmp' }
	}
	if dir := selected {
		if path.starts_with(dir) { return true }
		real_dir := os.real_path(dir)
		if path.starts_with(real_dir) { return true }
	}

	return false
}

// ============================================================
// Rect
// ============================================================

// Rect represents the rectangular area taken up by an image placement
// in grid cells (rounded up to nearest grid cell).
pub struct Rect {
pub:
	top_left     Pin
	bottom_right Pin
}

fn (self &Rect) contains(pin Pin) bool {
	return pin.x >= self.top_left.x && pin.x <= self.bottom_right.x
		&& pin.is_between(self.top_left, self.bottom_right)
}

// ============================================================
// RenderPlacement
// ============================================================

// RenderPlacement holds placement and rendering information for
// an image in the terminal view.
pub struct RenderPlacement {
pub mut:
	// Top-left corner of the image in grid coordinates.
	top_left Pin
	// Horizontal offset in pixels from the top-left corner of the grid cell.
	offset_x u32
	// Vertical offset in pixels from the top-left corner of the grid cell.
	offset_y u32
	// X coordinate of source rectangle in the image.
	source_x u32
	// Y coordinate of source rectangle in the image.
	source_y u32
	// Width of source rectangle (from the image data).
	source_width u32
	// Height of source rectangle (from the image data).
	source_height u32
	// Final width of the image in pixels at destination.
	dest_width u32
	// Final height of the image in pixels at destination.
	dest_height u32
}
